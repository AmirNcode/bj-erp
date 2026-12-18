-- ERP tables engine (FR-102 g) Task 3: form submit, row pickers, history.
-- Run ONLY in a disposable database clone (every ERP migration up to 20261208120000 applied), as supabase_admin.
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
  for r in select k,id from sl_fx where k like 'f\_%' or k like 'cur\_%' or k like 'u\_%' or k like 'row\_%' or k like 'T%' or k like 'p\_%' or k like 'fm\_%' loop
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

-- ---- helpers of this file
-- save as p_user from the row's current version
create function pg_temp.s(p_user text,p_row text,p_cells text) returns jsonb language sql as $$
  select pg_temp.srd(p_user,p_row,(select version from public.erp_rows where id=pg_temp.fx(p_row)),'1000000',p_cells);
$$;
create function pg_temp.mkx(p_key text,p_table text,p_type text,p_name text,p_cfg jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format('select public.app_erp_save_field(%L::jsonb)',
    jsonb_build_object('table_id',pg_temp.fx(p_table),'type',p_type,'name_fa',p_name,'name_en',p_name,'config',p_cfg)::text))->>'id')::uuid);
end; $$;
create function pg_temp.tbl(p_key text,p_module text,p_fa text,p_en text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format('select public.app_erp_save_table(%L::jsonb)',
    jsonb_build_object('module_id',pg_temp.fx(p_module),'name_fa',p_fa,'name_en',p_en)::text))->>'id')::uuid);
end; $$;
create function pg_temp.expect(p_label text,p_actual jsonb,p_expected jsonb) returns void language sql as $$
  select pg_temp.expect(p_label,p_actual::text,p_expected::text);
$$;
-- like det, but returns the call's result on success
create function pg_temp.rd(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare d text; v_out jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql into v_out;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v_out:=case when d like '{%' then d::jsonb else jsonb_build_object('error',sqlstate||' '||sqlerrm) end;
  end;
  execute 'reset role'; return v_out;
end; $$;
-- 'ok' for a row result, else the reason / error text of a failed call
create function pg_temp.rr(p_d jsonb) returns text language sql as $$
  select case when p_d ? 'id' or p_d->>'ok'='true' then 'ok' else coalesce(p_d->>'reason',p_d->>'error',p_d::text) end;
$$;
create function pg_temp.fi(p_field text,p_req boolean) returns jsonb language sql as $$
  select jsonb_build_object('t','field','field_id',pg_temp.fx(p_field),'required',p_req);
$$;
create function pg_temp.fv(p_key text) returns text language sql as $$
  select version::text from public.erp_forms where id=pg_temp.fx(p_key);
$$;
create function pg_temp.mkform(p_key text,p_table text,p_json jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format('select public.app_erp_save_form(%L::jsonb)',
    (jsonb_build_object('table_id',pg_temp.fx(p_table))||p_json)::text))->>'id')::uuid);
end; $$;
-- SQL text of a submit; form version defaults to the current one, schema version is "never stale"
create function pg_temp.subsql(p_form text,p_cells text,p_row text,p_base text,p_op text,p_fver text) returns text language sql as $$
  select format('select public.app_erp_submit_form(%L,%s,1000000,%L::jsonb,%L,%s,%L)',pg_temp.fx(p_form),
    coalesce(p_fver,pg_temp.fv(p_form)),pg_temp.sub(p_cells),case when p_row is null then null else pg_temp.fx(p_row) end,
    coalesce(p_base,'null'),p_op);
$$;
-- submit as p_user: result row (jsonb) or error detail
create function pg_temp.sm(p_user text,p_form text,p_cells text,p_row text,p_base text,p_op text,p_fver text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,pg_temp.subsql(p_form,p_cells,p_row,p_base,p_op,p_fver));
$$;
create function pg_temp.sm(p_user text,p_form text,p_cells text) returns jsonb language sql as $$
  select pg_temp.sm(p_user,p_form,p_cells,null,null,null,null);
$$;
-- update submit from the row's current version
create function pg_temp.su(p_user text,p_form text,p_row text,p_cells text) returns jsonb language sql as $$
  select pg_temp.sm(p_user,p_form,p_cells,p_row,pg_temp.ver(p_row),null,null);
