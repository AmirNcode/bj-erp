-- ERP tables engine (FR-102 g) Task 1: person fields with several people + counts-as-assignment (schema/cells/queries).
-- Run ONLY in a disposable database clone (every ERP migration up to 20261207130000 applied), as supabase_admin.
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

-- ---- helpers of this file
-- save_field as p_user with a jsonb config; returns the error reason, the error text, or 'ok'
create function pg_temp.sfr(p_user text,p_table text,p_type text,p_name text,p_cfg jsonb) returns text language sql as $$
  select coalesce(d->>'reason',d->>'error','ok') from (select pg_temp.det(p_user,
    format('select public.app_erp_save_field(%L::jsonb)',
      jsonb_build_object('table_id',pg_temp.fx(p_table),'type',p_type,'name_fa',p_name,'name_en',p_name,'config',p_cfg)::text)) d) x;
$$;
-- save_field edit of an existing field (p_extra merged in); full error detail
create function pg_temp.sfe(p_user text,p_table text,p_key text,p_extra jsonb) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_save_field(%L::jsonb)',
    (jsonb_build_object('table_id',pg_temp.fx(p_table),'id',pg_temp.fx(p_key))||p_extra)::text));
$$;
-- create as the admin and keep the id under p_key
create function pg_temp.mkx(p_key text,p_table text,p_type text,p_name text,p_cfg jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format('select public.app_erp_save_field(%L::jsonb)',
    jsonb_build_object('table_id',pg_temp.fx(p_table),'type',p_type,'name_fa',p_name,'name_en',p_name,'config',p_cfg)::text))->>'id')::uuid);
end; $$;
-- the reverse field of an owner link field, kept under p_rkey
create function pg_temp.keyrev(p_rkey text,p_key text) returns void language plpgsql as $$
begin
  insert into sl_fx select p_rkey,id from public.erp_fields where config->>'reverse_field_id'=pg_temp.fx(p_key)::text;
end; $$;
-- retire / restore as the admin: error detail or {"ok": true}
create function pg_temp.rt(p_key text,p_active boolean) returns jsonb language sql as $$
  select pg_temp.det('admin',format('select public.app_erp_retire_field(%L,%s)',pg_temp.fx(p_key),p_active::text));
$$;
create function pg_temp.ct(p_key text,p_type text,p_dry boolean) returns jsonb language sql as $$
  select pg_temp.det('admin',format('select public.app_erp_change_type(%L,%L,null,%s)',pg_temp.fx(p_key),p_type,p_dry::text));
$$;
create function pg_temp.edge(p_field text,p_from text,p_to text,p_pos int) returns void language sql as $$
  insert into public.erp_links(company_id,field_id,from_row,to_row,position)
    values(pg_temp.fx('company'),pg_temp.fx(p_field),pg_temp.fx(p_from),pg_temp.fx(p_to),p_pos);
$$;
create function pg_temp.tbl(p_key text,p_module text,p_fa text,p_en text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format('select public.app_erp_save_table(%L::jsonb)',
    jsonb_build_object('module_id',pg_temp.fx(p_module),'name_fa',p_fa,'name_en',p_en)::text))->>'id')::uuid);
end; $$;
create function pg_temp.fld(p_key text) returns jsonb language sql as $$
  select private.erp_field_json(pg_temp.fx(p_key));
$$;
create function pg_temp.expect(p_label text,p_actual jsonb,p_expected jsonb) returns void language sql as $$
  select pg_temp.expect(p_label,p_actual::text,p_expected::text);
$$;
-- ---------------------------------------------------------------- helpers of this file
create temp table v0(k text primary key,v int);
create function pg_temp.snap(p_label text,p_row text) returns void language sql as $$
  insert into v0 select p_label,version from public.erp_rows where id=pg_temp.fx(p_row);
