-- ERP tables engine (FR-102) Task 2: row create / save (per-cell merge, conflicts) / delete / today's rate,
-- cell normalisation, idempotency, log entries, access, retired module closed, View as read-only.
-- Run ONLY in a disposable database clone (migrations 20261201100000 + 20261201100001 applied), as supabase_admin.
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


-- {name} in a JSON string -> fixture id (fields f_*, currencies cur_*, people u_*, rows row_*, tables T*)
create function pg_temp.sub(p text) returns text language plpgsql as $$
declare r record;
begin
  for r in select k,id from sl_fx where k like 'f\_%' or k like 'cur\_%' or k like 'u\_%' or k like 'row\_%' or k like 'T%' loop
    p:=replace(p,'{'||r.k||'}',r.id::text);
  end loop;
  return p;
end; $$;
-- field create through the admin; keeps the id under p_key
create function pg_temp.mkf(p_key text,p_table text,p_json text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format('select public.app_erp_save_field(%L::jsonb)',
    pg_temp.sub(replace(p_json,'%T',pg_temp.fx(p_table)::text))))->>'id')::uuid);
end; $$;
-- create_row as p_user in table p_table: text result / error detail / saved row id
create function pg_temp.cr(p_user text,p_table text,p_cells text) returns text language sql as $$
  select pg_temp.as_scalar(p_user,format('select public.app_erp_create_row(%L,null,%L::jsonb)::text',pg_temp.fx(p_table),pg_temp.sub(p_cells)));
$$;
create function pg_temp.crd(p_user text,p_table text,p_cells text) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_create_row(%L,null,%L::jsonb)',pg_temp.fx(p_table),pg_temp.sub(p_cells)));
$$;
create function pg_temp.mk(p_key text,p_user text,p_table text,p_cells text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json(p_user,format('select public.app_erp_create_row(%L,null,%L::jsonb)',
    pg_temp.fx(p_table),pg_temp.sub(p_cells)))->>'id')::uuid);
end; $$;
-- save_row as p_user
create function pg_temp.sr(p_user text,p_row text,p_base int,p_schema text,p_cells text) returns text language sql as $$
  select pg_temp.as_scalar(p_user,format('select public.app_erp_save_row(%L,%s,%s,%L::jsonb)::text',
    pg_temp.fx(p_row),p_base,p_schema,pg_temp.sub(p_cells)));
$$;
create function pg_temp.srd(p_user text,p_row text,p_base int,p_schema text,p_cells text) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_save_row(%L,%s,%s,%L::jsonb)',
    pg_temp.fx(p_row),p_base,p_schema,pg_temp.sub(p_cells)));
$$;
create function pg_temp.cell(p_row text,p_field text) returns text language sql as $$
  select (cells->(pg_temp.fx(p_field)::text))::text from public.erp_rows where id=pg_temp.fx(p_row);
$$;
create function pg_temp.ver(p_row text) returns text language sql as $$
  select version::text from public.erp_rows where id=pg_temp.fx(p_row);
$$;
create function pg_temp.nlog(p_row text) returns text language sql as $$
  select count(*)::text from public.erp_changes where row_id=pg_temp.fx(p_row);
$$;

do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP rows fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','EA');
  for who in select * from (values
    ('admin','9990201001'),('u_view','9990201002'),('u_edit','9990201003'),('u_edit2','9990201004'),
    ('u_none','9990201005'),('u_off','9990201006'),('u_test','9990201007')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,who.k<>'u_off');
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.user_roles(user_id,role) values(pg_temp.fx('u_test'),'test-emp');
  insert into public.roles(company_id,kind,name) values(v_c,'custom','RowsView') returning id into v_role;
  insert into sl_fx values('r_view',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_view'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','RowsEdit') returning id into v_role;
  insert into sl_fx values('r_edit',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_edit'),v_role);
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_edit2'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','RowsNone') returning id into v_role;
  insert into sl_fx values('r_none',v_role);
  insert into public.role_permissions values(v_role,'calendar','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_none'),v_role);
end $$;

-- ---------------------------------------------------------------- module, tables, access, currencies, fields
insert into sl_fx select 'M',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"ردیف","name_en":"Rows"}')$q$)->>'id')::uuid;
insert into sl_fx select 'T',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"جدول","name_en":"T"}')$q$,pg_temp.fx('M')))->>'id')::uuid;
insert into sl_fx select 'T2',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"جدول۲","name_en":"T2"}')$q$,pg_temp.fx('M')))->>'id')::uuid;
insert into sl_fx select 'TA',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"خودکار","name_en":"TA"}')$q$,pg_temp.fx('M')))->>'id')::uuid;
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T'),
  format('[{"role_id":"%s","level":"view"},{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_view'),pg_temp.fx('r_edit'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('TA'),
  format('[{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_edit'))));
-- T2: u_edit has no access row
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000c0001","iso_code":"EUR","name_fa":"یورو آزاد","decimals":2,"general_rate":1050000}'));
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000c0002","iso_code":"EUR","name_fa":"یورو توافقی","decimals":2}'));
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000c0003","iso_code":"OLD","name_fa":"قدیمی","decimals":0,"general_rate":5}'));
select pg_temp.as_scalar('admin','select public.app_erp_retire_currency(''00000000-0000-0000-0000-0000000c0003'',false)::text');
insert into sl_fx values('cur_f','00000000-0000-0000-0000-0000000c0001'),('cur_a','00000000-0000-0000-0000-0000000c0002'),
  ('cur_old','00000000-0000-0000-0000-0000000c0003');
