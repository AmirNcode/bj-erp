-- ERP tables engine (FR-102) Task 3: readers - bootstrap, table, rows query (filters, sort, search, paging),
-- Rial value, row, history, people, access, grid prefs, idempotency bound to the actor, View as read-only.
-- Run ONLY in a disposable database clone (migrations 20261201100000..100002 applied), as supabase_admin.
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


-- auto_no list (csv, in result order) of app_erp_rows as p_user; 'none' when empty; 'ERROR …' on failure
create function pg_temp.pq(p_user text,p_table text,p_q text) returns text language sql as $$
  select pg_temp.as_scalar(p_user,format($f$select coalesce((select string_agg(e->>'auto_no',',' order by o)
    from jsonb_array_elements(public.app_erp_rows(%L,%L::jsonb)->'rows') with ordinality t(e,o)),'none')$f$,
    pg_temp.fx(p_table),pg_temp.sub(p_q)));
$$;
-- error reason of app_erp_rows as p_user
create function pg_temp.pr(p_user text,p_table text,p_q text) returns text language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx(p_table),pg_temp.sub(p_q)))->>'reason';
$$;
-- one filter condition
create function pg_temp.fc(p_field text,p_op text,p_val text default null) returns text language sql as $$
  select format('{"filter":{"mode":"and","conds":[{"field":"{%s}","op":"%s"%s}]}}',p_field,p_op,
    case when p_val is null then '' else ',"value":'||p_val end);
$$;
create function pg_temp.sk(p_field text,p_dir text) returns text language sql as $$
  select format('{"sort":[{"field":"{%s}","dir":"%s"}]}',p_field,p_dir);
$$;
create function pg_temp.page(p_user text,p_table text,p_q text) returns jsonb language sql as $$
  select pg_temp.as_json(p_user,format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx(p_table),pg_temp.sub(p_q)));
$$;
create function pg_temp.has(p_json jsonb,p_key text,p_id text) returns text language sql as $$
  select count(*)::text from jsonb_array_elements(p_json->p_key) e where e->>'id'=pg_temp.fx(p_id)::text;
$$;

do $$
declare v_c uuid:=gen_random_uuid(); v_o uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP query fixture');
  insert into public.companies(id,name) values(v_o,'ERP query other company');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','EQ');
  for who in select * from (values
    ('admin','9990301001'),('u_view','9990301002'),('u_edit','9990301003'),('u_edit2','9990301004'),
    ('u_none','9990301005'),('u_off','9990301006'),('u_test','9990301007'),('u_other','9990301008')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),case when who.k='u_other' then v_o else v_c end,v_d,who.code,who.code,
        case when who.k='u_other' then 'Other company person' else 'Fixture '||who.k end,false,who.k<>'u_off');
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.user_roles(user_id,role) values(pg_temp.fx('u_test'),'test-emp');
  insert into public.roles(company_id,kind,name) values(v_c,'custom','QView') returning id into v_role;
  insert into sl_fx values('r_view',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_view'),v_role);
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_test'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','QEdit') returning id into v_role;
  insert into sl_fx values('r_edit',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_edit'),v_role);
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_edit2'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','QNone') returning id into v_role;
  insert into sl_fx values('r_none',v_role);
  insert into public.role_permissions values(v_role,'calendar','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_none'),v_role);
end $$;

