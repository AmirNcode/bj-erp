-- ERP tables engine (FR-102 g2) Task 2: app_erp_submit_form with p_new (new linked rows in one transaction).
-- Run ONLY in a disposable database clone (every ERP migration up to 20261208150001 applied), as supabase_admin.
-- Starts and rolls back its own transaction; fails on the first incorrect assertion.
\set ON_ERROR_STOP on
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

-- ---- helpers of this file
-- field item with a new_form
create function pg_temp.fin(p_field text,p_req boolean,p_form text) returns jsonb language sql as $$
  select pg_temp.fi(p_field,p_req)||jsonb_build_object('new_form',pg_temp.fx(p_form));
$$;
-- re-save a form (by key) as the admin with new items; returns the result or the error detail
create function pg_temp.rsf(p_key text,p_table text,p_items jsonb) returns jsonb language sql as $$
  select pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',
    jsonb_build_object('id',pg_temp.fx(p_key),'table_id',pg_temp.fx(p_table),'items',p_items)::text));
$$;
-- the item of a form json for a field key
create function pg_temp.itm(p_form jsonb,p_field text) returns jsonb language sql as $$
  select e from jsonb_array_elements(p_form->'items') e where e->>'field_id'=pg_temp.fx(p_field)::text;
$$;
create function pg_temp.af(p_user text,p_form text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select public.app_erp_form(%L)',pg_temp.fx(p_form)));
$$;
-- fixture keys of the subforms object of a form read
create function pg_temp.subk(p_d jsonb) returns text language sql as $$
  select coalesce(string_agg(coalesce(f.k,'?'),',' order by coalesce(f.k,'?')),'')
    from jsonb_object_keys(p_d->'subforms') kk(sk) left join sl_fx f on f.id=kk.sk::uuid;
$$;
create function pg_temp.hasf(p_form jsonb,p_field text) returns text language sql as $$
  select (pg_temp.itm(p_form,p_field) is not null)::text;
$$;
create function pg_temp.rev(p_key text,p_rkey text) returns void language sql as $$
  insert into sl_fx select p_rkey,id from public.erp_fields where config->>'reverse_field_id'=pg_temp.fx(p_key)::text;
$$;
create function pg_temp.nm(p_d jsonb) returns jsonb language sql as $$ select p_d->'names' $$;

-- ---------------------------------------------------------------- fixture
do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP subforms submit fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','SS');
  for who in select * from (values ('admin','9990702001'),('u_form','9990702002'),('u_cust','9990702003')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  for who in select * from (values ('r_form','u_form'),('r_cust','u_cust')) t(r,u) loop
    insert into public.roles(company_id,kind,name) values(v_c,'custom','SubS'||replace(initcap(who.r),'_','')) returning id into v_role;
    insert into sl_fx values(who.r,v_role);
    insert into public.role_permissions values(v_role,'erp','read');
    insert into public.user_roles(user_id,role_id) values(pg_temp.fx(who.u),v_role);
  end loop;
end $$;

insert into sl_fx select 'M1',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"SubS M1","name_en":"SubS M1 EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Customers','Customers EN');
select pg_temp.tbl('T2','M1','Contacts','Contacts EN');
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T1'),
  format('[{"role_id":"%s","level":"form"},{"role_id":"%s","level":"form"}]',pg_temp.fx('r_form'),pg_temp.fx('r_cust'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T2'),
  format('[{"role_id":"%s","level":"form"},{"role_id":"%s","level":"view"}]',pg_temp.fx('r_form'),pg_temp.fx('r_cust'))));
insert into sl_fx select 'f_cname',primary_field_id from public.erp_tables where id=pg_temp.fx('T1');
insert into sl_fx select 'f_pname',primary_field_id from public.erp_tables where id=pg_temp.fx('T2');
select pg_temp.mkx('f_mobile','T2','text','Mobile','{}');
select pg_temp.mkx('f_owner','T2','person','Owner','{"multiple":false,"assign":true}');
select pg_temp.mkx('f_cp','T1','link','Contact person',jsonb_build_object('target_table_id',pg_temp.fx('T2'),'multiple',true));
select pg_temp.rev('f_cp','f_cur');
select pg_temp.as_scalar('admin',format('select public.app_erp_save_field(%L::jsonb)::text',
  jsonb_build_object('table_id',pg_temp.fx('T2'),'id',pg_temp.fx('f_cur'),'name_fa','Current company','name_en','Current company',
    'config',jsonb_build_object('multiple',false))::text));
select pg_temp.mkx('f_prev','T2','link','Previous company',jsonb_build_object('target_table_id',pg_temp.fx('T1'),'multiple',true));
select pg_temp.rev('f_prev','f_former');
select pg_temp.as_scalar('admin',format('select public.app_erp_save_field(%L::jsonb)::text',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'id',pg_temp.fx('f_former'),'name_fa','Former contacts','name_en','Former contacts')::text));
select pg_temp.mkform('fm_nc','T2',jsonb_build_object('kind','create','name_fa','New contact','name_en','New contact','items',jsonb_build_array(
  pg_temp.fi('f_pname',true),pg_temp.fi('f_mobile',false),pg_temp.fi('f_owner',false),pg_temp.fi('f_cur',false))));
select pg_temp.mkform('fm_ac','T1',jsonb_build_object('kind','create','name_fa','Add customer','name_en','Add customer','items',jsonb_build_array(
  pg_temp.fi('f_cname',true),pg_temp.fin('f_cp',true,'fm_nc'))));
select pg_temp.mkform('fm_uc','T1',jsonb_build_object('kind','update','name_fa','Update customer','name_en','Update customer','items',jsonb_build_array(
  pg_temp.fi('f_cname',false),pg_temp.fin('f_cp',false,'fm_nc'))));
select pg_temp.mkform('fm_acb','T1',jsonb_build_object('kind','create','name_fa','Add customer B','name_en','Add customer B','items',jsonb_build_array(
  pg_temp.fi('f_cname',false),pg_temp.fin('f_former',false,'fm_nc'))));
-- nested setting (A4): New contact points back at Add customer
select pg_temp.expect('fixture: nested re-save ok',pg_temp.rsf('fm_nc','T2',jsonb_build_array(
  pg_temp.fi('f_pname',true),pg_temp.fi('f_mobile',false),pg_temp.fi('f_owner',false),pg_temp.fi('f_cur',false),
  pg_temp.fin('f_prev',false,'fm_ac')))->>'version','2');

-- ---------------------------------------------------------------- helpers of this file (submit)
create temp table res(k text primary key,d jsonb);
insert into sl_fx select 'row_n'||g,gen_random_uuid() from generate_series(1,60) g;
insert into sl_fx values('op_1',gen_random_uuid()),('op_2',gen_random_uuid());
-- SQL text of a submit with p_new
create function pg_temp.nsql(p_form text,p_cells text,p_new text,p_row text,p_base text,p_op text,p_fver text) returns text language sql as $$
  select format('select public.app_erp_submit_form(%L,%s,1000000,%L::jsonb,%L,%s,%L,%L::jsonb)',pg_temp.fx(p_form),
    coalesce(p_fver,pg_temp.fv(p_form)),pg_temp.sub(p_cells),case when p_row is null then null else pg_temp.fx(p_row) end,
    coalesce(p_base,'null'),case when p_op is null then null else pg_temp.fx(p_op) end,pg_temp.sub(p_new));
$$;
create function pg_temp.sn(p_user text,p_form text,p_cells text,p_new text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,pg_temp.nsql(p_form,p_cells,p_new,null,null,null,null));
$$;
create function pg_temp.sno(p_user text,p_form text,p_cells text,p_new text,p_op text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,pg_temp.nsql(p_form,p_cells,p_new,null,null,p_op,null));
$$;
create function pg_temp.snu(p_user text,p_form text,p_row text,p_cells text,p_new text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,pg_temp.nsql(p_form,p_cells,p_new,p_row,pg_temp.ver(p_row),null,null));
$$;
-- one p_new entry for New contact (current form version)
create function pg_temp.ne(p_id text,p_field text,p_cells text) returns text language sql as $$
  select format('{"id":"{row_%s}","form":"{fm_nc}","form_version":%s,"field":"{%s}","cells":%s}',p_id,pg_temp.fv('fm_nc'),p_field,p_cells);
$$;
create function pg_temp.nl(p_entries text) returns text language sql as $$ select '['||p_entries||']' $$;
-- 'reason/new_row key' of an error detail
create function pg_temp.rn(p_d jsonb) returns text language sql as $$
  select coalesce(p_d->>'reason','?')||'/'||coalesce((select k from sl_fx where id=(p_d->>'new_row')::uuid),'-');
$$;
create function pg_temp.side(p_row text,p_field text) returns text language sql as $$
  select coalesce((select string_agg(coalesce(f.k,'?'),',' order by t.o)
    from unnest(private.erp_link_side((select x from public.erp_fields x where x.id=pg_temp.fx(p_field)),pg_temp.fx(p_row)))
         with ordinality t(u,o) left join sl_fx f on f.id=t.u),'');
$$;
create function pg_temp.nrk(p_d jsonb) returns text language sql as $$
  select coalesce(string_agg(coalesce(f.k,'?'),',' order by t.o),'')
    from jsonb_array_elements(p_d->'new_rows') with ordinality t(e,o) left join sl_fx f on f.id=(t.e->>'id')::uuid;
$$;
create function pg_temp.nrp(p_d jsonb) returns text language sql as $$
  select coalesce(string_agg(t.e->>'p',',' order by t.o),'') from jsonb_array_elements(p_d->'new_rows') with ordinality t(e,o);
$$;
create function pg_temp.made(p_keys text[]) returns text language sql as $$
  select count(*)::text from public.erp_rows where id in (select id from sl_fx where k=any(p_keys));
$$;
create function pg_temp.cnt(p_table text) returns text language sql as $$
  select count(*)::text from public.erp_rows where table_id=pg_temp.fx(p_table);
$$;
create function pg_temp.cust(p_name text) returns text language sql as $$
  select count(*)::text from public.erp_rows where table_id=pg_temp.fx('T1') and cells->>(pg_temp.fx('f_cname')::text)=p_name;
$$;

-- ---------------------------------------------------------------- tests
select pg_temp.mk('row_c1','admin','T2','{"{f_pname}":"C1"}');
select pg_temp.mk('row_cf','admin','T2','{"{f_pname}":"Cfree"}');
select pg_temp.mk('row_a','admin','T1','{"{f_cname}":"Alpha","{f_cp}":["{row_c1}"]}');

-- create_with_new
insert into res select 'cw',pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Cust1","{f_cp}":["{row_cf}","{row_n1}","{row_n2}"]}',
  pg_temp.nl(pg_temp.ne('n1','f_cp','{"{f_pname}":"N1"}')||','||pg_temp.ne('n2','f_cp','{"{f_pname}":"N2"}')));