$$;
create function pg_temp.dv(p_label text,p_row text) returns int language sql as $$
  select r.version-v.v from public.erp_rows r,v0 v where r.id=pg_temp.fx(p_row) and v.k=p_label;
$$;
-- save as p_user from the row's current version
create function pg_temp.s(p_user text,p_row text,p_cells text) returns jsonb language sql as $$
  select pg_temp.srd(p_user,p_row,(select version from public.erp_rows where id=pg_temp.fx(p_row)),'1000000',p_cells);
$$;
create function pg_temp.sb(p_user text,p_row text,p_base int,p_cells text) returns jsonb language sql as $$
  select pg_temp.srd(p_user,p_row,p_base,'1000000',p_cells);
$$;
-- reason of a failed call, or 'ok'
create function pg_temp.rs(p_d jsonb) returns text language sql as $$
  select case when p_d->>'ok'='true' then 'ok' else coalesce(p_d->>'reason',p_d->>'error') end;
$$;

-- ---------------------------------------------------------------- helpers of Task 1
create function pg_temp.ids(variadic p_keys text[]) returns jsonb language sql as $$
  select coalesce(jsonb_agg(to_jsonb(pg_temp.fx(k)::text) order by o),'[]'::jsonb) from unnest(p_keys) with ordinality t(k,o);
$$;
create function pg_temp.lastlog(p_row text,p_field text) returns jsonb language sql as $$
  select jsonb_build_object('old',old,'new',new) from public.erp_changes
   where row_id=pg_temp.fx(p_row) and field_id=pg_temp.fx(p_field) order by seq desc limit 1;
$$;
-- private.erp_cell on a fixture field as the admin: result text, or the error reason
create function pg_temp.ec(p_field text,p_val text,p_old text) returns text language plpgsql as $$
declare v_f public.erp_fields; v_r jsonb; d text;
begin
  perform pg_temp.login('admin');
  select * into v_f from public.erp_fields where id=pg_temp.fx(p_field);
  begin
    if p_old is null then v_r:=private.erp_cell(v_f,pg_temp.sub(p_val)::jsonb);
    else v_r:=private.erp_cell(v_f,pg_temp.sub(p_val)::jsonb,pg_temp.sub(p_old)::jsonb); end if;
    return coalesce(v_r::text,'null');
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    return coalesce((d::jsonb)->>'reason',sqlstate||' '||sqlerrm);
  end;
end; $$;
-- app_erp_rows as p_user with a jsonb query: result, or error detail
create function pg_temp.q(p_user text,p_table text,p_query jsonb) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx(p_table),p_query::text));
$$;
create function pg_temp.qr(p_user text,p_table text,p_query jsonb) returns jsonb language sql as $$
  select pg_temp.as_json(p_user,format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx(p_table),p_query::text));
$$;
-- keys of the rows of a result, in order
create function pg_temp.qk(p_res jsonb) returns text language sql as $$
  select coalesce(string_agg(coalesce(f.k,'?'),',' order by t.o),'')
    from jsonb_array_elements(p_res->'rows') with ordinality t(e,o) left join sl_fx f on f.id=(t.e->>'id')::uuid;
$$;
create function pg_temp.qs(p_res jsonb) returns text language sql as $$
  select coalesce(string_agg(coalesce(f.k,'?'),',' order by f.k),'')
    from jsonb_array_elements(p_res->'rows') t(e) left join sl_fx f on f.id=(t.e->>'id')::uuid;
$$;
create function pg_temp.qt(p_user text,p_table text,p_query jsonb) returns text language sql as $$
  select (pg_temp.qr(p_user,p_table,p_query)->>'total');
$$;
-- one filter condition on a field key
create function pg_temp.cond(p_field text,p_op text,p_val jsonb) returns jsonb language sql as $$
  select jsonb_build_object('filter',jsonb_build_object('mode','and','conds',
    jsonb_build_array(jsonb_build_object('field',pg_temp.fx(p_field),'op',p_op)||case when p_val is null then '{}'::jsonb else jsonb_build_object('value',p_val) end)));
