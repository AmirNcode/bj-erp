-- ERP tables engine (FR-102) Task 1: catalog key, access matrix, modules / tables / fields / currencies,
-- limits, names, auto-number, retire rules, schema_version, log, idempotency, no HR writes.
-- Run ONLY in a disposable database clone, as the image superuser (supabase_admin).
-- Starts and rolls back its own transaction; fails on the first incorrect assertion.
\set ON_ERROR_STOP on
begin;
drop index public.user_roles_one_admin;
create temp table sl_fx(k text primary key,id uuid not null);
grant select on sl_fx to authenticated;
create function pg_temp.fx(p_key text) returns uuid language sql as $$
  select id from sl_fx where k=p_key;
$$;
create function pg_temp.login(p_key text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.fx(p_key),'role','authenticated')::text,true);
end; $$;
create function pg_temp.as_scalar(p_key text,p_sql text) returns text language plpgsql as $$
declare v_result text;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql into v_result;
  exception when others then v_result:='ERROR '||sqlstate||' '||sqlerrm; end;
  execute 'reset role'; return v_result;
end; $$;
create function pg_temp.as_json(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare v_result jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  execute p_sql into v_result;
  execute 'reset role'; return v_result;
end; $$;
create function pg_temp.expect(p_label text,p_actual text,p_expected text) returns void language plpgsql as $$
begin
  if p_actual is distinct from p_expected then
    raise exception 'FAIL %: expected %, got %',p_label,p_expected,p_actual; end if;
  raise notice 'PASS %',p_label;
end; $$;
create function pg_temp.assert(p_label text,p_condition boolean) returns void language plpgsql as $$
begin
  if p_condition is not true then raise exception 'FAIL %',p_label; end if;
  raise notice 'PASS %',p_label;
end; $$;
create function pg_temp.msg(p_result text) returns text language sql as $$
  select case when left(p_result,6)='ERROR ' then substr(p_result,13) else 'ok' end;
$$;
-- Runs p_sql as p_key; returns the error detail as jsonb (or {"error": "<sqlstate> <message>"}, or {"ok": true}).
create function pg_temp.det(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare d text; v_out jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql; v_out:='{"ok": true}'::jsonb;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v_out:=case when d like '{%' then d::jsonb else jsonb_build_object('error',sqlstate||' '||sqlerrm) end;
  end;
  execute 'reset role'; return v_out;
end; $$;
-- Runs p_sql as the superuser; returns 'ok' or 'ERROR <state> <message>'.
create function pg_temp.try(p_sql text) returns text language plpgsql as $$
begin
  begin execute p_sql; return 'ok';
  exception when others then return 'ERROR '||sqlstate||' '||sqlerrm; end;
end; $$;
create function pg_temp.can(p_key text,p_table text,p_level text) returns text language plpgsql as $$
begin
  perform pg_temp.login(p_key);
  return private.erp_can(pg_temp.fx(p_table),p_level)::text;
end; $$;
-- save_field as p_user: jsonb result as text (or 'ERROR …'); the table id is filled into %T.
create function pg_temp.sf(p_user text,p_table text,p_json text) returns text language sql as $$
  select pg_temp.as_scalar(p_user,format('select public.app_erp_save_field(%L::jsonb)::text',
    replace(p_json,'%T',pg_temp.fx(p_table)::text)));
$$;
create function pg_temp.sfd(p_user text,p_table text,p_json text) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_save_field(%L::jsonb)',
    replace(p_json,'%T',pg_temp.fx(p_table)::text)));
$$;
create function pg_temp.fidn(p_table text,p_name text) returns uuid language sql as $$
  select id from public.erp_fields where table_id=pg_temp.fx(p_table) and name_fa=p_name and active;
$$;
create function pg_temp.sv(p_table text) returns text language sql as $$
  select schema_version::text from public.erp_tables where id=pg_temp.fx(p_table);
$$;