insert into sl_fx select 'row_cw',(d->>'id')::uuid from res where k='cw';
select pg_temp.expect('create_with_new: new_rows ids',pg_temp.nrk((select d from res where k='cw')),'row_n1,row_n2');
select pg_temp.expect('create_with_new: new_rows p',pg_temp.nrp((select d from res where k='cw')),'N1,N2');
select pg_temp.expect('create_with_new: new_rows table',
  (select string_agg(distinct e->>'table_id',',') from res,jsonb_array_elements(d->'new_rows') e where k='cw'),pg_temp.fx('T2')::text);
select pg_temp.expect('create_with_new: owner side order',pg_temp.side('row_cw','f_cp'),'row_cf,row_n1,row_n2');
select pg_temp.expect('create_with_new: reverse side',pg_temp.side('row_n1','f_cur'),'row_cw');
select pg_temp.expect('create_with_new: created_by',(select count(*)::text from public.erp_rows
  where id in (pg_temp.fx('row_n1'),pg_temp.fx('row_n2')) and created_by=pg_temp.fx('u_form')),'2');

-- log_form_ids
select pg_temp.expect('log_form_ids: new row create entry',(select string_agg(distinct (form_id=pg_temp.fx('fm_nc'))::text,',')
  from public.erp_changes where row_id=pg_temp.fx('row_n1') and op='create' and entity='row'),'true');