select pg_temp.mkf('f_text','T','{"table_id":"%T","type":"text","name_fa":"f_text","name_en":"f_text"}');
select pg_temp.mkf('f_long','T','{"table_id":"%T","type":"long_text","name_fa":"f_long","name_en":"f_long"}');
select pg_temp.mkf('f_num','T','{"table_id":"%T","type":"number","name_fa":"f_num","name_en":"f_num","config":{"decimals":2}}');
select pg_temp.mkf('f_cur','T','{"table_id":"%T","type":"currency","name_fa":"f_cur","name_en":"f_cur"}');
select pg_temp.mkf('f_money','T','{"table_id":"%T","type":"money","name_fa":"f_money","name_en":"f_money","config":{"currency_field_id":"{f_cur}","show_rial":true}}');
select pg_temp.mkf('f_date','T','{"table_id":"%T","type":"date","name_fa":"f_date","name_en":"f_date"}');
select pg_temp.mkf('f_single','T','{"table_id":"%T","type":"single_select","name_fa":"f_single","name_en":"f_single","config":{"options":[{"id":"x","name_fa":"x"},{"id":"y","name_fa":"y"},{"id":"z","name_fa":"z","active":false}]}}');
select pg_temp.mkf('f_multi','T','{"table_id":"%T","type":"multi_select","name_fa":"f_multi","name_en":"f_multi","config":{"options":[{"id":"x","name_fa":"x"},{"id":"y","name_fa":"y"},{"id":"z","name_fa":"z","active":false}]}}');
select pg_temp.mkf('f_check','T','{"table_id":"%T","type":"checkbox","name_fa":"f_check","name_en":"f_check"}');
select pg_temp.mkf('f_person','T','{"table_id":"%T","type":"person","name_fa":"f_person","name_en":"f_person"}');
select pg_temp.mkf('f_auto','T','{"table_id":"%T","type":"auto_number","name_fa":"f_auto","name_en":"f_auto"}');
select pg_temp.mkf('f_gone','T','{"table_id":"%T","type":"text","name_fa":"f_gone","name_en":"f_gone"}');
select pg_temp.mkf('f_sch','T','{"table_id":"%T","type":"text","name_fa":"f_sch","name_en":"f_sch"}');
select pg_temp.mkf('f_ta_auto','TA','{"table_id":"%T","type":"auto_number","name_fa":"f_ta_auto","name_en":"f_ta_auto"}');
select pg_temp.mkf('f_ta_text','TA','{"table_id":"%T","type":"text","name_fa":"f_ta_text","name_en":"f_ta_text"}');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fx('f_gone')));

-- hr snapshot (after the fixture block)
create temp table hr_snap as
  select relname, n_tup_ins+n_tup_upd+n_tup_del as n from pg_stat_xact_user_tables
   where relname in ('profiles','user_roles','roles','role_permissions') or relname like 'leave\_%';

-- ================================================================ create_types
select pg_temp.mk('row_all','u_edit','T',
  '{"{f_text}":"  a  ","{f_long}":"line1\nline2 ","{f_num}":1.23456,"{f_money}":1.234567,"{f_cur}":{"c":"{cur_f}","r":null},
    "{f_date}":"2026-12-01","{f_single}":"x","{f_multi}":["x","x","y"],"{f_check}":true,"{f_person}":"{u_view}"}');
select pg_temp.expect('create_types: text trimmed',pg_temp.cell('row_all','f_text'),'"a"');
select pg_temp.expect('create_types: long text keeps line break',pg_temp.cell('row_all','f_long'),'"line1\nline2"');
select pg_temp.expect('create_types: number rounded to decimals',pg_temp.cell('row_all','f_num'),'1.23');
select pg_temp.expect('create_types: money to 4 places',pg_temp.cell('row_all','f_money'),'1.2346');
select pg_temp.expect('create_types: currency',pg_temp.cell('row_all','f_cur'),
  format('{"c": "%s", "r": null}',pg_temp.fx('cur_f')));
select pg_temp.expect('create_types: date',pg_temp.cell('row_all','f_date'),'"2026-12-01"');
select pg_temp.expect('create_types: single list',pg_temp.cell('row_all','f_single'),'"x"');
select pg_temp.expect('create_types: multi list deduped, order kept',pg_temp.cell('row_all','f_multi'),'["x", "y"]');
select pg_temp.expect('create_types: checkbox',pg_temp.cell('row_all','f_check'),'true');
select pg_temp.expect('create_types: person',pg_temp.cell('row_all','f_person'),format('"%s"',pg_temp.fx('u_view')));
select pg_temp.expect('create_types: version 1, one log entry',pg_temp.ver('row_all')||'/'||pg_temp.nlog('row_all'),'1/1');
select pg_temp.expect('create_types: log entry is a create at row_version 1',
  (select op||'/'||row_version from public.erp_changes where row_id=pg_temp.fx('row_all')),'create/1');