$$;
create function pg_temp.nfl(p_field text) returns int language sql as $$
  select count(*)::int from public.erp_changes where entity='row' and field_id=pg_temp.fx(p_field);
$$;

-- ---------------------------------------------------------------- fixture
do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP person multi fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','EP');
  for who in select * from (values
    ('admin','9990401001',true),('u_view','9990401002',true),('u_edit','9990401003',true),('u_none','9990401004',true),
    ('u_test','9990401005',true),('u_pa','9990401006',true),('u_pb','9990401007',true),('u_off','9990401008',false)) t(k,code,act) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,who.act);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.user_roles(user_id,role) values(pg_temp.fx('u_test'),'test-emp');
  for who in select * from (values ('r_view','u_view'),('r_edit','u_edit'),('r_none','u_none')) t(r,u) loop
    insert into public.roles(company_id,kind,name) values(v_c,'custom','PMulti'||replace(initcap(who.r),'_','')) returning id into v_role;
    insert into sl_fx values(who.r,v_role);
    insert into public.role_permissions values(v_role,'erp','read');
    insert into public.user_roles(user_id,role_id) values(pg_temp.fx(who.u),v_role);
  end loop;
end $$;

insert into sl_fx select 'M1',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"PM M","name_en":"PM M EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Records','Records EN');
select pg_temp.tbl('T2','M1','Customers','Customers EN');
select pg_temp.tbl('T3','M1','Queries','Queries EN');
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx(t),
  format('[{"role_id":"%s","level":"view"},{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_view'),pg_temp.fx('r_edit'))))
  from unnest(array['T1','T2','T3']) t;
select pg_temp.mkx('f_owner','T1','person','Owner','{"assign":true}');
select pg_temp.mkx('f_team','T1','person','Team','{"multiple":true,"assign":true}');
select pg_temp.mkx('f_rev','T1','person','Reviewer','{}');
select pg_temp.mkx('f_help','T1','person','Helpers','{"multiple":true}');
select pg_temp.mkx('f_city','T2','text','City','{}');
select pg_temp.mkx('f_cust','T1','link','Customer',jsonb_build_object('target_table_id',pg_temp.fx('T2')));
select pg_temp.keyrev('f_crev','f_cust');
select pg_temp.mkx('f_qo','T3','person','Owner','{}');
select pg_temp.mkx('f_qt','T3','person','Team','{"multiple":true}');
select pg_temp.mk('row_r1','admin','T1','{}');
select pg_temp.mk('row_r2','admin','T1','{}');
select pg_temp.mk('row_r3','admin','T1','{}');
select pg_temp.mk('row_r4','admin','T1','{}');
select pg_temp.mk('row_r5','admin','T1','{}');
select pg_temp.mk('row_r6','admin','T1','{}');
select pg_temp.mk('row_r7','admin','T1','{}');
select pg_temp.mk('row_c1','admin','T2','{}');

-- ================================================================ config_defaults
select pg_temp.expect('config_defaults: owner',pg_temp.fld('f_owner')->'config','{"multiple": false, "assign": true}'::jsonb);
select pg_temp.expect('config_defaults: new field without config',pg_temp.fld('f_rev')->'config','{"multiple": false, "assign": false}'::jsonb);
select pg_temp.expect('config_defaults: team',pg_temp.fld('f_team')->'config','{"multiple": true, "assign": true}'::jsonb);
insert into sl_fx values('f_old',gen_random_uuid());
insert into public.erp_fields(id,company_id,table_id,type,name_fa,name_en,config,position,created_by,updated_by)
  values(pg_temp.fx('f_old'),pg_temp.fx('company'),pg_temp.fx('T1'),'person','Old style','Old style','{}',90,pg_temp.fx('admin'),pg_temp.fx('admin'));