select pg_temp.expect('log_form_ids: customer entries',(select count(*)::text from public.erp_changes
  where row_id=pg_temp.fx('row_cw') and form_id is distinct from pg_temp.fx('fm_ac')),'0');
select pg_temp.expect('log_form_ids: reverse-side entries on the new row',(select count(*)::text from public.erp_changes
  where row_id=pg_temp.fx('row_n1') and op='update' and form_id is distinct from pg_temp.fx('fm_ac')),'0');

-- create_with_new_reverse_side (Add customer B: parent link is the reverse side)
insert into res select 'cb',pg_temp.sn('u_form','fm_acb','{"{f_cname}":"CustB","{f_former}":{"added":["{row_n3}"],"removed":[]}}',
  pg_temp.nl(pg_temp.ne('n3','f_former','{"{f_pname}":"N3"}')));
insert into sl_fx select 'row_cb',(d->>'id')::uuid from res where k='cb';
select pg_temp.expect('create_with_new_reverse_side: created',pg_temp.nrk((select d from res where k='cb')),'row_n3');
select pg_temp.expect('create_with_new_reverse_side: link',pg_temp.side('row_n3','f_prev'),'row_cb');

-- update_with_new
insert into res select 'uw',pg_temp.snu('u_form','fm_uc','row_cw','{"{f_cp}":{"added":["{row_n4}"],"removed":[]}}',
  pg_temp.nl(pg_temp.ne('n4','f_cp','{"{f_pname}":"N4"}')));
