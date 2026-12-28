-- User feedback (FR-106): submit, admin tab, clear, export / ack for the home server, 7-day clean-up.
-- Spec docs/specs/2026-12-28-user-feedback-design.md.
-- Run ONLY in a disposable synthetic test database, as the image superuser (supabase_admin).
-- Starts and rolls back its own transaction; fails on the first incorrect assertion.
\set ON_ERROR_STOP on
\o /dev/null
begin;
drop index public.user_roles_one_admin;
create temp table fb_fx(k text primary key,id uuid not null);
grant select on fb_fx to authenticated,anon;
create function pg_temp.fx(p_key text) returns uuid language sql as $$
  select id from fb_fx where k=p_key;
$$;
create function pg_temp.login(p_key text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.fx(p_key),'role','authenticated')::text,true);
end; $$;
create function pg_temp.as_scalar(p_key text,p_sql text) returns text language plpgsql as $$
declare v_result text; v_detail text; v_hint text;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql into v_result;
  exception when others then
    get stacked diagnostics v_detail=pg_exception_detail,v_hint=pg_exception_hint;
    v_result:='ERROR '||sqlstate||' '||sqlerrm||coalesce(nullif(' '||v_detail,' '),'')||coalesce(nullif(' '||v_hint,' '),'');
  end;
  execute 'reset role'; return v_result;
end; $$;
-- Runs the View as hook the way PostgREST does, then p_sql, and always rolls the block back.
create function pg_temp.hooked(p_key text,p_header text,p_sql text) returns text language plpgsql as $$
declare v_result text; v_done boolean:=false;
begin
  perform set_config('request.jwt.claims',case when p_key is null then '{"role":"anon"}'
    else jsonb_build_object('sub',pg_temp.fx(p_key),'role','authenticated')::text end,true);
  perform set_config('request.headers',case when p_header is null then '{}'
    else jsonb_build_object('x-view-as',p_header)::text end,true);
  begin
    execute format('set local role %I',case when p_key is null then 'anon' else 'authenticated' end);
    perform private.view_as_pre_request();
    execute p_sql into v_result;
    v_done:=true;
    raise exception 'hooked rollback' using errcode='P0001';
  exception when others then
    if not v_done then v_result:='ERROR '||sqlstate||' '||sqlerrm; end if;
  end;
  perform set_config('request.headers','',true);
  return v_result;
end; $$;
create function pg_temp.expect(p_label text,p_actual text,p_expected text) returns void language plpgsql as $$
begin
  if p_actual is distinct from p_expected then
    raise exception 'FAIL %: expected %, got %',p_label,p_expected,left(p_actual,300); end if;
  raise notice 'PASS %',p_label;
end; $$;
create function pg_temp.err(p_result text) returns text language sql as $$
  select case when left(p_result,6)='ERROR ' then split_part(p_result,' ',2) else 'ok' end;
$$;

do $$
declare v_company uuid:=gen_random_uuid(); v_other uuid:=gen_random_uuid(); who record;
begin
  insert into public.companies(id,name) values(v_company,'Feedback synthetic fixture'),(v_other,'Feedback other company');
  insert into fb_fx values('company',v_company),('other',v_other);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values
    (gen_random_uuid(),v_company,'الف','Fixture FB','office','FBA'),(gen_random_uuid(),v_other,'ب','Other FB','office','FBB');
  for who in select * from (values
    ('admin',array['admin'],'9990106001',true,v_company),
    ('manager',array['manager','employee'],'9990106002',true,v_company),
    ('emp',array['employee'],'9990106003',true,v_company),
    ('emp2',array['employee'],'9990106004',true,v_company),
    ('leaver',array['employee'],'9990106005',true,v_company),
    ('inactive',array['employee'],'9990106006',false,v_company),
    ('other_admin',array['admin'],'9990106007',true,v_other),
    ('other_emp',array['employee'],'9990106008',true,v_other)) t(k,roles,code,active,company) loop
    insert into fb_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@fb-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,active,must_change_password)
      select pg_temp.fx(who.k),who.company,d.id,who.code,'P'||who.code,'Fixture '||who.k,who.active,false
        from public.departments d where d.company_id=who.company;
    insert into public.user_roles(user_id,role) select pg_temp.fx(who.k),r::public.app_role from unnest(who.roles) r;
  end loop;
end; $$;