select pg_temp.expect('create_types: first row of a table with an auto-number field gets 1',
  (select coalesce(auto_no::text,'none') from public.erp_rows where id=pg_temp.fx('row_all')),'1');
select pg_temp.mk('row_deal','u_edit','T','{"{f_cur}":{"c":"{cur_a}","r":1000.5},"{f_text}":"deal"}');
select pg_temp.expect('create_types: deal rate kept',pg_temp.cell('row_deal','f_cur'),
  format('{"c": "%s", "r": 1000.5}',pg_temp.fx('cur_a')));

-- ================================================================ reject_types
select pg_temp.expect('reject_types: text gets a number',pg_temp.crd('u_edit','T','{"{f_text}":5}')->>'reason','bad_value');
select pg_temp.expect('reject_types: reason carries the field id',pg_temp.crd('u_edit','T','{"{f_text}":5}')->>'field_id',pg_temp.fx('f_text')::text);
select pg_temp.expect('reject_types: text over 10000',pg_temp.crd('u_edit','T',format('{"{f_text}":"%s"}',repeat('a',10001)))->>'reason','too_long');
select pg_temp.expect('reject_types: long text over 100000',pg_temp.crd('u_edit','T',format('{"{f_long}":"%s"}',repeat('a',100001)))->>'reason','too_long');
select pg_temp.expect('reject_types: number as string',pg_temp.crd('u_edit','T','{"{f_num}":"5"}')->>'reason','bad_value');
select pg_temp.expect('reject_types: number 1e15',pg_temp.crd('u_edit','T','{"{f_num}":1000000000000000}')->>'reason','bad_value');
select pg_temp.expect('reject_types: retired option z (single)',pg_temp.crd('u_edit','T','{"{f_single}":"z"}')->>'reason','bad_option');
select pg_temp.expect('reject_types: unknown option',pg_temp.crd('u_edit','T','{"{f_single}":"q"}')->>'reason','bad_option');
select pg_temp.expect('reject_types: retired option z (multi)',pg_temp.crd('u_edit','T','{"{f_multi}":["x","z"]}')->>'reason','bad_option');
select pg_temp.expect('reject_types: multi gets a string',pg_temp.crd('u_edit','T','{"{f_multi}":"x"}')->>'reason','bad_value');
select pg_temp.expect('reject_types: retired currency OLD',pg_temp.crd('u_edit','T','{"{f_cur}":{"c":"{cur_old}","r":null}}')->>'reason','bad_currency');
select pg_temp.expect('reject_types: unknown currency',
  pg_temp.crd('u_edit','T','{"{f_cur}":{"c":"00000000-0000-0000-0000-00000000dead","r":null}}')->>'reason','bad_currency');
select pg_temp.expect('reject_types: currency as a string',pg_temp.crd('u_edit','T','{"{f_cur}":"x"}')->>'reason','bad_currency');
select pg_temp.expect('reject_types: deal rate 0',pg_temp.crd('u_edit','T','{"{f_cur}":{"c":"{cur_f}","r":0}}')->>'reason','bad_value');
select pg_temp.expect('reject_types: deal rate 1e15',pg_temp.crd('u_edit','T','{"{f_cur}":{"c":"{cur_f}","r":1000000000000000}}')->>'reason','bad_value');
select pg_temp.expect('reject_types: inactive person',pg_temp.crd('u_edit','T','{"{f_person}":"{u_off}"}')->>'reason','bad_person');
select pg_temp.expect('reject_types: test-account person',pg_temp.crd('u_edit','T','{"{f_person}":"{u_test}"}')->>'reason','bad_person');
select pg_temp.expect('reject_types: unknown person',pg_temp.crd('u_edit','T','{"{f_person}":"00000000-0000-0000-0000-00000000dead"}')->>'reason','bad_person');
select pg_temp.expect('reject_types: date 2026-02-30',pg_temp.crd('u_edit','T','{"{f_date}":"2026-02-30"}')->>'reason','bad_value');
select pg_temp.expect('reject_types: date shape',pg_temp.crd('u_edit','T','{"{f_date}":"2026-1-1"}')->>'reason','bad_value');
select pg_temp.expect('reject_types: checkbox gets a string',pg_temp.crd('u_edit','T','{"{f_check}":"yes"}')->>'reason','bad_value');
select pg_temp.expect('reject_types: auto-number write',pg_temp.crd('u_edit','T','{"{f_auto}":7}')->>'reason','bad_value');
select pg_temp.expect('reject_types: retired field',pg_temp.crd('u_edit','T','{"{f_gone}":"x"}')->>'reason','retired');
select pg_temp.expect('reject_types: key that is not a field',
  pg_temp.crd('u_edit','T','{"00000000-0000-0000-0000-00000000dead":"x"}')->>'reason','bad_value');
select pg_temp.expect('reject_types: key that is not a uuid',pg_temp.crd('u_edit','T','{"abc":"x"}')->>'reason','bad_value');
select pg_temp.expect('reject_types: field of another table',pg_temp.crd('u_edit','T','{"{f_ta_text}":"x"}')->>'reason','bad_value');
select pg_temp.expect('reject_types: cells must be an object',
  pg_temp.det('u_edit',format('select public.app_erp_create_row(%L,null,%L::jsonb)',pg_temp.fx('T'),'[1]'))->>'reason','bad_value');