select pg_temp.expect('update_with_new: created',pg_temp.nrk((select d from res where k='uw')),'row_n4');
select pg_temp.expect('update_with_new: linked',pg_temp.side('row_cw','f_cp'),'row_cf,row_n1,row_n2,row_n4');
select pg_temp.expect('update_with_new: reverse',pg_temp.side('row_n4','f_cur'),'row_cw');

-- orphan / double / wrong field / removed / dup ids
select pg_temp.expect('orphan_refused',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Orph","{f_cp}":["{row_cf}"]}',
  pg_temp.nl(pg_temp.ne('n5','f_cp','{"{f_pname}":"N5"}')))),'bad_value/row_n5');
select pg_temp.expect('orphan_refused: nothing created',pg_temp.cust('Orph')||pg_temp.made(array['row_n5']),'00');
select pg_temp.expect('double_ref_refused',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Dbl","{f_cp}":["{row_n6}","{row_n6}"]}',
  pg_temp.nl(pg_temp.ne('n6','f_cp','{"{f_pname}":"N6"}')))),'bad_value/row_n6');
select pg_temp.expect('wrong_field_refused',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Wrg","{f_cp}":["{row_n7}"]}',
  pg_temp.nl(pg_temp.ne('n7','f_cname','{"{f_pname}":"N7"}')))),'bad_value/row_n7');
select pg_temp.expect('wrong_field_refused: nothing created',pg_temp.cust('Wrg')||pg_temp.made(array['row_n7']),'00');
select pg_temp.expect('removed_ref_refused',pg_temp.rn(pg_temp.snu('u_form','fm_uc','row_cw','{"{f_cp}":{"added":[],"removed":["{row_n8}"]}}',
  pg_temp.nl(pg_temp.ne('n8','f_cp','{"{f_pname}":"N8"}')))),'bad_value/row_n8');
select pg_temp.expect('dup_ids_refused: two entries',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Dup","{f_cp}":["{row_n9}"]}',
  pg_temp.nl(pg_temp.ne('n9','f_cp','{"{f_pname}":"N9"}')||','||pg_temp.ne('n9','f_cp','{"{f_pname}":"N9"}')))),'bad_value/row_n9');
select pg_temp.expect('dup_ids_refused: id = p_row',pg_temp.rn(pg_temp.snu('u_form','fm_uc','row_cw','{"{f_cp}":["{row_cw}"]}',
  pg_temp.nl(pg_temp.ne('cw','f_cp','{"{f_pname}":"X"}')))),'bad_value/row_cw');

-- too_many_new
select pg_temp.expect('too_many_new: 21',coalesce(pg_temp.sn('u_form','fm_ac',
  '{"{f_cname}":"Many21","{f_cp}":['||(select string_agg('"{row_n'||g||'}"',',') from generate_series(40,60) g)||']}',
  pg_temp.nl((select string_agg(pg_temp.ne('n'||g,'f_cp','{"{f_pname}":"X"}'),',') from generate_series(40,60) g)))->>'reason','?'),'too_many_new');
select pg_temp.expect('too_many_new: 20 ok',jsonb_array_length(pg_temp.sn('u_form','fm_ac',
  '{"{f_cname}":"Many20","{f_cp}":['||(select string_agg('"{row_n'||g||'}"',',') from generate_series(40,59) g)||']}',
  pg_temp.nl((select string_agg(pg_temp.ne('n'||g,'f_cp','{"{f_pname}":"X"}'),',') from generate_series(40,59) g)))->'new_rows')::text,'20');