-- A base64 "JPEG" of exactly n bytes, without line breaks.
create function pg_temp.jpg(n int) returns text language sql as $$
  select replace(encode('\xffd8ff'::bytea||decode(repeat('41',n-3),'hex'),'base64'),E'\n','');
$$;
create function pg_temp.send(p_who text,p_id uuid,p_body text,p_images text[] default '{}',p_meta jsonb default '{}') returns text language sql as $$
  select pg_temp.as_scalar(p_who,format('select public.app_submit_feedback(%L,%L,%L,%L)::text',p_id,p_body,p_meta,p_images));
$$;
-- Sends and remembers the id under a key.
create function pg_temp.keep(p_key text,p_who text,p_body text,p_images text[] default '{}',p_meta jsonb default '{}') returns text language plpgsql as $$
begin
  insert into fb_fx values(p_key,gen_random_uuid());
  return pg_temp.send(p_who,pg_temp.fx(p_key),p_body,p_images,p_meta);
end; $$;
create function pg_temp.row_text(p_key text,p_expr text) returns text language plpgsql as $$
declare v text;
begin
  execute format('select (%s)::text from private.user_feedback f where id=%L',p_expr,pg_temp.fx(p_key)) into v;
  return v;
end; $$;
create function pg_temp.image_count(p_key text) returns text language sql as $$
  select count(*)::text from private.user_feedback_images where feedback_id=pg_temp.fx(p_key);
$$;
create function pg_temp.export(p_max int default 2000000) returns jsonb language sql as $$
  select coalesce(jsonb_agg(e::jsonb order by n),'[]') from private.feedback_export(p_max) with ordinality t(e,n);
$$;
-- "type:key" for every exported row, in order.
create function pg_temp.export_keys(p_max int default 2000000) returns text language sql as $$
  select coalesce(string_agg((e->>'type')||':'||coalesce((select k from fb_fx where id=(e->>'id')::uuid),'?'),' ' order by n),'')
    from jsonb_array_elements(pg_temp.export(p_max)) with ordinality t(e,n);
$$;
create function pg_temp.ack(p_key text,p_state text) returns void language sql as $$
  select private.feedback_ack(jsonb_build_array(jsonb_build_object('id',pg_temp.fx(p_key),'state',p_state)));
$$;

-- submit --------------------------------------------------------------------------------------
select pg_temp.expect('submit stores an item',pg_temp.err(pg_temp.keep('a','emp',E'  سلام\u200cها\nline two 😀  ',array[pg_temp.jpg(100),pg_temp.jpg(200)],
  '{"page":"/request","locale":"fa","app_version":"abc","user_agent":"UA","screen":"390x844","window":"390x700","display":"standalone","secret":"x","ip":"1.2.3.4"}')),'ok');
select pg_temp.expect('body is trimmed, half-space and line break kept',pg_temp.row_text('a','body'),E'سلام\u200cها\nline two 😀');
select pg_temp.expect('number, company and sender are copied',
  pg_temp.row_text('a',format('personnel_no=''P9990106003'' and company_id=%L and user_id=%L',pg_temp.fx('company'),pg_temp.fx('emp'))),'true');
select pg_temp.expect('images are stored in order',
  (select string_agg(position||':'||octet_length(data),' ' order by position) from private.user_feedback_images where feedback_id=pg_temp.fx('a')),'1:100 2:200');
select pg_temp.expect('unknown details are dropped',pg_temp.row_text('a','(select string_agg(k,'','' order by k) from jsonb_object_keys(meta) k)'),
  'app_version,display,locale,page,screen,user_agent,window');
select pg_temp.expect('same id, same person: no error',pg_temp.err(pg_temp.send('emp',pg_temp.fx('a'),'again')),'ok');
select pg_temp.expect('same id, same person: still the first text',pg_temp.row_text('a','body like ''%line two%'''),'true');
select pg_temp.expect('same id, other person',pg_temp.send('emp2',pg_temp.fx('a'),'mine'),'ERROR 22023 feedback: invalid input');
select pg_temp.expect('long details are cut',pg_temp.err(pg_temp.keep('long','emp','x','{}',jsonb_build_object('page',repeat('p',900),'user_agent',repeat('u',900),'display','fridge','screen',jsonb_build_object('a',1)))),'ok');
select pg_temp.expect('long details: lengths',pg_temp.row_text('long','length(meta->>''page'')||'' ''||length(meta->>''user_agent'')||'' ''||(meta ? ''display'')||'' ''||(meta ? ''screen'')'),'300 400 false false');
select pg_temp.expect('control characters are removed',pg_temp.err(pg_temp.keep('ctl','emp',E'a\u001b[31mb\r\nc\td')),'ok');
select pg_temp.expect('control characters: result',pg_temp.row_text('ctl','body'),E'a[31mb\nc\td');
select pg_temp.expect('2,000 emoji are allowed',pg_temp.err(pg_temp.keep('emoji','emp',repeat('😀',2000))),'ok');

