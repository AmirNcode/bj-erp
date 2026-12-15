-- ERP automations (FR-105) Task 2: the Name list field type (`names`) and its lock (A6).
-- Run ONLY in a disposable database clone (every migration up to 20261215120002 applied), as supabase_admin.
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
-- runs p_sql as p_key; the jsonb result, or {"error": "<sqlstate> <message>", "detail": <detail json or null>}
create function pg_temp.rd(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare d text; v_out jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql into v_out;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v_out:=jsonb_build_object('error',sqlstate||' '||sqlerrm,'detail',case when d like '{%' then d::jsonb end);
  end;
  execute 'reset role'; return v_out;
end; $$;
-- the reason of a failed call, 'ok' when it worked
create function pg_temp.why(p_d jsonb) returns text language sql as $$
  select case when p_d ? 'error' then coalesce(p_d->'detail'->>'reason',p_d->>'error') else 'ok' end;
$$;
create function pg_temp.sub(p text) returns text language plpgsql as $$
declare r record;
begin
  for r in select k,id from sl_fx loop p:=replace(p,'{'||r.k||'}',r.id::text); end loop;
  return p;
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
-- create a row as p_user; p_cells is text with {key} fixture ids
create function pg_temp.cr(p_user text,p_table text,p_cells text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select public.app_erp_create_row(%L,null,%L::jsonb)',pg_temp.fx(p_table),pg_temp.sub(p_cells)));
$$;
create function pg_temp.mk(p_key text,p_user text,p_table text,p_cells text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.cr(p_user,p_table,p_cells)->>'id')::uuid);
end; $$;
-- save as p_user from the row's current version
create function pg_temp.sr(p_user text,p_row text,p_cells text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select public.app_erp_save_row(%L,%s,1000000,%L::jsonb)',pg_temp.fx(p_row),
    (select version from public.erp_rows where id=pg_temp.fx(p_row)),pg_temp.sub(p_cells)));
$$;
create function pg_temp.cell(p_row text,p_field text) returns text language sql as $$
  select (cells->(pg_temp.fx(p_field)::text))::text from public.erp_rows where id=pg_temp.fx(p_row);
$$;
-- a names cell of n generated names ("n1".."nN", ids from a fixed pattern)
create function pg_temp.gen(p_n int) returns text language sql as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',('00000000-0000-4000-8000-'||lpad(g::text,12,'0')),'text','n'||g))::text,'[]')
    from generate_series(1,p_n) g;
$$;
-- a names cell with one name
create function pg_temp.one(p_id text,p_text text) returns text language sql as $$
  select jsonb_build_array(jsonb_build_object('id',p_id,'text',p_text))::text;
$$;
-- the rows of app_erp_rows as p_user: auto_no list, 'none' when empty, error reason otherwise
create function pg_temp.q(p_user text,p_table text,p_q text) returns text language plpgsql as $$
declare v jsonb;
begin
  v:=pg_temp.rd(p_user,format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx(p_table),pg_temp.sub(p_q)));
  if v ? 'error' then return coalesce(v->'detail'->>'reason',v->>'error'); end if;
  return coalesce((select string_agg(e->>'auto_no',',' order by (e->>'auto_no')::int) from jsonb_array_elements(v->'rows') e),'none');
end; $$;