select pg_temp.expect('reject_types: nothing was created by the refusals',
  (select count(*)::text from public.erp_rows where table_id=pg_temp.fx('T')),'2');

-- ================================================================ empty_is_absent
select pg_temp.mk('row_e','u_edit','T',
  '{"{f_text}":"t","{f_long}":"l","{f_num}":3,"{f_date}":"2026-12-01","{f_single}":"x","{f_multi}":["x"],"{f_check}":true,"{f_person}":"{u_view}"}');
select pg_temp.expect('empty_is_absent: text null',(pg_temp.sr('u_edit','row_e',1,pg_temp.sv('T'),'{"{f_text}":null}')::jsonb)->'cells'->>(pg_temp.fx('f_text')::text),null);
select pg_temp.expect('empty_is_absent: text key gone',(select (cells ? pg_temp.fx('f_text')::text)::text from public.erp_rows where id=pg_temp.fx('row_e')),'false');
select pg_temp.expect('empty_is_absent: empty string',pg_temp.msg(pg_temp.sr('u_edit','row_e',2,pg_temp.sv('T'),'{"{f_long}":"   "}')),'ok');
select pg_temp.expect('empty_is_absent: long key gone',(select (cells ? pg_temp.fx('f_long')::text)::text from public.erp_rows where id=pg_temp.fx('row_e')),'false');
select pg_temp.expect('empty_is_absent: unchecked',pg_temp.msg(pg_temp.sr('u_edit','row_e',3,pg_temp.sv('T'),'{"{f_check}":false}')),'ok');
select pg_temp.expect('empty_is_absent: check key gone',(select (cells ? pg_temp.fx('f_check')::text)::text from public.erp_rows where id=pg_temp.fx('row_e')),'false');
select pg_temp.expect('empty_is_absent: empty multi',pg_temp.msg(pg_temp.sr('u_edit','row_e',4,pg_temp.sv('T'),'{"{f_multi}":[]}')),'ok');
select pg_temp.expect('empty_is_absent: multi key gone',(select (cells ? pg_temp.fx('f_multi')::text)::text from public.erp_rows where id=pg_temp.fx('row_e')),'false');
select pg_temp.expect('empty_is_absent: number, date, single, person null in one save',
  pg_temp.msg(pg_temp.sr('u_edit','row_e',5,pg_temp.sv('T'),'{"{f_num}":null,"{f_date}":null,"{f_single}":null,"{f_person}":null}')),'ok');
select pg_temp.expect('empty_is_absent: the row is empty',(select cells::text from public.erp_rows where id=pg_temp.fx('row_e')),'{}');
select pg_temp.expect('empty_is_absent: no JSON null stored anywhere',
  (select count(*)::text from public.erp_rows r, jsonb_each(r.cells) e where jsonb_typeof(e.value)='null' and r.table_id=pg_temp.fx('T')),'0');
select pg_temp.expect('empty_is_absent: history shows old and empty',
  (select old::text||'>'||coalesce(new::text,'empty') from public.erp_changes where row_id=pg_temp.fx('row_e') and field_id=pg_temp.fx('f_text') and op='update'),
  '"t">empty');
select pg_temp.expect('empty_is_absent: creating with empties stores no keys',
  (select (pg_temp.as_json('u_edit',format('select public.app_erp_create_row(%L,null,%L::jsonb)',pg_temp.fx('T'),
     pg_temp.sub('{"{f_text}":"","{f_check}":false,"{f_multi}":[],"{f_num}":null}'))))->'cells')::text,'{}');

-- ================================================================ client_id
select pg_temp.expect('client_id: create with a given id',
  (pg_temp.as_json('u_edit',format('select public.app_erp_create_row(%L,%L,%L::jsonb)',pg_temp.fx('T'),
    '00000000-0000-0000-0000-0000000d0001','{}')))->>'id','00000000-0000-0000-0000-0000000d0001');
select pg_temp.expect('client_id: the same id again is refused',
  pg_temp.det('u_edit',format('select public.app_erp_create_row(%L,%L,%L::jsonb)',pg_temp.fx('T'),
    '00000000-0000-0000-0000-0000000d0001','{}'))->>'reason','bad_value');
select pg_temp.expect('client_id: create replay with client_op returns the stored row',
  (pg_temp.as_json('u_edit',format('select public.app_erp_create_row(%L,null,%L::jsonb,%L)',pg_temp.fx('T'),pg_temp.sub('{"{f_text}":"op1"}'),
    '00000000-0000-0000-0000-0000000e0001')))->>'id',
  (pg_temp.as_json('u_edit',format('select public.app_erp_create_row(%L,null,%L::jsonb,%L)',pg_temp.fx('T'),pg_temp.sub('{"{f_text}":"op2"}'),
    '00000000-0000-0000-0000-0000000e0001')))->>'id');
select pg_temp.expect('client_id: replay made one row',
  (select count(*)::text from public.erp_rows where cells->>(pg_temp.fx('f_text')::text) in ('op1','op2')),'1');

