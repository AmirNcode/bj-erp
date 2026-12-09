-- ERP tables engine (FR-102) Task 4: field type change (dry run, conversions, versions, log).
-- Run ONLY in a disposable database clone (migrations 20261201100000..100003 applied), as supabase_admin.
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
  insert into public.companies(id,name) values(v_c,'ERP type fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','EA');
  for who in select * from (values
    ('admin','9990301001'),('u_view','9990301002'),('u_edit','9990301003'),('u_edit2','9990301004'),
    ('u_none','9990301005'),('u_off','9990301006'),('u_test','9990301007')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,who.k<>'u_off');
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.user_roles(user_id,role) values(pg_temp.fx('u_test'),'test-emp');
  insert into public.roles(company_id,kind,name) values(v_c,'custom','TcView') returning id into v_role;
  insert into sl_fx values('r_view',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_view'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','TcEdit') returning id into v_role;
  insert into sl_fx values('r_edit',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_edit'),v_role);
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_edit2'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','TcNone') returning id into v_role;
  insert into sl_fx values('r_none',v_role);
  insert into public.role_permissions values(v_role,'calendar','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_none'),v_role);
end $$;

-- hr snapshot (after the fixture block)
create temp table hr_snap as
  select relname, n_tup_ins+n_tup_upd+n_tup_del as n from pg_stat_xact_user_tables
   where relname in ('profiles','user_roles','roles','role_permissions') or relname like 'leave\_%';

-- ---------------------------------------------------------------- helpers for this file
create temp table sl_n(k text primary key,n text);
insert into sl_fx select 'M',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"تبدیل","name_en":"Convert"}')$q$)->>'id')::uuid;
-- table by admin; the primary field id is kept as 'p_'||key
create function pg_temp.mkt(p_key text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format(
    'select public.app_erp_save_table(%L::jsonb)',format('{"module_id":"%s","name_fa":"%s","name_en":"%s"}',pg_temp.fx('M'),p_key,p_key)))->>'id')::uuid);
  insert into sl_fx values('p_'||p_key,pg_temp.fidn(p_key,'نام'));
end; $$;
-- row with a fixed id (so first-seen order = id order) by the admin
create function pg_temp.mkid(p_key text,p_n int,p_table text,p_cells text) returns void language plpgsql as $$
declare v_id uuid:=('00000000-0000-0000-0000-0000000d'||lpad(p_n::text,4,'0'))::uuid;
begin
  perform pg_temp.as_json('admin',format('select public.app_erp_create_row(%L,%L,%L::jsonb)',
    pg_temp.fx(p_table),v_id,pg_temp.sub(p_cells)));
  insert into sl_fx values(p_key,v_id);
end; $$;
-- change_type as the admin: result jsonb (raises on error) / error detail
create function pg_temp.ctj(p_field text,p_type text,p_cfg text,p_dry boolean) returns jsonb language sql as $$
  select pg_temp.as_json('admin',format('select public.app_erp_change_type(%L,%L,%L::jsonb,%L::boolean)',
    pg_temp.fx(p_field),p_type,pg_temp.sub(coalesce(p_cfg,'null')),p_dry));
$$;
create function pg_temp.ctd(p_field text,p_type text,p_cfg text,p_dry boolean) returns jsonb language sql as $$
  select pg_temp.det('admin',format('select public.app_erp_change_type(%L,%L,%L::jsonb,%L::boolean)',
    pg_temp.fx(p_field),p_type,pg_temp.sub(coalesce(p_cfg,'null')),p_dry));
$$;
create function pg_temp.nch(p_table text) returns text language sql as $$
  select count(*)::text from public.erp_changes where table_id=pg_temp.fx(p_table);
$$;
create function pg_temp.ftype(p_field text) returns text language sql as $$
  select type from public.erp_fields where id=pg_temp.fx(p_field);
$$;
create function pg_temp.optnames(p_field text) returns text language sql as $$
  select string_agg(o->>'name_fa','|' order by ord) from public.erp_fields f,
    jsonb_array_elements(f.config->'options') with ordinality x(o,ord) where f.id=pg_temp.fx(p_field);
$$;
create function pg_temp.del(p_rows text[]) returns text language sql as $$
  select pg_temp.as_scalar('admin',format('select public.app_erp_delete_rows(%L::uuid[])::text',
    (select '{'||string_agg(pg_temp.fx(x)::text,',')||'}' from unnest(p_rows) x)));
$$;
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000c0001","iso_code":"EUR","name_fa":"یورو","decimals":2}'));
insert into sl_fx values('cur_f','00000000-0000-0000-0000-0000000c0001');