select pg_temp.expect('config_defaults: old-style edited without config',
  pg_temp.rs(pg_temp.sfe('admin','T1','f_old','{"name_fa":"Old style 2"}')),'ok');
select pg_temp.expect('config_defaults: old-style keeps false / false',pg_temp.fld('f_old')->'config','{"multiple": false, "assign": false}'::jsonb);
select pg_temp.expect('config_defaults: partial config keeps the other key',
  pg_temp.rs(pg_temp.sfe('admin','T1','f_owner','{"config":{"multiple":false}}')),'ok');
select pg_temp.expect('config_defaults: assign kept',pg_temp.fld('f_owner')->'config','{"multiple": false, "assign": true}'::jsonb);
select pg_temp.expect('config_defaults: multiple "yes" is bad_value',
  pg_temp.sfr('admin','T1','person','Bad one','{"multiple":"yes"}'::jsonb),'bad_value');

-- ================================================================ cell_multi
select pg_temp.expect('cell_multi: array saved',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_team}":["{u_pb}","{u_pa}"]}')),'ok');
select pg_temp.expect('cell_multi: order kept',pg_temp.cell('row_r1','f_team')::jsonb,pg_temp.ids(variadic array['u_pb','u_pa']));
select pg_temp.expect('cell_multi: single string wrapped',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_team}":"{u_pa}"}')),'ok');
select pg_temp.expect('cell_multi: wrapped value',pg_temp.cell('row_r2','f_team')::jsonb,pg_temp.ids(variadic array['u_pa']));
select pg_temp.expect('cell_multi: duplicate',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_team}":["{u_pa}","{u_pa}"]}')),'bad_value');
select pg_temp.expect('cell_multi: 51 ids',pg_temp.rs(pg_temp.s('u_edit','row_r2',
  format('{"%s":%s}',pg_temp.fx('f_team'),(select jsonb_agg(gen_random_uuid())::text from generate_series(1,51))))),'too_many_people');
select pg_temp.expect('cell_multi: 50 ids pass the count check (then bad_person)',pg_temp.rs(pg_temp.s('u_edit','row_r2',
  format('{"%s":%s}',pg_temp.fx('f_team'),(select jsonb_agg(gen_random_uuid())::text from generate_series(1,50))))),'bad_person');
select pg_temp.expect('cell_multi: inactive person',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_team}":["{u_off}"]}')),'bad_person');
select pg_temp.expect('cell_multi: test account',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_team}":["{u_pa}","{u_test}"]}')),'bad_person');
select pg_temp.expect('cell_multi: a number is bad_value',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_team}":5}')),'bad_value');
select pg_temp.expect('cell_multi: an array of numbers is bad_value',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_team}":[5]}')),'bad_value');
select pg_temp.expect('cell_multi: [] saves',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_team}":[]}')),'ok');
select pg_temp.expect('cell_multi: [] removes the key',(pg_temp.cell('row_r2','f_team') is null)::text,'true');

-- ================================================================ cell_keep_inactive
select pg_temp.expect('cell_keep_inactive: kept with p_old (array)',pg_temp.ec('f_team','["{u_off}","{u_pa}"]','["{u_off}"]'),
  (pg_temp.ids(variadic array['u_off','u_pa']))::text);
select pg_temp.expect('cell_keep_inactive: kept with p_old (string shape)',pg_temp.ec('f_team','["{u_off}"]','"{u_off}"'),
  (pg_temp.ids(variadic array['u_off']))::text);
select pg_temp.expect('cell_keep_inactive: refused without p_old',pg_temp.ec('f_team','["{u_off}","{u_pa}"]',null),'bad_person');
select pg_temp.expect('cell_keep_inactive: another inactive id still refused',pg_temp.ec('f_team','["{u_test}"]','["{u_off}"]'),'bad_person');
select pg_temp.expect('cell_keep_inactive: 2-arg overload unchanged',pg_temp.ec('f_owner','"{u_pa}"',null),(to_jsonb(pg_temp.fx('u_pa')::text))::text);

