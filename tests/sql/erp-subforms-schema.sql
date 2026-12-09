-- ERP tables engine (FR-102 g2) Task 1: new_form items, subforms read, named link_single refusal.
-- Run ONLY in a disposable database clone (every ERP migration up to 20261208150000 applied), as supabase_admin.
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
  insert into public.companies(id,name) values(v_c,'ERP subforms schema fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','SS');
  for who in select * from (values ('admin','9990701001'),('u_form','9990701002'),('u_cust','9990701003')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  for who in select * from (values ('r_form','u_form'),('r_cust','u_cust')) t(r,u) loop
    insert into public.roles(company_id,kind,name) values(v_c,'custom','SubF'||replace(initcap(who.r),'_','')) returning id into v_role;
    insert into sl_fx values(who.r,v_role);
    insert into public.role_permissions values(v_role,'erp','read');
    insert into public.user_roles(user_id,role_id) values(pg_temp.fx(who.u),v_role);
  end loop;
end $$;

insert into sl_fx select 'M1',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"SubF M1","name_en":"SubF M1 EN"}')$q$)->>'id')::uuid;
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

-- ---------------------------------------------------------------- tests
-- save_new_form_ok
select pg_temp.expect('save_new_form_ok: read keeps it',pg_temp.itm(pg_temp.af('admin','fm_ac'),'f_cp')->>'new_form',pg_temp.fx('fm_nc')::text);
select pg_temp.expect('save_new_form_ok: save result keeps it',
  pg_temp.itm(pg_temp.rsf('fm_ac','T1',jsonb_build_array(pg_temp.fi('f_cname',true),pg_temp.fin('f_cp',true,'fm_nc'))),'f_cp')->>'new_form',
  pg_temp.fx('fm_nc')::text);

-- new_form_null_stripped
select pg_temp.expect('new_form_null_stripped',(pg_temp.itm(pg_temp.rsf('fm_ac','T1',jsonb_build_array(pg_temp.fi('f_cname',true),
  pg_temp.fi('f_cp',true)||'{"new_form":null}'::jsonb)),'f_cp') ? 'new_form')::text,'false');
select pg_temp.rsf('fm_ac','T1',jsonb_build_array(pg_temp.fi('f_cname',true),pg_temp.fin('f_cp',true,'fm_nc')));

-- bad new_form values: bad_item with the item's field
create function pg_temp.bad(p_label text,p_field text,p_items jsonb) returns void language plpgsql as $$
declare d jsonb;
begin
  d:=pg_temp.rsf('fm_ac','T1',p_items);
  perform pg_temp.expect(p_label,coalesce(d->>'reason','?')||'/'||pg_temp.fid(d),'bad_item/'||p_field);
end; $$;
select pg_temp.bad('new_form_not_link','f_cname',jsonb_build_array(pg_temp.fin('f_cname',false,'fm_nc')));
select pg_temp.mkform('fm_cu','T2',jsonb_build_object('kind','update','name_fa','Contact update','name_en','Contact update','items','[]'::jsonb));
select pg_temp.bad('new_form_update_form','f_cp',jsonb_build_array(pg_temp.fin('f_cp',false,'fm_cu')));
select pg_temp.bad('new_form_other_table','f_cp',jsonb_build_array(pg_temp.fin('f_cp',false,'fm_ac')));
select pg_temp.bad('new_form_bad_uuid','f_cp',jsonb_build_array(pg_temp.fi('f_cp',false)||'{"new_form":"x"}'::jsonb));
select pg_temp.bad('new_form_not_string','f_cp',jsonb_build_array(pg_temp.fi('f_cp',false)||'{"new_form":5}'::jsonb));
select pg_temp.bad('new_form_unknown','f_cp',jsonb_build_array(pg_temp.fi('f_cp',false)||jsonb_build_object('new_form',gen_random_uuid())));
select pg_temp.mkform('fm_foreign','T2',jsonb_build_object('kind','create','name_fa','Foreign contact form','name_en','Foreign contact form','items','[]'::jsonb));
insert into public.companies(id,name) values(gen_random_uuid(),'ERP subforms other company');
update public.erp_forms set company_id=(select id from public.companies where name='ERP subforms other company') where id=pg_temp.fx('fm_foreign');
select pg_temp.bad('new_form_other_company','f_cp',jsonb_build_array(pg_temp.fin('f_cp',false,'fm_foreign')));
update public.erp_forms set company_id=pg_temp.fx('company') where id=pg_temp.fx('fm_foreign');