-- ================================================================ dry_run_counts / real_refused / versions_bumped / logged
select pg_temp.mkt('T_a');
select pg_temp.mkf('f_a','T_a','{"table_id":"%T","type":"text","name_fa":"f_a","name_en":"f_a"}');
select pg_temp.mkid('ra1',1,'T_a','{"{f_a}":"12"}');
select pg_temp.mkid('ra2',2,'T_a','{"{f_a}":"۱۲٬۵۰۰"}');
select pg_temp.mkid('ra3',3,'T_a','{"{f_a}":"abc"}');
select pg_temp.mkid('ra4',4,'T_a','{}');
insert into sl_n select 'a_changes',pg_temp.nch('T_a');
insert into sl_n select 'a_sv',pg_temp.sv('T_a');
select pg_temp.expect('dry_run_counts: convertible',pg_temp.ctj('f_a','number',null,true)->>'convertible','2');
select pg_temp.expect('dry_run_counts: failing count',pg_temp.ctj('f_a','number',null,true)->>'failing_count','1');
select pg_temp.expect('dry_run_counts: failing row',pg_temp.ctj('f_a','number',null,true)->'failing'->0->>'row_id',pg_temp.fx('ra3')::text);
select pg_temp.expect('dry_run_counts: failing value',pg_temp.ctj('f_a','number',null,true)->'failing'->0->>'value','abc');
select pg_temp.expect('dry_run_counts: nothing written (log)',pg_temp.nch('T_a'),(select n from sl_n where k='a_changes'));
select pg_temp.expect('dry_run_counts: nothing written (schema version)',pg_temp.sv('T_a'),(select n from sl_n where k='a_sv'));
select pg_temp.expect('dry_run_counts: nothing written (type)',pg_temp.ftype('f_a'),'text');
select pg_temp.expect('dry_run_counts: nothing written (cell)',pg_temp.cell('ra1','f_a'),'"12"');
select pg_temp.expect('dry_run_counts: nothing written (row version)',pg_temp.ver('ra1'),'1');
select pg_temp.expect('real_refused: reason',pg_temp.ctd('f_a','number',null,false)->>'reason','convert_failed');
select pg_temp.expect('real_refused: count',pg_temp.ctd('f_a','number',null,false)->>'count','1');
select pg_temp.expect('real_refused: field id',pg_temp.ctd('f_a','number',null,false)->>'field_id',pg_temp.fx('f_a')::text);
select pg_temp.expect('real_refused: type unchanged',pg_temp.ftype('f_a'),'text');
select pg_temp.expect('real_refused: data unchanged',pg_temp.cell('ra2','f_a'),'"۱۲٬۵۰۰"');
select pg_temp.expect('real_refused: log and schema version unchanged',pg_temp.nch('T_a')||'/'||pg_temp.sv('T_a'),
  (select n from sl_n where k='a_changes')||'/'||(select n from sl_n where k='a_sv'));
-- fix the bad value, then change for real
select pg_temp.expect('versions_bumped: fix saved',pg_temp.msg(pg_temp.sr('admin','ra3',1,pg_temp.sv('T_a'),'{"{f_a}":"5"}')),'ok');
select pg_temp.expect('versions_bumped: real change returns the field',pg_temp.ctj('f_a','number',null,false)->>'type','number');
select pg_temp.expect('versions_bumped: cell with Persian digits and separator',pg_temp.cell('ra2','f_a'),'12500');
select pg_temp.expect('versions_bumped: plain digits',pg_temp.cell('ra1','f_a'),'12');
select pg_temp.expect('versions_bumped: fixed value',pg_temp.cell('ra3','f_a'),'5');
select pg_temp.expect('versions_bumped: empty cell stays absent',pg_temp.cell('ra4','f_a'),null);
select pg_temp.expect('versions_bumped: changed rows +1, unchanged row not',
  pg_temp.ver('ra1')||'/'||pg_temp.ver('ra2')||'/'||pg_temp.ver('ra3')||'/'||pg_temp.ver('ra4'),'2/2/3/1');
select pg_temp.expect('versions_bumped: schema version +1',pg_temp.sv('T_a'),((select n::int from sl_n where k='a_sv')+1)::text);
select pg_temp.expect('versions_bumped: stale row version with the new schema version is a cell conflict',
  pg_temp.srd('admin','ra1',1,pg_temp.sv('T_a'),'{"{f_a}":7}')->>'reason','cell');
select pg_temp.expect('versions_bumped: saving the field with the old schema version is a schema conflict',
  pg_temp.srd('admin','ra1',2,(select n from sl_n where k='a_sv'),'{"{f_a}":7}')->>'reason','schema');