-- ================================================================ cell_single_array
select pg_temp.expect('cell_single_array: one-item array',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_rev}":["{u_pa}"]}')),'ok');
select pg_temp.expect('cell_single_array: stored as a string',pg_temp.cell('row_r2','f_rev')::jsonb,to_jsonb(pg_temp.fx('u_pa')::text));
select pg_temp.expect('cell_single_array: two people',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_rev}":["{u_pa}","{u_pb}"]}')),'person_single');
select pg_temp.expect('cell_single_array: [] saves',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_rev}":[]}')),'ok');
select pg_temp.expect('cell_single_array: [] removes the key',(pg_temp.cell('row_r2','f_rev') is null)::text,'true');
select pg_temp.expect('cell_single_array: a string still saves',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_rev}":"{u_pb}"}')),'ok');

-- ================================================================ switch_on
select pg_temp.expect('switch_on: r3 reviewer',pg_temp.rs(pg_temp.s('u_edit','row_r3','{"{f_rev}":"{u_pa}"}')),'ok');
select pg_temp.expect('switch_on: r4 reviewer',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_rev}":"{u_pb}"}')),'ok');
select pg_temp.snap('r2','row_r2'); select pg_temp.snap('r3','row_r3'); select pg_temp.snap('r4','row_r4');
insert into v0 select 'nl_on',pg_temp.nfl('f_rev');
select pg_temp.expect('switch_on: field edit',pg_temp.rs(pg_temp.sfe('admin','T1','f_rev','{"config":{"multiple":true}}')),'ok');
select pg_temp.expect('switch_on: r3 is an array',pg_temp.cell('row_r3','f_rev')::jsonb,pg_temp.ids(variadic array['u_pa']));
select pg_temp.expect('switch_on: r4 is an array',pg_temp.cell('row_r4','f_rev')::jsonb,pg_temp.ids(variadic array['u_pb']));
select pg_temp.expect('switch_on: r3 version +1',pg_temp.dv('r3','row_r3')::text,'1');
select pg_temp.expect('switch_on: r4 version +1',pg_temp.dv('r4','row_r4')::text,'1');
select pg_temp.expect('switch_on: r2 (also set) version +1',pg_temp.dv('r2','row_r2')::text,'1');
select pg_temp.expect('switch_on: three row log entries',(pg_temp.nfl('f_rev')-(select v from v0 where k='nl_on'))::text,'3');
select pg_temp.expect('switch_on: log old / new',pg_temp.lastlog('row_r4','f_rev'),
  jsonb_build_object('old',to_jsonb(pg_temp.fx('u_pb')::text),'new',pg_temp.ids(variadic array['u_pb'])));
select pg_temp.expect('switch_on: two people now allowed',pg_temp.rs(pg_temp.s('u_edit','row_r3','{"{f_rev}":["{u_pa}","{u_pb}"]}')),'ok');
select pg_temp.expect('switch_on: no-op edit rewrites nothing',pg_temp.rs(pg_temp.sfe('admin','T1','f_rev','{"config":{"multiple":true}}')),'ok');
select pg_temp.expect('switch_on: no-op leaves r4 alone',pg_temp.dv('r4','row_r4')::text,'1');

-- ================================================================ switch_off_refused
select pg_temp.expect('switch_off_refused: reason',pg_temp.sfe('admin','T1','f_rev','{"config":{"multiple":false}}')->>'reason','person_single');
select pg_temp.expect('switch_off_refused: count',pg_temp.sfe('admin','T1','f_rev','{"config":{"multiple":false}}')->>'count','1');
select pg_temp.expect('switch_off_refused: still multiple',pg_temp.fld('f_rev')->'config'->>'multiple','true');
select pg_temp.expect('switch_off_refused: r3 back to one person',pg_temp.rs(pg_temp.s('u_edit','row_r3','{"{f_rev}":["{u_pa}"]}')),'ok');