$$;
-- error text of a submit: 'ERROR <sqlstate> <message>' (or the result)
create function pg_temp.smt(p_user text,p_form text,p_cells text,p_row text,p_base text) returns text language sql as $$
  select pg_temp.as_scalar(p_user,replace(pg_temp.subsql(p_form,p_cells,p_row,p_base,null,null),'select ','select (')||')::text');
$$;
-- create submit that keeps the new row id under p_key
create function pg_temp.mks(p_key text,p_user text,p_form text,p_cells text) returns void language plpgsql as $$
declare v_d jsonb;
begin
  v_d:=pg_temp.sm(p_user,p_form,p_cells);
  if not (v_d ? 'id') then raise exception 'mks % failed: %',p_key,v_d; end if;
  insert into sl_fx values(p_key,(v_d->>'id')::uuid);
end; $$;
create function pg_temp.names(p_d jsonb) returns text language sql as $$
  select coalesce((select string_agg(coalesce(f.k,'?'),',' order by t.o) from jsonb_array_elements_text(p_d->'names') with ordinality t(v,o)
    left join sl_fx f on f.id=t.v::uuid),'');
$$;
create function pg_temp.fid(p_d jsonb) returns text language sql as $$
  select coalesce((select k from sl_fx where id=(p_d->>'field_id')::uuid),'-');
$$;
create function pg_temp.sess() returns text language sql as $$ select coalesce(current_setting('erp.form_id',true),'') $$;
-- every key of a result's rows, in order
create function pg_temp.rk(p_d jsonb) returns text language sql as $$
  select coalesce(string_agg(coalesce(f.k,'?'),',' order by t.o),'')
    from jsonb_array_elements(p_d->'rows') with ordinality t(e,o) left join sl_fx f on f.id=(t.e->>'id')::uuid;
$$;
-- keys of a result's rows, sorted (updated_at ties inside one transaction)
create function pg_temp.rks(p_d jsonb) returns text language sql as $$
  select coalesce(string_agg(coalesce(f.k,'?'),',' order by coalesce(f.k,'?')),'')
    from jsonb_array_elements(p_d->'rows') e left join sl_fx f on f.id=(e->>'id')::uuid;