-- ================================================================ auto_no
select pg_temp.mk('row_a1','u_edit','TA','{"{f_ta_text}":"one"}');
select pg_temp.mk('row_a2','u_edit','TA','{"{f_ta_text}":"two"}');
select pg_temp.mk('row_a3','u_edit','TA','{"{f_ta_text}":"three"}');
select pg_temp.expect('auto_no: 1, 2, 3',
  (select string_agg(auto_no::text,',' order by auto_no) from public.erp_rows where table_id=pg_temp.fx('TA')),'1,2,3');
select pg_temp.expect('auto_no: delete the last row',
  pg_temp.as_scalar('u_edit',format('select public.app_erp_delete_rows(array[%L]::uuid[])::text',pg_temp.fx('row_a3'))),'1');
select pg_temp.mk('row_a4','u_edit','TA','{"{f_ta_text}":"four"}');
select pg_temp.expect('auto_no: a deleted number is never reused',(select auto_no::text from public.erp_rows where id=pg_temp.fx('row_a4')),'4');
select pg_temp.expect('auto_no: auto_seq follows',(select auto_seq::text from public.erp_tables where id=pg_temp.fx('TA')),'4');

-- ================================================================ conflict_merge / conflict_cell
select pg_temp.mk('row_c','u_edit','T','{"{f_text}":"a","{f_long}":"b"}');
select pg_temp.expect('conflict_merge: u_edit changes f1',pg_temp.msg(pg_temp.sr('u_edit','row_c',1,pg_temp.sv('T'),'{"{f_text}":"a2"}')),'ok');
select pg_temp.expect('conflict_merge: version 2',pg_temp.ver('row_c'),'2');
select pg_temp.expect('conflict_merge: u_edit2 changes f2 from the same base',
  pg_temp.msg(pg_temp.sr('u_edit2','row_c',1,pg_temp.sv('T'),'{"{f_long}":"b2"}')),'ok');
select pg_temp.expect('conflict_merge: version 3',pg_temp.ver('row_c'),'3');
select pg_temp.expect('conflict_merge: f1 keeps u_edit''s value',pg_temp.cell('row_c','f_text'),'"a2"');
select pg_temp.expect('conflict_merge: f2 has u_edit2''s value',pg_temp.cell('row_c','f_long'),'"b2"');
select pg_temp.expect('conflict_merge: create + two cell entries',pg_temp.nlog('row_c'),'3');
select pg_temp.expect('conflict_cell: u_edit2 edits f1 from base 1',
  pg_temp.as_scalar('u_edit2',format('select public.app_erp_save_row(%L,1,%s,%L::jsonb)::text',pg_temp.fx('row_c'),pg_temp.sv('T'),
    pg_temp.sub('{"{f_text}":"mine"}'))),'ERROR PT409 erp: conflict');
select pg_temp.expect('conflict_cell: reason',pg_temp.srd('u_edit2','row_c',1,pg_temp.sv('T'),'{"{f_text}":"mine"}')->>'reason','cell');
select pg_temp.expect('conflict_cell: their value',
  pg_temp.srd('u_edit2','row_c',1,pg_temp.sv('T'),'{"{f_text}":"mine"}')->'conflicts'->0->>'value','a2');
select pg_temp.expect('conflict_cell: their name',
  pg_temp.srd('u_edit2','row_c',1,pg_temp.sv('T'),'{"{f_text}":"mine"}')->'conflicts'->0->>'actor_name','Fixture u_edit');
select pg_temp.expect('conflict_cell: field id',
  pg_temp.srd('u_edit2','row_c',1,pg_temp.sv('T'),'{"{f_text}":"mine"}')->'conflicts'->0->>'field_id',pg_temp.fx('f_text')::text);
select pg_temp.expect('conflict_cell: time present',
  ((pg_temp.srd('u_edit2','row_c',1,pg_temp.sv('T'),'{"{f_text}":"mine"}')->'conflicts'->0->>'at') is not null)::text,'true');
select pg_temp.expect('conflict_cell: one clean cell + one conflicting cell saves nothing',
  pg_temp.msg(pg_temp.sr('u_edit2','row_c',1,pg_temp.sv('T'),'{"{f_text}":"mine","{f_num}":9}')),'erp: conflict');
select pg_temp.expect('conflict_cell: conflicts list only the conflicting field',
  jsonb_array_length(pg_temp.srd('u_edit2','row_c',1,pg_temp.sv('T'),'{"{f_text}":"mine","{f_num}":9}')->'conflicts')::text,'1');
select pg_temp.expect('conflict_cell: row unchanged (version, cells)',
  pg_temp.ver('row_c')||'/'||pg_temp.cell('row_c','f_text')||'/'||coalesce(pg_temp.cell('row_c','f_num'),'none'),'3/"a2"/none');
select pg_temp.expect('conflict_cell: retry with the fresh version works',
  pg_temp.msg(pg_temp.sr('u_edit2','row_c',3,pg_temp.sv('T'),'{"{f_text}":"mine"}')),'ok');
select pg_temp.expect('conflict_cell: u_edit saves another cell from the fresh version',
  pg_temp.msg(pg_temp.sr('u_edit','row_c',4,pg_temp.sv('T'),'{"{f_num}":2}')),'ok');