-- new_id_exists
select pg_temp.expect('new_id_exists',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Ex","{f_cp}":["{row_c1}"]}',
  pg_temp.nl(pg_temp.ne('c1','f_cp','{"{f_pname}":"Ex"}')))),'bad_value/row_c1');

-- bad_shape
select pg_temp.expect('bad_shape: not an array',pg_temp.sn('u_form','fm_ac','{"{f_cname}":"S1","{f_cp}":["{row_cf}"]}','{}')->>'reason','bad_value');
select pg_temp.expect('bad_shape: missing key',pg_temp.sn('u_form','fm_ac','{"{f_cname}":"S2","{f_cp}":["{row_n11}"]}',
  '[{"id":"{row_n11}","form":"{fm_nc}","field":"{f_cp}","cells":{}}]')->>'reason','bad_value');
select pg_temp.expect('bad_shape: extra key',pg_temp.sn('u_form','fm_ac','{"{f_cname}":"S3","{f_cp}":["{row_n11}"]}',
  replace(pg_temp.nl(pg_temp.ne('n11','f_cp','{"{f_pname}":"x"}')),'"cells"','"zzz":1,"cells"'))->>'reason','bad_value');
select pg_temp.expect('bad_shape: cells not object',pg_temp.sn('u_form','fm_ac','{"{f_cname}":"S4","{f_cp}":["{row_n11}"]}',
  pg_temp.nl(pg_temp.ne('n11','f_cp','[]')))->>'reason','bad_value');
select pg_temp.expect('bad_shape: form_version string',pg_temp.sn('u_form','fm_ac','{"{f_cname}":"S5","{f_cp}":["{row_n11}"]}',
  replace(pg_temp.nl(pg_temp.ne('n11','f_cp','{"{f_pname}":"x"}')),'"form_version":'||pg_temp.fv('fm_nc'),'"form_version":"'||pg_temp.fv('fm_nc')||'"'))->>'reason','bad_value');
select pg_temp.expect('bad_shape: nothing created',pg_temp.cust('S1')||pg_temp.cust('S2')||pg_temp.cust('S3')||pg_temp.cust('S4')||pg_temp.cust('S5'),'00000');

-- new_row_forbidden_without_form
select pg_temp.expect('new_row_forbidden_without_form',pg_temp.rn(pg_temp.sn('u_cust','fm_ac','{"{f_cname}":"Forb","{f_cp}":["{row_n12}"]}',
  pg_temp.nl(pg_temp.ne('n12','f_cp','{"{f_pname}":"N12"}')))),'?/row_n12');
select pg_temp.expect('new_row_forbidden_without_form: nothing created',pg_temp.cust('Forb')||pg_temp.made(array['row_n12']),'00');

-- child_assign_forbidden
select pg_temp.expect('child_assign_forbidden',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Asg","{f_cp}":["{row_n13}"]}',
  pg_temp.nl(pg_temp.ne('n13','f_cp','{"{f_pname}":"N13","{f_owner}":"{u_form}"}')))),'?/row_n13');

-- back_link_refused
select pg_temp.expect('back_link_refused',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Back","{f_cp}":["{row_n14}"]}',
  pg_temp.nl(pg_temp.ne('n14','f_cp','{"{f_pname}":"N14","{f_cur}":["{row_a}"]}')))),'bad_value/row_n14');
select pg_temp.expect('back_link_refused: field',pg_temp.fid(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Back","{f_cp}":["{row_n14}"]}',
  pg_temp.nl(pg_temp.ne('n14','f_cp','{"{f_pname}":"N14","{f_cur}":["{row_a}"]}')))),'f_cur');

-- child_links_new_refused
select pg_temp.expect('child_links_new_refused',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Cln","{f_cp}":["{row_n15}","{row_n16}"]}',
  pg_temp.nl(pg_temp.ne('n15','f_cp','{"{f_pname}":"N15"}')||','||pg_temp.ne('n16','f_cp','{"{f_pname}":"N16","{f_prev}":["{row_n15}"]}')))),
  'bad_value/row_n16');
select pg_temp.expect('child_links_new_refused: nothing created',pg_temp.cust('Cln')||pg_temp.made(array['row_n15','row_n16']),'00');

-- child_required_rolls_back
create temp table cnts(k text primary key,c1 text,c2 text);
insert into cnts values('before',pg_temp.cnt('T1'),pg_temp.cnt('T2'));
select pg_temp.expect('child_required_rolls_back: reason',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Creq","{f_cp}":["{row_n17}"]}',
  pg_temp.nl(pg_temp.ne('n17','f_cp','{}')))),'required/row_n17');