select pg_temp.expect('logged: one field entry of op type',
  (select count(*)::text from public.erp_changes where entity='field' and op='type' and field_id=pg_temp.fx('f_a')),'1');
select pg_temp.expect('logged: field entry holds the new schema version',
  (select row_version::text from public.erp_changes where entity='field' and op='type' and field_id=pg_temp.fx('f_a')),pg_temp.sv('T_a'));
select pg_temp.expect('logged: field entry old / new type',
  (select (old->>'type')||'>'||(new->>'type') from public.erp_changes where entity='field' and op='type' and field_id=pg_temp.fx('f_a')),'text>number');
select pg_temp.expect('logged: one row entry per changed cell',
  (select count(*)::text from public.erp_changes where entity='row' and field_id=pg_temp.fx('f_a') and op='update'
      and row_version=(select version from public.erp_rows where id=row_id) and row_id in (pg_temp.fx('ra1'),pg_temp.fx('ra2'),pg_temp.fx('ra3'))),'3');
select pg_temp.expect('logged: row entry old text, new number',
  (select old::text||'>'||new::text from public.erp_changes where entity='row' and row_id=pg_temp.fx('ra2') and row_version=2),'"۱۲٬۵۰۰">12500');
select pg_temp.expect('logged: the unchanged row has only its create entry',pg_temp.nlog('ra4'),'1');
select pg_temp.expect('versions_bumped: a save with current versions works',
  pg_temp.msg(pg_temp.sr('admin','ra1',2,pg_temp.sv('T_a'),'{"{f_a}":7}')),'ok');

-- ================================================================ to_text_each_type
select pg_temp.mkt('T_b');
select pg_temp.mkf('f_b_long','T_b','{"table_id":"%T","type":"long_text","name_fa":"f_b_long","name_en":"f_b_long"}');
select pg_temp.mkf('f_b_num','T_b','{"table_id":"%T","type":"number","name_fa":"f_b_num","name_en":"f_b_num","config":{"decimals":2}}');
select pg_temp.mkf('f_b_cur','T_b','{"table_id":"%T","type":"currency","name_fa":"f_b_cur","name_en":"f_b_cur"}');
select pg_temp.mkf('f_b_money','T_b','{"table_id":"%T","type":"money","name_fa":"f_b_money","name_en":"f_b_money","config":{"currency_field_id":"{f_b_cur}"}}');
select pg_temp.mkf('f_b_date','T_b','{"table_id":"%T","type":"date","name_fa":"f_b_date","name_en":"f_b_date"}');
select pg_temp.mkf('f_b_single','T_b','{"table_id":"%T","type":"single_select","name_fa":"f_b_single","name_en":"f_b_single","config":{"options":[{"id":"p","name_fa":"الف"},{"id":"q","name_fa":"ب"},{"id":"r","name_fa":"ج"}]}}');
select pg_temp.mkf('f_b_multi','T_b','{"table_id":"%T","type":"multi_select","name_fa":"f_b_multi","name_en":"f_b_multi","config":{"options":[{"id":"p","name_fa":"الف"},{"id":"q","name_fa":"ب"},{"id":"r","name_fa":"ج"}]}}');
select pg_temp.mkf('f_b_check','T_b','{"table_id":"%T","type":"checkbox","name_fa":"f_b_check","name_en":"f_b_check"}');
select pg_temp.mkf('f_b_person','T_b','{"table_id":"%T","type":"person","name_fa":"f_b_person","name_en":"f_b_person"}');
select pg_temp.mkid('rb1',11,'T_b','{"{f_b_long}":"a b","{f_b_num}":1.5,"{f_b_cur}":{"c":"{cur_f}","r":null},"{f_b_money}":2.5,
  "{f_b_date}":"2026-12-01","{f_b_single}":"q","{f_b_multi}":["p","q"],"{f_b_check}":true,"{f_b_person}":"{u_view}"}');
select pg_temp.mkid('rb2',12,'T_b','{}');
-- retire option q in the multi list: its id stays in the cell, the name stays in the config
select pg_temp.as_scalar('admin',format('select public.app_erp_save_field(%L::jsonb)::text',pg_temp.sub(
  format('{"id":"{f_b_multi}","table_id":"%s","config":{"options":[{"id":"p","name_fa":"الف"},{"id":"r","name_fa":"ج"}]}}',pg_temp.fx('T_b')))));
