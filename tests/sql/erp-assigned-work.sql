-- ERP assigned work (FR-105 §6). Run only on a disposable clone through migration 20261215120004.
-- As supabase_admin. These fixtures use their own company.
-- Starts and rolls back its own transaction; fails on the first incorrect assertion.
\set ON_ERROR_STOP on
begin;
drop index public.user_roles_one_admin;
create temp table sl_fx(k text primary key,id uuid not null);
grant select on sl_fx to authenticated;
create function pg_temp.fx(p_key text) returns uuid language sql as $$ select id from sl_fx where k=p_key; $$;
create function pg_temp.login(p_key text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.fx(p_key),'role','authenticated')::text,true);
end; $$;
create function pg_temp.expect(p_label text,p_actual text,p_expected text) returns void language plpgsql as $$
begin
  if p_actual is distinct from p_expected then raise exception 'FAIL %: expected %, got %',p_label,p_expected,p_actual; end if;
  raise notice 'PASS %',p_label;
end; $$;
create function pg_temp.assert(p_label text,p_condition boolean) returns void language plpgsql as $$
begin
  if p_condition is not true then raise exception 'FAIL %',p_label; end if;
  raise notice 'PASS %',p_label;
end; $$;
-- runs p_sql as p_key; returns its jsonb result, or the error detail ({"error": "<sqlstate> <message>"} when none)
create function pg_temp.rd(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare d text; v_out jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql into v_out;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v_out:=jsonb_build_object('error',sqlstate||' '||sqlerrm,'detail',d);
  end;
  execute 'reset role'; return v_out;
end; $$;
-- 'ERROR <sqlstate> <message>' or 'ok' for a statement run as p_key
create function pg_temp.run(p_key text,p_sql text) returns text language plpgsql as $$
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql;
  exception when others then execute 'reset role'; return 'ERROR '||sqlstate||' '||sqlerrm; end;
  execute 'reset role'; return 'ok';
end; $$;
create function pg_temp.mkx(p_key text,p_table text,p_type text,p_name text,p_cfg jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
    jsonb_build_object('table_id',pg_temp.fx(p_table),'type',p_type,'name_fa',p_name,'name_en',p_name,'config',p_cfg)::text))->>'id')::uuid);
end; $$;
create function pg_temp.tbl(p_key text,p_module text,p_fa text,p_en text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.rd('admin',format('select public.app_erp_save_table(%L::jsonb)',
    jsonb_build_object('module_id',pg_temp.fx(p_module),'name_fa',p_fa,'name_en',p_en)::text))->>'id')::uuid);
end; $$;
create function pg_temp.sub(p text) returns text language plpgsql as $$
declare r record;
begin
  for r in select k,id from sl_fx loop p:=replace(p,'{'||r.k||'}',r.id::text); end loop;
  return p;
end; $$;

create function pg_temp.work(who text) returns jsonb language sql as $$
  select pg_temp.rd(who,'select public.app_erp_work()');
$$;
create function pg_temp.edit_field(k text,cfg jsonb) returns void language sql as $$
  select public.app_erp_save_field(jsonb_build_object('table_id',pg_temp.fx('S'),'id',pg_temp.fx(k),'name_en',k,'config',cfg));
$$;
create function pg_temp.parity(label text) returns void language sql as $$
  select pg_temp.assert(label,not exists (
    select from public.erp_rows r join public.profiles p on p.company_id=r.company_id
      where r.company_id=pg_temp.fx('co') and private.erp_is_assigned(r.id,p.id) is distinct from
        exists(select from public.erp_assignments a where a.row_id=r.id and a.user_id=p.id)));