do $$
declare v_c uuid:=gen_random_uuid(); v_c2 uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_d2 uuid:=gen_random_uuid();
  v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP fixture'),(v_c2,'ERP fixture 2');
  insert into sl_fx values('company',v_c),('company2',v_c2);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values
    (v_d,v_c,'آزمایش','Fixture HQ','office','EA'),(v_d2,v_c2,'آزمایش۲','Fixture HQ2','office','EB');
  for who in select * from (values
    ('admin','9990101001',1),('u_view','9990101002',1),('u_edit','9990101003',1),('u_none','9990101004',1),
    ('u_noaccess','9990101005',1),('u_test','9990101006',1),('u_c2','9990101007',2)) t(k,code,co) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password)
      values(pg_temp.fx(who.k),case when who.co=1 then v_c else v_c2 end,case when who.co=1 then v_d else v_d2 end,
        who.code,who.code,'Fixture '||who.k,false);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.user_roles(user_id,role) values(pg_temp.fx('u_test'),'test-emp');
  -- custom roles: erp read (view / edit / none-of-erp / noaccess / test / other company)
  insert into public.roles(company_id,kind,name) values(v_c,'custom','ErpView') returning id into v_role;
  insert into sl_fx values('r_view',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_view'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','ErpEdit') returning id into v_role;
  insert into sl_fx values('r_edit',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_edit'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','ErpNone') returning id into v_role;
  insert into sl_fx values('r_none',v_role);
  insert into public.role_permissions values(v_role,'calendar','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_none'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','ErpNoAcc') returning id into v_role;
  insert into sl_fx values('r_noaccess',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_noaccess'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','ErpTest') returning id into v_role;
  insert into sl_fx values('r_test',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_test'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c2,'custom','ErpOther') returning id into v_role;
  insert into sl_fx values('r_c2',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_c2'),v_role);
end $$;

-- hr snapshot (after the fixture block)
create temp table hr_snap as
  select relname, n_tup_ins+n_tup_upd+n_tup_del as n from pg_stat_xact_user_tables
   where relname in ('profiles','user_roles','roles','role_permissions') or relname like 'leave\_%';

-- ================================================================ catalog_41
select pg_temp.expect('catalog_41: 41 keys',(select count(*)::text from private.permission_keys()),'41');
select pg_temp.expect('catalog_41: erp in keys',(select count(*)::text from private.permission_keys() k where k='erp'),'1');
select pg_temp.expect('catalog_41: erp allows read',private.permission_allows('erp','read')::text,'true');
select pg_temp.expect('catalog_41: erp does not allow edit',private.permission_allows('erp','edit')::text,'false');
select pg_temp.expect('catalog_41: no dependency row',(select count(*)::text from private.permission_deps() where key='erp' or needs='erp'),'0');
select pg_temp.expect('catalog_41: admin perm level read',private.perm_level(pg_temp.fx('admin'),'erp')::text,'1');

-- ================================================================ no client grants
select pg_temp.expect('tables: no grants to authenticated',
  (select count(*)::text from information_schema.role_table_grants
    where table_schema='public' and table_name like 'erp\_%' and grantee in ('anon','authenticated')),'0');
select pg_temp.expect('tables: RLS on',
  (select count(*)::text from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public' and c.relname like 'erp\_%' and c.relkind='r' and not c.relrowsecurity),'0');

-- ================================================================ module + table (admin)
insert into sl_fx select 'M',(pg_temp.as_json('admin',
  $q$select public.app_erp_save_module('{"name_fa":"فروش","name_en":"Sales"}')$q$)->>'id')::uuid;
select pg_temp.expect('module saved',(select name_en from public.erp_modules where id=pg_temp.fx('M')),'Sales');
insert into sl_fx select 'T',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"سوابق","name_en":"Records"}')$q$,pg_temp.fx('M')))->>'id')::uuid;
insert into sl_fx select 'T3',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"خودکار","name_en":"Auto"}')$q$,pg_temp.fx('M')))->>'id')::uuid;
insert into sl_fx select 'T4',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"حد","name_en":"Limits"}')$q$,pg_temp.fx('M')))->>'id')::uuid;

-- ================================================================ table_create_primary
select pg_temp.expect('table_create_primary: one field',(select count(*)::text from public.erp_fields where table_id=pg_temp.fx('T') and type not in ('created_at','created_by','updated_at','updated_by')),'1');
select pg_temp.expect('table_create_primary: text Name / نام',
  (select type||'|'||name_en||'|'||name_fa from public.erp_fields where table_id=pg_temp.fx('T') and type not in ('created_at','created_by','updated_at','updated_by')),'text|Name|نام');
select pg_temp.expect('table_create_primary: it is the primary field',
  (select (primary_field_id=(select id from public.erp_fields where table_id=pg_temp.fx('T') and type not in ('created_at','created_by','updated_at','updated_by')))::text from public.erp_tables where id=pg_temp.fx('T')),'true');
select pg_temp.expect('table_create_primary: starts at schema_version 1',pg_temp.sv('T'),'1');
select pg_temp.expect('table_create_primary: table and field logged',
  (select count(*)::text from public.erp_changes where table_id=pg_temp.fx('T') and op='create'),'6');
select pg_temp.expect('table_create_primary: no access rows yet',(select count(*)::text from public.erp_table_access where table_id=pg_temp.fx('T')),'0');

-- ================================================================ access_matrix
select pg_temp.expect('access_matrix: admin saves a field',
  pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"text","name_fa":"am1","name_en":"am1"}')),'ok');
select pg_temp.expect('access_matrix: u_edit cannot save a field',
  pg_temp.msg(pg_temp.sf('u_edit','T','{"table_id":"%T","type":"text","name_fa":"am2","name_en":"am2"}')),'erp: forbidden');
select pg_temp.expect('access_matrix: u_view cannot save a field',
  pg_temp.msg(pg_temp.sf('u_view','T','{"table_id":"%T","type":"text","name_fa":"am3","name_en":"am3"}')),'erp: forbidden');
select pg_temp.expect('access_matrix: u_edit cannot set access',
  pg_temp.msg(pg_temp.as_scalar('u_edit',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T'),'[]'))),'erp: forbidden');
select pg_temp.expect('access_matrix: u_view cannot set access',
  pg_temp.msg(pg_temp.as_scalar('u_view',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T'),'[]'))),'erp: forbidden');
select pg_temp.expect('access_matrix: u_edit cannot save a module',
  pg_temp.msg(pg_temp.as_scalar('u_edit',$q$select public.app_erp_save_module('{"name_fa":"x","name_en":"x"}')::text$q$)),'erp: forbidden');
select pg_temp.expect('access_matrix: admin sets access',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T'),
    format('[{"role_id":"%s","level":"view"},{"role_id":"%s","level":"edit"},{"role_id":"%s","level":"edit"},{"role_id":"%s","level":"edit"}]',
      pg_temp.fx('r_view'),pg_temp.fx('r_edit'),pg_temp.fx('r_none'),pg_temp.fx('r_test'))))),'ok');
insert into public.erp_table_access values(pg_temp.fx('T'),pg_temp.fx('r_c2'),'edit');
select pg_temp.expect('access_matrix: admin view',pg_temp.can('admin','T','view'),'true');
select pg_temp.expect('access_matrix: admin edit',pg_temp.can('admin','T','edit'),'true');
select pg_temp.expect('access_matrix: u_view view',pg_temp.can('u_view','T','view'),'true');
select pg_temp.expect('access_matrix: u_edit view',pg_temp.can('u_edit','T','view'),'true');
select pg_temp.expect('access_matrix: u_view not edit',pg_temp.can('u_view','T','edit'),'false');
select pg_temp.expect('access_matrix: u_edit edit',pg_temp.can('u_edit','T','edit'),'true');
select pg_temp.expect('access_matrix: u_none (no erp) not view',pg_temp.can('u_none','T','view'),'false');
select pg_temp.expect('access_matrix: u_none not edit',pg_temp.can('u_none','T','edit'),'false');
select pg_temp.expect('access_matrix: u_noaccess not view',pg_temp.can('u_noaccess','T','view'),'false');
select pg_temp.expect('access_matrix: test account not view',pg_temp.can('u_test','T','view'),'false');
select pg_temp.expect('access_matrix: test account not edit',pg_temp.can('u_test','T','edit'),'false');
select pg_temp.expect('access_matrix: other company not view',pg_temp.can('u_c2','T','view'),'false');
select pg_temp.expect('access_matrix: other company not edit',pg_temp.can('u_c2','T','edit'),'false');
select pg_temp.expect('access_matrix: unknown level',pg_temp.can('admin','T','all'),'false');
select pg_temp.login('admin');
select pg_temp.expect('access_matrix: unknown table',private.erp_can(gen_random_uuid(),'view')::text,'false');
select pg_temp.expect('access_matrix: admin of company 1 only builds there',
  pg_temp.msg(pg_temp.as_scalar('u_c2','select public.app_erp_retire_table('''||pg_temp.fx('T')||''',true)::text')),'erp: forbidden');
select pg_temp.expect('access_matrix: access change logged',
  (select count(*)::text from public.erp_changes where entity='access' and table_id=pg_temp.fx('T')),'1');
select pg_temp.expect('access_matrix: other-company role refused',
  pg_temp.det('admin',format('select public.app_erp_set_access(%L,%L::jsonb)',pg_temp.fx('T'),
    format('[{"role_id":"%s","level":"view"}]',pg_temp.fx('r_c2'))))->>'reason','bad_value');
select pg_temp.expect('access_matrix: bad level refused',
  pg_temp.det('admin',format('select public.app_erp_set_access(%L,%L::jsonb)',pg_temp.fx('T'),
    format('[{"role_id":"%s","level":"owner"}]',pg_temp.fx('r_view'))))->>'reason','bad_value');
select pg_temp.expect('access_matrix: refused set_access changed nothing',
  (select count(*)::text from public.erp_table_access where table_id=pg_temp.fx('T')),'5');

-- ================================================================ field_types
select pg_temp.expect('field_types: text',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"text","name_fa":"f_text","name_en":"f_text"}')),'ok');
select pg_temp.expect('field_types: long_text',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"long_text","name_fa":"f_long","name_en":"f_long"}')),'ok');
select pg_temp.expect('field_types: number',
  (pg_temp.sf('admin','T','{"table_id":"%T","type":"number","name_fa":"f_num","name_en":"f_num","config":{"decimals":2}}')::jsonb)->'config'->>'decimals','2');
select pg_temp.expect('field_types: currency',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"currency","name_fa":"f_cur","name_en":"f_cur"}')),'ok');
select pg_temp.expect('field_types: money',
  pg_temp.msg(pg_temp.sf('admin','T',format('{"table_id":"%%T","type":"money","name_fa":"f_money","name_en":"f_money","config":{"currency_field_id":"%s","show_rial":true,"decimals":1}}',
    pg_temp.fidn('T','f_cur')))),'ok');
select pg_temp.expect('field_types: money config kept',
  (select config::text from public.erp_fields where id=pg_temp.fidn('T','f_money')),
  format('{"decimals": 1, "show_rial": true, "currency_field_id": "%s"}',pg_temp.fidn('T','f_cur')));
select pg_temp.expect('field_types: date',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"date","name_fa":"f_date","name_en":"f_date"}')),'ok');
select pg_temp.expect('field_types: single_select generates option ids',
  (select (config->'options'->0->>'id')~'^[0-9a-f]{8}$' and (config->'options'->1->>'id')<>(config->'options'->0->>'id')
     from (select (pg_temp.sf('admin','T','{"table_id":"%T","type":"single_select","name_fa":"f_single","name_en":"f_single","config":{"options":[{"name_fa":"الف","color":"blue"},{"name_fa":"ب","name_en":"B"}]}}')::jsonb)->'config' as config) s)::text,'true');
select pg_temp.expect('field_types: multi_select client option ids',
  (pg_temp.sf('admin','T','{"table_id":"%T","type":"multi_select","name_fa":"f_multi","name_en":"f_multi","config":{"options":[{"id":"k1","name_fa":"یک"},{"id":"k2","name_fa":"دو","active":false}]}}')::jsonb)->'config'->'options'->1->>'id','k2');
select pg_temp.expect('field_types: checkbox',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"checkbox","name_fa":"f_check","name_en":"f_check"}')),'ok');
select pg_temp.expect('field_types: person',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"person","name_fa":"f_person","name_en":"f_person"}')),'ok');
select pg_temp.expect('field_types: auto_number',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"auto_number","name_fa":"f_auto","name_en":"f_auto"}')),'ok');
select pg_temp.expect('field_types: unknown type',pg_temp.sfd('admin','T','{"table_id":"%T","type":"gauge","name_fa":"f_bad","name_en":"f_bad"}')->>'reason','bad_value');
select pg_temp.expect('field_types: decimals 5',pg_temp.sfd('admin','T','{"table_id":"%T","type":"number","name_fa":"f_n5","name_en":"f_n5","config":{"decimals":5}}')->>'reason','bad_value');
select pg_temp.expect('field_types: decimals 1.5',pg_temp.sfd('admin','T','{"table_id":"%T","type":"number","name_fa":"f_n6","name_en":"f_n6","config":{"decimals":1.5}}')->>'reason','bad_value');
select pg_temp.expect('field_types: money to a text field',
  pg_temp.sfd('admin','T',format('{"table_id":"%%T","type":"money","name_fa":"f_m2","name_en":"f_m2","config":{"currency_field_id":"%s"}}',pg_temp.fidn('T','f_text')))->>'reason','bad_value');
select pg_temp.expect('field_types: money without currency field',pg_temp.sfd('admin','T','{"table_id":"%T","type":"money","name_fa":"f_m3","name_en":"f_m3"}')->>'reason','bad_value');
select pg_temp.expect('field_types: money show_rial must be boolean',
  pg_temp.sfd('admin','T',format('{"table_id":"%%T","type":"money","name_fa":"f_m4","name_en":"f_m4","config":{"currency_field_id":"%s","show_rial":"yes"}}',pg_temp.fidn('T','f_cur')))->>'reason','bad_value');
select pg_temp.expect('field_types: duplicate option names',
  pg_temp.sfd('admin','T','{"table_id":"%T","type":"single_select","name_fa":"f_s2","name_en":"f_s2","config":{"options":[{"name_fa":"شير"},{"name_fa":"شیر"}]}}')->>'reason','bad_option');
select pg_temp.expect('field_types: duplicate option ids',
  pg_temp.sfd('admin','T','{"table_id":"%T","type":"single_select","name_fa":"f_s3","name_en":"f_s3","config":{"options":[{"id":"a","name_fa":"x"},{"id":"a","name_fa":"y"}]}}')->>'reason','bad_option');
select pg_temp.expect('field_types: bad option color',
  pg_temp.sfd('admin','T','{"table_id":"%T","type":"single_select","name_fa":"f_s4","name_en":"f_s4","config":{"options":[{"name_fa":"x","color":"pink"}]}}')->>'reason','bad_option');
select pg_temp.expect('field_types: type change refused on update',
  pg_temp.sfd('admin','T',format('{"id":"%s","table_id":"%%T","type":"number","name_fa":"f_text","name_en":"f_text"}',pg_temp.fidn('T','f_text')))->>'reason','use_change_type');
select pg_temp.expect('field_types: rename keeps type',
  (pg_temp.sf('admin','T',format('{"id":"%s","table_id":"%%T","name_fa":"f_text2","name_en":"f_text2"}',pg_temp.fidn('T','f_text')))::jsonb)->>'type','text');
select pg_temp.expect('field_types: omitted options stay, retired',
  (select (config->'options'->1->>'active') from (select (pg_temp.sf('admin','T',format(
    '{"id":"%s","table_id":"%%T","name_fa":"f_single","name_en":"f_single","config":{"options":[{"id":"%s","name_fa":"الف"}]}}',
    pg_temp.fidn('T','f_single'),(select config->'options'->0->>'id' from public.erp_fields where id=pg_temp.fidn('T','f_single'))))::jsonb)->'config' as config) s),'false');
select pg_temp.expect('field_types: field on unknown table',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_save_field(%L::jsonb)::text',
    format('{"table_id":"%s","type":"text","name_fa":"zz","name_en":"zz"}',gen_random_uuid())))),'erp: not found');
select pg_temp.expect('field_types: config of text is dropped',
  (select config::text from public.erp_fields where id=pg_temp.fidn('T','f_long')),'{}');

-- ================================================================ names
select pg_temp.expect('names: first',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"text","name_fa":"Dup Name","name_en":"Dup En"}')),'ok');
select pg_temp.expect('names: case and spaces folded',pg_temp.sfd('admin','T','{"table_id":"%T","type":"text","name_fa":" dup   NAME ","name_en":" dup   NAME "}')->>'reason','name_taken');
select pg_temp.expect('names: english name of another',pg_temp.sfd('admin','T','{"table_id":"%T","type":"text","name_fa":"dup en","name_en":"dup en"}')->>'reason','name_taken');
select pg_temp.expect('names: ي / ی folded',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"text","name_fa":"شیر","name_en":"شیر"}')),'ok');
select pg_temp.expect('names: Arabic yeh is the same name',pg_temp.sfd('admin','T','{"table_id":"%T","type":"text","name_fa":"شير","name_en":"شير"}')->>'reason','name_taken');
select pg_temp.expect('names: new name_en equal to another name_fa',
  pg_temp.sfd('admin','T','{"table_id":"%T","type":"text","name_fa":"X2","name_en":"dup name"}')->>'reason','name_taken');
select pg_temp.expect('names: rename onto another field',
  pg_temp.sfd('admin','T',format('{"id":"%s","table_id":"%%T","name_fa":"Dup Name","name_en":"Dup Name"}',pg_temp.fidn('T','f_long')))->>'reason','name_taken');
select pg_temp.expect('names: own name resaved is fine',
  pg_temp.msg(pg_temp.sf('admin','T',format('{"id":"%s","table_id":"%%T","name_fa":"Dup Name","name_en":"Dup Name"}',pg_temp.fidn('T','Dup Name')))),'ok');
select pg_temp.expect('names: empty name',pg_temp.sfd('admin','T','{"table_id":"%T","type":"text","name_fa":"   ","name_en":"   "}')->>'reason','name_required');
select pg_temp.expect('names: retire the first',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fidn('T','Dup Name')))),'ok');
select pg_temp.expect('names: retired name is free again',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"text","name_fa":"Dup Name","name_en":"Dup Name"}')),'ok');
select pg_temp.expect('names: restoring the retired one clashes',
  pg_temp.det('admin',format('select public.app_erp_retire_field(%L,true)',
    (select id from public.erp_fields where table_id=pg_temp.fx('T') and name_fa='Dup Name' and not active)))->>'reason','name_taken');

-- ================================================================ name_key_fixture
select pg_temp.expect('name_key: spaces and case',private.erp_name_key('  Valve  Box '),'valve box');
select pg_temp.expect('name_key: Arabic yeh',private.erp_name_key('شير'),'شیر');
select pg_temp.expect('name_key: Arabic kaf',private.erp_name_key('كالا'),'کالا');
select pg_temp.expect('name_key: zero-width non-joiner dropped',private.erp_name_key('می'||chr(8204)||'خواهم'),'میخواهم');
select pg_temp.expect('name_key: EUR',private.erp_name_key('EUR'),'eur');

-- ================================================================ limits
select pg_temp.expect('limits: name of 81 chars',
  pg_temp.sfd('admin','T',format('{"table_id":"%%T","type":"text","name_fa":"%s","name_en":"en"}',repeat('a',81)))->>'reason','too_long');
select pg_temp.expect('limits: name of 80 chars',
  pg_temp.msg(pg_temp.sf('admin','T',format('{"table_id":"%%T","type":"text","name_fa":"%s","name_en":"en"}',repeat('b',80)))),'ok');
select pg_temp.expect('limits: name_en of 81 chars',
  pg_temp.sfd('admin','T',format('{"table_id":"%%T","type":"text","name_fa":"le","name_en":"%s"}',repeat('c',81)))->>'reason','too_long');
select pg_temp.expect('limits: 501 options',
  pg_temp.sfd('admin','T',format('{"table_id":"%%T","type":"single_select","name_fa":"o501","name_en":"o501","config":{"options":%s}}',
    (select jsonb_agg(jsonb_build_object('name_fa','o'||i))::text from generate_series(1,501) i)))->>'reason','too_many_options');
select pg_temp.expect('limits: 500 options',
  pg_temp.msg(pg_temp.sf('admin','T',format('{"table_id":"%%T","type":"multi_select","name_fa":"o500","name_en":"o500","config":{"options":%s}}',
    (select jsonb_agg(jsonb_build_object('name_fa','o'||i))::text from generate_series(1,500) i)))),'ok');
do $$
begin
  perform pg_temp.login('admin');
  for i in 1..199 loop
    perform public.app_erp_save_field(jsonb_build_object('table_id',pg_temp.fx('T4'),'type','text','name_fa','lim'||i,'name_en','lim'||i));
  end loop;
end $$;
select pg_temp.expect('limits: 200 fields exist',(select count(*)::text from public.erp_fields where table_id=pg_temp.fx('T4') and type not in ('created_at','created_by','updated_at','updated_by')),'200');
select pg_temp.expect('limits: 201st field',pg_temp.sfd('admin','T4','{"table_id":"%T","type":"text","name_fa":"lim200","name_en":"lim200"}')->>'reason','too_many_fields');
select pg_temp.expect('limits: retire one',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',
    (select id from public.erp_fields where table_id=pg_temp.fx('T4') and name_fa='lim1')))),'ok');
select pg_temp.expect('limits: retired fields still count',pg_temp.sfd('admin','T4','{"table_id":"%T","type":"text","name_fa":"lim201","name_en":"lim201"}')->>'reason','too_many_fields');
select pg_temp.expect('limits: renaming at the limit still works',
  pg_temp.msg(pg_temp.sf('admin','T4',format('{"id":"%s","table_id":"%%T","name_fa":"lim2b","name_en":"lim2b"}',pg_temp.fidn('T4','lim2')))),'ok');

-- ================================================================ auto_number
insert into public.erp_rows(id,company_id,table_id,created_at) values
  ('00000000-0000-0000-0000-0000000000c3',pg_temp.fx('company'),pg_temp.fx('T3'),now()-interval '1 day'),
  ('00000000-0000-0000-0000-0000000000a1',pg_temp.fx('company'),pg_temp.fx('T3'),now()-interval '3 day'),
  ('00000000-0000-0000-0000-0000000000b2',pg_temp.fx('company'),pg_temp.fx('T3'),now()-interval '2 day');
select pg_temp.expect('auto_number: add backfills',pg_temp.msg(pg_temp.sf('admin','T3','{"table_id":"%T","type":"auto_number","name_fa":"No","name_en":"No"}')),'ok');
select pg_temp.expect('auto_number: numbers follow created order',
  (select string_agg(auto_no::text,',' order by created_at) from public.erp_rows where table_id=pg_temp.fx('T3')),'1,2,3');
select pg_temp.expect('auto_number: auto_seq',(select auto_seq::text from public.erp_tables where id=pg_temp.fx('T3')),'3');
select pg_temp.expect('auto_number: one field entry, no row entries',
  (select count(*)::text||'/'||max(new->>'backfilled') from public.erp_changes where table_id=pg_temp.fx('T3') and op='create' and entity='field' and new->>'type'='auto_number'),'1/3');
select pg_temp.expect('auto_number: no per-row entries',(select count(*)::text from public.erp_changes where entity='row' and table_id=pg_temp.fx('T3')),'0');
select pg_temp.expect('auto_number: a second one',pg_temp.sfd('admin','T3','{"table_id":"%T","type":"auto_number","name_fa":"No2","name_en":"No2"}')->>'reason','auto_exists');
select pg_temp.expect('auto_number: retire the first',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fidn('T3','No')))),'ok');
select pg_temp.expect('auto_number: still refused while retired',pg_temp.sfd('admin','T3','{"table_id":"%T","type":"auto_number","name_fa":"No3","name_en":"No3"}')->>'reason','auto_exists');
select pg_temp.expect('auto_number: restore',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,true)::text',
    (select id from public.erp_fields where table_id=pg_temp.fx('T3') and name_fa='No')))),'ok');

-- ================================================================ retire_rules
select pg_temp.expect('retire_rules: primary',
  pg_temp.det('admin',format('select public.app_erp_retire_field(%L,false)',(select primary_field_id from public.erp_tables where id=pg_temp.fx('T'))))->>'reason','primary_retire');
select pg_temp.expect('retire_rules: currency in use',
  pg_temp.det('admin',format('select public.app_erp_retire_field(%L,false)',pg_temp.fidn('T','f_cur')))->>'reason','currency_in_use');
select pg_temp.expect('retire_rules: names listed',
  (pg_temp.det('admin',format('select public.app_erp_retire_field(%L,false)',pg_temp.fidn('T','f_cur')))->'names')::text,'["f_money"]');
select pg_temp.expect('retire_rules: count listed',
  pg_temp.det('admin',format('select public.app_erp_retire_field(%L,false)',pg_temp.fidn('T','f_cur')))->>'count','1');
select pg_temp.expect('retire_rules: unknown field',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',gen_random_uuid()))),'erp: not found');
select pg_temp.expect('retire_rules: retire the money field',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fidn('T','f_money')))),'ok');
select pg_temp.expect('retire_rules: then the currency field',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fidn('T','f_cur')))),'ok');
select pg_temp.expect('retire_rules: money cannot return without its currency field',
  pg_temp.det('admin',format('select public.app_erp_retire_field(%L,true)',
    (select id from public.erp_fields where table_id=pg_temp.fx('T') and name_fa='f_money' and not active)))->>'reason','bad_value');
select pg_temp.expect('retire_rules: restore currency field',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,true)::text',
    (select id from public.erp_fields where table_id=pg_temp.fx('T') and name_fa='f_cur' and not active)))),'ok');
select pg_temp.expect('retire_rules: restore money field',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,true)::text',
    (select id from public.erp_fields where table_id=pg_temp.fx('T') and name_fa='f_money' and not active)))),'ok');
select pg_temp.expect('retire_rules: set_primary to a list refused',
  pg_temp.det('admin',format('select public.app_erp_set_primary(%L,%L)',pg_temp.fx('T'),pg_temp.fidn('T','f_single')))->>'reason','primary_type');
select pg_temp.expect('retire_rules: set_primary to a date',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_set_primary(%L,%L)::text',pg_temp.fx('T'),pg_temp.fidn('T','f_date')))),'ok');
select pg_temp.expect('retire_rules: the old primary may now retire',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fidn('T','نام')))),'ok');
select pg_temp.expect('retire_rules: set_primary to a retired field',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_set_primary(%L,%L)::text',pg_temp.fx('T'),
    (select id from public.erp_fields where table_id=pg_temp.fx('T') and name_fa='نام')))),'erp: not found');

-- ================================================================ schema_version
create temp table sv_snap(k text primary key,v int);
insert into sv_snap select 'a',schema_version from public.erp_tables where id=pg_temp.fx('T');
select pg_temp.expect('schema_version: save_field +1',pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"text","name_fa":"sv1","name_en":"sv1"}')),'ok');
select pg_temp.expect('schema_version: after save',pg_temp.sv('T'),(select (v+1)::text from sv_snap where k='a'));
select pg_temp.expect('schema_version: field entry row_version = new version',
  (select row_version::text from public.erp_changes where table_id=pg_temp.fx('T') and entity='field' order by seq desc limit 1),pg_temp.sv('T'));
update sv_snap set v=(select schema_version from public.erp_tables where id=pg_temp.fx('T')) where k='a';
select pg_temp.expect('schema_version: move',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_move_field(%L,0)::text',pg_temp.fidn('T','sv1')))),'ok');
select pg_temp.expect('schema_version: after move',pg_temp.sv('T'),(select (v+1)::text from sv_snap where k='a'));
select pg_temp.expect('schema_version: move entry row_version',
  (select row_version::text from public.erp_changes where table_id=pg_temp.fx('T') and entity='field' order by seq desc limit 1),pg_temp.sv('T'));
select pg_temp.expect('schema_version: moved to the front',
  (select name_fa from public.erp_fields where table_id=pg_temp.fx('T') order by position limit 1),'sv1');
select pg_temp.expect('schema_version: positions are 0..n-1',
  (select (min(position)=0 and max(position)=count(*)-1 and count(distinct position)=count(*))::text from public.erp_fields where table_id=pg_temp.fx('T')),'true');
select pg_temp.expect('schema_version: move to the end',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_move_field(%L,9999)::text',pg_temp.fidn('T','sv1')))),'ok');
select pg_temp.expect('schema_version: now last',
  (select name_fa from public.erp_fields where table_id=pg_temp.fx('T') order by position desc limit 1),'sv1');
update sv_snap set v=(select schema_version from public.erp_tables where id=pg_temp.fx('T')) where k='a';
select pg_temp.expect('schema_version: retire',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fidn('T','sv1')))),'ok');
select pg_temp.expect('schema_version: after retire',pg_temp.sv('T'),(select (v+1)::text from sv_snap where k='a'));
select pg_temp.expect('schema_version: retire entry',
  (select op||':'||row_version from public.erp_changes where table_id=pg_temp.fx('T') and entity='field' order by seq desc limit 1),'retire:'||pg_temp.sv('T'));
select pg_temp.expect('schema_version: restore',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,true)::text',
    (select id from public.erp_fields where table_id=pg_temp.fx('T') and name_fa='sv1' and not active)))),'ok');
select pg_temp.expect('schema_version: restore entry',
  (select op||':'||row_version from public.erp_changes where table_id=pg_temp.fx('T') and entity='field' order by seq desc limit 1),'restore:'||pg_temp.sv('T'));
update sv_snap set v=(select schema_version from public.erp_tables where id=pg_temp.fx('T')) where k='a';
select pg_temp.expect('schema_version: set_primary call',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_set_primary(%L,%L)::text',pg_temp.fx('T'),pg_temp.fidn('T','f_text2')))),'ok');
select pg_temp.expect('schema_version: set_primary +1',pg_temp.sv('T'),(select (v+1)::text from sv_snap where k='a'));

-- ================================================================ currency
select pg_temp.expect('currency: forbidden for u_edit',
  pg_temp.msg(pg_temp.as_scalar('u_edit',$q$select public.app_erp_save_currency('{"iso_code":"EUR","name_fa":"x","decimals":2}')::text$q$)),'erp: forbidden');
insert into sl_fx select 'eur',(pg_temp.as_json('admin',
  $q$select public.app_erp_save_currency('{"iso_code":"EUR","name_fa":"یورو آزاد","name_en":"EUR free","symbol":"€","decimals":2,"general_rate":"600000"}')$q$)->>'id')::uuid;
insert into sl_fx select 'eur2',(pg_temp.as_json('admin',
  $q$select public.app_erp_save_currency('{"iso_code":"EUR","name_fa":"یورو توافقی","decimals":2}')$q$)->>'id')::uuid;
select pg_temp.expect('currency: two entries share an ISO code',
  (select count(*)::text from public.erp_currencies where company_id=pg_temp.fx('company') and iso_code='EUR'),'2');
select pg_temp.expect('currency: rate returned as text',
  (select private.erp_currency_json(pg_temp.fx('eur'))->>'general_rate'),'600000');
select pg_temp.expect('currency: entry without a rate',
  (select (private.erp_currency_json(pg_temp.fx('eur2'))->'general_rate')::text),'null');
select pg_temp.expect('currency: first rate stamps updated_by',
  (select private.erp_currency_json(pg_temp.fx('eur'))->>'rate_updated_by_name'),'Fixture admin');
select pg_temp.expect('currency: lowercase iso',
  pg_temp.det('admin',$q$select public.app_erp_save_currency('{"iso_code":"eur","name_fa":"x","decimals":2}')$q$)->>'reason','bad_value');
select pg_temp.expect('currency: decimals 5',
  pg_temp.det('admin',$q$select public.app_erp_save_currency('{"iso_code":"USD","name_fa":"x","decimals":5}')$q$)->>'reason','bad_value');
select pg_temp.expect('currency: rate 0',
  pg_temp.det('admin',$q$select public.app_erp_save_currency('{"iso_code":"USD","name_fa":"x","decimals":2,"general_rate":0}')$q$)->>'reason','bad_value');
select pg_temp.expect('currency: rate NaN',
  pg_temp.det('admin',$q$select public.app_erp_save_currency('{"iso_code":"USD","name_fa":"x","decimals":2,"general_rate":"NaN"}')$q$)->>'reason','bad_value');
select pg_temp.expect('currency: rate text junk',
  pg_temp.det('admin',$q$select public.app_erp_save_currency('{"iso_code":"USD","name_fa":"x","decimals":2,"general_rate":"abc"}')$q$)->>'reason','bad_value');
select pg_temp.expect('currency: name required',
  pg_temp.det('admin',$q$select public.app_erp_save_currency('{"iso_code":"USD","name_fa":" ","decimals":2}')$q$)->>'reason','name_required');
update public.erp_currencies set rate_updated_at=now()-interval '1 day' where id=pg_temp.fx('eur');
select pg_temp.expect('currency: rate change as a JSON number',
  (pg_temp.as_json('admin',format($q$select public.app_erp_save_currency('{"id":"%s","iso_code":"EUR","name_fa":"یورو آزاد","decimals":2,"general_rate":612345.5}')$q$,pg_temp.fx('eur')))->>'general_rate'),'612345.5');
select pg_temp.expect('currency: rate_updated_at moved',
  (select (rate_updated_at>now()-interval '1 minute')::text from public.erp_currencies where id=pg_temp.fx('eur')),'true');
select pg_temp.expect('currency: rate change logged old -> new',
  (select (old->>'general_rate')||'>'||(new->>'general_rate') from public.erp_changes
    where entity='currency' and entity_id=pg_temp.fx('eur') and op='update' order by seq desc limit 1),'600000>612345.5');
update public.erp_currencies set rate_updated_at=now()-interval '1 day' where id=pg_temp.fx('eur');
select pg_temp.expect('currency: rename leaves the rate stamp',
  (select (pg_temp.as_json('admin',format($q$select public.app_erp_save_currency('{"id":"%s","name_fa":"یورو ۲"}')$q$,pg_temp.fx('eur')))->>'name_fa')),'یورو ۲');
select pg_temp.expect('currency: rate stamp untouched',
  (select (rate_updated_at<now()-interval '1 hour')::text from public.erp_currencies where id=pg_temp.fx('eur')),'true');
select pg_temp.expect('currency: unused entry may change ISO',
  (pg_temp.as_json('admin',format($q$select public.app_erp_save_currency('{"id":"%s","iso_code":"EUX"}')$q$,pg_temp.fx('eur')))->>'iso_code'),'EUX');
insert into public.erp_rows(id,company_id,table_id,cells) values
  (gen_random_uuid(),pg_temp.fx('company'),pg_temp.fx('T'),
   jsonb_build_object(pg_temp.fidn('T','f_cur')::text,jsonb_build_object('c',pg_temp.fx('eur'),'r',null)));
select pg_temp.expect('currency: used once a row cell holds it',
  (private.erp_currency_json(pg_temp.fx('eur'))->>'used'),'true');
select pg_temp.expect('currency: the other entry is unused',
  (private.erp_currency_json(pg_temp.fx('eur2'))->>'used'),'false');
select pg_temp.expect('currency: iso_locked',
  pg_temp.det('admin',format($q$select public.app_erp_save_currency('{"id":"%s","iso_code":"EUR"}')$q$,pg_temp.fx('eur')))->>'reason','iso_locked');
select pg_temp.expect('currency: same ISO resaved is fine',
  (pg_temp.as_json('admin',format($q$select public.app_erp_save_currency('{"id":"%s","iso_code":"EUX","symbol":"E"}')$q$,pg_temp.fx('eur')))->>'symbol'),'E');
select pg_temp.expect('currency: retire',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_currency(%L,false)::text',pg_temp.fx('eur')))),'ok');
select pg_temp.expect('currency: retired flag',(select active::text from public.erp_currencies where id=pg_temp.fx('eur')),'false');
select pg_temp.expect('currency: restore',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_currency(%L,true)::text',pg_temp.fx('eur')))),'ok');
select pg_temp.expect('currency: retire / restore logged',
  (select string_agg(op,',' order by seq) from public.erp_changes where entity='currency' and entity_id=pg_temp.fx('eur') and op in ('retire','restore')),'retire,restore');
select pg_temp.expect('currency: unknown id on retire',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_currency(%L,false)::text',gen_random_uuid()))),'erp: not found');

-- ================================================================ module / table retire
select pg_temp.expect('retire_table: forbidden for u_edit',
  pg_temp.msg(pg_temp.as_scalar('u_edit',format('select public.app_erp_retire_table(%L,true)::text',pg_temp.fx('T4')))),'erp: forbidden');
select pg_temp.expect('retire_table: admin',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,true)::text',pg_temp.fx('T4')))),'ok');
select pg_temp.expect('retire_table: field edits refused on a retired table',
  pg_temp.sfd('admin','T4','{"table_id":"%T","type":"text","name_fa":"late","name_en":"late"}')->>'reason','retired');
select pg_temp.expect('retire_table: builder still reaches it',pg_temp.can('admin','T4','edit'),'true');
select pg_temp.expect('retire_table: restore',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,false)::text',pg_temp.fx('T4')))),'ok');
select pg_temp.expect('retire_table: retire T',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,true)::text',pg_temp.fx('T')))),'ok');
select pg_temp.expect('retire_table: u_edit loses a retired table',pg_temp.can('u_edit','T','view'),'false');
select pg_temp.expect('retire_table: restore T',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,false)::text',pg_temp.fx('T')))),'ok');
select pg_temp.expect('retire_table: restored for u_edit',pg_temp.can('u_edit','T','view'),'true');
select pg_temp.expect('retire_module: admin',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_module(%L,true)::text',pg_temp.fx('M')))),'ok');
select pg_temp.expect('retire_module: no new table in a retired module',
  pg_temp.det('admin',format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"late","name_en":"late"}')$q$,pg_temp.fx('M')))->>'reason','retired');
select pg_temp.expect('retire_module: restore',
  pg_temp.msg(pg_temp.as_scalar('admin',format('select public.app_erp_retire_module(%L,false)::text',pg_temp.fx('M')))),'ok');
select pg_temp.expect('save_table: rename',
  (pg_temp.as_json('admin',format($q$select public.app_erp_save_table('{"id":"%s","name_fa":"سوابق ۲","name_en":"سوابق ۲"}')$q$,pg_temp.fx('T')))->>'name_fa'),'سوابق ۲');
select pg_temp.expect('save_table: module required for create',
  pg_temp.msg(pg_temp.as_scalar('admin',$q$select public.app_erp_save_table('{"name_fa":"x","name_en":"x"}')::text$q$)),'erp: not found');

-- ================================================================ log_append_only
select pg_temp.expect('log_append_only: update',pg_temp.try('update public.erp_changes set op=''update'' where seq=(select min(seq) from public.erp_changes)'),'ERROR 42501 erp: log is append-only');
select pg_temp.expect('log_append_only: delete',pg_temp.try('delete from public.erp_changes where seq=(select min(seq) from public.erp_changes)'),'ERROR 42501 erp: log is append-only');
select pg_temp.expect('log_append_only: truncate',pg_temp.try('truncate public.erp_changes'),'ERROR 42501 erp: log is append-only');
select pg_temp.expect('log: actor and company recorded',
  (select (actor=pg_temp.fx('admin') and company_id=pg_temp.fx('company'))::text from public.erp_changes where entity='module' and op='create' and entity_id=pg_temp.fx('M')),'true');

-- ================================================================ idempotent
select pg_temp.expect('idempotent: first call',
  (pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"id":"00000000-0000-0000-0000-00000000aa01","name_fa":"تکرار","name_en":"تکرار","client_op":"00000000-0000-0000-0000-00000000bb01"}')$q$))->>'name_fa','تکرار');
select pg_temp.expect('idempotent: same JSON again',
  (pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"id":"00000000-0000-0000-0000-00000000aa01","name_fa":"تکرار","name_en":"تکرار","client_op":"00000000-0000-0000-0000-00000000bb01"}')$q$))::text,
  (select result::text from public.erp_ops where client_op='00000000-0000-0000-0000-00000000bb01'));
select pg_temp.expect('idempotent: a replay with other data returns the stored result',
  (pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"id":"00000000-0000-0000-0000-00000000aa02","name_fa":"دیگر","name_en":"دیگر","client_op":"00000000-0000-0000-0000-00000000bb01"}')$q$))->>'id','00000000-0000-0000-0000-00000000aa01');
select pg_temp.expect('idempotent: one module',(select count(*)::text from public.erp_modules where name_fa in ('تکرار','دیگر')),'1');
select pg_temp.expect('idempotent: one log entry',(select count(*)::text from public.erp_changes where client_op='00000000-0000-0000-0000-00000000bb01'),'1');
select pg_temp.expect('idempotent: field save first',
  pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"text","name_fa":"idem","name_en":"idem","client_op":"00000000-0000-0000-0000-00000000bb02"}')),'ok');
select pg_temp.expect('idempotent: field save replay',
  pg_temp.msg(pg_temp.sf('admin','T','{"table_id":"%T","type":"text","name_fa":"idem","name_en":"idem","client_op":"00000000-0000-0000-0000-00000000bb02"}')),'ok');
select pg_temp.expect('idempotent: one field',(select count(*)::text from public.erp_fields where table_id=pg_temp.fx('T') and name_fa='idem'),'1');

-- ================================================================ no_hr_writes
select pg_temp.expect('no_hr_writes: HR table counters unchanged by every ERP call',
  (select count(*)::text from pg_stat_xact_user_tables s join hr_snap h using(relname)
    where s.n_tup_ins+s.n_tup_upd+s.n_tup_del<>h.n),'0');
select pg_temp.expect('no_hr_writes: snapshot covered tables',(select (count(*)>4)::text from hr_snap),'true');

-- ================================================================ read-only (View as) goes last
set local transaction_read_only = on;
select pg_temp.expect('view as: a write fails read-only',
  left(pg_temp.as_scalar('admin',$q$select public.app_erp_save_module('{"name_fa":"ro","name_en":"ro"}')::text$q$),11),'ERROR 25006');

rollback;