select pg_temp.ctj('f_b_long','text',null,false);
select pg_temp.ctj('f_b_num','text',null,false);
select pg_temp.ctj('f_b_money','text',null,false);
select pg_temp.ctj('f_b_date','text',null,false);
select pg_temp.ctj('f_b_single','text',null,false);
select pg_temp.ctj('f_b_multi','text',null,false);
select pg_temp.ctj('f_b_check','text',null,false);
select pg_temp.ctj('f_b_person','text',null,false);
select pg_temp.expect('to_text_each_type: long text',pg_temp.cell('rb1','f_b_long'),'"a b"');
select pg_temp.expect('to_text_each_type: number',pg_temp.cell('rb1','f_b_num'),'"1.5"');
select pg_temp.expect('to_text_each_type: money',pg_temp.cell('rb1','f_b_money'),'"2.5"');
select pg_temp.expect('to_text_each_type: date',pg_temp.cell('rb1','f_b_date'),'"2026-12-01"');
select pg_temp.expect('to_text_each_type: single list uses the Farsi name',pg_temp.cell('rb1','f_b_single'),'"ب"');
select pg_temp.expect('to_text_each_type: multi list joined, retired option included',pg_temp.cell('rb1','f_b_multi'),'"الف، ب"');
select pg_temp.expect('to_text_each_type: checkbox',pg_temp.cell('rb1','f_b_check'),'"✓"');
select pg_temp.expect('to_text_each_type: person full name',pg_temp.cell('rb1','f_b_person'),'"Fixture u_view"');
select pg_temp.expect('to_text_each_type: types are text',
  (select string_agg(distinct type,',') from public.erp_fields where id in (pg_temp.fx('f_b_long'),pg_temp.fx('f_b_num'),pg_temp.fx('f_b_money'),
    pg_temp.fx('f_b_date'),pg_temp.fx('f_b_single'),pg_temp.fx('f_b_multi'),pg_temp.fx('f_b_check'),pg_temp.fx('f_b_person'))),'text');
select pg_temp.expect('to_text_each_type: empty cells stay absent',
  (select (cells=('{}')::jsonb)::text from public.erp_rows where id=pg_temp.fx('rb2')),'true');
select pg_temp.expect('to_text_each_type: only cells whose value changed bump the row (long text, date keep theirs)',pg_temp.ver('rb1'),'7');
select pg_temp.expect('to_text_each_type: config of a list field becomes empty',(select config::text from public.erp_fields where id=pg_temp.fx('f_b_single')),'{}');

-- long text -> text rules, text -> long text
select pg_temp.mkt('T_c');
select pg_temp.mkf('f_c_long','T_c','{"table_id":"%T","type":"long_text","name_fa":"f_c_long","name_en":"f_c_long"}');
select pg_temp.mkf('f_c_txt','T_c','{"table_id":"%T","type":"text","name_fa":"f_c_txt","name_en":"f_c_txt"}');
select pg_temp.mkid('rc1',21,'T_c','{"{f_c_long}":"a\nb"}');
select pg_temp.mkid('rc2',22,'T_c',format('{"{f_c_long}":"%s"}',repeat('x',10001)));
select pg_temp.mkid('rc3',23,'T_c','{"{f_c_long}":"ok","{f_c_txt}":"short"}');
select pg_temp.expect('to_text_each_type: long text with a line break or over 10000 fails (failing)',
  pg_temp.ctj('f_c_long','text',null,true)->>'failing_count','2');
select pg_temp.expect('to_text_each_type: long text convertible',pg_temp.ctj('f_c_long','text',null,true)->>'convertible','1');
select pg_temp.expect('to_text_each_type: long text refused for real',pg_temp.ctd('f_c_long','text',null,false)->>'reason','convert_failed');
select pg_temp.expect('to_text_each_type: text to long text keeps the value, no version bump',
  pg_temp.ctj('f_c_txt','long_text',null,false)->>'type','long_text');
select pg_temp.expect('to_text_each_type: value kept',pg_temp.cell('rc3','f_c_txt'),'"short"');
select pg_temp.expect('to_text_each_type: version kept',pg_temp.ver('rc3'),'1');