-- ---------------------------------------------------------------- modules, tables, access, currencies, fields
insert into sl_fx select 'M',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"پرسش","name_en":"Query"}')$q$)->>'id')::uuid;
insert into sl_fx select 'M2',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"قدیمی","name_en":"Old module"}')$q$)->>'id')::uuid;
insert into sl_fx select 'T',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"جدول","name_en":"T"}')$q$,pg_temp.fx('M')))->>'id')::uuid;
insert into sl_fx select 'T2',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"جدول۲","name_en":"T2"}')$q$,pg_temp.fx('M')))->>'id')::uuid;
insert into sl_fx select 'T3',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"بازنشسته","name_en":"T3"}')$q$,pg_temp.fx('M')))->>'id')::uuid;
insert into sl_fx select 'T4',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"درماژول","name_en":"T4"}')$q$,pg_temp.fx('M2')))->>'id')::uuid;
insert into sl_fx select 'TA',(pg_temp.as_json('admin',
  format($q$select public.app_erp_save_table('{"module_id":"%s","name_fa":"دیگر","name_en":"TA"}')$q$,pg_temp.fx('M')))->>'id')::uuid;
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T'),
  format('[{"role_id":"%s","level":"view"},{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_view'),pg_temp.fx('r_edit'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T3'),
  format('[{"role_id":"%s","level":"view"}]',pg_temp.fx('r_view'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T4'),
  format('[{"role_id":"%s","level":"view"}]',pg_temp.fx('r_view'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,true)::text',pg_temp.fx('T3')));
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_module(%L,true)::text',pg_temp.fx('M2')));
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000d0001","iso_code":"EUR","name_fa":"یورو آزاد","decimals":2,"general_rate":1050000}'));
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000d0002","iso_code":"EUR","name_fa":"یورو توافقی","decimals":2}'));
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000d0003","iso_code":"OLD","name_fa":"قدیمی","decimals":0,"general_rate":5}'));
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000d0004","iso_code":"ZZZ","name_fa":"بی‌نرخ","decimals":0}'));
insert into sl_fx values('cur_f','00000000-0000-0000-0000-0000000d0001'),('cur_a','00000000-0000-0000-0000-0000000d0002'),
  ('cur_old','00000000-0000-0000-0000-0000000d0003'),('cur_z','00000000-0000-0000-0000-0000000d0004');
select pg_temp.as_scalar('admin','select public.app_erp_retire_currency(''00000000-0000-0000-0000-0000000d0003'',false)::text');
select pg_temp.mkf('f_text','T','{"table_id":"%T","type":"text","name_fa":"f_text","name_en":"f_text"}');
select pg_temp.mkf('f_num','T','{"table_id":"%T","type":"number","name_fa":"f_num","name_en":"f_num","config":{"decimals":2}}');
select pg_temp.mkf('f_cur','T','{"table_id":"%T","type":"currency","name_fa":"f_cur","name_en":"f_cur"}');
select pg_temp.mkf('f_money','T','{"table_id":"%T","type":"money","name_fa":"f_money","name_en":"f_money","config":{"currency_field_id":"{f_cur}","show_rial":true}}');
select pg_temp.mkf('f_date','T','{"table_id":"%T","type":"date","name_fa":"f_date","name_en":"f_date"}');
select pg_temp.mkf('f_single','T','{"table_id":"%T","type":"single_select","name_fa":"f_single","name_en":"f_single","config":{"options":[{"id":"x","name_fa":"قرمز"},{"id":"y","name_fa":"سبز","name_en":"Green"}]}}');
select pg_temp.mkf('f_multi','T','{"table_id":"%T","type":"multi_select","name_fa":"f_multi","name_en":"f_multi","config":{"options":[{"id":"x","name_fa":"Alpha"},{"id":"y","name_fa":"Beta"}]}}');
select pg_temp.mkf('f_check','T','{"table_id":"%T","type":"checkbox","name_fa":"f_check","name_en":"f_check"}');
select pg_temp.mkf('f_person','T','{"table_id":"%T","type":"person","name_fa":"f_person","name_en":"f_person"}');
select pg_temp.mkf('f_auto','T','{"table_id":"%T","type":"auto_number","name_fa":"f_auto","name_en":"f_auto"}');
select pg_temp.mkf('f_gone','T','{"table_id":"%T","type":"text","name_fa":"f_gone","name_en":"f_gone"}');
select pg_temp.mkf('f_ta_text','TA','{"table_id":"%T","type":"text","name_fa":"f_ta_text","name_en":"f_ta_text"}');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fx('f_gone')));

-- six rows (auto_no 1..6)
select pg_temp.mk('row_1','admin','T','{"{f_text}":"آلفا","{f_num}":1,"{f_cur}":{"c":"{cur_f}","r":null},"{f_money}":100,"{f_date}":"2026-01-10","{f_single}":"x","{f_multi}":["x"],"{f_check}":true,"{f_person}":"{u_view}"}');
select pg_temp.mk('row_2','admin','T','{"{f_text}":"100%","{f_num}":2.5,"{f_cur}":{"c":"{cur_a}","r":1000.5},"{f_money}":2,"{f_date}":"2026-02-10","{f_single}":"y","{f_multi}":["x","y"],"{f_person}":"{u_edit}"}');
select pg_temp.mk('row_3','admin','T','{"{f_text}":"a_b","{f_num}":10,"{f_cur}":{"c":"{cur_a}","r":null},"{f_money}":5,"{f_date}":"2026-03-10","{f_single}":"x","{f_multi}":["y"]}');
select pg_temp.mk('row_4','admin','T','{"{f_text}":"a''b","{f_num}":-3,"{f_date}":"2026-04-10","{f_check}":true}');
select pg_temp.mk('row_5','admin','T','{"{f_text}":"c\\d","{f_num}":7,"{f_date}":"2026-05-10"}');
select pg_temp.mk('row_6','admin','T','{"{f_text}":"بتا"}');
select pg_temp.mk('row_t2','admin','T2','{}');

-- ================================================================ bootstrap_lists
create temp table bt(k text primary key,j jsonb);
insert into bt select 'view',pg_temp.as_json('u_view','select public.app_erp_bootstrap()');
insert into bt select 'admin',pg_temp.as_json('admin','select public.app_erp_bootstrap()');
select pg_temp.expect('bootstrap_lists: u_view sees T',pg_temp.has((select j from bt where k='view'),'tables','T'),'1');
select pg_temp.expect('bootstrap_lists: u_view does not see T2 (no access row)',pg_temp.has((select j from bt where k='view'),'tables','T2'),'0');
select pg_temp.expect('bootstrap_lists: u_view does not see retired T3',pg_temp.has((select j from bt where k='view'),'tables','T3'),'0');
select pg_temp.expect('bootstrap_lists: u_view does not see T4 of a retired module',pg_temp.has((select j from bt where k='view'),'tables','T4'),'0');
select pg_temp.expect('bootstrap_lists: u_view sees module M',pg_temp.has((select j from bt where k='view'),'modules','M'),'1');
select pg_temp.expect('bootstrap_lists: u_view does not see retired module M2',pg_temp.has((select j from bt where k='view'),'modules','M2'),'0');
select pg_temp.expect('bootstrap_lists: u_view access on T is view',
  (select e->>'access' from bt, jsonb_array_elements(j->'tables') e where k='view' and e->>'id'=pg_temp.fx('T')::text),'view');
select pg_temp.expect('bootstrap_lists: caps.build false for u_view',(select j->'caps'->>'build' from bt where k='view'),'false');
select pg_temp.expect('bootstrap_lists: me is the caller',(select j->>'me' from bt where k='view'),pg_temp.fx('u_view')::text);
select pg_temp.expect('bootstrap_lists: admin sees T2, T3, T4',
  pg_temp.has((select j from bt where k='admin'),'tables','T2')||pg_temp.has((select j from bt where k='admin'),'tables','T3')||pg_temp.has((select j from bt where k='admin'),'tables','T4'),'111');
select pg_temp.expect('bootstrap_lists: admin sees retired T3 flagged',
  (select e->>'retired' from bt, jsonb_array_elements(j->'tables') e where k='admin' and e->>'id'=pg_temp.fx('T3')::text),'true');
select pg_temp.expect('bootstrap_lists: admin sees retired module M2',pg_temp.has((select j from bt where k='admin'),'modules','M2'),'1');
select pg_temp.expect('bootstrap_lists: admin access edit, build true',
  (select (j->'caps'->>'build')||'/'||(e->>'access') from bt, jsonb_array_elements(j->'tables') e where k='admin' and e->>'id'=pg_temp.fx('T')::text),'true/edit');
select pg_temp.expect('bootstrap_lists: currencies include the retired OLD',
  (select count(*)::text from bt, jsonb_array_elements(j->'currencies') e where k='view' and e->>'iso_code'='OLD' and e->>'active'='false'),'1');
select pg_temp.expect('bootstrap_lists: currency rate_updated_by_name',
  (select e->>'rate_updated_by_name' from bt, jsonb_array_elements(j->'currencies') e where k='view' and e->>'id'=pg_temp.fx('cur_f')::text),'Fixture admin');
select pg_temp.expect('bootstrap_lists: u_none forbidden',pg_temp.as_scalar('u_none','select public.app_erp_bootstrap()::text'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('bootstrap_lists: test account forbidden',pg_temp.as_scalar('u_test','select public.app_erp_bootstrap()::text'),'ERROR 42501 erp: forbidden');

-- ================================================================ table_retired_fields
create temp table tb(k text primary key,j jsonb);
insert into tb select 'view',pg_temp.as_json('u_view',format('select public.app_erp_table(%L)',pg_temp.fx('T')));
insert into tb select 'admin',pg_temp.as_json('admin',format('select public.app_erp_table(%L)',pg_temp.fx('T')));
select pg_temp.expect('table_retired_fields: retired field is a 5-key stub for u_view',
  (select (select count(*) from jsonb_object_keys(e))::text||'/'||(e->>'active') from tb, jsonb_array_elements(j->'fields') e
    where k='view' and e->>'id'=pg_temp.fx('f_gone')::text),'5/false');
select pg_temp.expect('table_retired_fields: stub holds the type',
  (select e->>'type' from tb, jsonb_array_elements(j->'fields') e where k='view' and e->>'id'=pg_temp.fx('f_gone')::text),'text');
select pg_temp.expect('table_retired_fields: admin gets it in full',
  (select (e ? 'config')::text||'/'||(e->>'active') from tb, jsonb_array_elements(j->'fields') e
    where k='admin' and e->>'id'=pg_temp.fx('f_gone')::text),'true/false');
select pg_temp.expect('table_retired_fields: active field is full for u_view',
  (select (e ? 'config')::text from tb, jsonb_array_elements(j->'fields') e where k='view' and e->>'id'=pg_temp.fx('f_text')::text),'true');
select pg_temp.expect('table_retired_fields: fields ordered by position (primary first)',
  (select j->'fields'->0->>'id' from tb where k='view'),(select primary_field_id::text from public.erp_tables where id=pg_temp.fx('T')));
select pg_temp.expect('table_retired_fields: default prefs',(select (j->'prefs')::text from tb where k='view'),
  '{"sort": [], "shown": [], "filter": {"mode": "and", "conds": []}, "hidden": [], "widths": {}}');
select pg_temp.expect('table_retired_fields: build flag',(select (j->>'build')||'/'||(j->>'access') from tb where k='view'),'false/view');
select pg_temp.expect('table_retired_fields: T2 forbidden for u_view',
  pg_temp.as_scalar('u_view',format('select public.app_erp_table(%L)::text',pg_temp.fx('T2'))),'ERROR 42501 erp: forbidden');

-- ================================================================ filters (auto_no of the matching rows)
select pg_temp.expect('filter_text: no filter returns all six',pg_temp.pq('u_view','T','{}'),'1,2,3,4,5,6');
select pg_temp.expect('filter_text: contains %',pg_temp.pq('u_view','T',pg_temp.fc('f_text','contains','"%"')),'2');
select pg_temp.expect('filter_text: contains _',pg_temp.pq('u_view','T',pg_temp.fc('f_text','contains','"_"')),'3');
select pg_temp.expect('filter_text: contains a quote',pg_temp.pq('u_view','T',pg_temp.fc('f_text','contains','"''"')),'4');
select pg_temp.expect('filter_text: contains a backslash',pg_temp.pq('u_view','T',pg_temp.fc('f_text','contains','"\\"')),'5');
select pg_temp.expect('filter_text: contains is case-folded and literal',pg_temp.pq('u_view','T',pg_temp.fc('f_text','contains','"A_B"')),'3');
select pg_temp.expect('filter_text: contains Persian',pg_temp.pq('u_view','T',pg_temp.fc('f_text','contains','"لف"')),'1');
select pg_temp.expect('filter_text: is',pg_temp.pq('u_view','T',pg_temp.fc('f_text','is','"100%"')),'2');
select pg_temp.expect('filter_text: is_not',pg_temp.pq('u_view','T',pg_temp.fc('f_text','is_not','"100%"')),'1,3,4,5,6');
select pg_temp.expect('filter_text: not_contains %',pg_temp.pq('u_view','T',pg_temp.fc('f_text','not_contains','"%"')),'1,3,4,5,6');
select pg_temp.expect('filter_text: injection text matches nothing, no error',
  pg_temp.pq('u_view','T',pg_temp.fc('f_text','contains','"''); drop table public.erp_rows; --"')),'none');
select pg_temp.expect('query_literal: % does not act as a wildcard',pg_temp.pq('u_view','T',pg_temp.fc('f_text','contains','"a%b"')),'none');
select pg_temp.expect('query_literal: _ does not act as a wildcard',pg_temp.pq('u_view','T',pg_temp.fc('f_text','contains','"a_"')),'3');
select pg_temp.expect('query_literal: the table survived',(select count(*)::text from public.erp_rows where table_id=pg_temp.fx('T')),'6');
select pg_temp.expect('filter_number: gt 2.5',pg_temp.pq('u_view','T',pg_temp.fc('f_num','gt','2.5')),'3,5');
select pg_temp.expect('filter_number: lte 1',pg_temp.pq('u_view','T',pg_temp.fc('f_num','lte','1')),'1,4');
select pg_temp.expect('filter_number: eq 2.5',pg_temp.pq('u_view','T',pg_temp.fc('f_num','eq','2.5')),'2');
select pg_temp.expect('filter_number: ne 2.5 leaves out empty',pg_temp.pq('u_view','T',pg_temp.fc('f_num','ne','2.5')),'1,3,4,5');
select pg_temp.expect('filter_number: money gt 4',pg_temp.pq('u_view','T',pg_temp.fc('f_money','gt','4')),'1,3');
select pg_temp.expect('filter_number: auto_number gte 5',pg_temp.pq('u_view','T',pg_temp.fc('f_auto','gte','5')),'5,6');
select pg_temp.expect('filter_number: auto_number eq 2',pg_temp.pq('u_view','T',pg_temp.fc('f_auto','eq','2')),'2');
select pg_temp.expect('filter_date: is',pg_temp.pq('u_view','T',pg_temp.fc('f_date','is','"2026-02-10"')),'2');
select pg_temp.expect('filter_date: before',pg_temp.pq('u_view','T',pg_temp.fc('f_date','before','"2026-03-10"')),'1,2');
select pg_temp.expect('filter_date: after',pg_temp.pq('u_view','T',pg_temp.fc('f_date','after','"2026-03-10"')),'4,5');
select pg_temp.expect('filter_date: on_or_before',pg_temp.pq('u_view','T',pg_temp.fc('f_date','on_or_before','"2026-03-10"')),'1,2,3');
select pg_temp.expect('filter_date: on_or_after',pg_temp.pq('u_view','T',pg_temp.fc('f_date','on_or_after','"2026-03-10"')),'3,4,5');
select pg_temp.expect('filter_single: any_of x',pg_temp.pq('u_view','T',pg_temp.fc('f_single','any_of','["x"]')),'1,3');
select pg_temp.expect('filter_single: any_of x,y',pg_temp.pq('u_view','T',pg_temp.fc('f_single','any_of','["x","y"]')),'1,2,3');
select pg_temp.expect('filter_single: none_of x includes empty',pg_temp.pq('u_view','T',pg_temp.fc('f_single','none_of','["x"]')),'2,4,5,6');
select pg_temp.expect('filter_multi: any_of y',pg_temp.pq('u_view','T',pg_temp.fc('f_multi','any_of','["y"]')),'2,3');
select pg_temp.expect('filter_multi: all_of x,y',pg_temp.pq('u_view','T',pg_temp.fc('f_multi','all_of','["x","y"]')),'2');
select pg_temp.expect('filter_multi: none_of x',pg_temp.pq('u_view','T',pg_temp.fc('f_multi','none_of','["x"]')),'3,4,5,6');
select pg_temp.expect('filter_checkbox: checked',pg_temp.pq('u_view','T',pg_temp.fc('f_check','checked')),'1,4');
select pg_temp.expect('filter_checkbox: not_checked',pg_temp.pq('u_view','T',pg_temp.fc('f_check','not_checked')),'2,3,5,6');
select pg_temp.expect('filter_person_me: u_view is row 1',pg_temp.pq('u_view','T',pg_temp.fc('f_person','me')),'1');
select pg_temp.expect('filter_person_me: u_edit is row 2',pg_temp.pq('u_edit','T',pg_temp.fc('f_person','me')),'2');
select pg_temp.expect('filter_person_me: any_of u_view',pg_temp.pq('u_view','T',pg_temp.fc('f_person','any_of','["{u_view}"]')),'1');
select pg_temp.expect('filter_person_me: none_of u_view includes empty',pg_temp.pq('u_view','T',pg_temp.fc('f_person','none_of','["{u_view}"]')),'2,3,4,5,6');
select pg_temp.expect('filter_currency: any_of cur_a',pg_temp.pq('u_view','T',pg_temp.fc('f_cur','any_of','["{cur_a}"]')),'2,3');
select pg_temp.expect('filter_currency: any_of cur_f',pg_temp.pq('u_view','T',pg_temp.fc('f_cur','any_of','["{cur_f}"]')),'1');
select pg_temp.expect('filter_currency: empty',pg_temp.pq('u_view','T',pg_temp.fc('f_cur','empty')),'4,5,6');
select pg_temp.expect('filter_empty: number empty',pg_temp.pq('u_view','T',pg_temp.fc('f_num','empty')),'6');
select pg_temp.expect('filter_empty: number not_empty',pg_temp.pq('u_view','T',pg_temp.fc('f_num','not_empty')),'1,2,3,4,5');
select pg_temp.expect('filter_empty: date empty',pg_temp.pq('u_view','T',pg_temp.fc('f_date','empty')),'6');
select pg_temp.expect('filter_empty: single empty',pg_temp.pq('u_view','T',pg_temp.fc('f_single','empty')),'4,5,6');
select pg_temp.expect('filter_empty: multi empty',pg_temp.pq('u_view','T',pg_temp.fc('f_multi','empty')),'4,5,6');
select pg_temp.expect('filter_empty: person empty',pg_temp.pq('u_view','T',pg_temp.fc('f_person','empty')),'3,4,5,6');
select pg_temp.expect('filter_or: text is 100% or number 7',pg_temp.pq('u_view','T',
  format('{"filter":{"mode":"or","conds":[{"field":"{f_text}","op":"is","value":"100%%"},{"field":"{f_num}","op":"eq","value":7}]}}')),'2,5');
select pg_temp.expect('filter_or: and mode intersects',pg_temp.pq('u_view','T',
  '{"filter":{"mode":"and","conds":[{"field":"{f_num}","op":"gt","value":0},{"field":"{f_check}","op":"checked"}]}}'),'1');

-- ================================================================ query_reject
select pg_temp.expect('query_reject: field of another table',pg_temp.pr('u_view','T',pg_temp.fc('f_ta_text','is','"x"')),'bad_query');
select pg_temp.expect('query_reject: retired field',pg_temp.pr('u_view','T',pg_temp.fc('f_gone','is','"x"')),'bad_query');
select pg_temp.expect('query_reject: retired field in sort',pg_temp.pr('u_view','T',pg_temp.sk('f_gone','asc')),'bad_query');
select pg_temp.expect('query_reject: gt on a list',pg_temp.pr('u_view','T',pg_temp.fc('f_single','gt','"x"')),'bad_query');
select pg_temp.expect('query_reject: contains on a number',pg_temp.pr('u_view','T',pg_temp.fc('f_num','contains','"1"')),'bad_query');
select pg_temp.expect('query_reject: unknown op',pg_temp.pr('u_view','T',pg_temp.fc('f_text','regex','"x"')),'bad_query');
select pg_temp.expect('query_reject: op with injected SQL',pg_temp.pr('u_view','T',pg_temp.fc('f_text','empty) or (1=1','null')),'bad_query');
select pg_temp.expect('query_reject: malformed field uuid',
  pg_temp.pr('u_view','T','{"filter":{"mode":"and","conds":[{"field":"x'' or 1=1 --","op":"empty"}]}}'),'bad_query');
select pg_temp.expect('query_reject: field not a string',
  pg_temp.pr('u_view','T','{"filter":{"mode":"and","conds":[{"field":5,"op":"empty"}]}}'),'bad_query');
select pg_temp.expect('query_reject: any_of with a number value',pg_temp.pr('u_view','T',pg_temp.fc('f_single','any_of','5')),'bad_query');
select pg_temp.expect('query_reject: any_of with a number element',pg_temp.pr('u_view','T',pg_temp.fc('f_single','any_of','[5]')),'bad_query');
select pg_temp.expect('query_reject: any_of with an empty list',pg_temp.pr('u_view','T',pg_temp.fc('f_single','any_of','[]')),'bad_query');
select pg_temp.expect('query_reject: text op with a number value',pg_temp.pr('u_view','T',pg_temp.fc('f_text','is','5')),'bad_query');
select pg_temp.expect('query_reject: number op with a string value',pg_temp.pr('u_view','T',pg_temp.fc('f_num','eq','"5"')),'bad_query');
select pg_temp.expect('query_reject: number op without a value',pg_temp.pr('u_view','T',pg_temp.fc('f_num','eq')),'bad_query');
select pg_temp.expect('query_reject: date not a date',pg_temp.pr('u_view','T',pg_temp.fc('f_date','is','"tomorrow"')),'bad_query');
select pg_temp.expect('query_reject: date 2026-02-30',pg_temp.pr('u_view','T',pg_temp.fc('f_date','is','"2026-02-30"')),'bad_query');
select pg_temp.expect('query_reject: empty op on auto_number',pg_temp.pr('u_view','T',pg_temp.fc('f_auto','empty')),'bad_query');
select pg_temp.expect('query_reject: bad mode',pg_temp.pr('u_view','T','{"filter":{"mode":"xor","conds":[]}}'),'bad_query');
select pg_temp.expect('query_reject: 21 conditions',pg_temp.pr('u_view','T',
  (select jsonb_build_object('filter',jsonb_build_object('mode','and','conds',jsonb_agg(
     jsonb_build_object('field',pg_temp.fx('f_num'),'op','not_empty'))))::text from generate_series(1,21))),'bad_query');
select pg_temp.expect('query_reject: 20 conditions pass',pg_temp.pr('u_view','T',
  (select jsonb_build_object('filter',jsonb_build_object('mode','and','conds',jsonb_agg(
     jsonb_build_object('field',pg_temp.fx('f_num'),'op','not_empty'))))::text from generate_series(1,20))),null);
select pg_temp.expect('query_reject: limit 101',pg_temp.pr('u_view','T','{"limit":101}'),'bad_query');
select pg_temp.expect('query_reject: limit 0',pg_temp.pr('u_view','T','{"limit":0}'),'bad_query');
select pg_temp.expect('query_reject: limit 1.5',pg_temp.pr('u_view','T','{"limit":1.5}'),'bad_query');
select pg_temp.expect('query_reject: limit a string',pg_temp.pr('u_view','T','{"limit":"5"}'),'bad_query');
select pg_temp.expect('query_reject: offset -1',pg_temp.pr('u_view','T','{"offset":-1}'),'bad_query');
select pg_temp.expect('query_reject: 4 sort keys',pg_temp.pr('u_view','T',
  '{"sort":[{"field":"{f_num}","dir":"asc"},{"field":"{f_num}","dir":"asc"},{"field":"{f_num}","dir":"asc"},{"field":"{f_num}","dir":"asc"}]}'),'bad_query');
select pg_temp.expect('query_reject: dir up',pg_temp.pr('u_view','T',pg_temp.sk('f_num','up')),'bad_query');
select pg_temp.expect('query_reject: dir with injected SQL',pg_temp.pr('u_view','T',pg_temp.sk('f_num','asc; drop table x')),'bad_query');
select pg_temp.expect('query_reject: search over 200 chars',pg_temp.pr('u_view','T',format('{"search":"%s"}',repeat('a',201))),'bad_query');
select pg_temp.expect('query_reject: search not a string',pg_temp.pr('u_view','T','{"search":5}'),'bad_query');
select pg_temp.expect('query_reject: query not an object',pg_temp.pr('u_view','T','[]'),'bad_query');
select pg_temp.expect('query_reject: it is erp: invalid input / 22023',
  pg_temp.as_scalar('u_view',format('select public.app_erp_rows(%L,%L::jsonb)::text',pg_temp.fx('T'),'{"limit":101}')),'ERROR 22023 erp: invalid input');
select pg_temp.expect('query_reject: T2 forbidden for u_view',pg_temp.pq('u_view','T2','{}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('query_reject: test account forbidden',pg_temp.pq('u_test','T','{}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('query_reject: u_none forbidden',pg_temp.pq('u_none','T','{}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('query_reject: retired T3 forbidden for u_view',pg_temp.pq('u_view','T3','{}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('query_reject: admin reads retired T3',pg_temp.pq('admin','T3','{}'),'none');

-- ================================================================ sort_rules
select pg_temp.expect('sort_rules: Persian text asc (row 1 before row 6)',
  (array_position(string_to_array(pg_temp.pq('u_view','T',pg_temp.sk('f_text','asc')),','),'1')
   < array_position(string_to_array(pg_temp.pq('u_view','T',pg_temp.sk('f_text','asc')),','),'6'))::text,'true');
select pg_temp.expect('sort_rules: Persian text desc (row 6 before row 1)',
  (array_position(string_to_array(pg_temp.pq('u_view','T',pg_temp.sk('f_text','desc')),','),'6')
   < array_position(string_to_array(pg_temp.pq('u_view','T',pg_temp.sk('f_text','desc')),','),'1'))::text,'true');
select pg_temp.expect('sort_rules: number asc, empty last',pg_temp.pq('u_view','T',pg_temp.sk('f_num','asc')),'4,1,2,5,3,6');
select pg_temp.expect('sort_rules: number desc, empty still last',pg_temp.pq('u_view','T',pg_temp.sk('f_num','desc')),'3,5,2,1,4,6');
select pg_temp.expect('sort_rules: money asc',pg_temp.pq('u_view','T',pg_temp.sk('f_money','asc')),'2,3,1,4,5,6');
select pg_temp.expect('sort_rules: list by option order asc, ties by auto_no',pg_temp.pq('u_view','T',pg_temp.sk('f_single','asc')),'1,3,2,4,5,6');
select pg_temp.expect('sort_rules: list desc, empty last',pg_temp.pq('u_view','T',pg_temp.sk('f_single','desc')),'2,1,3,4,5,6');
select pg_temp.expect('sort_rules: multi by first item asc',pg_temp.pq('u_view','T',pg_temp.sk('f_multi','asc')),'1,2,3,4,5,6');
select pg_temp.expect('sort_rules: multi by first item desc',pg_temp.pq('u_view','T',pg_temp.sk('f_multi','desc')),'3,1,2,4,5,6');
select pg_temp.expect('sort_rules: checkbox asc, checked first',pg_temp.pq('u_view','T',pg_temp.sk('f_check','asc')),'1,4,2,3,5,6');
select pg_temp.expect('sort_rules: checkbox desc',pg_temp.pq('u_view','T',pg_temp.sk('f_check','desc')),'2,3,5,6,1,4');
select pg_temp.expect('sort_rules: currency by entry position asc',pg_temp.pq('u_view','T',pg_temp.sk('f_cur','asc')),'1,2,3,4,5,6');
select pg_temp.expect('sort_rules: currency desc',pg_temp.pq('u_view','T',pg_temp.sk('f_cur','desc')),'2,3,1,4,5,6');
select pg_temp.expect('sort_rules: person by name asc',pg_temp.pq('u_view','T',pg_temp.sk('f_person','asc')),'2,1,3,4,5,6');
select pg_temp.expect('sort_rules: person desc',pg_temp.pq('u_view','T',pg_temp.sk('f_person','desc')),'1,2,3,4,5,6');
select pg_temp.expect('sort_rules: date asc, empty last',pg_temp.pq('u_view','T',pg_temp.sk('f_date','asc')),'1,2,3,4,5,6');
select pg_temp.expect('sort_rules: date desc, empty last',pg_temp.pq('u_view','T',pg_temp.sk('f_date','desc')),'5,4,3,2,1,6');
select pg_temp.expect('sort_rules: auto_number desc',pg_temp.pq('u_view','T',pg_temp.sk('f_auto','desc')),'6,5,4,3,2,1');
select pg_temp.expect('sort_rules: two keys (list asc, number desc)',pg_temp.pq('u_view','T',
  '{"sort":[{"field":"{f_single}","dir":"asc"},{"field":"{f_num}","dir":"desc"}]}'),'3,1,2,5,4,6');

-- ================================================================ search
select pg_temp.expect('search: option fa name',pg_temp.pq('u_view','T','{"search":"قرمز"}'),'1,3');
select pg_temp.expect('search: option en name, case-folded',pg_temp.pq('u_view','T','{"search":"GREEN"}'),'2');
select pg_temp.expect('search: multi option name',pg_temp.pq('u_view','T','{"search":"alpha"}'),'1,2');
select pg_temp.expect('search: person full name',pg_temp.pq('u_view','T','{"search":"fixture u_edit"}'),'2');
select pg_temp.expect('search: auto number',pg_temp.pq('u_view','T','{"search":"3"}'),'3');
select pg_temp.expect('search: text, % is literal',pg_temp.pq('u_view','T','{"search":"%"}'),'2');
select pg_temp.expect('search: text with a quote',pg_temp.pq('u_view','T','{"search":"a''b"}'),'4');
select pg_temp.expect('search: combined with a filter',pg_temp.pq('u_view','T',
  '{"search":"قرمز","filter":{"mode":"and","conds":[{"field":"{f_num}","op":"gt","value":5}]}}'),'3');

-- ================================================================ paging
select pg_temp.expect('paging: limit 2 offset 2',pg_temp.pq('u_view','T','{"limit":2,"offset":2}'),'3,4');
select pg_temp.expect('paging: total counts every match',pg_temp.page('u_view','T','{"limit":2,"offset":2}')->>'total','6');
select pg_temp.expect('paging: total with a filter',pg_temp.page('u_view','T',pg_temp.fc('f_check','checked')||'')->>'total','2');
select pg_temp.expect('paging: offset beyond the end',pg_temp.pq('u_view','T','{"offset":50}'),'none');
select pg_temp.expect('paging: rows page holds people for person cells',
  (pg_temp.page('u_view','T','{}')->'people'->(pg_temp.fx('u_view')::text)->>'full_name'),'Fixture u_view');
select pg_temp.expect('paging: people entry shape',
  (select count(*)::text from jsonb_object_keys(pg_temp.page('u_view','T','{}')->'people'->(pg_temp.fx('u_view')::text))),'3');
select pg_temp.expect('paging: deleted rows excluded',(select count(*)::text from public.erp_rows where table_id=pg_temp.fx('T') and deleted_at is null),'6');

-- ================================================================ row
select pg_temp.expect('row: u_view reads row 1',pg_temp.as_json('u_view',format('select public.app_erp_row(%L)',pg_temp.fx('row_1')))->'row'->>'auto_no','1');
select pg_temp.expect('row: carries people',
  pg_temp.as_json('u_view',format('select public.app_erp_row(%L)',pg_temp.fx('row_1')))->'people'->(pg_temp.fx('u_view')::text)->>'active','true');
select pg_temp.expect('row: any ERP reader reads it',pg_temp.as_json('u_view',format('select public.app_erp_row(%L)',pg_temp.fx('row_t2')))->>'can_edit','false');
select pg_temp.expect('row: test account forbidden',pg_temp.as_scalar('u_test',format('select public.app_erp_row(%L)::text',pg_temp.fx('row_t2'))),'ERROR 42501 erp: forbidden');
select pg_temp.expect('row: unknown id, not found',
  pg_temp.as_scalar('u_view','select public.app_erp_row(''00000000-0000-0000-0000-00000000dead'')::text'),'ERROR P0002 erp: not found');

-- ================================================================ rial_rules
select pg_temp.expect('rial_rules: general rate (EUR free) x amount',
  pg_temp.page('u_view','T','{}')->'rows'->0->'rial'->>(pg_temp.fx('f_money')::text),'105000000');
select pg_temp.expect('rial_rules: deal rate wins over general rate',
  pg_temp.page('u_view','T','{}')->'rows'->1->'rial'->>(pg_temp.fx('f_money')::text),'2001');
select pg_temp.expect('rial_rules: entry with no rate and no deal rate gives no key',
  (pg_temp.page('u_view','T','{}')->'rows'->2 ? 'rial')::text,'false');
select pg_temp.expect('rial_rules: no currency gives no key',
  (pg_temp.page('u_view','T','{}')->'rows'->3 ? 'rial')::text,'false');
select pg_temp.expect('rial_rules: app_erp_row carries rial',
  pg_temp.as_json('u_view',format('select public.app_erp_row(%L)',pg_temp.fx('row_1')))->'row'->'rial'->>(pg_temp.fx('f_money')::text),'105000000');
select pg_temp.mk('row_rz','admin','T','{"{f_cur}":{"c":"{cur_z}","r":null},"{f_money}":9}');
select pg_temp.as_scalar('admin','select public.app_erp_retire_currency(''00000000-0000-0000-0000-0000000d0004'',false)::text');
select pg_temp.expect('rial_rules: retired entry without rate gives no key',
  (pg_temp.as_json('u_view',format('select public.app_erp_row(%L)',pg_temp.fx('row_rz')))->'row' ? 'rial')::text,'false');
select pg_temp.mkf('f_money2','T','{"table_id":"%T","type":"money","name_fa":"f_money2","name_en":"f_money2","config":{"currency_field_id":"{f_cur}","show_rial":false}}');
select pg_temp.as_scalar('admin',format('select public.app_erp_save_row(%L,1,%s,%L::jsonb)::text',pg_temp.fx('row_1'),pg_temp.sv('T'),
  pg_temp.sub('{"{f_money2}":3,"{f_money}":200}')));
select pg_temp.expect('rial_rules: show_rial false gives no key; save_row result carries rial',
  (select (r->'rial' ? pg_temp.fx('f_money2')::text)::text||'/'||(r->'rial'->>(pg_temp.fx('f_money')::text))
     from (select public.app_erp_row(pg_temp.fx('row_1'))->'row' r) z),'false/210000000');
select pg_temp.as_scalar('admin','select public.app_erp_save_currency(''{"id":"00000000-0000-0000-0000-0000000d0001","iso_code":"EUR","name_fa":"یورو آزاد","decimals":2,"general_rate":1100000}''::jsonb)::text');
select pg_temp.expect('rial_rules: rial follows the general rate',
  pg_temp.as_json('u_view',format('select public.app_erp_row(%L)',pg_temp.fx('row_1')))->'row'->'rial'->>(pg_temp.fx('f_money')::text),'220000000');
select pg_temp.as_scalar('admin',format('select public.app_erp_delete_rows(array[%L]::uuid[])::text',pg_temp.fx('row_rz')));

-- ================================================================ people
select pg_temp.expect('people: excludes test account, inactive and other company',
  (select count(*)::text from jsonb_array_elements(pg_temp.as_json('u_view',$q$select public.app_erp_people('')$q$)) e
    where e->>'full_name' in ('Fixture u_test','Fixture u_off','Other company person')),'0');
select pg_temp.expect('people: lists active colleagues',
  (select count(*)::text from jsonb_array_elements(pg_temp.as_json('u_view',$q$select public.app_erp_people('')$q$)) e
    where e->>'id' in (pg_temp.fx('u_view')::text,pg_temp.fx('u_edit')::text)),'2');
select pg_temp.expect('people: search narrows',
  (select string_agg(e->>'full_name',',') from jsonb_array_elements(pg_temp.as_json('u_view',$q$select public.app_erp_people('  EDIT2 ')$q$)) e),'Fixture u_edit2');
select pg_temp.expect('people: limit',jsonb_array_length(pg_temp.as_json('u_view',$q$select public.app_erp_people('fixture',1)$q$))::text,'1');
select pg_temp.expect('people: shape',
  (select (select count(*) from jsonb_object_keys(e))::text from jsonb_array_elements(pg_temp.as_json('u_view',$q$select public.app_erp_people('',1)$q$)) e),'3');
select pg_temp.expect('people: u_none forbidden',pg_temp.as_scalar('u_none',$q$select public.app_erp_people('')::text$q$),'ERROR 42501 erp: forbidden');
select pg_temp.expect('people: test account forbidden',pg_temp.as_scalar('u_test',$q$select public.app_erp_people('')::text$q$),'ERROR 42501 erp: forbidden');

-- ================================================================ access
select pg_temp.expect('access: admin lists every role of the company',
  jsonb_array_length(pg_temp.as_json('admin',format('select public.app_erp_access(%L)',pg_temp.fx('T'))))::text,
  (select count(*)::text from public.roles where company_id=pg_temp.fx('company')));
select pg_temp.expect('access: level and erp flag per role',
  (select (e->>'level')||'/'||(e->>'erp') from jsonb_array_elements(pg_temp.as_json('admin',format('select public.app_erp_access(%L)',pg_temp.fx('T')))) e
    where e->>'role_id'=pg_temp.fx('r_edit')::text),'edit/true');
select pg_temp.expect('access: role without access has null level, without erp false',
  (select coalesce(e->>'level','null')||'/'||(e->>'erp') from jsonb_array_elements(pg_temp.as_json('admin',format('select public.app_erp_access(%L)',pg_temp.fx('T')))) e
    where e->>'role_id'=pg_temp.fx('r_none')::text),'null/false');
select pg_temp.expect('access: u_edit forbidden',pg_temp.as_scalar('u_edit',format('select public.app_erp_access(%L)::text',pg_temp.fx('T'))),'ERROR 42501 erp: forbidden');

-- ================================================================ history
select pg_temp.mk('row_h','u_edit','T','{"{f_text}":"h1"}');
select pg_temp.sr('u_edit','row_h',1,pg_temp.sv('T'),'{"{f_text}":"h2"}');
select pg_temp.sr('u_edit2','row_h',2,pg_temp.sv('T'),'{"{f_text}":"h3"}');
create temp table hs(j jsonb);
insert into hs select pg_temp.as_json('u_view',format('select public.app_erp_row_history(%L)',pg_temp.fx('row_h')));
select pg_temp.expect('history: three entries, newest first',(select string_agg(e->>'op',',' order by o) from hs,jsonb_array_elements(j) with ordinality t(e,o)),'update,update,create');
select pg_temp.expect('history: newest is the last edit with actor name and old / new',
  (select (j->0->>'actor_name')||'/'||(j->0->>'old')||'/'||(j->0->>'new') from hs),'Fixture u_edit2/h2/h3');
select pg_temp.expect('history: field id on edits',(select j->0->>'field_id' from hs),pg_temp.fx('f_text')::text);
select pg_temp.expect('history: seq is text',(select jsonb_typeof(j->0->'seq') from hs),'string');
select pg_temp.expect('history: create entry has null old and new',
  (select jsonb_typeof(j->2->'old')||'/'||jsonb_typeof(j->2->'new')||'/'||(j->2->>'actor_name') from hs),'null/null/Fixture u_edit');
select pg_temp.expect('history: p_before_seq pages',
  jsonb_array_length(pg_temp.as_json('u_view',format('select public.app_erp_row_history(%L,%s)',pg_temp.fx('row_h'),(select (j->0->>'seq') from hs))))::text,'2');
select pg_temp.expect('history: limit 1',
  jsonb_array_length(pg_temp.as_json('u_view',format('select public.app_erp_row_history(%L,null,1)',pg_temp.fx('row_h'))))::text,'1');
select pg_temp.expect('history: other rows are not mixed in',
  (select count(*)::text from hs,jsonb_array_elements(j) e),(select count(*)::text from public.erp_changes where row_id=pg_temp.fx('row_h')));
select pg_temp.expect('history: any ERP reader reads it',
  jsonb_typeof(pg_temp.as_json('u_edit',format('select public.app_erp_row_history(%L)',pg_temp.fx('row_t2')))),'array');
select pg_temp.as_scalar('u_edit',format('select public.app_erp_delete_rows(array[%L]::uuid[])::text',pg_temp.fx('row_h')));
select pg_temp.expect('history: deleted row, u_view not found',
  pg_temp.as_scalar('u_view',format('select public.app_erp_row_history(%L)::text',pg_temp.fx('row_h'))),'ERROR P0002 erp: not found');
select pg_temp.expect('history: deleted row, admin sees the delete entry first',
  pg_temp.as_json('admin',format('select public.app_erp_row_history(%L)',pg_temp.fx('row_h')))->0->>'op','delete');
select pg_temp.expect('history: deleted row, app_erp_row not found',
  pg_temp.as_scalar('admin',format('select public.app_erp_row(%L)::text',pg_temp.fx('row_h'))),'ERROR P0002 erp: not found');

-- ================================================================ prefs
select pg_temp.expect('prefs: u_view saves',pg_temp.msg(pg_temp.as_scalar('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)::text',pg_temp.fx('T'),
  pg_temp.sub('{"sort":[{"field":"{f_num}","dir":"desc"}],"filter":{"mode":"or","conds":[{"field":"{f_text}","op":"contains","value":"a"}]},"hidden":["{f_date}"],"widths":{"{f_text}":120}}')))),'ok');
select pg_temp.expect('prefs: round trip through app_erp_table',
  pg_temp.as_json('u_view',format('select public.app_erp_table(%L)',pg_temp.fx('T')))->'prefs'->'widths'->>(pg_temp.fx('f_text')::text),'120');
select pg_temp.expect('prefs: hidden and sort kept',
  (pg_temp.as_json('u_view',format('select public.app_erp_table(%L)',pg_temp.fx('T')))->'prefs'->'hidden'->>0)||'/'||
  (pg_temp.as_json('u_view',format('select public.app_erp_table(%L)',pg_temp.fx('T')))->'prefs'->'sort'->0->>'dir'),pg_temp.fx('f_date')::text||'/desc');
select pg_temp.expect('prefs: another person still has the default',
  pg_temp.as_json('u_edit',format('select public.app_erp_table(%L)',pg_temp.fx('T')))->'prefs'->>'hidden','[]');
select pg_temp.expect('prefs: save again replaces (one row)',pg_temp.msg(pg_temp.as_scalar('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)::text',pg_temp.fx('T'),
  '{"sort":[],"filter":{"mode":"and","conds":[]},"hidden":[],"widths":{}}'))),'ok');
select pg_temp.expect('prefs: one stored row for the pair',(select count(*)::text from public.erp_grid_prefs where user_id=pg_temp.fx('u_view') and table_id=pg_temp.fx('T')),'1');
select pg_temp.expect('prefs: hidden duplicates refused',pg_temp.det('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T'),
  pg_temp.sub('{"hidden":["{f_text}","{f_text}"]}')))->>'reason','bad_query');
select pg_temp.expect('prefs: hidden field of another table',pg_temp.det('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T'),
  pg_temp.sub('{"hidden":["{f_ta_text}"]}')))->>'reason','bad_query');
select pg_temp.expect('prefs: width below 60',pg_temp.det('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T'),
  pg_temp.sub('{"widths":{"{f_text}":59}}')))->>'reason','bad_query');