select pg_temp.expect('refused: '||label,pg_temp.send('emp2',gen_random_uuid(),body,images,meta),'ERROR 22023 feedback: invalid input')
from (values
  ('only spaces',E' \n\t ','{}'::text[],'{}'::jsonb),
  ('no text',null,'{}','{}'),
  ('2,001 characters',repeat('x',2001),'{}','{}'),
  ('4 images','x',array[pg_temp.jpg(9),pg_temp.jpg(9),pg_temp.jpg(9),pg_temp.jpg(9)],'{}'),
  ('a PNG','x',array[encode('\x89504e470d0a1a0a00000000'::bytea,'base64')],'{}'),
  ('409,601 bytes','x',array[pg_temp.jpg(409601)],'{}'),
  ('broken base64','x',array['/9j/PRIVATE-MARKER!!'],'{}'),
  ('an empty image','x',array[null::text],'{}'),
  ('details that are a list','x','{}','["PRIVATE-MARKER"]')) t(label,body,images,meta);
select pg_temp.expect('no id',pg_temp.as_scalar('emp2','select public.app_submit_feedback(null,''PRIVATE-MARKER'',''{}'',''{}'')::text'),'ERROR 22023 feedback: invalid input');
select pg_temp.expect('409,600 bytes are allowed',pg_temp.err(pg_temp.keep('big','emp2','x',array[pg_temp.jpg(409600)])),'ok');
select pg_temp.expect('nothing refused was stored',(select count(*)::text from private.user_feedback where user_id=pg_temp.fx('emp2')),'1');

select pg_temp.expect('inactive person',pg_temp.err(pg_temp.send('inactive',gen_random_uuid(),'x')),'42501');
select pg_temp.expect('signed out',pg_temp.err(pg_temp.hooked(null,null,format('select public.app_submit_feedback(%L,''x'',''{}'',''{}'')::text',gen_random_uuid()))),'42501');
with s as (insert into private.view_as_sessions(admin_id,target_id,expires_at) values(pg_temp.fx('admin'),pg_temp.fx('emp2'),now()+interval '30 minutes') returning id)
insert into fb_fx select 'session',id from s;
select pg_temp.expect('View as cannot send',pg_temp.err(pg_temp.hooked('admin',pg_temp.fx('session')::text,format('select public.app_submit_feedback(%L,''x'',''{}'',''{}'')::text',gen_random_uuid()))),'25006');
select pg_temp.expect('View as an employee cannot read the list',pg_temp.err(pg_temp.hooked('admin',pg_temp.fx('session')::text,'select public.app_admin_feedback()::text')),'42501');

-- limits (emp has 4 items: a, long, ctl, emoji)
select pg_temp.expect('items up to the 10th',string_agg(distinct pg_temp.err(pg_temp.send('emp',gen_random_uuid(),'n'||g)),','),'ok') from generate_series(5,10) g;
select pg_temp.expect('the 11th in 24 hours',pg_temp.send('emp',gen_random_uuid(),'eleven'),'ERROR P0001 feedback: daily limit');
select pg_temp.expect('a repeat at the limit is still fine',pg_temp.err(pg_temp.send('emp',pg_temp.fx('a'),'again')),'ok');
update private.user_feedback set created_at=created_at-interval '25 hours' where user_id=pg_temp.fx('emp') and body like 'n%';
select pg_temp.expect('older items do not count',pg_temp.err(pg_temp.send('emp',gen_random_uuid(),'next day')),'ok');

savepoint storage;
-- 100 MB of filler that compresses, so the test stays small on disk.
alter table private.user_feedback_images alter column data set storage extended;
insert into private.user_feedback(id,company_id,body,meta,created_at) select gen_random_uuid(),pg_temp.fx('company'),'filler','{}',now() from generate_series(1,85);
insert into private.user_feedback_images(feedback_id,position,data)
  select f.id,p,decode(pg_temp.jpg(409600),'base64') from private.user_feedback f,generate_series(1,3) p where f.body='filler';