$$;
create function pg_temp.make_row(k text, patch jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values (k,gen_random_uuid());
  perform public.app_erp_create_row(pg_temp.fx('S'),pg_temp.fx(k),patch || jsonb_build_object(pg_temp.fx('name'),k));
end; $$;

do $$
declare c uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); rid uuid; who record;
begin
  insert into public.companies(id,name) values(c,'ERP work');
  insert into sl_fx values('co',c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(d,c,'آزمایش','Fixture HQ','office','WK');
  for who in select * from (values ('admin','9991504001'),('a','9991504002'),('b','9991504003'),
    ('test','9991504004'),('plain','9991504005')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),c,d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
    if who.k in ('a','b','test') then
      insert into public.roles(company_id,kind,name) values(c,'custom','Work '||who.k) returning id into rid;
      insert into sl_fx values('r_'||who.k,rid);
      insert into public.role_permissions values(rid,'erp','read');
      insert into public.user_roles(user_id,role_id) values(pg_temp.fx(who.k),rid);
    end if;
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin'),(pg_temp.fx('test'),'test-emp');
end $$;
select pg_temp.login('admin');
insert into sl_fx select 'M',(public.app_erp_save_module('{"name_en":"Assigned work"}')->>'id')::uuid;
select pg_temp.tbl('S','M','Sales','Sales');
select pg_temp.tbl('I','M','Inquiries','Inquiries');
select public.app_erp_set_access(pg_temp.fx('S'),pg_temp.sub('[{"role_id":"{r_a}","level":"view"},{"role_id":"{r_b}","level":"form"}]')::jsonb);
insert into sl_fx select 'name',primary_field_id from public.erp_tables where id=pg_temp.fx('S');
select pg_temp.mkx('lead','S','person','lead','{"assign":true}');
select pg_temp.mkx('team','S','person','team','{"multiple":true,"assign":true}');
select pg_temp.mkx('extra','S','person','extra','{}');
select pg_temp.mkx('deadline','S','date','deadline','{}');
select pg_temp.mkx('check','S','date','check','{}');
select pg_temp.mkx('stage','S','single_select','stage','{"options":[{"id":"done","name_fa":"Done"},{"id":"open","name_fa":"Open"}]}');

-- Two fields can assign the same person. Retain a line as long as any assignment remains.
select pg_temp.make_row('first',pg_temp.sub('{"{lead}":"{a}","{team}":["{a}","{b}","{admin}"],"{extra}":"{admin}"}')::jsonb);
select pg_temp.parity('matches erp_is_assigned at insert');
select pg_temp.expect('three distinct people',(select count(*)::text from public.erp_assignments where row_id=pg_temp.fx('first')),'3');
select pg_temp.expect('self not new',pg_temp.work('admin')#>>'{totals,new}','0');
select pg_temp.expect('assigned by someone else',pg_temp.work('a')#>>'{totals,new}','1');
select pg_temp.expect('mark seen',pg_temp.run('a','select public.app_erp_seen(pg_temp.fx(''first''))'),'ok');
select pg_temp.expect('no longer new',pg_temp.work('a')#>>'{totals,new}','0');
select pg_temp.expect('other user still new',pg_temp.work('b')#>>'{totals,new}','1');
select pg_temp.login('admin');
update public.erp_rows set cells=cells||pg_temp.sub('{"{team}":["{a}"]}')::jsonb where id=pg_temp.fx('first');
select pg_temp.parity('remove one person');
select pg_temp.expect('other assignee removed',pg_temp.work('b')#>>'{totals,all}','0');
select pg_temp.expect('seen without assignment does nothing',pg_temp.run('b','select public.app_erp_seen(pg_temp.fx(''first''))'),'ok');
select pg_temp.login('admin');
update public.erp_rows set cells=cells||pg_temp.sub('{"{team}":["{b}"]}')::jsonb where id=pg_temp.fx('first');
select pg_temp.parity('re-add');
select pg_temp.expect('re-added is new',pg_temp.work('b')#>>'{totals,new}','1');
select pg_temp.expect('still assigned by lead, still seen',pg_temp.work('a')#>>'{totals,new}','0');
select pg_temp.login('admin');
select pg_temp.edit_field('lead','{"multiple":true}');
select pg_temp.edit_field('team','{"multiple":false}');
select pg_temp.edit_field('lead','{"multiple":false}');
select pg_temp.edit_field('team','{"multiple":true}');
update public.erp_rows set cells = cells where id=pg_temp.fx('first');
select pg_temp.parity('person shape rewrites');
select pg_temp.expect('seen survived rewrites',pg_temp.work('a')#>>'{totals,new}','0');
select pg_temp.expect('unseen survived rewrites',pg_temp.work('b')#>>'{totals,new}','1');
select pg_temp.login('admin');
select pg_temp.edit_field('extra','{"assign":true}');
select pg_temp.assert('assignment switched on is seen',exists(select from public.erp_assignments
  where row_id=pg_temp.fx('first') and user_id=pg_temp.fx('admin') and seen_at is not null));
select public.app_erp_retire_field(pg_temp.fx('lead'),false);
select pg_temp.parity('person field retired');
select public.app_erp_retire_field(pg_temp.fx('lead'),true);
select pg_temp.parity('person field restored');
select public.app_erp_change_type(pg_temp.fx('extra'),'text',null,false);
select pg_temp.parity('changed person to text');
select pg_temp.edit_field('lead','{"assign":false}');
select pg_temp.parity('assignment switched off');
delete from public.erp_assignments where row_id=pg_temp.fx('first');
select private.erp_assign_rebuild(pg_temp.fx('S'));
select pg_temp.parity('rebuild existing rows');
select pg_temp.expect('rebuild lines are seen',pg_temp.work('b')#>>'{totals,new}','0');
select pg_temp.login('admin');
update public.erp_rows set cells=cells||jsonb_build_object(pg_temp.fx('team'),jsonb_build_array(gen_random_uuid())) where id=pg_temp.fx('first');
select private.erp_assign_rebuild(pg_temp.fx('S'));
select pg_temp.assert('missing profile skipped',not exists(select from public.erp_assignments where row_id=pg_temp.fx('first')));
select pg_temp.edit_field('lead','{"assign":true}');
select public.app_erp_delete_rows(array[pg_temp.fx('first')]);
select pg_temp.parity('deleted row has no assignments');

-- Settings, protection and paging.
create function pg_temp.settings() returns jsonb language sql as $$
  select pg_temp.sub('{"finished":{"field_id":"{stage}","options":["done"]},
    "reminders":[{"field_id":"{check}","days":0},{"field_id":"{deadline}","days":3}]}')::jsonb;
$$;
select pg_temp.expect('builder only',pg_temp.run('a','select public.app_erp_save_table_work(pg_temp.fx(''S''),pg_temp.settings())'),'ERROR 42501 erp: forbidden');
select pg_temp.login('admin');
do $$
declare v jsonb; d text;
begin
  for v in select pg_temp.sub(x)::jsonb from unnest(array[
    '{}','null','{"finished":null,"reminders":null}',
    '{"finished":{"field_id":"{stage}","options":[]},"reminders":[]}',
    '{"finished":{"field_id":"{stage}","options":["missing"]},"reminders":[]}',
    '{"finished":{"field_id":"{stage}","options":["done","done"]},"reminders":[]}',
    '{"finished":{"field_id":"{deadline}","options":["done"]},"reminders":[]}',
    '{"finished":null,"reminders":[{"field_id":"{check}","days":1},{"field_id":"{check}","days":2}]}',
    '{"finished":null,"reminders":[{"field_id":"{lead}","days":3}]}',
    '{"finished":null,"reminders":[{"field_id":"{deadline}","days":61}]}',
    '{"finished":null,"reminders":[{"field_id":"{deadline}","days":-1}]}',
    '{"finished":null,"reminders":[{"field_id":"{deadline}","days":1.5}]}',
    '{"finished":null,"reminders":[{"field_id":"{deadline}","days":"3"}]}',
    '{"finished":null,"reminders":[{},{},{},{}]}']) x loop
    begin
      perform public.app_erp_save_table_work(pg_temp.fx('S'),v);
      raise exception 'FAIL accepted %',v;
    exception when sqlstate '22023' then
      get stacked diagnostics d=pg_exception_detail;
      perform pg_temp.expect('reject invalid settings '||v::text,d::jsonb->>'reason','bad_work');
    end;
  end loop;
end $$;
select public.app_erp_save_table_work(pg_temp.fx('S'),pg_temp.settings());
select pg_temp.assert('settings returned',private.erp_table_json(pg_temp.fx('S'))->'work'=pg_temp.settings());
select pg_temp.assert('settings logged',exists(select from public.erp_changes where entity='table' and entity_id=pg_temp.fx('S') and new->'work'=pg_temp.settings()));
do $$
declare cmd text; d text;
begin
  foreach cmd in array array[
    'select public.app_erp_retire_field(pg_temp.fx(''deadline''),false)',
    'select public.app_erp_retire_field(pg_temp.fx(''stage''),false)',
    'select public.app_erp_change_type(pg_temp.fx(''check''),''text'',null,false)',
    'select pg_temp.edit_field(''stage'',''{"options":[{"id":"done","name_fa":"Done","active":false},{"id":"open","name_fa":"Open"}]}'')'] loop
    begin
      execute cmd;
      raise exception 'FAIL unguarded %',cmd;
    exception when sqlstate '22023' then
      get stacked diagnostics d=pg_exception_detail;
      perform pg_temp.expect('in use',d::jsonb->>'reason','in_use');
      perform pg_temp.expect('names work',d::jsonb#>>'{names,0}','Sales › #work');
    end;
  end loop;
end $$;
select pg_temp.expect('yesterday',private.erp_due_state('2026-12-14',3,'2026-12-15'),'overdue');
select pg_temp.expect('today',private.erp_due_state('2026-12-15',0,'2026-12-15'),'due_soon');
select pg_temp.expect('last day',private.erp_due_state('2026-12-18',3,'2026-12-15'),'due_soon');
select pg_temp.expect('too early',private.erp_due_state('2026-12-19',3,'2026-12-15'),null);
do $$
declare today date:=(now() at time zone 'Asia/Tehran')::date; base jsonb:=pg_temp.sub('{"{lead}":"{a}"}')::jsonb;
begin
  perform pg_temp.make_row('overdue',base||jsonb_build_object(pg_temp.fx('check'),today-1,pg_temp.fx('deadline'),today-2));
  perform pg_temp.make_row('soon',base||jsonb_build_object(pg_temp.fx('deadline'),today+3));
  perform pg_temp.make_row('new',base);
  perform pg_temp.make_row('seen',base);
  perform pg_temp.make_row('newer',base);
  perform pg_temp.make_row('finished',base||jsonb_build_object(pg_temp.fx('stage'),'done',pg_temp.fx('check'),today-4));
  update public.erp_rows set updated_at=now()+interval '1 day' where id=pg_temp.fx('newer');
end $$;
select pg_temp.expect('mark seen',pg_temp.run('a','select public.app_erp_seen(pg_temp.fx(''seen''))'),'ok');
select pg_temp.expect('mark overdue seen',pg_temp.run('a','select public.app_erp_seen(pg_temp.fx(''overdue''))'),'ok');
select pg_temp.assert('totals exclude finished',pg_temp.work('a')->'totals'='{"all":5,"new":3,"overdue":1,"due_soon":1}'::jsonb);
select pg_temp.expect('order',(select string_agg(r->>'title',',' order by n) from jsonb_array_elements(pg_temp.work('a')->'rows') with ordinality t(r,n)),
  'overdue,soon,newer,new,seen');
select pg_temp.expect('earliest of two',pg_temp.work('a')#>>'{rows,0,due,field_id}',pg_temp.fx('deadline')::text);
select pg_temp.expect('page 2',pg_temp.rd('a','select public.app_erp_work(2,2)')#>>'{rows,0,title}','newer');
select pg_temp.assert('page totals unchanged',pg_temp.rd('a','select public.app_erp_work(5,1)') - 'tabs' = jsonb_build_object('rows','[]'::jsonb,'totals',pg_temp.work('a')->'totals'));
select pg_temp.expect('limit enforced',pg_temp.run('a','select public.app_erp_work(0,101)'),'ERROR 22023 erp: invalid input');
select pg_temp.expect('needs ERP',pg_temp.work('plain')->>'error','42501 erp: forbidden');
select pg_temp.expect('no test accounts',pg_temp.work('test')->>'error','42501 erp: forbidden');
select pg_temp.login('admin');
select public.app_erp_set_access(pg_temp.fx('S'),pg_temp.sub('[{"role_id":"{r_b}","level":"form"}]')::jsonb);
select pg_temp.expect('lost access',pg_temp.work('a')#>>'{totals,all}','0');
select pg_temp.expect('seen needs table access',pg_temp.run('a','select public.app_erp_seen(pg_temp.fx(''new''))'),'ERROR 42501 erp: forbidden');
select pg_temp.login('admin');

-- Rule-created rows carry the same assignment semantics, including self assignment.
select pg_temp.mkx('bid','I','checkbox','bid','{}');
select pg_temp.mkx('inquiry','S','link','inquiry',pg_temp.sub('{"target_table_id":"{I}"}')::jsonb);
select public.app_erp_save_automation(pg_temp.sub('{"name_en":"Bid to Sales","table_id":"{I}","kind":"create","ask":false,
  "trigger":{"field_id":"{bid}","values":true},"action":{"target_table_id":"{S}","link_field_id":"{inquiry}",
  "fills":[{"field_id":"{team}","from":[{"t":"actor"},{"t":"fixed","value":["{b}"]}]}]}}')::jsonb);
select public.app_erp_create_row(pg_temp.fx('I'),gen_random_uuid(),pg_temp.sub('{"{bid}":true}')::jsonb ||
  jsonb_build_object((select primary_field_id from public.erp_tables where id=pg_temp.fx('I')),'Inquiry'));
select pg_temp.parity('rule sale matches assignment');
select pg_temp.expect('actor sees sale',pg_temp.work('admin')#>>'{totals,all}','1');
select pg_temp.expect('actor sale not new',pg_temp.work('admin')#>>'{totals,new}','0');
select pg_temp.expect('other assignee sale new',pg_temp.work('b')#>>'{totals,new}','1');
select pg_temp.assert('no client grants',not has_table_privilege('authenticated','public.erp_assignments','select') and
  not has_table_privilege('anon','public.erp_assignments','select'));
select pg_temp.assert('RLS on',(select relrowsecurity from pg_class where oid='public.erp_assignments'::regclass));
select pg_temp.assert('no rebuild access',not has_function_privilege('authenticated','private.erp_assign_rebuild(uuid)','execute'));
set local transaction_read_only = on;
select pg_temp.expect('View as reads',pg_temp.work('b')#>>'{totals,all}','1');
select pg_temp.expect('View as no seen',left(pg_temp.run('admin','select public.app_erp_seen(pg_temp.fx(''new''))'),11),'ERROR 25006');
select pg_temp.expect('View as no settings change',left(pg_temp.run('admin','select public.app_erp_save_table_work(pg_temp.fx(''S''),pg_temp.settings())'),11),'ERROR 25006');
rollback;