-- ================================================================ text_to_number_decimal
select pg_temp.mkt('T_d');
select pg_temp.mkf('f_d','T_d','{"table_id":"%T","type":"text","name_fa":"f_d","name_en":"f_d"}');
select pg_temp.mkid('rd1',31,'T_d','{"{f_d}":"۱۲٫۵"}');
select pg_temp.mkid('rd2',32,'T_d','{"{f_d}":"1,234.567"}');
select pg_temp.mkid('rd3',33,'T_d','{"{f_d}":"٣٫٥"}');
select pg_temp.mkid('rd4',34,'T_d','{"{f_d}":"1e5"}');
select pg_temp.mkid('rd5',35,'T_d','{"{f_d}":"12."}');
select pg_temp.mkid('rd6',36,'T_d','{"{f_d}":"1000000000000000"}');
select pg_temp.mkid('rd7',37,'T_d','{"{f_d}":"-٣٬٠٠٠"}');
select pg_temp.expect('text_to_number_decimal: dry run convertible',pg_temp.ctj('f_d','number','{"decimals":1}',true)->>'convertible','4');
select pg_temp.expect('text_to_number_decimal: dry run failing (1e5, "12.", 10^15)',pg_temp.ctj('f_d','number','{"decimals":1}',true)->>'failing_count','3');
select pg_temp.expect('text_to_number_decimal: bad decimals refused',pg_temp.ctd('f_d','number','{"decimals":9}',true)->>'reason','bad_value');
select pg_temp.expect('text_to_number_decimal: failing rows removed',pg_temp.del(array['rd4','rd5','rd6']),'3');
select pg_temp.expect('text_to_number_decimal: real change',pg_temp.ctj('f_d','number','{"decimals":1}',false)->>'type','number');
select pg_temp.expect('text_to_number_decimal: ۱۲٫۵ is 12.5',pg_temp.cell('rd1','f_d'),'12.5');
select pg_temp.expect('text_to_number_decimal: thousands separator, rounded to decimals',pg_temp.cell('rd2','f_d'),'1234.6');
select pg_temp.expect('text_to_number_decimal: Arabic digits',pg_temp.cell('rd3','f_d'),'3.5');
select pg_temp.expect('text_to_number_decimal: negative with Arabic separator',pg_temp.cell('rd7','f_d'),'-3000');
select pg_temp.expect('text_to_number_decimal: config decimals',(select config->>'decimals' from public.erp_fields where id=pg_temp.fx('f_d')),'1');
select pg_temp.expect('text_to_number_decimal: deleted rows left alone',pg_temp.cell('rd4','f_d'),'"1e5"');

-- ================================================================ text_to_date
select pg_temp.mkt('T_e');
select pg_temp.mkf('f_e','T_e','{"table_id":"%T","type":"text","name_fa":"f_e","name_en":"f_e"}');
select pg_temp.mkid('re1',41,'T_e','{"{f_e}":"1404/09/10"}');
select pg_temp.mkid('re2',42,'T_e','{"{f_e}":"2025-12-01"}');
select pg_temp.mkid('re3',43,'T_e','{"{f_e}":"۱۴۰۴/۰۹/۱۰"}');
select pg_temp.mkid('re4',44,'T_e','{"{f_e}":"1404/13/01"}');
select pg_temp.mkid('re5',45,'T_e','{"{f_e}":"1399/01/01"}');
select pg_temp.mkid('re6',46,'T_e','{"{f_e}":"1404/12/30"}');
select pg_temp.mkid('re7',47,'T_e','{"{f_e}":"2025-02-30"}');
select pg_temp.mkid('re8',48,'T_e','{"{f_e}":"1404/12/29"}');
select pg_temp.expect('text_to_date: dry run convertible',pg_temp.ctj('f_e','date',null,true)->>'convertible','4');
select pg_temp.expect('text_to_date: failing (month 13, year 1399, day 30 of Esfand 1404, 30 Feb)',
  pg_temp.ctj('f_e','date',null,true)->>'failing_count','4');
select pg_temp.expect('text_to_date: failing rows removed',pg_temp.del(array['re4','re5','re6','re7']),'4');
select pg_temp.expect('text_to_date: real change',pg_temp.ctj('f_e','date',null,false)->>'type','date');
select pg_temp.expect('text_to_date: Jalali 1404/09/10',pg_temp.cell('re1','f_e'),'"2025-12-01"');
select pg_temp.expect('text_to_date: ISO kept',pg_temp.cell('re2','f_e'),'"2025-12-01"');
select pg_temp.expect('text_to_date: Persian digits',pg_temp.cell('re3','f_e'),'"2025-12-01"');
select pg_temp.expect('text_to_date: last day of 1404',pg_temp.cell('re8','f_e'),'"2026-03-20"');
select pg_temp.expect('text_to_date: ISO row not bumped',pg_temp.ver('re2'),'1');
select pg_temp.expect('text_to_date: Jalali row bumped',pg_temp.ver('re1'),'2');