select pg_temp.expect('child_required_rolls_back: names',pg_temp.names(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Creq","{f_cp}":["{row_n17}"]}',
  pg_temp.nl(pg_temp.ne('n17','f_cp','{}')))),'f_pname');
select pg_temp.expect('child_required_rolls_back: nothing created',pg_temp.cnt('T1')||'/'||pg_temp.cnt('T2'),
  (select c1||'/'||c2 from cnts where k='before'));

-- child_required_back_link_ok
select pg_temp.expect('child_required_back_link_ok: re-save required',pg_temp.rsf('fm_nc','T2',jsonb_build_array(
  pg_temp.fi('f_pname',true),pg_temp.fi('f_mobile',false),pg_temp.fi('f_owner',false),pg_temp.fi('f_cur',true),
  pg_temp.fin('f_prev',false,'fm_ac')))->>'id',pg_temp.fx('fm_nc')::text);
select pg_temp.expect('child_required_back_link_ok',pg_temp.nrk(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Cbl","{f_cp}":["{row_n18}"]}',
  pg_temp.nl(pg_temp.ne('n18','f_cp','{"{f_pname}":"N18"}')))),'row_n18');
select pg_temp.expect('child_required_back_link_ok: re-save back',pg_temp.rsf('fm_nc','T2',jsonb_build_array(
  pg_temp.fi('f_pname',true),pg_temp.fi('f_mobile',false),pg_temp.fi('f_owner',false),pg_temp.fi('f_cur',false),
  pg_temp.fin('f_prev',false,'fm_ac')))->>'id',pg_temp.fx('fm_nc')::text);

-- parent_required_rolls_back
select pg_temp.expect('parent_required_rolls_back',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cp}":["{row_n19}"]}',
  pg_temp.nl(pg_temp.ne('n19','f_cp','{"{f_pname}":"N19"}')))),'required/-');
select pg_temp.expect('parent_required_rolls_back: names',pg_temp.names(pg_temp.sn('u_form','fm_ac','{"{f_cp}":["{row_n19}"]}',
  pg_temp.nl(pg_temp.ne('n19','f_cp','{"{f_pname}":"N19"}')))),'f_cname');
select pg_temp.expect('parent_required_rolls_back: n19 not created',pg_temp.made(array['row_n19']),'0');

-- child_form_version
select pg_temp.expect('child_form_version',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Cfv","{f_cp}":["{row_n20}"]}',
  pg_temp.nl(replace(pg_temp.ne('n20','f_cp','{"{f_pname}":"N20"}'),'"form_version":'||pg_temp.fv('fm_nc'),'"form_version":1')))),'form/row_n20');
select pg_temp.expect('child_form_version: form_id',(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Cfv","{f_cp}":["{row_n20}"]}',
  pg_temp.nl(replace(pg_temp.ne('n20','f_cp','{"{f_pname}":"N20"}'),'"form_version":'||pg_temp.fv('fm_nc'),'"form_version":1')))->>'form_id'),
  pg_temp.fx('fm_nc')::text);

-- child_form_retired
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_form(%L,false)::text',pg_temp.fx('fm_nc')));
select pg_temp.expect('child_form_retired',pg_temp.rn(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Cfr","{f_cp}":["{row_n21}"]}',
  pg_temp.nl(pg_temp.ne('n21','f_cp','{"{f_pname}":"N21"}')))),'bad_value/row_n21');
select pg_temp.expect('child_form_retired: field',pg_temp.fid(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Cfr","{f_cp}":["{row_n21}"]}',
  pg_temp.nl(pg_temp.ne('n21','f_cp','{"{f_pname}":"N21"}')))),'f_cp');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_form(%L,true)::text',pg_temp.fx('fm_nc')));

-- link_taken_from_form
select pg_temp.expect('link_taken_from_form: reason',pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Taken","{f_cp}":["{row_c1}","{row_n22}"]}',
  pg_temp.nl(pg_temp.ne('n22','f_cp','{"{f_pname}":"N22"}')))->>'reason','link_single');
select pg_temp.expect('link_taken_from_form: clash field',pg_temp.fid(jsonb_build_object('field_id',
  pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Taken","{f_cp}":["{row_c1}","{row_n22}"]}',
  pg_temp.nl(pg_temp.ne('n22','f_cp','{"{f_pname}":"N22"}')))->>'clash_field_id')),'f_cur');