select pg_temp.expect('conflict_cell: a different cell is still fine from an old base',
  pg_temp.msg(pg_temp.sr('u_edit2','row_c',4,pg_temp.sv('T'),'{"{f_check}":true}')),'ok');

-- ================================================================ conflict_schema
select pg_temp.mk('row_s','u_edit','T','{"{f_sch}":"s"}');
select pg_temp.expect('conflict_schema: save at the current schema works',
  pg_temp.msg(pg_temp.sr('u_edit','row_s',1,pg_temp.sv('T'),'{"{f_sch}":"s1"}')),'ok');
create temp table sv0(v text);
insert into sv0 select pg_temp.sv('T');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fx('f_sch')));
select pg_temp.expect('conflict_schema: retired after the base schema version',
  pg_temp.srd('u_edit','row_s',2,(select v from sv0),'{"{f_sch}":"s2"}')->>'reason','schema');
select pg_temp.expect('conflict_schema: error is a conflict, empty list',
  pg_temp.srd('u_edit','row_s',2,(select v from sv0),'{"{f_sch}":"s2"}')->>'conflicts','[]');
select pg_temp.expect('conflict_schema: with the fresh schema version the field is retired',
  pg_temp.srd('u_edit','row_s',2,pg_temp.sv('T'),'{"{f_sch}":"s2"}')->>'reason','retired');
select pg_temp.expect('conflict_schema: other fields still save from the old schema version',
  pg_temp.msg(pg_temp.sr('u_edit','row_s',2,(select v from sv0),'{"{f_text}":"ok"}')),'ok');

-- ================================================================ no_op_save / idempotent_save / log_rows
select pg_temp.mk('row_n','u_edit','T','{"{f_text}":"same","{f_num}":1}');
select pg_temp.expect('no_op_save: same value',pg_temp.msg(pg_temp.sr('u_edit','row_n',1,pg_temp.sv('T'),'{"{f_text}":"same"}')),'ok');
select pg_temp.expect('no_op_save: padded same value, same number',
  pg_temp.msg(pg_temp.sr('u_edit','row_n',1,pg_temp.sv('T'),'{"{f_text}":" same ","{f_num}":1.001}')),'ok');
select pg_temp.expect('no_op_save: clearing an absent cell is a no-op',
  pg_temp.msg(pg_temp.sr('u_edit','row_n',1,pg_temp.sv('T'),'{"{f_long}":null}')),'ok');
select pg_temp.expect('no_op_save: version unchanged, no log row',pg_temp.ver('row_n')||'/'||pg_temp.nlog('row_n'),'1/1');
select pg_temp.expect('no_op_save: the returned row is current',
  (pg_temp.sr('u_edit','row_n',1,pg_temp.sv('T'),'{"{f_text}":"same"}')::jsonb)->>'version','1');
select pg_temp.mk('row_i','u_edit','T','{"{f_text}":"i"}');
select pg_temp.expect('idempotent_save: first call',
  (pg_temp.as_json('u_edit',format('select public.app_erp_save_row(%L,1,%s,%L::jsonb,%L)',pg_temp.fx('row_i'),pg_temp.sv('T'),
    pg_temp.sub('{"{f_text}":"i2"}'),'00000000-0000-0000-0000-0000000e0002')))->>'version','2');
select pg_temp.expect('idempotent_save: replay (same base, would conflict) returns the stored JSON',
  (pg_temp.as_json('u_edit',format('select public.app_erp_save_row(%L,1,%s,%L::jsonb,%L)',pg_temp.fx('row_i'),pg_temp.sv('T'),
    pg_temp.sub('{"{f_text}":"i2"}'),'00000000-0000-0000-0000-0000000e0002')))::text,
  (select result::text from public.erp_ops where client_op='00000000-0000-0000-0000-0000000e0002'));
select pg_temp.expect('idempotent_save: version +1 once, one cell entry',pg_temp.ver('row_i')||'/'||pg_temp.nlog('row_i'),'2/2');
select pg_temp.mk('row_l','u_edit','T','{"{f_text}":"1"}');
select pg_temp.expect('log_rows: three cells in one save',
  pg_temp.msg(pg_temp.sr('u_edit','row_l',1,pg_temp.sv('T'),'{"{f_text}":"2","{f_num}":5,"{f_check}":true}')),'ok');
select pg_temp.expect('log_rows: three entries, all at row_version 2',
  (select count(*)::text||'/'||min(row_version)||'/'||max(row_version) from public.erp_changes
    where row_id=pg_temp.fx('row_l') and op='update'),'3/2/2');
select pg_temp.expect('log_rows: old and new values',
  (select old::text||'>'||new::text from public.erp_changes where row_id=pg_temp.fx('row_l') and field_id=pg_temp.fx('f_text') and op='update'),'"1">"2"');
select pg_temp.expect('log_rows: absent old is a SQL null',
  (select (old is null)::text from public.erp_changes where row_id=pg_temp.fx('row_l') and field_id=pg_temp.fx('f_check')),'true');