select pg_temp.expect('prefs: width above 600',pg_temp.det('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T'),
  pg_temp.sub('{"widths":{"{f_text}":601}}')))->>'reason','bad_query');
select pg_temp.expect('prefs: width on a foreign field',pg_temp.det('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T'),
  pg_temp.sub('{"widths":{"{f_ta_text}":100}}')))->>'reason','bad_query');
select pg_temp.expect('prefs: bad filter',pg_temp.det('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T'),
  pg_temp.sub('{"filter":{"mode":"and","conds":[{"field":"{f_num}","op":"contains","value":"a"}]}}')))->>'reason','bad_query');
select pg_temp.expect('prefs: bad sort',pg_temp.det('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T'),
  pg_temp.sub('{"sort":[{"field":"{f_gone}","dir":"asc"}]}')))->>'reason','bad_query');
select pg_temp.expect('prefs: u_none forbidden',pg_temp.as_scalar('u_none',format('select public.app_erp_save_grid_prefs(%L,''{}''::jsonb)::text',pg_temp.fx('T'))),'ERROR 42501 erp: forbidden');
select pg_temp.expect('prefs: no table access forbidden',pg_temp.as_scalar('u_view',format('select public.app_erp_save_grid_prefs(%L,''{}''::jsonb)::text',pg_temp.fx('T2'))),'ERROR 42501 erp: forbidden');
select pg_temp.expect('prefs: not logged',(select count(*)::text from public.erp_changes where actor=pg_temp.fx('u_view')),'0');