select pg_temp.expect('storage full',pg_temp.send('emp2',gen_random_uuid(),'x',array[pg_temp.jpg(409600),pg_temp.jpg(409600)]),'ERROR P0001 feedback: storage full');
select pg_temp.expect('storage full: text still works',pg_temp.err(pg_temp.send('emp2',gen_random_uuid(),'x')),'ok');
select pg_temp.expect('storage full: another company is not affected',pg_temp.err(pg_temp.send('other_emp',gen_random_uuid(),'x',array[pg_temp.jpg(409600),pg_temp.jpg(409600)])),'ok');
rollback to savepoint storage;

-- access --------------------------------------------------------------------------------------
select pg_temp.expect(who||' refused: '||call,pg_temp.err(pg_temp.as_scalar(who,'select '||call||'::text')),'42501')
from unnest(array['emp','manager']) who,
  unnest(array['public.app_admin_feedback()',format('public.app_admin_feedback_image(%L,1)',pg_temp.fx('a')),
    format('public.app_admin_feedback_save(%L,true)',pg_temp.fx('a')),'public.app_admin_feedback_clear(now())']) call;
select pg_temp.expect('admin cannot reach '||what,pg_temp.err(pg_temp.as_scalar('admin','select ('||what||')::text')),'42501')
from unnest(array['select count(*) from private.user_feedback','select count(*) from private.user_feedback_images',
  'select count(*) from private.feedback_export()','private.feedback_ack(''[]'')','private.feedback_gc()','private.feedback_empty(''{}'')','private.feedback_lock()']) what;
select pg_temp.expect('signed out cannot reach '||f.oid::regprocedure::text,has_function_privilege('anon',f.oid,'execute')::text,'false')
from pg_proc f join pg_namespace n on n.oid=f.pronamespace
where (n.nspname='public' and f.proname ~ '^app_(submit|admin)_feedback') or (n.nspname='private' and f.proname like 'feedback\_%');
select pg_temp.expect('ten functions checked',(select count(*)::text from pg_proc f join pg_namespace n on n.oid=f.pronamespace
  where (n.nspname='public' and f.proname ~ '^app_(submit|admin)_feedback') or (n.nspname='private' and f.proname like 'feedback\_%')),'10');

-- admin list ----------------------------------------------------------------------------------
create function pg_temp.list(p_who text,p_args text default '') returns jsonb language sql as $$
  select pg_temp.as_scalar(p_who,'select public.app_admin_feedback('||p_args||')::text')::jsonb;
$$;
select pg_temp.keep('foreign','other_emp','other company',array[pg_temp.jpg(50)]);
select pg_temp.expect('list: newest first',(select bool_and(a>=b)::text from (select (e->>'created_at')::timestamptz a,lead((e->>'created_at')::timestamptz) over (order by n) b
  from jsonb_array_elements(pg_temp.list('admin')->'items') with ordinality t(e,n)) x where b is not null),'true');
select pg_temp.expect('list: item',(select (e-'created_at'-'id'-'body')::text from jsonb_array_elements(pg_temp.list('admin')->'items') e where e->>'id'=pg_temp.fx('a')::text),
  jsonb_build_object('name','Fixture emp','personnel_no','P9990106003','images','[1,2]'::jsonb,'saved',false,
    'meta','{"page":"/request","locale":"fa","app_version":"abc","user_agent":"UA","screen":"390x844","window":"390x700","display":"standalone"}'::jsonb)::text);
select pg_temp.expect('list: other company absent',(pg_temp.list('admin')::text like '%other company%')::text,'false');
select pg_temp.expect('list: counts of this company only',(pg_temp.list('admin')->>'unsaved')||' '||(pg_temp.list('admin')->>'image_bytes'),'12 409900');
select pg_temp.expect('list: pages have no gap or repeat',(
  with recursive p as (
    select pg_temp.list('admin','null,5') j
    union all select pg_temp.list('admin',format('%L,5',j->>'next')) from p where j->>'next' is not null)
  select count(*)||' '||count(distinct e->>'id') from p,jsonb_array_elements(j->'items') e),'12 12');
select pg_temp.expect('list: newest is the first item',(pg_temp.list('admin')->>'newest'=pg_temp.list('admin')->'items'->0->>'created_at')::text,'true');