-- new_form_retired_child_kept
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_form(%L,false)::text',pg_temp.fx('fm_nc')));
select pg_temp.expect('new_form_retired_child_kept: re-save',
  pg_temp.itm(pg_temp.rsf('fm_ac','T1',jsonb_build_array(pg_temp.fi('f_cname',true),pg_temp.fin('f_cp',true,'fm_nc'))),'f_cp')->>'new_form',
  pg_temp.fx('fm_nc')::text);
select pg_temp.expect('subforms_absent_when_retired: child retired',pg_temp.subk(pg_temp.af('admin','fm_ac')),'');
select pg_temp.expect('subforms_absent_when_retired: item keeps new_form',
  pg_temp.itm(pg_temp.af('admin','fm_ac'),'f_cp')->>'new_form',pg_temp.fx('fm_nc')::text);
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_form(%L,true)::text',pg_temp.fx('fm_nc')));
select pg_temp.expect('subforms_absent_when_retired: restored',pg_temp.subk(pg_temp.af('admin','fm_ac')),'fm_nc');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,true)::text',pg_temp.fx('T2')));
select pg_temp.expect('subforms_absent_when_retired: table retired',pg_temp.subk(pg_temp.af('admin','fm_ac')),'');
select pg_temp.expect('subforms_absent_when_retired: table retired keeps new_form',
  pg_temp.itm(pg_temp.af('admin','fm_ac'),'f_cp')->>'new_form',pg_temp.fx('fm_nc')::text);
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,false)::text',pg_temp.fx('T2')));
select pg_temp.expect('subforms_absent_when_retired: table restored',pg_temp.subk(pg_temp.af('admin','fm_ac')),'fm_nc');

-- subforms_present
create function pg_temp.sp() returns jsonb language sql as $$
  select pg_temp.af('u_form','fm_ac')->'subforms'->(pg_temp.fx('fm_nc')::text);
$$;
select pg_temp.expect('subforms_present: one key',pg_temp.subk(pg_temp.af('u_form','fm_ac')),'fm_nc');
select pg_temp.expect('subforms_present: no Current company item',pg_temp.hasf(pg_temp.sp(),'f_cur'),'false');
select pg_temp.expect('subforms_present: Previous company without new_form',
  (pg_temp.hasf(pg_temp.sp(),'f_prev')||'/'||(pg_temp.itm(pg_temp.sp(),'f_prev') ? 'new_form')),'true/false');
select pg_temp.expect('subforms_present: no item with new_form',
  (select count(*)::text from jsonb_array_elements(pg_temp.sp()->'items') e where e ? 'new_form'),'0');
select pg_temp.expect('subforms_present: fields hold Name and Mobile',
  (select count(*)::text from jsonb_array_elements(pg_temp.sp()->'fields') e where (e->>'id') in (pg_temp.fx('f_pname')::text,pg_temp.fx('f_mobile')::text)),'2');
select pg_temp.expect('subforms_present: child version',pg_temp.sp()->>'version',pg_temp.fv('fm_nc'));
select pg_temp.expect('subforms_present: child has no subforms key',(pg_temp.sp() ? 'subforms')::text,'false');

-- subforms_no_recursion
select pg_temp.expect('subforms_no_recursion: ok and one key',pg_temp.subk(pg_temp.af('admin','fm_nc')),'fm_ac');
select pg_temp.expect('subforms_no_recursion: Contact person kept, new_form dropped',
  (select (pg_temp.hasf(e,'f_cp')||'/'||(pg_temp.itm(e,'f_cp') ? 'new_form')||'/'||(e ? 'subforms'))
     from (select pg_temp.af('admin','fm_nc')->'subforms'->(pg_temp.fx('fm_ac')::text) e) q),'true/false/false');

-- subforms_back_link_by_parent
select pg_temp.expect('subforms_back_link_by_parent: Previous company hidden, Current company kept',
  (select pg_temp.hasf(e,'f_prev')||'/'||pg_temp.hasf(e,'f_cur')
     from (select pg_temp.af('admin','fm_acb')->'subforms'->(pg_temp.fx('fm_nc')::text) e) q),'false/true');