-- ================================================================ text_to_single
select pg_temp.mkt('T_f');
select pg_temp.mkf('f_f','T_f','{"table_id":"%T","type":"text","name_fa":"f_f","name_en":"f_f"}');
select pg_temp.mkid('rf1',51,'T_f','{"{f_f}":"الف"}');
select pg_temp.mkid('rf2',52,'T_f','{"{f_f}":"ب"}');
select pg_temp.mkid('rf3',53,'T_f','{"{f_f}":" الف "}');
select pg_temp.mkid('rf4',54,'T_f','{"{f_f}":"علی"}');
select pg_temp.mkid('rf5',55,'T_f','{"{f_f}":"علي"}');
select pg_temp.mkid('rf6',56,'T_f','{"{f_f}":"Abc"}');
select pg_temp.mkid('rf7',57,'T_f','{"{f_f}":"abc"}');
select pg_temp.mkid('rf8',58,'T_f','{}');
select pg_temp.expect('text_to_single: dry run convertible',pg_temp.ctj('f_f','single_select',null,true)->>'convertible','7');
select pg_temp.expect('text_to_single: real change',pg_temp.ctj('f_f','single_select',null,false)->>'type','single_select');
select pg_temp.expect('text_to_single: options in first-seen order, folded duplicates merged',pg_temp.optnames('f_f'),'الف|ب|علی|Abc');
select pg_temp.expect('text_to_single: options active, gray, no English name',
  (select count(*)::text from public.erp_fields f,jsonb_array_elements(f.config->'options') o
    where f.id=pg_temp.fx('f_f') and (o->>'active')='true' and o->>'color'='gray' and o->'name_en'='null'::jsonb),'4');
select pg_temp.expect('text_to_single: cells hold option ids',
  pg_temp.cell('rf1','f_f')||pg_temp.cell('rf2','f_f')||pg_temp.cell('rf3','f_f')||pg_temp.cell('rf4','f_f')||pg_temp.cell('rf5','f_f')
    ||pg_temp.cell('rf6','f_f')||pg_temp.cell('rf7','f_f'),'"o1""o2""o1""o3""o3""o4""o4"');
select pg_temp.expect('text_to_single: empty stays absent',pg_temp.cell('rf8','f_f'),null);
select pg_temp.expect('text_to_single: a save with an option id works',pg_temp.msg(pg_temp.sr('admin','rf8',1,pg_temp.sv('T_f'),'{"{f_f}":"o2"}')),'ok');
select pg_temp.mkt('T_g');
select pg_temp.mkf('f_g','T_g','{"table_id":"%T","type":"text","name_fa":"f_g","name_en":"f_g"}');
select pg_temp.mkid('rg1',61,'T_g',format('{"{f_g}":"%s"}',repeat('a',81)));
select pg_temp.mkid('rg2',62,'T_g','{"{f_g}":"fine"}');
select pg_temp.expect('text_to_single: a value over 80 characters fails',pg_temp.ctj('f_g','single_select',null,true)->>'failing_count','1');
select pg_temp.mkt('T_h');
select pg_temp.mkf('f_h','T_h','{"table_id":"%T","type":"text","name_fa":"f_h","name_en":"f_h"}');
insert into public.erp_rows(id,company_id,table_id,cells)
  select gen_random_uuid(),pg_temp.fx('company'),pg_temp.fx('T_h'),jsonb_build_object(pg_temp.fx('f_h')::text,'v'||g) from generate_series(1,501) g;
select pg_temp.expect('text_to_single: more than 500 distinct values',pg_temp.ctd('f_h','single_select',null,true)->>'reason','too_many_options');
select pg_temp.expect('text_to_single: count',pg_temp.ctd('f_h','single_select',null,true)->>'count','501');
select pg_temp.expect('text_to_single: refused for real too',pg_temp.ctd('f_h','single_select',null,false)->>'reason','too_many_options');
select pg_temp.expect('text_to_single: nothing changed',pg_temp.ftype('f_h'),'text');