$$;
create function pg_temp.fr(p_user text,p_form text,p_search text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select public.app_erp_form_rows(%L,%L)',pg_temp.fx(p_form),p_search));
$$;
create function pg_temp.mr(p_user text,p_table text,p_search text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select public.app_erp_my_rows(%L,%L)',case when p_table is null then null else pg_temp.fx(p_table) end,p_search));
$$;

-- ---------------------------------------------------------------- fixture
do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP forms submit fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','ES');
  for who in select * from (values
    ('admin','9990601001',true),('u_view','9990601002',true),('u_form','9990601003',true),('u_form2','9990601004',true),
    ('u_edit','9990601005',true),('u_none','9990601006',true),('u_noerp','9990601007',true),('u_test','9990601008',true),
    ('p_a','9990601009',true),('p_b','9990601010',true),('p_off','9990601011',false)) t(k,code,act) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,who.act);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.user_roles(user_id,role) values(pg_temp.fx('u_test'),'test-emp');
  for who in select * from (values ('r_view','u_view',true),('r_form','u_form',true),('r_edit','u_edit',true),
      ('r_none','u_none',true),('r_noerp','u_noerp',false)) t(r,u,erp) loop
    insert into public.roles(company_id,kind,name) values(v_c,'custom','FSubmit'||replace(initcap(who.r),'_','')) returning id into v_role;
    insert into sl_fx values(who.r,v_role);
    if who.erp then insert into public.role_permissions values(v_role,'erp','read'); end if;
    insert into public.user_roles(user_id,role_id) values(pg_temp.fx(who.u),v_role);
  end loop;
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_form2'),pg_temp.fx('r_form'));
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_test'),pg_temp.fx('r_form'));
end $$;

insert into sl_fx select 'M1',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"FSub M1","name_en":"FSub M1 EN"}')$q$)->>'id')::uuid;
insert into sl_fx select 'M2',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"FSub M2","name_en":"FSub M2 EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Records','Records EN');
select pg_temp.tbl('T2','M2','Customers','Customers EN');
select pg_temp.tbl('T3','M1','Spare','Spare EN');
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T1'),
  format('[{"role_id":"%s","level":"view"},{"role_id":"%s","level":"form"},{"role_id":"%s","level":"edit"},{"role_id":"%s","level":"form"}]',
    pg_temp.fx('r_view'),pg_temp.fx('r_form'),pg_temp.fx('r_edit'),pg_temp.fx('r_noerp'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T2'),
  format('[{"role_id":"%s","level":"view"},{"role_id":"%s","level":"view"},{"role_id":"%s","level":"edit"}]',
    pg_temp.fx('r_view'),pg_temp.fx('r_form'),pg_temp.fx('r_edit'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T3'),
  format('[{"role_id":"%s","level":"form"}]',pg_temp.fx('r_form'))));
insert into sl_fx select 'f_name',primary_field_id from public.erp_tables where id=pg_temp.fx('T1');
select pg_temp.mkx('f_amount','T1','number','Amount','{}');
select pg_temp.mkx('f_stage','T1','single_select','Stage','{"options":[{"id":"won","name_fa":"Won"},{"id":"lost","name_fa":"Lost"}]}');
select pg_temp.mkx('f_recv','T1','date','Received','{}');
select pg_temp.mkx('f_conf','T1','checkbox','Confirmed','{}');
select pg_temp.mkx('f_owner','T1','person','Owner','{"multiple":false,"assign":true}');
select pg_temp.mkx('f_team','T1','person','Team','{"multiple":true,"assign":true}');
select pg_temp.mkx('f_rev','T1','person','Reviewer','{"multiple":false,"assign":false}');
select pg_temp.mkx('f_help','T1','person','Helpers','{"multiple":true,"assign":false}');
select pg_temp.mkx('f_no','T1','auto_number','No','{}');
select pg_temp.mkx('f_city','T2','text','City','{}');
select pg_temp.mkx('f_cust','T1','link','Customer',jsonb_build_object('target_table_id',pg_temp.fx('T2')));
select pg_temp.mkx('f_lk','T1','lookup','Customer city',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_city')));
insert into sl_fx select 'f_crev',id from public.erp_fields where config->>'reverse_field_id'=pg_temp.fx('f_cust')::text;
select pg_temp.mk('row_c1','admin','T2','{}');
select pg_temp.mkform('fm_new','T1',jsonb_build_object('kind','create','name_fa','New record','name_en','New record','items',jsonb_build_array(
  pg_temp.fi('f_name',true),pg_temp.fi('f_amount',false),pg_temp.fi('f_stage',true),pg_temp.fi('f_recv',false),
  pg_temp.fi('f_conf',true),pg_temp.fi('f_cust',true),pg_temp.fi('f_help',true),pg_temp.fi('f_owner',false),
  pg_temp.fi('f_lk',false),pg_temp.fi('f_no',false))));
select pg_temp.mkform('fm_upd','T1',jsonb_build_object('kind','update','name_fa','Update stage','name_en','Update stage','items',jsonb_build_array(
  pg_temp.fi('f_stage',true),pg_temp.fi('f_amount',false),pg_temp.fi('f_team',false),pg_temp.fi('f_help',false))));

-- ---------------------------------------------------------------- tests
-- create_ok
select pg_temp.mks('row_a','u_form','fm_new',
  '{"{f_name}":"Alpha","{f_amount}":5,"{f_stage}":"won","{f_conf}":true,"{f_cust}":["{row_c1}"],"{f_help}":["{p_a}"]}');
select pg_temp.expect('create_ok created_by',(select created_by from public.erp_rows where id=pg_temp.fx('row_a'))::text,pg_temp.fx('u_form')::text);
select pg_temp.expect('create_ok cell',pg_temp.cell('row_a','f_name'),'"Alpha"');
select pg_temp.expect('create_ok reverse side',(select count(*)::text from public.erp_links
  where field_id=pg_temp.fx('f_cust') and from_row=pg_temp.fx('row_a') and to_row=pg_temp.fx('row_c1') and deleted_at is null),'1');
select pg_temp.expect('create_ok auto no',(select (auto_no is not null)::text from public.erp_rows where id=pg_temp.fx('row_a')),'true');
select pg_temp.expect('form_id_cleared session',pg_temp.sess(),'');
-- required_per_type
select pg_temp.expect('required_per_type name',pg_temp.names(pg_temp.sm('u_form','fm_new',
  '{"{f_stage}":"won","{f_conf}":true,"{f_cust}":["{row_c1}"],"{f_help}":["{p_a}"]}')),'f_name');
select pg_temp.expect('required_per_type reason',pg_temp.rr(pg_temp.sm('u_form','fm_new',
  '{"{f_stage}":"won","{f_conf}":true,"{f_cust}":["{row_c1}"],"{f_help}":["{p_a}"]}')),'required');
select pg_temp.expect('required_per_type stage',pg_temp.names(pg_temp.sm('u_form','fm_new',
  '{"{f_name}":"x","{f_conf}":true,"{f_cust}":["{row_c1}"],"{f_help}":["{p_a}"]}')),'f_stage');
select pg_temp.expect('required_per_type checkbox false',pg_temp.names(pg_temp.sm('u_form','fm_new',
  '{"{f_name}":"x","{f_stage}":"won","{f_conf}":false,"{f_cust}":["{row_c1}"],"{f_help}":["{p_a}"]}')),'f_conf');
select pg_temp.expect('required_per_type link',pg_temp.names(pg_temp.sm('u_form','fm_new',
  '{"{f_name}":"x","{f_stage}":"won","{f_conf}":true,"{f_help}":["{p_a}"]}')),'f_cust');
select pg_temp.expect('required_per_type multiple person empty',pg_temp.names(pg_temp.sm('u_form','fm_new',
  '{"{f_name}":"x","{f_stage}":"won","{f_conf}":true,"{f_cust}":["{row_c1}"],"{f_help}":[]}')),'f_help');
select pg_temp.expect('required_per_type several, form order',pg_temp.names(pg_temp.sm('u_form','fm_new','{}')),'f_name,f_stage,f_conf,f_cust,f_help');
-- required_rolls_back
insert into sl_fx values('row_rb',gen_random_uuid());
insert into sl_fx values('op_rb',gen_random_uuid());
select pg_temp.expect('required_rolls_back refused',pg_temp.rr(pg_temp.sm('u_form','fm_new','{"{f_name}":"x"}','row_rb',null,pg_temp.fx('op_rb')::text,null)),'required');
select pg_temp.expect('required_rolls_back no row',(select count(*)::text from public.erp_rows where id=pg_temp.fx('row_rb')),'0');
select pg_temp.expect('required_rolls_back no log',(select count(*)::text from public.erp_changes where row_id=pg_temp.fx('row_rb')),'0');
select pg_temp.expect('required_rolls_back no op',(select count(*)::text from public.erp_ops where client_op=pg_temp.fx('op_rb')),'0');
select pg_temp.expect('required_rolls_back session',pg_temp.sess(),'');
-- keys_outside_form / read_only_key / assign
select pg_temp.expect('keys_outside_form',pg_temp.rr(pg_temp.sm('u_form','fm_new','{"{f_rev}":"{p_a}"}')),'bad_value');
select pg_temp.expect('keys_outside_form field',pg_temp.fid(pg_temp.sm('u_form','fm_new','{"{f_rev}":"{p_a}"}')),'f_rev');
select pg_temp.expect('keys_outside_form not a uuid',pg_temp.rr(pg_temp.sm('u_form','fm_new','{"zzz":1}')),'bad_value');
select pg_temp.expect('read_only_key auto',pg_temp.fid(pg_temp.sm('u_form','fm_new','{"{f_no}":7}')),'f_no');
select pg_temp.expect('read_only_key lookup',pg_temp.rr(pg_temp.sm('u_form','fm_new','{"{f_lk}":"x"}')),'bad_value');
select pg_temp.expect('assign_field_form_holder detail',pg_temp.fid(pg_temp.sm('u_form','fm_new','{"{f_owner}":"{p_a}"}')),'f_owner');
select pg_temp.expect('assign_field_form_holder state',substr(pg_temp.smt('u_form','fm_new','{"{f_owner}":"{p_a}"}',null,null),1,12),'ERROR 42501 ');
select pg_temp.mks('row_b','u_edit','fm_new',
  '{"{f_name}":"Bravo","{f_stage}":"won","{f_conf}":true,"{f_cust}":["{row_c1}"],"{f_help}":["{p_a}"],"{f_owner}":"{p_a}"}');
select pg_temp.expect('assign_field_form_holder edit ok',pg_temp.cell('row_b','f_owner'),'"'||pg_temp.fx('p_a')||'"');
-- form_grid_refused / view_refused / test_account
select pg_temp.expect('form_grid_refused create',pg_temp.msg(pg_temp.as_scalar('u_form',format('select public.app_erp_create_row(%L,null,%L::jsonb)::text',pg_temp.fx('T1'),'{}'))),'erp: forbidden');
select pg_temp.expect('form_grid_refused save',pg_temp.msg(pg_temp.sr('u_form','row_a',1,'1000000','{"{f_amount}":9}')),'erp: forbidden');
select pg_temp.expect('form_grid_refused delete',pg_temp.msg(pg_temp.as_scalar('u_form',format('select public.app_erp_delete_rows(array[%L]::uuid[])::text',pg_temp.fx('row_a')))),'erp: forbidden');
select pg_temp.expect('view_refused',substr(pg_temp.smt('u_view','fm_new','{"{f_name}":"x"}',null,null),1,12),'ERROR 42501 ');
select pg_temp.expect('test_account',substr(pg_temp.smt('u_test','fm_new','{"{f_name}":"x"}',null,null),1,12),'ERROR 42501 ');
select pg_temp.expect('none_refused',substr(pg_temp.smt('u_none','fm_new','{"{f_name}":"x"}',null,null),1,12),'ERROR 42501 ');
-- update_own / update_assigned / update_not_mine / update_edit_any
select pg_temp.expect('update_own',pg_temp.rr(pg_temp.su('u_form','fm_upd','row_a','{"{f_stage}":"lost","{f_amount}":6}')),'ok');
select pg_temp.expect('update_own cell',pg_temp.cell('row_a','f_stage'),'"lost"');
select pg_temp.mk('row_e','u_edit','T1','{"{f_name}":"Echo","{f_stage}":"won"}');
select pg_temp.expect('update_assigned: admin assigns',pg_temp.rr(pg_temp.s('admin','row_e','{"{f_team}":["{u_form2}"]}')) ,'ok');
select pg_temp.expect('update_assigned',pg_temp.rr(pg_temp.su('u_form2','fm_upd','row_e','{"{f_amount}":3}')),'ok');
select pg_temp.expect('update_not_mine',pg_temp.rr(pg_temp.su('u_form2','fm_upd','row_a','{"{f_amount}":3}')),'42501 erp: forbidden');
select pg_temp.expect('update_edit_any',pg_temp.rr(pg_temp.su('u_edit','fm_upd','row_a','{"{f_amount}":7,"{f_team}":["{p_b}"]}')),'ok');
select pg_temp.expect('update_wrong_table',pg_temp.rr(pg_temp.su('u_edit','fm_upd','row_c1','{"{f_amount}":7}')),'P0002 erp: not found');
select pg_temp.expect('update_needs_row',pg_temp.rr(pg_temp.sm('u_edit','fm_upd','{"{f_amount}":7}')),'bad_value');
select pg_temp.expect('create_with_base',pg_temp.rr(pg_temp.sm('u_edit','fm_new','{"{f_name}":"q"}',null,'1',null,null)),'bad_value');
-- required_clear_refused / required_untouched_empty
select pg_temp.expect('required_clear_refused',pg_temp.names(pg_temp.su('u_form','fm_upd','row_a','{"{f_stage}":null}')),'f_stage');
select pg_temp.expect('required_clear_refused kept',pg_temp.cell('row_a','f_stage'),'"lost"');
select pg_temp.mk('row_g','u_edit','T1','{"{f_name}":"Golf","{f_team}":["{u_form}"]}');
select pg_temp.expect('required_untouched_empty',pg_temp.names(pg_temp.su('u_form','fm_upd','row_g','{"{f_amount}":1}')),'f_stage');
select pg_temp.expect('required_untouched_empty fixed',pg_temp.rr(pg_temp.su('u_form','fm_upd','row_g','{"{f_stage}":"won"}')),'ok');
-- update_conflict
select pg_temp.ver('row_a') as bv \gset
select pg_temp.expect('update_conflict grid save',pg_temp.rr(pg_temp.s('u_edit','row_a','{"{f_stage}":"won"}')),'ok');
select pg_temp.expect('update_conflict',pg_temp.sm('u_form','fm_upd','{"{f_stage}":"lost"}','row_a',:'bv',null,null)->>'reason','cell');
-- form_version_conflict
select pg_temp.fv('fm_upd') as v_old \gset
select pg_temp.as_scalar('admin',format('select public.app_erp_save_form(%L::jsonb)::text',
  jsonb_build_object('id',pg_temp.fx('fm_upd'),'intro_fa','changed')::text));
select pg_temp.expect('form_version_conflict',pg_temp.sm('u_form','fm_upd','{"{f_amount}":2}','row_a',pg_temp.ver('row_a'),null,:'v_old')->>'reason','form');
-- client_op_replay
insert into sl_fx values('op_rp',gen_random_uuid());
select pg_temp.expect('client_op_replay first',pg_temp.rr(pg_temp.sm('u_form','fm_new',
  '{"{f_name}":"Rep","{f_stage}":"won","{f_conf}":true,"{f_cust}":["{row_c1}"],"{f_help}":["{p_a}"]}',null,null,pg_temp.fx('op_rp')::text,null)),'ok');
select count(*) as n1 from public.erp_changes where client_op=pg_temp.fx('op_rp') \gset
select pg_temp.expect('client_op_replay second',pg_temp.rr(pg_temp.sm('u_form','fm_new',
  '{"{f_name}":"Rep","{f_stage}":"won","{f_conf}":true,"{f_cust}":["{row_c1}"],"{f_help}":["{p_a}"]}',null,null,pg_temp.fx('op_rp')::text,null)),'ok');
select pg_temp.expect('client_op_replay one set of entries',(select count(*)::text from public.erp_changes where client_op=pg_temp.fx('op_rp')),:'n1');
select pg_temp.expect('client_op_replay one row',(select count(*)::text from public.erp_rows where cells->>(pg_temp.fx('f_name')::text)='Rep'),'1');
-- client_op_replay_after_form_change: a lost-response retry gets its result back, not a form conflict
select pg_temp.fv('fm_new') as v_rp \gset
select pg_temp.as_scalar('admin',format('select public.app_erp_save_form(%L::jsonb)::text',
  jsonb_build_object('id',pg_temp.fx('fm_new'),'intro_fa','changed for replay')::text));
select pg_temp.expect('client_op_replay_after_form_change',pg_temp.rr(pg_temp.sm('u_form','fm_new',
  '{"{f_name}":"Rep","{f_stage}":"won","{f_conf}":true,"{f_cust}":["{row_c1}"],"{f_help}":["{p_a}"]}',null,null,pg_temp.fx('op_rp')::text,:'v_rp')),'ok');
select pg_temp.expect('client_op_replay_after_form_change one row',(select count(*)::text from public.erp_rows where cells->>(pg_temp.fx('f_name')::text)='Rep'),'1');
select pg_temp.expect('client_op_replay_after_form_change other user conflict',pg_temp.rr(pg_temp.sm('u_edit','fm_new',
  '{"{f_name}":"Rep2"}',null,null,pg_temp.fx('op_rp')::text,:'v_rp')),'form');
-- form_id_everywhere / form_id_cleared
select pg_temp.expect('form_id_everywhere row entries',(select count(*)::text from public.erp_changes
  where row_id=pg_temp.fx('row_a') and entity='row' and op='create' and form_id is distinct from pg_temp.fx('fm_new')),'0');
select pg_temp.expect('form_id_everywhere row has entries',(select (count(*)>=2)::text from public.erp_changes
  where row_id=pg_temp.fx('row_a') and form_id=pg_temp.fx('fm_new')),'true');
select pg_temp.expect('form_id_everywhere other side',(select count(*)::text from public.erp_changes
  where row_id=pg_temp.fx('row_c1') and field_id=pg_temp.fx('f_crev') and form_id is distinct from pg_temp.fx('fm_new')),'0');
select pg_temp.expect('form_id_everywhere other side exists',(select (count(*)>=1)::text from public.erp_changes
  where row_id=pg_temp.fx('row_c1') and field_id=pg_temp.fx('f_crev') and form_id=pg_temp.fx('fm_new')),'true');
select pg_temp.expect('form_id_cleared save',pg_temp.rr(pg_temp.s('u_edit','row_a','{"{f_amount}":11}')),'ok');
select pg_temp.expect('form_id_cleared log',(select form_id::text from public.erp_changes
  where row_id=pg_temp.fx('row_a') and field_id=pg_temp.fx('f_amount') order by seq desc limit 1),null);
-- form_rows
select pg_temp.expect('form_rows u_form2',pg_temp.rk(pg_temp.fr('u_form2','fm_upd','')),'row_e');
select pg_temp.expect('form_rows u_edit',pg_temp.rks(pg_temp.fr('u_edit','fm_upd','')),'?,row_a,row_b,row_e,row_g');
select pg_temp.expect('form_rows total',pg_temp.fr('u_edit','fm_upd','')->>'total','5');
select pg_temp.expect('form_rows search',pg_temp.rk(pg_temp.fr('u_edit','fm_upd','Alph')),'row_a');
select pg_temp.expect('form_rows search other table',pg_temp.fr('u_edit','fm_upd','zzz')->>'total','0');
select pg_temp.expect('form_rows create form',pg_temp.rr(pg_temp.fr('u_edit','fm_new','')),'bad_value');
select pg_temp.expect('form_rows view',substr(pg_temp.as_scalar('u_view',format('select public.app_erp_form_rows(%L)::text',pg_temp.fx('fm_upd'))),1,12),'ERROR 42501 ');
select pg_temp.expect('form_rows p shape',pg_temp.fr('u_form2','fm_upd','')->'rows'->0->>'p','Echo');
-- picker tags (20261218120000): every row says created / assigned; a form holder only sees rows that are one of them
select pg_temp.expect('form_rows tags present',((pg_temp.fr('u_form2','fm_upd','')->'rows'->0) ?& array['created','assigned'])::text,'true');
select pg_temp.expect('form_rows tag set',(((pg_temp.fr('u_form2','fm_upd','')->'rows'->0->>'created')::boolean) or ((pg_temp.fr('u_form2','fm_upd','')->'rows'->0->>'assigned')::boolean))::text,'true');
-- my_rows
select pg_temp.expect('my_rows u_form',pg_temp.rks(pg_temp.mr('u_form','T1','')),'?,row_a,row_g');
select pg_temp.expect('my_rows flags',(select string_agg(coalesce(f.k,'?')||':'||(e->>'created')||':'||(e->>'assigned'),',' order by f.k)
  from jsonb_array_elements(pg_temp.mr('u_form',null,'')->'rows') e left join sl_fx f on f.id=(e->>'id')::uuid),'row_a:true:false,row_g:false:true,?:true:false');
select pg_temp.expect('my_rows no customer',(select count(*)::text from jsonb_array_elements(pg_temp.mr('u_form',null,'')->'rows') e
  where (e->>'table_id')::uuid=pg_temp.fx('T2')),'0');
select pg_temp.expect('my_rows search',pg_temp.mr('u_form',null,'Golf')->>'total','1');
select pg_temp.expect('my_rows none',pg_temp.mr('u_none',null,''),'{"rows": [], "total": 0}'::jsonb);
select pg_temp.expect('my_rows noerp',substr(pg_temp.as_scalar('u_noerp','select public.app_erp_my_rows()::text'),1,12),'ERROR 42501 ');
select pg_temp.expect('my_rows test account',substr(pg_temp.as_scalar('u_test','select public.app_erp_my_rows()::text'),1,12),'ERROR 42501 ');
select pg_temp.expect('my_rows bad limit',pg_temp.rd('u_form','select public.app_erp_my_rows(null,'''',0,101)')->>'reason','bad_value');
-- history_form
select pg_temp.expect('history_form',(select count(*)::text from jsonb_array_elements(pg_temp.rd('u_form',format('select public.app_erp_row_history(%L)',pg_temp.fx('row_a'))))
  e where e->'form'->>'name_fa'='New record' and e->'form'->>'id'=pg_temp.fx('fm_new')::text and (e->'form'->>'active')='true'),'2');
select pg_temp.expect('history_form plain entries',(select count(*)::text from jsonb_array_elements(pg_temp.rd('u_form',format('select public.app_erp_row_history(%L)',pg_temp.fx('row_a'))))
  e where not (e ? 'form')),'2');
-- keep_inactive_person
select pg_temp.mk('row_k','u_edit','T1','{"{f_name}":"Kilo","{f_team}":["{p_a}","{p_b}"]}');
select pg_temp.login('admin');
update public.profiles set active=false where id=pg_temp.fx('p_a');
select pg_temp.expect('keep_inactive_person keep',pg_temp.rr(pg_temp.s('u_edit','row_k','{"{f_team}":["{p_a}"]}')),'ok');
select pg_temp.expect('keep_inactive_person cell',pg_temp.cell('row_k','f_team'),'["'||pg_temp.fx('p_a')||'"]');
select pg_temp.expect('keep_inactive_person add',pg_temp.s('u_edit','row_k','{"{f_team}":["{p_a}","{p_off}"]}')->>'reason','bad_person');
-- retired_field_skipped
select pg_temp.expect('retired_field retire',pg_temp.det('admin',format('select public.app_erp_retire_field(%L,false)',pg_temp.fx('f_amount'))),'{"ok": true}'::jsonb);
select pg_temp.expect('retired_field_skipped ok',pg_temp.rr(pg_temp.su('u_edit','fm_upd','row_k','{"{f_stage}":"won"}')),'ok');
select pg_temp.expect('retired_field_skipped key',pg_temp.rr(pg_temp.su('u_edit','fm_upd','row_k','{"{f_amount}":1}')),'ok');
select pg_temp.expect('retired_field_skipped not written',(select (cells->>(pg_temp.fx('f_amount')::text)) is distinct from '1' from public.erp_rows where id=pg_temp.fx('row_k'))::text,'true');
-- retired_form
select pg_temp.mkform('fm_ret','T1',jsonb_build_object('kind','create','name_fa','Retire me','name_en','Retire me','items',jsonb_build_array(pg_temp.fi('f_name',false))));
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_form(%L,false)::text',pg_temp.fx('fm_ret')));
select pg_temp.expect('retired_form',pg_temp.rr(pg_temp.sm('u_form','fm_ret','{"{f_name}":"x"}')),'retired');
-- retired_table
select pg_temp.mkform('fm_t3','T3',jsonb_build_object('kind','create','name_fa','Spare form','name_en','Spare form','items',jsonb_build_array(
  jsonb_build_object('t','field','field_id',(select primary_field_id from public.erp_tables where id=pg_temp.fx('T3')),'required',false))));
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,true)::text',pg_temp.fx('T3')));
select pg_temp.expect('retired_table form holder',substr(pg_temp.smt('u_form','fm_t3','{}',null,null),1,12),'ERROR 42501 ');
select pg_temp.expect('retired_table admin',pg_temp.rr(pg_temp.sm('admin','fm_t3','{}')),'retired');
-- view_as_read_only (last)
set local transaction_read_only = on;
select pg_temp.expect('view_as_read_only',substr(pg_temp.smt('u_form','fm_new','{"{f_name}":"x"}',null,null),1,12),'ERROR 25006 ');
rollback;