-- ================================================================ op_bound_to_actor
select pg_temp.expect('op_bound_to_actor: u_edit creates with client_op X',pg_temp.msg(pg_temp.as_scalar('u_edit',format(
  $f$select public.app_erp_create_row(%L,null,%L::jsonb,'00000000-0000-0000-0000-0000000e0001')::text$f$,pg_temp.fx('T'),pg_temp.sub('{"{f_text}":"op1"}')))),'ok');
select pg_temp.expect('op_bound_to_actor: same actor, same op returns the stored row',
  (pg_temp.as_json('u_edit',format($f$select public.app_erp_create_row(%L,null,%L::jsonb,'00000000-0000-0000-0000-0000000e0001')$f$,
    pg_temp.fx('T'),pg_temp.sub('{"{f_text}":"other"}')))->'cells'->>(pg_temp.fx('f_text')::text)),'op1');
select pg_temp.expect('op_bound_to_actor: another actor does not get the stored row',
  (pg_temp.as_json('u_edit2',format($f$select public.app_erp_create_row(%L,null,%L::jsonb,'00000000-0000-0000-0000-0000000e0001')$f$,
    pg_temp.fx('T'),pg_temp.sub('{"{f_text}":"op2"}')))->'cells'->>(pg_temp.fx('f_text')::text)),'op2');