-- ================================================================ multi_to_single
select pg_temp.mkt('T_i');
select pg_temp.mkf('f_i','T_i','{"table_id":"%T","type":"multi_select","name_fa":"f_i","name_en":"f_i","config":{"options":[{"id":"x","name_fa":"الف"},{"id":"y","name_fa":"ب"}]}}');
select pg_temp.mkid('ri1',71,'T_i','{"{f_i}":["x"]}');
select pg_temp.mkid('ri2',72,'T_i','{"{f_i}":["x","y"]}');
select pg_temp.mkid('ri3',73,'T_i','{"{f_i}":["y"]}');
select pg_temp.expect('multi_to_single: dry run failing',pg_temp.ctj('f_i','single_select',null,true)->>'failing_count','1');
select pg_temp.expect('multi_to_single: failing row',pg_temp.ctj('f_i','single_select',null,true)->'failing'->0->>'row_id',pg_temp.fx('ri2')::text);
select pg_temp.expect('multi_to_single: failing value',pg_temp.ctj('f_i','single_select',null,true)->'failing'->0->>'value','["x", "y"]');
select pg_temp.expect('multi_to_single: refused for real',pg_temp.ctd('f_i','single_select',null,false)->>'reason','convert_failed');
select pg_temp.expect('multi_to_single: failing row removed',pg_temp.del(array['ri2']),'1');
select pg_temp.expect('multi_to_single: real change',pg_temp.ctj('f_i','single_select',null,false)->>'type','single_select');
select pg_temp.expect('multi_to_single: one-item array becomes the id',pg_temp.cell('ri1','f_i')||pg_temp.cell('ri3','f_i'),'"x""y"');
select pg_temp.expect('multi_to_single: options kept',pg_temp.optnames('f_i'),'الف|ب');
select pg_temp.expect('single_to_multi: real change',pg_temp.ctj('f_i','multi_select',null,false)->>'type','multi_select');
select pg_temp.expect('single_to_multi: one-item array',pg_temp.cell('ri1','f_i')||pg_temp.cell('ri3','f_i'),'["x"]["y"]');
select pg_temp.expect('single_to_multi: version bumped twice',pg_temp.ver('ri1'),'3');

-- ================================================================ number_money
select pg_temp.mkt('T_j');
select pg_temp.mkf('f_j_cur','T_j','{"table_id":"%T","type":"currency","name_fa":"f_j_cur","name_en":"f_j_cur"}');
select pg_temp.mkf('f_j_num','T_j','{"table_id":"%T","type":"number","name_fa":"f_j_num","name_en":"f_j_num","config":{"decimals":2}}');
select pg_temp.mkf('f_j_txt','T_j','{"table_id":"%T","type":"text","name_fa":"f_j_txt","name_en":"f_j_txt"}');
select pg_temp.mkid('rj1',81,'T_j','{"{f_j_num}":12.34}');
select pg_temp.mkid('rj2',82,'T_j','{}');
select pg_temp.expect('number_money: money needs a currency field',pg_temp.ctd('f_j_num','money',null,true)->>'reason','bad_value');
select pg_temp.expect('number_money: the field must be a currency field',
  pg_temp.ctd('f_j_num','money','{"currency_field_id":"{f_j_txt}"}',true)->>'reason','bad_value');
select pg_temp.expect('number_money: dry run convertible',pg_temp.ctj('f_j_num','money','{"currency_field_id":"{f_j_cur}"}',true)->>'convertible','1');
select pg_temp.expect('number_money: real change',pg_temp.ctj('f_j_num','money','{"currency_field_id":"{f_j_cur}"}',false)->>'type','money');
select pg_temp.expect('number_money: value kept',pg_temp.cell('rj1','f_j_num'),'12.34');
select pg_temp.expect('number_money: unchanged cell is not versioned or logged',pg_temp.ver('rj1')||'/'||pg_temp.nlog('rj1'),'1/1');
select pg_temp.expect('number_money: config holds the currency field',
  (select config->>'currency_field_id' from public.erp_fields where id=pg_temp.fx('f_j_num')),pg_temp.fx('f_j_cur')::text);
select pg_temp.expect('number_money: money keeps 4 places',pg_temp.msg(pg_temp.sr('admin','rj1',1,pg_temp.sv('T_j'),'{"{f_j_num}":12.3456}')),'ok');
select pg_temp.expect('number_money: back to number',pg_temp.ctj('f_j_num','number','{"decimals":2}',false)->>'type','number');
select pg_temp.expect('number_money: values are not re-rounded',pg_temp.cell('rj1','f_j_num'),'12.3456');
select pg_temp.expect('number_money: new decimals in config',(select config::text from public.erp_fields where id=pg_temp.fx('f_j_num')),'{"decimals": 2}');