select pg_temp.expect('image: bytes come back',pg_temp.as_scalar('admin',format('select public.app_admin_feedback_image(%L,2)',pg_temp.fx('a'))),pg_temp.jpg(200));
select pg_temp.expect('image: missing',pg_temp.as_scalar('admin',format('select public.app_admin_feedback_image(%L,3)',pg_temp.fx('a'))),null);
select pg_temp.expect('image: other company',pg_temp.as_scalar('admin',format('select public.app_admin_feedback_image(%L,1)',pg_temp.fx('foreign'))),null);
select pg_temp.expect('save: other company',pg_temp.as_scalar('admin',format('select public.app_admin_feedback_save(%L,true)::text',pg_temp.fx('foreign'))),'ERROR P0002 not found');

select pg_temp.keep('gone','leaver','from a leaver');
delete from public.user_roles where user_id=pg_temp.fx('leaver');
select set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.fx('admin'),'role','authenticated')::text,true);
delete from public.profiles where id=pg_temp.fx('leaver');
select pg_temp.expect('a deleted sender keeps the number, not the name',(select (e->>'body')||'|'||coalesce(e->>'name','-')||'|'||(e->>'personnel_no')
  from jsonb_array_elements(pg_temp.list('admin')->'items') e where e->>'id'=pg_temp.fx('gone')::text),'from a leaver|-|P9990106005');

-- export, save and clear ----------------------------------------------------------------------
delete from private.user_feedback;
select pg_temp.keep('s','emp','saved one',array[pg_temp.jpg(60)]);
select pg_temp.keep('f','emp','fetched one',array[pg_temp.jpg(70)]);
select pg_temp.keep('u','emp','unfetched one',array[pg_temp.jpg(80)]);
select pg_temp.keep('new','emp2','arrived later');
select pg_temp.expect('export: no name',(pg_temp.export()::text like '%Fixture%')::text,'false');
select pg_temp.expect('export: item keys',(select string_agg(k,',' order by k) from jsonb_object_keys(pg_temp.export()->0) k),'body,cleared_at,created_at,id,images,meta,personnel_no,type');
select pg_temp.expect('export: image',(select e->'images'->>0 from jsonb_array_elements(pg_temp.export()) e where e->>'id'=pg_temp.fx('s')::text),pg_temp.jpg(60));
select pg_temp.expect('export: one item even when it is over the size',jsonb_array_length(pg_temp.export(1))::text,'1');
update private.user_feedback set exported_at=null;
select pg_temp.expect('export: oldest first',pg_temp.export_keys(1),'item:s');
select pg_temp.expect('export: tried items wait behind new ones',pg_temp.export_keys(1),'item:f');
select pg_temp.ack('f','stored');
select pg_temp.expect('ack stored: leaves the export',(pg_temp.export_keys() like '%:f%')::text,'false');
select pg_temp.expect('save',pg_temp.err(pg_temp.as_scalar('admin',format('select public.app_admin_feedback_save(%L,true)::text',pg_temp.fx('s')))),'ok');
select pg_temp.expect('save: listed as saved',(select e->>'saved' from jsonb_array_elements(pg_temp.list('admin')->'items') e where e->>'id'=pg_temp.fx('s')::text),'true');
select pg_temp.expect('clear: no time',pg_temp.as_scalar('admin','select public.app_admin_feedback_clear(null)::text'),'ERROR 22023 feedback: invalid input');
select pg_temp.expect('clear: other company clears only its own',pg_temp.as_scalar('other_admin','select public.app_admin_feedback_clear(now()+interval ''1 day'')::text'),'0');
select pg_temp.expect('clear: up to the loaded time',pg_temp.as_scalar('admin',format('select public.app_admin_feedback_clear(%L)::text',pg_temp.row_text('u','created_at'))),'2');
select pg_temp.expect('clear: saved and later items stay',(select string_agg((select k from fb_fx where id=(e->>'id')::uuid),' ' order by n) from jsonb_array_elements(pg_temp.list('admin')->'items') with ordinality t(e,n)),'new s');
select pg_temp.expect('clear: fetched item is emptied, row stays',pg_temp.row_text('f','(body is null and meta is null and personnel_no is null and user_id is null and cleared_at is not null)')||pg_temp.image_count('f'),'true0');
select pg_temp.expect('clear: unfetched item keeps its content',pg_temp.row_text('u','body')||pg_temp.image_count('u'),'unfetched one1');
select pg_temp.expect('clear: its image is no longer shown',pg_temp.as_scalar('admin',format('select public.app_admin_feedback_image(%L,1)',pg_temp.fx('u'))),null);
select pg_temp.expect('clear: space still counts the unfetched one',pg_temp.list('admin')->>'image_bytes','140');
select pg_temp.expect('clear: one audit line, only a count',(select string_agg(action||' '||entity||' '||coalesce(before::text,'-')||' '||after::text||' '||(actor_id=pg_temp.fx('admin')),';')
  from public.audit_log where action like 'feedback%'),'feedback.clear user_feedback - {"count": 2} true');