-- ================================================================ switch_off_condition
select pg_temp.mkx('f_roll','T2','rollup','Reviewed',jsonb_build_object('link_field_id',pg_temp.fx('f_crev'),'fn','count',
  'condition',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_rev'),'op','all_of','value',pg_temp.ids(variadic array['u_pa']))))));
select pg_temp.expect('switch_off_condition: refused',pg_temp.sfe('admin','T1','f_rev','{"config":{"multiple":false}}')->>'reason','in_use');
select pg_temp.expect('switch_off_condition: names',pg_temp.sfe('admin','T1','f_rev','{"config":{"multiple":false}}')->'names','["Customers › Reviewed"]'::jsonb);
select pg_temp.expect('switch_off_condition: condition removed',pg_temp.rs(pg_temp.sfe('admin','T2','f_roll',
  jsonb_build_object('config',jsonb_build_object('link_field_id',pg_temp.fx('f_crev'),'fn','count')))),'ok');

-- ================================================================ switch_off
select pg_temp.snap('r3b','row_r3'); select pg_temp.snap('r4b','row_r4');
insert into v0 select 'nl_off',pg_temp.nfl('f_rev');
select pg_temp.expect('switch_off: allowed',pg_temp.rs(pg_temp.sfe('admin','T1','f_rev','{"config":{"multiple":false}}')),'ok');
select pg_temp.expect('switch_off: r3 string',pg_temp.cell('row_r3','f_rev')::jsonb,to_jsonb(pg_temp.fx('u_pa')::text));
select pg_temp.expect('switch_off: r4 string',pg_temp.cell('row_r4','f_rev')::jsonb,to_jsonb(pg_temp.fx('u_pb')::text));
select pg_temp.expect('switch_off: r3 version +1',pg_temp.dv('r3b','row_r3')::text,'1');
select pg_temp.expect('switch_off: r4 version +1',pg_temp.dv('r4b','row_r4')::text,'1');
select pg_temp.expect('switch_off: three log entries',(pg_temp.nfl('f_rev')-(select v from v0 where k='nl_off'))::text,'3');
select pg_temp.expect('switch_off: log',pg_temp.lastlog('row_r4','f_rev'),
  jsonb_build_object('old',pg_temp.ids(variadic array['u_pb']),'new',to_jsonb(pg_temp.fx('u_pb')::text)));

-- ================================================================ query_both_shapes
select pg_temp.mk('row_q1','admin','T3','{"{f_qo}":"{u_pa}","{f_qt}":["{u_pa}","{u_pb}"]}');
select pg_temp.mk('row_q2','admin','T3','{"{f_qo}":"{u_pb}","{f_qt}":["{u_pb}"]}');
select pg_temp.mk('row_q3','admin','T3','{"{f_qo}":"{u_edit}","{f_qt}":["{u_edit}","{u_pa}"]}');
select pg_temp.mk('row_q4','admin','T3','{}');
select pg_temp.expect('query_both_shapes: owner any_of',pg_temp.qs(pg_temp.qr('u_view','T3',pg_temp.cond('f_qo','any_of',pg_temp.ids(variadic array['u_pa'])))),'row_q1');
select pg_temp.expect('query_both_shapes: team any_of',pg_temp.qs(pg_temp.qr('u_view','T3',pg_temp.cond('f_qt','any_of',pg_temp.ids(variadic array['u_pa'])))),'row_q1,row_q3');
select pg_temp.expect('query_both_shapes: owner none_of',pg_temp.qs(pg_temp.qr('u_view','T3',pg_temp.cond('f_qo','none_of',pg_temp.ids(variadic array['u_pa'])))),'row_q2,row_q3,row_q4');
select pg_temp.expect('query_both_shapes: team none_of',pg_temp.qs(pg_temp.qr('u_view','T3',pg_temp.cond('f_qt','none_of',pg_temp.ids(variadic array['u_pa'])))),'row_q2,row_q4');
select pg_temp.expect('query_both_shapes: team all_of',pg_temp.qs(pg_temp.qr('u_view','T3',pg_temp.cond('f_qt','all_of',pg_temp.ids(variadic array['u_pa','u_pb'])))),'row_q1');
select pg_temp.expect('query_both_shapes: owner all_of refused',pg_temp.q('u_view','T3',pg_temp.cond('f_qo','all_of',pg_temp.ids(variadic array['u_pa'])))->>'reason','bad_query');
select pg_temp.expect('query_both_shapes: owner me',pg_temp.qs(pg_temp.qr('u_edit','T3',pg_temp.cond('f_qo','me',null))),'row_q3');
select pg_temp.expect('query_both_shapes: team me',pg_temp.qs(pg_temp.qr('u_edit','T3',pg_temp.cond('f_qt','me',null))),'row_q3');
select pg_temp.expect('query_both_shapes: team me for another person',pg_temp.qs(pg_temp.qr('u_view','T3',pg_temp.cond('f_qt','me',null))),'');
select pg_temp.expect('query_both_shapes: owner empty',pg_temp.qs(pg_temp.qr('u_view','T3',pg_temp.cond('f_qo','empty',null))),'row_q4');
select pg_temp.expect('query_both_shapes: team not_empty',pg_temp.qs(pg_temp.qr('u_view','T3',pg_temp.cond('f_qt','not_empty',null))),'row_q1,row_q2,row_q3');
select pg_temp.expect('query_both_shapes: sort team asc (first person)',
  pg_temp.qk(pg_temp.qr('u_view','T3',jsonb_build_object('sort',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_qt'),'dir','asc'))))),
  'row_q3,row_q1,row_q2,row_q4');
select pg_temp.expect('query_both_shapes: sort owner desc',
  pg_temp.qk(pg_temp.qr('u_view','T3',jsonb_build_object('sort',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_qo'),'dir','desc'))))),
  'row_q2,row_q1,row_q3,row_q4');
select pg_temp.expect('query_both_shapes: search a team member',pg_temp.qs(pg_temp.qr('u_view','T3',jsonb_build_object('search','u_pb'))),'row_q1,row_q2');
select pg_temp.expect('query_both_shapes: search an owner',pg_temp.qs(pg_temp.qr('u_view','T3',jsonb_build_object('search','Fixture u_edit'))),'row_q3');
select pg_temp.expect('query_both_shapes: people of a result',
  (pg_temp.qr('u_view','T3','{}'::jsonb)->'people' ? pg_temp.fx('u_pb')::text)::text,'true');

-- ================================================================ prefs_clean_all_of
select pg_temp.sfe('admin','T1','f_rev','{"config":{"multiple":true}}');
select pg_temp.expect('prefs_clean_all_of: save two all_of conds',pg_temp.det('admin',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T1'),
  jsonb_build_object('filter',jsonb_build_object('mode','and','conds',jsonb_build_array(
    jsonb_build_object('field',pg_temp.fx('f_team'),'op','all_of','value',pg_temp.ids(variadic array['u_pa'])),
    jsonb_build_object('field',pg_temp.fx('f_rev'),'op','all_of','value',pg_temp.ids(variadic array['u_pa'])))))::text)),'{"ok": true}'::jsonb);
select pg_temp.sfe('admin','T1','f_rev','{"config":{"multiple":false}}');
select pg_temp.expect('prefs_clean_all_of: only Team cond stays',
  (select jsonb_agg(c->>'field') from jsonb_array_elements(pg_temp.as_json('admin',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->'prefs'->'filter'->'conds') c),
  jsonb_build_array(pg_temp.fx('f_team')::text));
select pg_temp.expect('prefs_clean_all_of: all_of on Owner saves',pg_temp.det('admin',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T1'),
  jsonb_build_object('filter',jsonb_build_object('mode','and','conds',jsonb_build_array(
    jsonb_build_object('field',pg_temp.fx('f_owner'),'op','all_of','value',pg_temp.ids(variadic array['u_pa'])))))::text)),'{"ok": true}'::jsonb);
select pg_temp.expect('prefs_clean_all_of: but stores no cond',
  jsonb_array_length(pg_temp.as_json('admin',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->'prefs'->'filter'->'conds')::text,'0');

-- ================================================================ lookup_multi
select pg_temp.mkx('f_lkt','T2','lookup','Team of records',jsonb_build_object('link_field_id',pg_temp.fx('f_crev'),'target_field_id',pg_temp.fx('f_team')));
select pg_temp.expect('lookup_multi: r5 team',pg_temp.rs(pg_temp.s('u_edit','row_r5','{"{f_team}":["{u_pb}","{u_pa}"]}')),'ok');
select pg_temp.edge('f_cust','row_r5','row_c1',0);
select pg_temp.expect('lookup_multi: v is an array',
  pg_temp.qr('u_view','T2','{}'::jsonb)->'rows'->0->'computed'->(pg_temp.fx('f_lkt')::text)->0->'v',pg_temp.ids(variadic array['u_pb','u_pa']));
select pg_temp.expect('lookup_multi: people lists a lookup member',
  (pg_temp.qr('u_view','T2','{}'::jsonb)->'people' ? pg_temp.fx('u_pb')::text)::text,'true');

-- ================================================================ convert_to_text
select pg_temp.expect('convert_to_text: helpers saved',pg_temp.rs(pg_temp.s('u_edit','row_r6','{"{f_help}":["{u_pa}","{u_pb}"]}')),'ok');
select pg_temp.expect('convert_to_text: converts',pg_temp.rs(pg_temp.ct('f_help','text',false)),'ok');
select pg_temp.expect('convert_to_text: joined names',pg_temp.cell('row_r6','f_help')::jsonb,to_jsonb('Fixture u_pa، Fixture u_pb'::text));

-- ================================================================ is_assigned
select pg_temp.expect('is_assigned: saved',pg_temp.rs(pg_temp.s('u_edit','row_r7',
  '{"{f_owner}":"{u_pa}","{f_team}":["{u_pb}"],"{f_rev}":"{u_edit}"}')),'ok');
select pg_temp.expect('is_assigned: owner',private.erp_is_assigned(pg_temp.fx('row_r7'),pg_temp.fx('u_pa'))::text,'true');
select pg_temp.expect('is_assigned: team member',private.erp_is_assigned(pg_temp.fx('row_r7'),pg_temp.fx('u_pb'))::text,'true');
select pg_temp.expect('is_assigned: reviewer does not count',private.erp_is_assigned(pg_temp.fx('row_r7'),pg_temp.fx('u_edit'))::text,'false');
select pg_temp.expect('is_assigned: someone else',private.erp_is_assigned(pg_temp.fx('row_r7'),pg_temp.fx('u_view'))::text,'false');
select pg_temp.expect('is_assigned: another row',private.erp_is_assigned(pg_temp.fx('row_r4'),pg_temp.fx('u_pb'))::text,'false');
select pg_temp.expect('is_assigned: retire the lookup',pg_temp.rs(pg_temp.rt('f_lkt',false)),'ok');
select pg_temp.expect('is_assigned: retire Team',pg_temp.rs(pg_temp.rt('f_team',false)),'ok');
select pg_temp.expect('is_assigned: retired field no longer counts',private.erp_is_assigned(pg_temp.fx('row_r7'),pg_temp.fx('u_pb'))::text,'false');
select pg_temp.expect('is_assigned: owner still counts',private.erp_is_assigned(pg_temp.fx('row_r7'),pg_temp.fx('u_pa'))::text,'true');

rollback;