-- ---------------------------------------------------------------- fixture
do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP names fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','NM');
  for who in select * from (values ('admin','9991502001')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
end $$;
insert into sl_fx select 'M1',(pg_temp.rd('admin',$q$select public.app_erp_save_module('{"name_fa":"NM M1","name_en":"NM M1 EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Inquiries','Inquiries EN');
select pg_temp.tbl('T2','M1','Sales','Sales EN');
insert into sl_fx select 'f_name',primary_field_id from public.erp_tables where id=pg_temp.fx('T1');
insert into sl_fx select 'f_sname',primary_field_id from public.erp_tables where id=pg_temp.fx('T2');
select pg_temp.mkx('f_nm','T1','names','Sales to create','{}');
select pg_temp.mkx('f_nm2','T1','names','Other names','{}');
select pg_temp.mkx('f_txt','T1','text','Note','{}');
select pg_temp.mkx('f_no','T1','auto_number','No','{}');
select pg_temp.mkx('f_cust','T1','link','Sale link',jsonb_build_object('target_table_id',pg_temp.fx('T2')));

-- ---------------------------------------------------------------- the type
select pg_temp.expect('type accepted',(select type from public.erp_fields where id=pg_temp.fx('f_nm')),'names');
select pg_temp.expect('config is {}',(select config::text from public.erp_fields where id=pg_temp.fx('f_nm')),'{}');
-- counts and sizes
select pg_temp.mk('r0','admin','T1','{"{f_name}":"zero"}');
select pg_temp.expect('0 names: key absent',pg_temp.cell('r0','f_nm'),null);
select pg_temp.expect('[] = no value',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":%s}',pg_temp.gen(0)))),'ok');
select pg_temp.expect('[] leaves the key absent',pg_temp.cell('r0','f_nm'),null);
select pg_temp.expect('1 name',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":%s}',pg_temp.gen(1)))),'ok');
select pg_temp.expect('1 name stored',pg_temp.cell('r0','f_nm'),'[{"id": "00000000-0000-4000-8000-000000000001", "text": "n1"}]');
select pg_temp.expect('20 names',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":%s}',pg_temp.gen(20)))),'ok');
select pg_temp.expect('20 names stored',(jsonb_array_length((select cells->(pg_temp.fx('f_nm')::text) from public.erp_rows where id=pg_temp.fx('r0'))))::text,'20');
select pg_temp.expect('21 names',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":%s}',pg_temp.gen(21)))),'too_many_names');
select pg_temp.expect('21 names: nothing changed',(jsonb_array_length((select cells->(pg_temp.fx('f_nm')::text) from public.erp_rows where id=pg_temp.fx('r0'))))::text,'20');
select pg_temp.expect('null clears',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":null}'))),'ok');
select pg_temp.expect('null clears: key absent',pg_temp.cell('r0','f_nm'),null);
select pg_temp.expect('blank text',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":%s}',pg_temp.one('00000000-0000-4000-8000-000000000001','  ')))),'bad_value');
select pg_temp.expect('200 characters',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":%s}',pg_temp.one('00000000-0000-4000-8000-000000000001',repeat('x',200))))),'ok');
select pg_temp.expect('201 characters',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":%s}',pg_temp.one('00000000-0000-4000-8000-000000000001',repeat('x',201))))),'too_long');
select pg_temp.expect('trimmed',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":%s}',pg_temp.one('00000000-0000-4000-8000-000000000001','  Pumps  ')))),'ok');
select pg_temp.expect('trimmed stored',(pg_temp.cell('r0','f_nm')::jsonb)->0->>'text','Pumps');
select pg_temp.expect('upper-case id stored lower-case',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":%s}',pg_temp.one('ABCDEF00-0000-4000-8000-000000000009','Valves')))),'ok');
select pg_temp.expect('lower-case id',(pg_temp.cell('r0','f_nm')::jsonb)->0->>'id','abcdef00-0000-4000-8000-000000000009');
-- shape errors
select pg_temp.expect('not an array',pg_temp.why(pg_temp.sr('admin','r0','{"{f_nm}":"x"}')),'bad_value');
select pg_temp.expect('item not an object',pg_temp.why(pg_temp.sr('admin','r0','{"{f_nm}":["x"]}')),'bad_value');
select pg_temp.expect('bad id',pg_temp.why(pg_temp.sr('admin','r0',format('{"{f_nm}":%s}',pg_temp.one('nope','x')))),'bad_value');
select pg_temp.expect('extra key',pg_temp.why(pg_temp.sr('admin','r0','{"{f_nm}":[{"id":"00000000-0000-4000-8000-000000000001","text":"x","extra":1}]}')),'bad_value');
select pg_temp.expect('missing text',pg_temp.why(pg_temp.sr('admin','r0','{"{f_nm}":[{"id":"00000000-0000-4000-8000-000000000001"}]}')),'bad_value');
select pg_temp.expect('text not a string',pg_temp.why(pg_temp.sr('admin','r0','{"{f_nm}":[{"id":"00000000-0000-4000-8000-000000000001","text":5}]}')),'bad_value');
select pg_temp.expect('repeated ids',pg_temp.why(pg_temp.sr('admin','r0','{"{f_nm}":[{"id":"00000000-0000-4000-8000-000000000001","text":"a"},{"id":"00000000-0000-4000-8000-000000000001","text":"b"}]}')),'bad_value');
-- name_twice: equal by erp_name_key (Persian / Arabic letter variants, case, spaces)
select pg_temp.expect('equal names',pg_temp.why(pg_temp.sr('admin','r0','{"{f_nm}":[{"id":"00000000-0000-4000-8000-000000000001","text":"Pump"},{"id":"00000000-0000-4000-8000-000000000002","text":"pump"}]}')),'name_twice');
select pg_temp.expect('Arabic ya / kaf variant',pg_temp.why(pg_temp.sr('admin','r0',jsonb_build_object(pg_temp.fx('f_nm')::text,jsonb_build_array(
  jsonb_build_object('id','00000000-0000-4000-8000-000000000001','text','پمپ کیان'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000002','text','پمپ كيان')))::text)),'name_twice');
select pg_temp.expect('name_twice carries the name',(pg_temp.sr('admin','r0','{"{f_nm}":[{"id":"00000000-0000-4000-8000-000000000001","text":"Pump"},{"id":"00000000-0000-4000-8000-000000000002","text":"PUMP "}]}'))->'detail'->'names'->>0,'PUMP');
select pg_temp.expect('name_twice carries the field',(pg_temp.sr('admin','r0','{"{f_nm}":[{"id":"00000000-0000-4000-8000-000000000001","text":"Pump"},{"id":"00000000-0000-4000-8000-000000000002","text":"pump"}]}'))->'detail'->>'field_id',pg_temp.fx('f_nm')::text);
-- the same name in two different fields is fine
select pg_temp.expect('same name in two lists',pg_temp.why(pg_temp.sr('admin','r0',jsonb_build_object(
  pg_temp.fx('f_nm')::text,jsonb_build_array(jsonb_build_object('id','00000000-0000-4000-8000-000000000001','text','Pump')),
  pg_temp.fx('f_nm2')::text,jsonb_build_array(jsonb_build_object('id','00000000-0000-4000-8000-000000000001','text','Pump')))::text)),'ok');
-- a new row with names
select pg_temp.expect('create with names',pg_temp.why(pg_temp.cr('admin','T1',format('{"{f_name}":"made","{f_nm}":%s}',pg_temp.gen(3)))),'ok');
select pg_temp.expect('create with 21 names',pg_temp.why(pg_temp.cr('admin','T1',format('{"{f_name}":"made","{f_nm}":%s}',pg_temp.gen(21)))),'too_many_names');

-- ---------------------------------------------------------------- filter, search, sort, other lists
select pg_temp.mk('r1','admin','T1',format('{"{f_name}":"one","{f_nm}":%s}',pg_temp.one('00000000-0000-4000-8000-0000000000a1','Kavian pumps')));
select pg_temp.mk('r2','admin','T1','{"{f_name}":"two"}');
select pg_temp.expect('filter not_empty',pg_temp.q('admin','T1','{"filter":{"mode":"and","conds":[{"field":"{f_nm}","op":"not_empty"}]}}'),
  (select string_agg(auto_no::text,',' order by auto_no) from public.erp_rows where table_id=pg_temp.fx('T1') and cells ? pg_temp.fx('f_nm')::text and deleted_at is null and auto_no is not null));
select pg_temp.expect('filter empty excludes r1',(select (position(',' || (select coalesce(auto_no,0)::text from public.erp_rows where id=pg_temp.fx('r1')) || ',' in ',' || pg_temp.q('admin','T1','{"filter":{"mode":"and","conds":[{"field":"{f_nm}","op":"empty"}]}}') || ',')=0)::text),'true');
select pg_temp.expect('filter contains refused',pg_temp.q('admin','T1','{"filter":{"mode":"and","conds":[{"field":"{f_nm}","op":"contains","value":"x"}]}}'),'bad_query');
select pg_temp.expect('filter any_of refused',pg_temp.q('admin','T1','{"filter":{"mode":"and","conds":[{"field":"{f_nm}","op":"any_of","value":["x"]}]}}'),'bad_query');
select pg_temp.expect('sort refused',pg_temp.q('admin','T1','{"sort":[{"field":"{f_nm}","dir":"asc"}]}'),'bad_query');
select pg_temp.expect('search finds a name',(select count(*)::text from jsonb_array_elements(pg_temp.rd('admin',format('select public.app_erp_rows(%L,%L::jsonb)',
  pg_temp.fx('T1'),'{"search":"kavian"}'))->'rows') e where e->>'id'=pg_temp.fx('r1')::text),'1');
select pg_temp.expect('search by a letter variant',(select count(*)::text from jsonb_array_elements(pg_temp.rd('admin',format('select public.app_erp_rows(%L,%L::jsonb)',
  pg_temp.fx('T1'),'{"search":"KAVIAN PUMPS"}'))->'rows') e where e->>'id'=pg_temp.fx('r1')::text),'1');
select pg_temp.expect('search misses',(select count(*)::text from jsonb_array_elements(pg_temp.rd('admin',format('select public.app_erp_rows(%L,%L::jsonb)',
  pg_temp.fx('T1'),'{"search":"zzzz"}'))->'rows') e where e->>'id'=pg_temp.fx('r1')::text),'0');
-- not primary, no type change either way, no lookup / rollup / formula target, no rollup condition
select pg_temp.expect('not primary',pg_temp.rd('admin',format('select public.app_erp_set_primary(%L,%L)',pg_temp.fx('T1'),pg_temp.fx('f_nm')))->'detail'->>'reason','primary_type');
select pg_temp.expect('names -> text refused',pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,true)',pg_temp.fx('f_nm'),'text'))->'detail'->>'reason','type_unsupported');
select pg_temp.expect('text -> names refused',pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,true)',pg_temp.fx('f_txt'),'names'))->'detail'->>'reason','type_unsupported');
select pg_temp.expect('names -> names refused',pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,true)',pg_temp.fx('f_nm'),'names'))->'detail'->>'reason','type_unsupported');
insert into sl_fx select 'f_rev',id from public.erp_fields where config->>'reverse_field_id'=pg_temp.fx('f_cust')::text;
select pg_temp.mkx('f_nm_t2','T2','names','Names on sales','{}');
select pg_temp.expect('lookup target refused',pg_temp.why(pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'type','lookup','name_fa','L','name_en','L','config',
    jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_nm_t2')))::text))),'link_target');
select pg_temp.expect('rollup target refused',pg_temp.why(pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'type','rollup','name_fa','R','name_en','R','config',
    jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count_filled','target_field_id',pg_temp.fx('f_nm_t2')))::text))),'link_target');
select pg_temp.expect('rollup count over a names field refused',pg_temp.why(pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'type','rollup','name_fa','R2','name_en','R2','config',
    jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count','condition',
      jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_nm_t2'),'op','empty')))))::text))),'bad_query');
select pg_temp.expect('formula read refused',
  (pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'type','formula',
    'name_fa','F','name_en','F','config',jsonb_build_object('ast',jsonb_build_object('t','field','field_id',pg_temp.fx('f_nm'))))::text)) ? 'error')::text,'true');
-- the field itself: config stays {}; retire / restore work
select pg_temp.expect('edit name keeps config {}',pg_temp.why(pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
  jsonb_build_object('id',pg_temp.fx('f_nm2'),'table_id',pg_temp.fx('T1'),'name_fa','Other names 2','name_en','Other names 2')::text))),'ok');
select pg_temp.expect('config still {}',(select config::text from public.erp_fields where id=pg_temp.fx('f_nm2')),'{}');

-- ---------------------------------------------------------------- required on a form
select pg_temp.expect('form with a required names item',pg_temp.why(pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','create','name_fa','F','name_en','F','items',jsonb_build_array(
    jsonb_build_object('t','field','field_id',pg_temp.fx('f_name'),'required',true),
    jsonb_build_object('t','field','field_id',pg_temp.fx('f_nm'),'required',true)))::text))),'ok');
insert into sl_fx select 'fm',id from public.erp_forms where table_id=pg_temp.fx('T1');
select pg_temp.expect('form: [] refused as required',pg_temp.rd('admin',format('select public.app_erp_submit_form(%L,%s,1000000,%L::jsonb)',
  pg_temp.fx('fm'),(select version from public.erp_forms where id=pg_temp.fx('fm')),
  pg_temp.sub('{"{f_name}":"x","{f_nm}":[]}')))->'detail'->>'reason','required');
select pg_temp.expect('form: required names listed',(pg_temp.rd('admin',format('select public.app_erp_submit_form(%L,%s,1000000,%L::jsonb)',
  pg_temp.fx('fm'),(select version from public.erp_forms where id=pg_temp.fx('fm')),
  pg_temp.sub('{"{f_name}":"x","{f_nm}":[]}')))->'detail'->'names'->>0),pg_temp.fx('f_nm')::text);
select pg_temp.expect('form: names accepted',pg_temp.why(pg_temp.rd('admin',format('select public.app_erp_submit_form(%L,%s,1000000,%L::jsonb)',
  pg_temp.fx('fm'),(select version from public.erp_forms where id=pg_temp.fx('fm')),
  pg_temp.sub('{"{f_name}":"x","{f_nm}":'||pg_temp.gen(2)||'}')))),'ok');

-- ---------------------------------------------------------------- the lock (hand-inserted runs)
select pg_temp.mk('src','admin','T1',format('{"{f_name}":"Bid inquiry","{f_nm}":%s}',pg_temp.gen(3)));
select pg_temp.mk('sale1','admin','T2','{"{f_sname}":"Sale for n1"}');
select pg_temp.mk('sale2','admin','T2','{"{f_sname}":"Sale for n2"}');
-- runs point at a rule since Task 3a (foreign key): a hand-made one
insert into sl_fx values('rule',gen_random_uuid());
insert into public.erp_automations(id,company_id,table_id,kind,name_en,trigger,action)
  values(pg_temp.fx('rule'),pg_temp.fx('company'),pg_temp.fx('T1'),'create','Hand rule','{}','{}');
-- n1 created sale1, n2 created sale2; n3 created nothing; a unnamed run (name_id null) must not show
insert into public.erp_automation_runs(company_id,automation_id,source_row,names_field_id,name_id,target_table_id,created_row,actor)
  values(pg_temp.fx('company'),pg_temp.fx('rule'),pg_temp.fx('src'),pg_temp.fx('f_nm'),'00000000-0000-4000-8000-000000000001',pg_temp.fx('T2'),pg_temp.fx('sale1'),pg_temp.fx('admin')),
        (pg_temp.fx('company'),pg_temp.fx('rule'),pg_temp.fx('src'),pg_temp.fx('f_nm'),'00000000-0000-4000-8000-000000000002',pg_temp.fx('T2'),pg_temp.fx('sale2'),pg_temp.fx('admin'));
select pg_temp.mk('sale3','admin','T2','{"{f_sname}":"Unnamed"}');
insert into public.erp_automation_runs(company_id,automation_id,source_row,names_field_id,name_id,target_table_id,created_row,actor)
  values(pg_temp.fx('company'),pg_temp.fx('rule'),pg_temp.fx('src'),pg_temp.fx('f_nm2'),null,pg_temp.fx('T2'),pg_temp.fx('sale3'),pg_temp.fx('admin'));
-- computed shape
select pg_temp.expect('computed: exact NameStatus',((pg_temp.rd('admin',format('select public.app_erp_row(%L)',pg_temp.fx('src')))->'row'->'computed')->(pg_temp.fx('f_nm')::text))::text,
  jsonb_build_object(
    '00000000-0000-4000-8000-000000000001',jsonb_build_array(jsonb_build_object('row',pg_temp.fx('sale1'),'table_id',pg_temp.fx('T2'),'deleted',false)),
    '00000000-0000-4000-8000-000000000002',jsonb_build_array(jsonb_build_object('row',pg_temp.fx('sale2'),'table_id',pg_temp.fx('T2'),'deleted',false)))::text);
select pg_temp.expect('computed: no key for a list with only an unnamed run',((pg_temp.rd('admin',format('select public.app_erp_row(%L)',pg_temp.fx('src')))->'row'->'computed')->(pg_temp.fx('f_nm2')::text))::text,null);
select pg_temp.expect('computed: no key without runs',(pg_temp.rd('admin',format('select public.app_erp_row(%L)',pg_temp.fx('r1')))->'row'->'computed')::text,null);
select pg_temp.expect('computed: in the rows list too',(select (e->'computed'->(pg_temp.fx('f_nm')::text)) is not null from jsonb_array_elements(
  pg_temp.rd('admin',format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx('T1'),'{}'))->'rows') e where e->>'id'=pg_temp.fx('src')::text)::text,'true');
select pg_temp.expect('computed: in a save result',(((pg_temp.sr('admin','src',format('{"{f_txt}":"x"}'))->'computed')->(pg_temp.fx('f_nm')::text)) is not null)::text,'true');
-- edit a locked name
select pg_temp.expect('locked: text change refused',pg_temp.sr('admin','src',jsonb_build_object(pg_temp.fx('f_nm')::text,jsonb_build_array(
  jsonb_build_object('id','00000000-0000-4000-8000-000000000001','text','renamed'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000002','text','n2'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000003','text','n3')))::text)->'detail'->>'reason','name_used');
select pg_temp.expect('locked: refusal names the old text',pg_temp.sr('admin','src',jsonb_build_object(pg_temp.fx('f_nm')::text,jsonb_build_array(
  jsonb_build_object('id','00000000-0000-4000-8000-000000000001','text','renamed'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000002','text','n2')))::text)->'detail'->'names'->>0,'n1');
-- drop a locked name
select pg_temp.expect('locked: drop refused',pg_temp.sr('admin','src',jsonb_build_object(pg_temp.fx('f_nm')::text,jsonb_build_array(
  jsonb_build_object('id','00000000-0000-4000-8000-000000000002','text','n2'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000003','text','n3')))::text)->'detail'->>'reason','name_used');
select pg_temp.expect('locked: clearing the list refused',pg_temp.sr('admin','src','{"{f_nm}":null}')->'detail'->>'reason','name_used');
select pg_temp.expect('locked: nothing changed',(jsonb_array_length((select cells->(pg_temp.fx('f_nm')::text) from public.erp_rows where id=pg_temp.fx('src'))))::text,'3');
-- an unlocked name may change and go, a new one may join, beside locked ones
select pg_temp.expect('beside a locked name: edit and add',pg_temp.why(pg_temp.sr('admin','src',jsonb_build_object(pg_temp.fx('f_nm')::text,jsonb_build_array(
  jsonb_build_object('id','00000000-0000-4000-8000-000000000001','text','n1'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000002','text','n2'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000003','text','n3 changed'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000004','text','n4')))::text)),'ok');
select pg_temp.expect('beside a locked name: drop the unlocked one',pg_temp.why(pg_temp.sr('admin','src',jsonb_build_object(pg_temp.fx('f_nm')::text,jsonb_build_array(
  jsonb_build_object('id','00000000-0000-4000-8000-000000000001','text','n1'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000002','text','n2')))::text)),'ok');
select pg_temp.expect('reorder keeps the lock',pg_temp.why(pg_temp.sr('admin','src',jsonb_build_object(pg_temp.fx('f_nm')::text,jsonb_build_array(
  jsonb_build_object('id','00000000-0000-4000-8000-000000000002','text','n2'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000001','text','n1')))::text)),'ok');
-- a created row that is deleted frees its name for removal (but not for editing)
select pg_temp.expect('delete the created row',pg_temp.rd('admin',format('select public.app_erp_delete_rows(array[%L]::uuid[])',pg_temp.fx('sale1')))::text,'1');
select pg_temp.expect('computed: deleted flag',((pg_temp.rd('admin',format('select public.app_erp_row(%L)',pg_temp.fx('src')))->'row'->'computed')->(pg_temp.fx('f_nm')::text)
  ->'00000000-0000-4000-8000-000000000001'->0->>'deleted'),'true');
select pg_temp.expect('deleted row: text still locked',pg_temp.sr('admin','src',jsonb_build_object(pg_temp.fx('f_nm')::text,jsonb_build_array(
  jsonb_build_object('id','00000000-0000-4000-8000-000000000001','text','n1 new'),
  jsonb_build_object('id','00000000-0000-4000-8000-000000000002','text','n2')))::text)->'detail'->>'reason','name_used');
select pg_temp.expect('deleted row: name may go',pg_temp.why(pg_temp.sr('admin','src',jsonb_build_object(pg_temp.fx('f_nm')::text,jsonb_build_array(
  jsonb_build_object('id','00000000-0000-4000-8000-000000000002','text','n2')))::text)),'ok');
select pg_temp.expect('other name still locked',pg_temp.sr('admin','src','{"{f_nm}":null}')->'detail'->>'reason','name_used');
rollback;