select pg_temp.expect('log_rows: actor recorded',
  (select count(*)::text from public.erp_changes where row_id=pg_temp.fx('row_l') and actor=pg_temp.fx('u_edit')),'4');

-- ================================================================ delete
select pg_temp.mk('row_d','u_edit','T','{"{f_text}":"del"}');
select pg_temp.mk('row_d2','u_edit','T','{"{f_text}":"del2"}');
select pg_temp.expect('delete: more than 500 ids refused',
  pg_temp.det('u_edit','select public.app_erp_delete_rows(array(select gen_random_uuid() from generate_series(1,501)))')->>'reason','bad_value');
select pg_temp.expect('delete: u_view is forbidden',
  pg_temp.as_scalar('u_view',format('select public.app_erp_delete_rows(array[%L]::uuid[])::text',pg_temp.fx('row_d'))),'ERROR 42501 erp: forbidden');
select pg_temp.expect('delete: two rows by u_edit',
  pg_temp.as_scalar('u_edit',format('select public.app_erp_delete_rows(array[%L,%L]::uuid[])::text',pg_temp.fx('row_d'),pg_temp.fx('row_d2'))),'2');
select pg_temp.expect('delete: soft - rows kept, stamped',
  (select count(*)::text from public.erp_rows where id in (pg_temp.fx('row_d'),pg_temp.fx('row_d2')) and deleted_at is not null and deleted_by=pg_temp.fx('u_edit') and version=2),'2');
select pg_temp.expect('delete: log entry per row',
  (select count(*)::text||'/'||min(row_version) from public.erp_changes where op='delete' and row_id in (pg_temp.fx('row_d'),pg_temp.fx('row_d2'))),'2/2');
select pg_temp.expect('delete: a later save is not found',
  pg_temp.msg(pg_temp.sr('u_edit','row_d',2,pg_temp.sv('T'),'{"{f_text}":"x"}')),'erp: not found');
select pg_temp.expect('delete: deleting again is not found',
  pg_temp.msg(pg_temp.as_scalar('u_edit',format('select public.app_erp_delete_rows(array[%L]::uuid[])::text',pg_temp.fx('row_d')))),'erp: not found');
select pg_temp.expect('delete: unknown id is not found',
  pg_temp.msg(pg_temp.as_scalar('u_edit','select public.app_erp_delete_rows(array[''00000000-0000-0000-0000-00000000dead'']::uuid[])::text')),'erp: not found');
insert into sl_fx select 'row_t2',(pg_temp.as_json('admin',format('select public.app_erp_create_row(%L,null,%L::jsonb)',pg_temp.fx('T2'),'{}'))->>'id')::uuid;
select pg_temp.expect('delete: row of a table without access is forbidden',
  pg_temp.as_scalar('u_edit',format('select public.app_erp_delete_rows(array[%L]::uuid[])::text',pg_temp.fx('row_t2'))),'ERROR 42501 erp: forbidden');
select pg_temp.expect('delete: rows of two tables are forbidden even for the admin',
  pg_temp.as_scalar('admin',format('select public.app_erp_delete_rows(array[%L,%L]::uuid[])::text',pg_temp.fx('row_t2'),pg_temp.fx('row_n'))),'ERROR 42501 erp: forbidden');
select pg_temp.expect('delete: refusals deleted nothing',
  (select count(*)::text from public.erp_rows where id in (pg_temp.fx('row_t2'),pg_temp.fx('row_n')) and deleted_at is not null),'0');
select pg_temp.expect('delete: empty list is 0',pg_temp.as_scalar('u_edit','select public.app_erp_delete_rows(array[]::uuid[])::text'),'0');
select pg_temp.expect('delete: replay with client_op does not delete twice',
  pg_temp.as_scalar('u_edit',format('select public.app_erp_delete_rows(array[%L]::uuid[],%L)::text',pg_temp.fx('row_i'),'00000000-0000-0000-0000-0000000e0003')),'1');
select pg_temp.expect('delete: replay result',
  pg_temp.as_scalar('u_edit',format('select public.app_erp_delete_rows(array[%L]::uuid[],%L)::text',pg_temp.fx('row_i'),'00000000-0000-0000-0000-0000000e0003')),'1');

-- ================================================================ today_rate
select pg_temp.mk('row_r1','u_edit','T','{"{f_cur}":{"c":"{cur_f}","r":null}}');
select pg_temp.mk('row_r2','u_edit','T','{"{f_cur}":{"c":"{cur_a}","r":null}}');
select pg_temp.mk('row_r3','u_edit','T','{"{f_text}":"nocur"}');
select pg_temp.expect('today_rate: copies the general rate',
  (pg_temp.as_json('u_edit',format('select public.app_erp_use_today_rate(%L,%L,1)',pg_temp.fx('row_r1'),pg_temp.fx('f_cur')))->'cells'
     ->(pg_temp.fx('f_cur')::text))->>'r','1050000');
select pg_temp.expect('today_rate: cell keeps the entry',(pg_temp.cell('row_r1','f_cur')::jsonb)->>'c',pg_temp.fx('cur_f')::text);
select pg_temp.expect('today_rate: version 2, change logged with new r',
  pg_temp.ver('row_r1')||'/'||(select (new->>'r')||'/'||row_version from public.erp_changes where row_id=pg_temp.fx('row_r1') and op='update'),'2/1050000/2');