select pg_temp.expect('link_taken_from_form: names',(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Taken","{f_cp}":["{row_c1}","{row_n22}"]}',
  pg_temp.nl(pg_temp.ne('n22','f_cp','{"{f_pname}":"N22"}')))->'names')::text,'["C1", "Alpha"]');
select pg_temp.expect('link_taken_from_form: no new_row key',(pg_temp.sn('u_form','fm_ac','{"{f_cname}":"Taken","{f_cp}":["{row_c1}","{row_n22}"]}',
  pg_temp.nl(pg_temp.ne('n22','f_cp','{"{f_pname}":"N22"}'))) ? 'new_row')::text,'false');
select pg_temp.expect('link_taken_from_form: nothing created',pg_temp.cust('Taken')||pg_temp.made(array['row_n22']),'00');

-- replay_returns_new_rows
insert into res select 'rp1',pg_temp.sno('u_form','fm_ac','{"{f_cname}":"Replay","{f_cp}":["{row_n23}"]}',
  pg_temp.nl(pg_temp.ne('n23','f_cp','{"{f_pname}":"N23"}')),'op_1');
insert into res select 'rp2',pg_temp.sno('u_form','fm_ac','{"{f_cname}":"Replay","{f_cp}":["{row_n23}"]}',
  pg_temp.nl(pg_temp.ne('n23','f_cp','{"{f_pname}":"N23"}')),'op_1');
select pg_temp.expect('replay_returns_new_rows: has new_rows',pg_temp.nrk((select d from res where k='rp1')),'row_n23');
select pg_temp.expect('replay_returns_new_rows: equal',(select d::text from res where k='rp2'),(select d::text from res where k='rp1'));
select pg_temp.expect('replay_returns_new_rows: once',pg_temp.cust('Replay')||pg_temp.made(array['row_n23']),'11');

-- no_new_rows_shape
insert into res select 'np1',pg_temp.sno('u_form','fm_acb','{"{f_cname}":"Plain"}',null,'op_2');
insert into res select 'np2',pg_temp.sno('u_form','fm_acb','{"{f_cname}":"Plain"}',null,'op_2');
select pg_temp.expect('no_new_rows_shape',(select (d->'new_rows')::text from res where k='np1'),'[]');
select pg_temp.expect('no_new_rows_shape: replay',(select d::text from res where k='np2'),(select d::text from res where k='np1'));
select pg_temp.expect('no_new_rows_shape: once',pg_temp.cust('Plain'),'1');

-- lock_order (static)
select pg_temp.assert('lock_order',(select strpos(prosrc,'for no key update')>0
    and strpos(prosrc,'for no key update')<strpos(prosrc,'private.erp_row_create')
  from pg_proc where oid='public.app_erp_submit_form(uuid,integer,integer,jsonb,uuid,integer,uuid,jsonb,text)'::regprocedure));
-- replay_after_locks (static): the replay is checked again once the table locks are held, before any new row
select pg_temp.assert('replay_after_locks',(select (length(prosrc) - length(replace(prosrc,'private.erp_op_get',''))) / length('private.erp_op_get') = 2
    and strpos(prosrc,'for no key update') < length(prosrc) - strpos(reverse(prosrc), reverse('private.erp_op_get'))
    and length(prosrc) - strpos(reverse(prosrc), reverse('private.erp_op_get')) < strpos(prosrc,'private.erp_row_create')
  from pg_proc where oid='public.app_erp_submit_form(uuid,integer,integer,jsonb,uuid,integer,uuid,jsonb,text)'::regprocedure));
select pg_temp.expect('one overload',(select count(*)::text from pg_proc where proname='app_erp_submit_form' and pronamespace='public'::regnamespace),'1');

-- view_as_read_only (last)
set local transaction_read_only = on;
select pg_temp.expect('view_as_read_only: submit refused',
  substr(pg_temp.as_scalar('u_form',replace(pg_temp.nsql('fm_ac','{"{f_cname}":"Ro","{f_cp}":["{row_n24}"]}',
    pg_temp.nl(pg_temp.ne('n24','f_cp','{"{f_pname}":"N24"}')),null,null,null,null),'select ','select (')||')::text'),7,5),'25006');
rollback;