select pg_temp.expect('op_bound_to_actor: the stored result belongs to u_edit',
  (select (a.actor=pg_temp.fx('u_edit'))::text from public.erp_ops a where a.client_op='00000000-0000-0000-0000-0000000e0001'),'true');
update public.erp_ops set actor=null where client_op='00000000-0000-0000-0000-0000000e0001';
select pg_temp.expect('op_bound_to_actor: a row without an actor is never returned',
  (pg_temp.as_json('u_edit',format($f$select public.app_erp_create_row(%L,null,%L::jsonb,'00000000-0000-0000-0000-0000000e0001')$f$,
    pg_temp.fx('T'),pg_temp.sub('{"{f_text}":"op3"}')))->'cells'->>(pg_temp.fx('f_text')::text)),'op3');

-- ================================================================ no_hr_writes (readers wrote nothing)
select pg_temp.expect('readers_write_nothing: live rows in T are only the seeded and created ones',
  (select count(*)::text from public.erp_rows where table_id=pg_temp.fx('T') and deleted_at is null),'9');

-- ================================================================ readers_stable (goes last)
set local transaction_read_only = on;
select pg_temp.expect('readers_stable: bootstrap',(left(pg_temp.as_scalar('u_view','select public.app_erp_bootstrap()::text'),6)<>'ERROR ')::text,'true');
select pg_temp.expect('readers_stable: table',(left(pg_temp.as_scalar('u_view',format('select public.app_erp_table(%L)::text',pg_temp.fx('T'))),6)<>'ERROR ')::text,'true');
select pg_temp.expect('readers_stable: rows with filter, sort and search',(left(pg_temp.pq('u_view','T',
  '{"search":"a","sort":[{"field":"{f_single}","dir":"asc"}],"filter":{"mode":"and","conds":[{"field":"{f_num}","op":"gt","value":0}]}}'),6)<>'ERROR ')::text,'true');
select pg_temp.expect('readers_stable: row',(left(pg_temp.as_scalar('u_view',format('select public.app_erp_row(%L)::text',pg_temp.fx('row_1'))),6)<>'ERROR ')::text,'true');
select pg_temp.expect('readers_stable: history',(left(pg_temp.as_scalar('u_view',format('select public.app_erp_row_history(%L)::text',pg_temp.fx('row_1'))),6)<>'ERROR ')::text,'true');
select pg_temp.expect('readers_stable: people',(left(pg_temp.as_scalar('u_view',$q$select public.app_erp_people('')::text$q$),6)<>'ERROR ')::text,'true');
select pg_temp.expect('readers_stable: access',(left(pg_temp.as_scalar('admin',format('select public.app_erp_access(%L)::text',pg_temp.fx('T'))),6)<>'ERROR ')::text,'true');
select pg_temp.expect('readers_stable: save_grid_prefs is a write, fails read-only',
  left(pg_temp.as_scalar('u_view',format('select public.app_erp_save_grid_prefs(%L,''{}''::jsonb)::text',pg_temp.fx('T'))),11),'ERROR 25006');

rollback;