-- ================================================================ unsupported
select pg_temp.mkt('T_k');
select pg_temp.mkf('f_k_date','T_k','{"table_id":"%T","type":"date","name_fa":"f_k_date","name_en":"f_k_date"}');
select pg_temp.mkf('f_k_cur','T_k','{"table_id":"%T","type":"currency","name_fa":"f_k_cur","name_en":"f_k_cur"}');
select pg_temp.mkf('f_k_auto','T_k','{"table_id":"%T","type":"auto_number","name_fa":"f_k_auto","name_en":"f_k_auto"}');
select pg_temp.mkf('f_k_txt','T_k','{"table_id":"%T","type":"text","name_fa":"f_k_txt","name_en":"f_k_txt"}');
select pg_temp.mkf('f_k_long','T_k','{"table_id":"%T","type":"long_text","name_fa":"f_k_long","name_en":"f_k_long"}');
select pg_temp.mkf('f_k_chk','T_k','{"table_id":"%T","type":"checkbox","name_fa":"f_k_chk","name_en":"f_k_chk"}');
select pg_temp.expect('unsupported: date to number',pg_temp.ctd('f_k_date','number',null,true)->>'reason','type_unsupported');
select pg_temp.expect('unsupported: currency to text',pg_temp.ctd('f_k_cur','text',null,false)->>'reason','type_unsupported');
select pg_temp.expect('unsupported: auto number to text',pg_temp.ctd('f_k_auto','text',null,false)->>'reason','type_unsupported');
select pg_temp.expect('unsupported: text to currency',pg_temp.ctd('f_k_txt','currency',null,false)->>'reason','type_unsupported');
select pg_temp.expect('unsupported: text to auto number',pg_temp.ctd('f_k_txt','auto_number',null,false)->>'reason','type_unsupported');
select pg_temp.expect('unsupported: text to text',pg_temp.ctd('f_k_txt','text',null,false)->>'reason','type_unsupported');
select pg_temp.expect('unsupported: long text to number',pg_temp.ctd('f_k_long','number',null,false)->>'reason','type_unsupported');
select pg_temp.expect('unsupported: checkbox to single list',pg_temp.ctd('f_k_chk','single_select',null,false)->>'reason','type_unsupported');
select pg_temp.expect('unsupported: date to date',pg_temp.ctd('f_k_date','date',null,false)->>'reason','type_unsupported');
select pg_temp.expect('unsupported: unknown type',pg_temp.ctd('f_k_txt','bogus',null,false)->>'reason','bad_value');
select pg_temp.expect('unsupported: reason carries the field id',pg_temp.ctd('f_k_date','number',null,true)->>'field_id',pg_temp.fx('f_k_date')::text);
select pg_temp.expect('unsupported: not an admin',
  pg_temp.as_scalar('u_edit',format('select public.app_erp_change_type(%L,%L,null,true)::text',pg_temp.fx('f_k_txt'),'long_text')),'ERROR 42501 erp: forbidden');
select pg_temp.expect('unsupported: unknown field',
  pg_temp.as_scalar('admin','select public.app_erp_change_type(''00000000-0000-0000-0000-00000000dead'',''long_text'',null,true)::text'),'ERROR P0002 erp: not found');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fx('f_k_long')));
select pg_temp.expect('unsupported: a retired field',pg_temp.ctd('f_k_long','text',null,false)->>'reason','retired');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,true)::text',pg_temp.fx('T_k')));
select pg_temp.expect('unsupported: a retired table (also the admin)',pg_temp.ctd('f_k_txt','long_text',null,false)->>'reason','retired');
select pg_temp.expect('unsupported: a retired table, dry run too',pg_temp.ctd('f_k_txt','long_text',null,true)->>'reason','retired');

-- ================================================================ primary_rule
select pg_temp.mkt('T_l');
select pg_temp.expect('primary_rule: primary to a single list',pg_temp.ctd('p_T_l','single_select',null,true)->>'reason','primary_type');
select pg_temp.expect('primary_rule: primary to long text',pg_temp.ctd('p_T_l','long_text',null,true)->>'reason','primary_type');
select pg_temp.expect('primary_rule: primary to checkbox is unsupported first',pg_temp.ctd('p_T_l','checkbox',null,false)->>'reason','type_unsupported');
select pg_temp.expect('primary_rule: primary to currency is unsupported first',pg_temp.ctd('p_T_l','currency',null,false)->>'reason','type_unsupported');
select pg_temp.expect('primary_rule: primary to number is allowed',pg_temp.ctj('p_T_l','number','{"decimals":1}',false)->>'type','number');
select pg_temp.expect('primary_rule: still the primary field',
  (select (primary_field_id=pg_temp.fx('p_T_l'))::text from public.erp_tables where id=pg_temp.fx('T_l')),'true');

-- ================================================================ no_hr_writes
select pg_temp.expect('no_hr_writes: HR table counters unchanged by every ERP call',
  (select count(*)::text from pg_stat_xact_user_tables s join hr_snap h using(relname)
    where s.n_tup_ins+s.n_tup_upd+s.n_tup_del<>h.n),'0');

rollback;