select pg_temp.expect('cleared item cannot be '||w,pg_temp.as_scalar('admin',format('select public.app_admin_feedback_save(%L,%L)::text',pg_temp.fx('u'),w='saved')),'ERROR P0002 not found')
from unnest(array['saved','unsaved']) w;

update private.user_feedback set exported_at=null;
select pg_temp.expect('export: markers first',pg_temp.export_keys(),'cleared:f item:s item:u item:new');
select pg_temp.expect('export: marker keys',(select string_agg(k,',' order by k) from jsonb_object_keys(pg_temp.export()->0) k),'cleared_at,id,type');
select pg_temp.expect('export: cleared item carries its time',(select (e->>'cleared_at' is not null)::text from jsonb_array_elements(pg_temp.export()) e where e->>'id'=pg_temp.fx('u')::text),'true');
select pg_temp.ack('u','stored');
select pg_temp.expect('ack stored after a clear: emptied',pg_temp.row_text('u','body is null')||pg_temp.image_count('u'),'true0');
select pg_temp.expect('ack stored after a clear: its marker is new again',pg_temp.export_keys(),'cleared:u cleared:f item:s item:new');
select pg_temp.ack('new','cleared');
select pg_temp.expect('ack cleared does nothing to a live item',pg_temp.row_text('new','body'),'arrived later');
select pg_temp.ack('f','cleared');
select pg_temp.expect('ack cleared deletes the row',(select count(*)::text from private.user_feedback where id=pg_temp.fx('f')),'0');
select pg_temp.expect('ack: unknown id and odd state are ignored',private.feedback_ack(jsonb_build_array(
  jsonb_build_object('id',gen_random_uuid(),'state','cleared'),jsonb_build_object('id',pg_temp.fx('u'),'state','other')))::text,'0');

-- 7-day clean-up
select pg_temp.keep('old','emp2','old unfetched',array[pg_temp.jpg(90)]);
select pg_temp.keep('mid','emp2','six days',array[pg_temp.jpg(90)]);
update private.user_feedback set cleared_at=now()-interval '7 days 1 minute' where id=pg_temp.fx('old');
update private.user_feedback set cleared_at=now()-interval '6 days' where id=pg_temp.fx('mid');
select pg_temp.expect('gc: count',private.feedback_gc()::text,'1');
select pg_temp.expect('gc: after 7 days the content goes, the marker stays',pg_temp.row_text('old','body is null and cleared_at is not null')||pg_temp.image_count('old'),'true0');
select pg_temp.expect('gc: 6 days untouched',pg_temp.row_text('mid','body')||pg_temp.image_count('mid'),'six days1');

-- 200 rows at most, and an unconfirmed marker does not block newer ones
delete from private.user_feedback;
insert into private.user_feedback(id,company_id,body,meta,created_at)
  select gen_random_uuid(),pg_temp.fx('company'),'small','{}',now()-interval '1 day'+g*interval '1 second' from generate_series(1,201) g;
select pg_temp.expect('export: 200 rows at most',jsonb_array_length(pg_temp.export())::text,'200');
select pg_temp.expect('export: the last one leads the next batch',(pg_temp.export()->0->>'created_at')::timestamptz::text,(select max(created_at)::text from private.user_feedback));
delete from private.user_feedback;
insert into private.user_feedback(id,company_id,created_at,cleared_at,exported_at)
  select gen_random_uuid(),pg_temp.fx('company'),now(),now(),now()-interval '1 hour' from generate_series(1,200);
insert into fb_fx values('marker',gen_random_uuid());
insert into private.user_feedback(id,company_id,created_at,cleared_at) values(pg_temp.fx('marker'),pg_temp.fx('company'),now(),now());
select pg_temp.expect('export: a new marker goes before unconfirmed ones',pg_temp.export()->0->>'id',pg_temp.fx('marker')::text);
rollback;
\echo 'user-feedback.sql: all assertions passed'