select pg_temp.expect('today_rate: entry without a rate',
  pg_temp.det('u_edit',format('select public.app_erp_use_today_rate(%L,%L,1)',pg_temp.fx('row_r2'),pg_temp.fx('f_cur')))->>'reason','bad_currency');
select pg_temp.expect('today_rate: empty currency cell',
  pg_temp.det('u_edit',format('select public.app_erp_use_today_rate(%L,%L,1)',pg_temp.fx('row_r3'),pg_temp.fx('f_cur')))->>'reason','bad_currency');
select pg_temp.expect('today_rate: not a currency field',
  pg_temp.det('u_edit',format('select public.app_erp_use_today_rate(%L,%L,1)',pg_temp.fx('row_r1'),pg_temp.fx('f_text')))->>'reason','bad_currency');
select pg_temp.expect('today_rate: stale base version conflicts',
  pg_temp.msg(pg_temp.as_scalar('u_edit2',format('select public.app_erp_use_today_rate(%L,%L,1)::text',pg_temp.fx('row_r1'),pg_temp.fx('f_cur')))),'erp: conflict');
select pg_temp.expect('today_rate: u_view is forbidden',
  pg_temp.msg(pg_temp.as_scalar('u_view',format('select public.app_erp_use_today_rate(%L,%L,2)::text',pg_temp.fx('row_r1'),pg_temp.fx('f_cur')))),'erp: forbidden');

-- ================================================================ forbidden_rows
select pg_temp.expect('forbidden_rows: u_view create',pg_temp.cr('u_view','T','{"{f_text}":"x"}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('forbidden_rows: u_none create',pg_temp.cr('u_none','T','{"{f_text}":"x"}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('forbidden_rows: test account create',pg_temp.cr('u_test','T','{"{f_text}":"x"}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('forbidden_rows: u_edit create in a table without access',pg_temp.cr('u_edit','T2','{}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('forbidden_rows: u_view save',pg_temp.sr('u_view','row_c',4,pg_temp.sv('T'),'{"{f_text}":"x"}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('forbidden_rows: u_none save',pg_temp.sr('u_none','row_c',4,pg_temp.sv('T'),'{"{f_text}":"x"}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('forbidden_rows: u_edit save in a table without access',pg_temp.sr('u_edit','row_t2',1,pg_temp.sv('T2'),'{}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('forbidden_rows: nothing written by the refusals',
  (select count(*)::text from public.erp_changes where actor in (pg_temp.fx('u_view'),pg_temp.fx('u_none'),pg_temp.fx('u_test'))),'0');

-- ================================================================ retired_module_closed
select pg_temp.expect('retired_module_closed: before, u_edit creates',pg_temp.msg(pg_temp.cr('u_edit','T','{"{f_text}":"before"}')),'ok');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_module(%L,true)::text',pg_temp.fx('M')));
select pg_temp.expect('retired_module_closed: u_edit cannot view',pg_temp.can('u_edit','T','view'),'false');
select pg_temp.expect('retired_module_closed: u_edit cannot create a row',pg_temp.cr('u_edit','T','{"{f_text}":"during"}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('retired_module_closed: u_edit cannot save a row',
  pg_temp.sr('u_edit','row_c',5,pg_temp.sv('T'),'{"{f_text}":"during"}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('retired_module_closed: the admin still passes erp_can',pg_temp.can('admin','T','edit'),'true');
select pg_temp.expect('retired_module_closed: but writes on it are refused as retired',pg_temp.crd('admin','T','{}')->>'reason','retired');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_module(%L,false)::text',pg_temp.fx('M')));
select pg_temp.expect('retired_module_closed: restored, u_edit creates again',pg_temp.msg(pg_temp.cr('u_edit','T','{"{f_text}":"after"}')),'ok');

-- ================================================================ no_hr_writes
select pg_temp.expect('no_hr_writes: HR table counters unchanged by every ERP call',
  (select count(*)::text from pg_stat_xact_user_tables s join hr_snap h using(relname)
    where s.n_tup_ins+s.n_tup_upd+s.n_tup_del<>h.n),'0');
select pg_temp.expect('no_hr_writes: snapshot covered tables',(select (count(*)>4)::text from hr_snap),'true');

-- ================================================================ test_account_beats_admin (after no_hr_writes: it writes user_roles)
insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'test-emp');
select pg_temp.expect('test_account_beats_admin: admin with test-emp cannot create rows',
  pg_temp.as_scalar('admin',format('select public.app_erp_create_row(%L)::text',pg_temp.fx('T'))),'ERROR 42501 erp: forbidden');

-- ================================================================ view_as_readonly (goes last)
set local transaction_read_only = on;
select pg_temp.expect('view_as_readonly: save_row fails read-only',
  left(pg_temp.sr('u_edit','row_c',5,pg_temp.sv('T'),'{"{f_text}":"ro"}'),11),'ERROR 25006');
select pg_temp.expect('view_as_readonly: create_row fails read-only',
  left(pg_temp.cr('u_edit','T','{"{f_text}":"ro"}'),11),'ERROR 25006');

rollback;