-- subforms_absent_without_access
select pg_temp.expect('subforms_absent_without_access',pg_temp.subk(pg_temp.af('u_cust','fm_ac')),'');
select pg_temp.expect('subforms_absent_without_access: key present',(pg_temp.af('u_cust','fm_ac')->'subforms')::text,'{}');

-- link_single names
select pg_temp.mk('row_c1','admin','T2','{"{f_pname}":"C1"}');
select pg_temp.mk('row_c2','admin','T2','{"{f_pname}":"C2"}');
select pg_temp.mk('row_c3','admin','T2','{"{f_pname}":"C3"}');
select pg_temp.mk('row_a','admin','T1','{"{f_cname}":"Alpha","{f_cp}":["{row_c1}"]}');
select pg_temp.mk('row_b','admin','T1','{"{f_cname}":"Beta"}');
create function pg_temp.lsd(p_d jsonb) returns text language sql as $$
  select coalesce(p_d->>'reason','?')||'/'||pg_temp.fid(p_d)||'/'||coalesce((select k from sl_fx where id=(p_d->>'clash_field_id')::uuid),'-')
    ||'/'||coalesce(p_d->>'clash_name_en','-')||'/'||coalesce((p_d->'names')::text,'-');
$$;
select pg_temp.expect('link_single_names_owner_side',
  pg_temp.lsd(pg_temp.s('admin','row_b','{"{f_cp}":["{row_c1}"]}')),
  'link_single/f_cp/f_cur/Current company/["C1", "Alpha"]');
select pg_temp.as_scalar('admin',format('select public.app_erp_save_field(%L::jsonb)::text',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'id',pg_temp.fx('f_cp'),'config',jsonb_build_object('multiple',false))::text));
select pg_temp.expect('link_single_names_reverse_side',
  pg_temp.lsd(pg_temp.s('admin','row_c2',format('{"%s":{"added":["%s"],"removed":[]}}',pg_temp.fx('f_cur'),pg_temp.fx('row_a')))),
  'link_single/f_cur/f_cp/Contact person/["Alpha", "C1"]');
select pg_temp.as_scalar('admin',format('select public.app_erp_save_field(%L::jsonb)::text',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'id',pg_temp.fx('f_cp'),'config',jsonb_build_object('multiple',true))::text));
select pg_temp.expect('link_single_own_cell_unchanged',
  pg_temp.s('admin','row_c3',format('{"%s":["%s","%s"]}',pg_temp.fx('f_cur'),pg_temp.fx('row_a'),pg_temp.fx('row_b')))::text,
  jsonb_build_object('reason','link_single','field_id',pg_temp.fx('f_cur'))::text);

-- row_title
select pg_temp.expect('row_title: text primary',private.erp_row_title(pg_temp.fx('row_c1')),'C1');
select pg_temp.tbl('T3','M1','Numbers','Numbers EN');
select pg_temp.mkx('f_num','T3','number','Qty','{}');
select pg_temp.mk('row_n1','admin','T3','{"{f_num}":12}');
select pg_temp.as_scalar('admin',format('select public.app_erp_set_primary(%L,%L)::text',pg_temp.fx('T3'),pg_temp.fx('f_num')));
select pg_temp.expect('row_title: number primary',private.erp_row_title(pg_temp.fx('row_n1')),'12');
select pg_temp.tbl('T4','M1','Autos','Autos EN');
select pg_temp.mkx('f_auto','T4','auto_number','No','{}');
select pg_temp.mk('row_x1','admin','T4','{}');
select pg_temp.expect('row_title: auto number',private.erp_row_title(pg_temp.fx('row_x1')),
  '#'||(select auto_no::text from public.erp_rows where id=pg_temp.fx('row_x1')));
select pg_temp.tbl('T5','M1','Plain','Plain EN');
select pg_temp.mk('row_p1','admin','T5','{}');
select pg_temp.expect('row_title: empty',private.erp_row_title(pg_temp.fx('row_p1')),'—');

-- view_as_read_only (last)
set local transaction_read_only = on;
select pg_temp.expect('view_as_read_only: subforms read',pg_temp.subk(pg_temp.af('u_form','fm_ac')),'fm_nc');
rollback;
