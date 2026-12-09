-- ERP tables engine (FR-102 h) Task 2: field types — reads (computed, query, people, formulas, rollups, prefs) + strict email.
-- Run ONLY in a disposable database clone (every ERP migration up to 20261209100001 applied), as supabase_admin.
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


-- ---- helpers of this file
-- a create_row on Leads (T1) holding one cell, as u_edit: the stored cell (json text), or '<reason>/<field key>' when refused
create function pg_temp.put(p_field text,p_json text) returns text language plpgsql as $$
declare d jsonb;
begin
  d:=pg_temp.rd('u_edit',format('select public.app_erp_create_row(%L,null,%L::jsonb)',pg_temp.fx('T1'),
    jsonb_build_object(pg_temp.fx(p_field)::text,p_json::jsonb)::text));
  if d ? 'id' then
    return (select (cells->(pg_temp.fx(p_field)::text))::text from public.erp_rows where id=(d->>'id')::uuid);
  end if;
  return coalesce(d->>'reason',d::text)||'/'||pg_temp.fid(d);
end; $$;
-- put for several values, joined with |
create function pg_temp.puts(p_field text,p_vals text[]) returns text language sql as $$
  select string_agg(coalesce(pg_temp.put(p_field,v),'~'),'|' order by o) from unnest(p_vals) with ordinality t(v,o);
$$;
-- save_field on p_table for field p_field with this config (admin): error detail or {"ok":true}-like
create function pg_temp.cfg(p_table text,p_field text,p_cfg text) returns jsonb language sql as $$
  select pg_temp.det('admin',format('select public.app_erp_save_field(%L::jsonb)',
    jsonb_build_object('table_id',pg_temp.fx(p_table),'id',pg_temp.fx(p_field),'config',p_cfg::jsonb)::text));
$$;
-- change_type as admin: result (dry-run object / field json) or error detail
create function pg_temp.ct(p_field text,p_type text,p_cfg text,p_dry boolean) returns jsonb language sql as $$
  select pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,%L::jsonb,%L)',pg_temp.fx(p_field),p_type,p_cfg,p_dry));
$$;
-- superuser-made table with a primary text field; the key goes to sl_fx
create function pg_temp.oldtbl(p_key text,p_pfa text,p_pen text) returns void language plpgsql as $$
declare v_t uuid:=gen_random_uuid(); v_f uuid:=gen_random_uuid();
begin
  insert into public.erp_tables(id,company_id,module_id,name_fa,name_en) values(v_t,pg_temp.fx('company'),pg_temp.fx('M1'),p_key,p_key);
  insert into public.erp_fields(id,company_id,table_id,type,name_fa,name_en,config,position)
    values(v_f,pg_temp.fx('company'),v_t,'text',p_pfa,p_pen,'{}',0);
  update public.erp_tables set primary_field_id=v_f where id=v_t;
  insert into sl_fx values(p_key,v_t),(p_key||'_p',v_f);
end; $$;
create function pg_temp.autos(p_table text) returns text language sql as $$
  select coalesce(string_agg(type||':'||position||':'||name_fa||'/'||coalesce(name_en,'-'),',' order by position),'')
    from public.erp_fields where table_id=pg_temp.fx(p_table) and type in ('created_at','created_by','updated_at','updated_by');
$$;

-- ---------------------------------------------------------------- fixture
do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP field types writes fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','EF');
  for who in select * from (values ('admin','9990901001'),('u_edit','9990901002')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.roles(company_id,kind,name) values(v_c,'custom','FTypesEdit') returning id into v_role;
  insert into sl_fx values('r_edit',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_edit'),v_role);
end $$;

insert into sl_fx select 'M1',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"FT M1","name_en":"FT M1 EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Leads','Leads EN');
select pg_temp.tbl('T2','M1','Accounts','Accounts EN');
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T1'),
  format('[{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_edit'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T2'),
  format('[{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_edit'))));
insert into sl_fx select 'f_name',primary_field_id from public.erp_tables where id=pg_temp.fx('T1');
select pg_temp.mkx('f_email','T1','email','Email','{}');
select pg_temp.mkx('f_web','T1','url','Website','{}');
select pg_temp.mkx('f_phone','T1','phone','Phone','{}');
select pg_temp.mkx('f_disc','T1','percent','Discount','{"decimals":1}');
select pg_temp.mkx('f_time','T1','duration','Time spent','{}');
select pg_temp.mkx('f_prio','T1','rating','Priority','{}');
select pg_temp.mkx('f_prio2','T1','rating','Priority two','{}');
select pg_temp.mkx('f_no','T1','auto_number','No','{}');
select pg_temp.mkx('f_wtext','T1','text','Website text','{}');
select pg_temp.mkx('f_plain','T1','text','Plain','{}');
select pg_temp.mkx('f_amount','T1','number','Amount','{"decimals":2}');
select pg_temp.mkx('f_pc2','T1','percent','Pct two','{"decimals":1}');
select pg_temp.mkx('f_du2','T1','duration','Dur two','{}');
select pg_temp.mkx('f_n3','T1','number','Num three','{"decimals":1}');
select pg_temp.mkx('f_t3','T1','text','Text three','{}');
select pg_temp.mkx('f_per','T1','person','Owner','{"multiple":false,"assign":false}');
select pg_temp.mkx('f_link','T2','link','Leads',jsonb_build_object('target_table_id',pg_temp.fx('T1'),'multiple',true));
insert into sl_fx select 'f_cat',id from public.erp_fields where table_id=pg_temp.fx('T1') and type='created_at';
insert into sl_fx select 'f_cby',id from public.erp_fields where table_id=pg_temp.fx('T1') and type='created_by';
insert into sl_fx select 'f_uat',id from public.erp_fields where table_id=pg_temp.fx('T1') and type='updated_at';
insert into sl_fx select 'f_uby',id from public.erp_fields where table_id=pg_temp.fx('T1') and type='updated_by';

-- ---------------------------------------------------------------- values

-- ---- helpers of this file
create function pg_temp.q(p_user text,p_table text,p_query text) returns text language sql as $$
  select pg_temp.rks(pg_temp.as_json(p_user,format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx(p_table),pg_temp.sub(p_query))));
$$;
create function pg_temp.qo(p_user text,p_table text,p_query text) returns text language sql as $$
  select pg_temp.rk(pg_temp.as_json(p_user,format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx(p_table),pg_temp.sub(p_query))));
$$;
create function pg_temp.qd(p_user text,p_table text,p_query text) returns text language sql as $$
  select pg_temp.rr(pg_temp.det(p_user,format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx(p_table),pg_temp.sub(p_query))));
$$;
-- computed value of one field of one row (read as the admin)
create function pg_temp.cvt(p_table text,p_row text,p_field text) returns jsonb language plpgsql as $$
begin
  perform pg_temp.login('admin');
  return private.erp_computed(pg_temp.fx(p_table),array[pg_temp.fx(p_row)])->(pg_temp.fx(p_row)::text)->(pg_temp.fx(p_field)::text);
end; $$;
create function pg_temp.mkfx(p_key text,p_name text,p_ast jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format('select public.app_erp_save_field(%L::jsonb)',
    jsonb_build_object('table_id',pg_temp.fx('T1'),'type','formula','name_fa',p_name,'name_en',p_name,'config',jsonb_build_object('ast',p_ast))::text))->>'id')::uuid);
end; $$;
create function pg_temp.prefs(p_table text) returns jsonb language sql as $$
  select pg_temp.as_json('u_edit',format('select public.app_erp_table(%L)->''prefs''',pg_temp.fx(p_table)));
$$;

-- ---------------------------------------------------------------- strict email
select pg_temp.expect('email_mailto_injection_refused',pg_temp.puts('f_email',array['"a@b.com?cc=x@y.com"','"a,b@c.com"','"a%40@b.com"']),
  'bad_email/f_email|bad_email/f_email|bad_email/f_email');
select pg_temp.expect('email_strict_ok',pg_temp.put('f_email','"a.b+c@sub.example.co"'),'"a.b+c@sub.example.co"');
select pg_temp.expect('email_strict_other_chars_refused',pg_temp.puts('f_email',array['"a&b@c.com"','"a=b@c.com"','"a#b@c.com"','"ali@x"']),
  'bad_email/f_email|bad_email/f_email|bad_email/f_email|bad_email/f_email');

delete from public.erp_rows where table_id=pg_temp.fx('T1');
-- ---------------------------------------------------------------- prefs, table
select pg_temp.tbl('T3','M1','Empty table','Empty table EN');
select pg_temp.expect('prefs_default_shown',pg_temp.prefs('T1')->'shown','[]'::jsonb);
select pg_temp.as_scalar('u_edit',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)::text',pg_temp.fx('T1'),
  pg_temp.sub('{"shown":["{f_cby}"]}')));
select pg_temp.expect('prefs_shown_kept',pg_temp.prefs('T1')->'shown',pg_temp.sub('["{f_cby}"]')::jsonb);
select pg_temp.as_scalar('u_edit',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)::text',pg_temp.fx('T1'),
  pg_temp.sub('{"shown":["{f_email}","{f_cby}"]}')));
select pg_temp.expect('prefs_shown_foreign_dropped_on_save',pg_temp.prefs('T1')->'shown',pg_temp.sub('["{f_cby}"]')::jsonb);
select pg_temp.expect('prefs_shown_not_array_refused',
  pg_temp.det('u_edit',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T1'),'{"shown":"x"}'))->>'reason','bad_query');
update public.erp_grid_prefs set prefs=jsonb_set(prefs,'{shown}',pg_temp.sub('["{f_email}","{f_cby}"]')::jsonb)
  where user_id=pg_temp.fx('u_edit') and table_id=pg_temp.fx('T1');
select pg_temp.expect('prefs_shown_foreign_dropped',pg_temp.prefs('T1')->'shown',pg_temp.sub('["{f_cby}"]')::jsonb);
update public.erp_grid_prefs set prefs=prefs-'shown' where user_id=pg_temp.fx('u_edit') and table_id=pg_temp.fx('T1');
select pg_temp.expect('prefs_old_blob_without_shown',pg_temp.prefs('T1')->'shown','[]'::jsonb);
select pg_temp.expect('table_empty_has_rows_false',pg_temp.as_json('admin',format('select public.app_erp_table(%L)',pg_temp.fx('T3')))->>'has_rows','false');

-- ---------------------------------------------------------------- data
select pg_temp.mkx('f_lk_email','T2','lookup','LK Email',jsonb_build_object('link_field_id',pg_temp.fx('f_link'),'target_field_id',pg_temp.fx('f_email')));
select pg_temp.mkx('f_lk_cby','T2','lookup','LK Created by',jsonb_build_object('link_field_id',pg_temp.fx('f_link'),'target_field_id',pg_temp.fx('f_cby')));
select pg_temp.mkx('f_r_dur','T2','rollup','R Duration',jsonb_build_object('link_field_id',pg_temp.fx('f_link'),'target_field_id',pg_temp.fx('f_time'),'fn','sum'));
select pg_temp.mkx('f_r_prio','T2','rollup','R Priority',jsonb_build_object('link_field_id',pg_temp.fx('f_link'),'target_field_id',pg_temp.fx('f_prio'),'fn','avg'));
select pg_temp.mkx('f_r_disc','T2','rollup','R Discount',jsonb_build_object('link_field_id',pg_temp.fx('f_link'),'target_field_id',pg_temp.fx('f_disc'),'fn','avg'));
select pg_temp.mkx('f_r_cat','T2','rollup','R Created',jsonb_build_object('link_field_id',pg_temp.fx('f_link'),'target_field_id',pg_temp.fx('f_cat'),'fn','max'));
select pg_temp.mk('row_a','u_edit','T1','{"{f_name}":"A","{f_email}":"a@x.io","{f_phone}":"0912 345 6789","{f_disc}":0.125,"{f_time}":90,"{f_prio}":4}');
select pg_temp.mk('row_b','u_edit','T1','{"{f_name}":"B","{f_disc}":0.05,"{f_time}":30,"{f_prio}":5}');
select pg_temp.mk('row_c','u_edit','T1','{"{f_name}":"C","{f_prio}":5}');
select pg_temp.mk('row_d','u_edit','T1','{"{f_name}":"D","{f_amount}":200,"{f_disc}":0.1,"{f_time}":90,"{f_prio}":4}');
select pg_temp.mk('row_acc','admin','T2','{}');
update public.erp_rows set created_at=timestamptz '2026-12-09T21:00:00Z' where id=pg_temp.fx('row_a');
update public.erp_rows set created_at=timestamptz '2026-12-08T10:00:00Z' where id=pg_temp.fx('row_b');
update public.erp_rows set created_at=timestamptz '2026-12-10T10:00:00Z' where id=pg_temp.fx('row_c');
update public.erp_rows set created_at=timestamptz '2026-12-07T10:00:00Z' where id=pg_temp.fx('row_d');
insert into public.erp_links(company_id,field_id,from_row,to_row,position) values
  (pg_temp.fx('company'),pg_temp.fx('f_link'),pg_temp.fx('row_acc'),pg_temp.fx('row_a'),0),
  (pg_temp.fx('company'),pg_temp.fx('f_link'),pg_temp.fx('row_acc'),pg_temp.fx('row_b'),1),
  (pg_temp.fx('company'),pg_temp.fx('f_link'),pg_temp.fx('row_acc'),pg_temp.fx('row_c'),2);

select pg_temp.expect('table_auto_seq',pg_temp.as_json('u_edit',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->>'auto_seq',
  (select auto_seq::text from public.erp_tables where id=pg_temp.fx('T1')));
select pg_temp.expect('table_has_rows',pg_temp.as_json('u_edit',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->>'has_rows','true');

-- ---------------------------------------------------------------- people
select pg_temp.assert('people_created_by',
  pg_temp.as_json('u_edit',format('select public.app_erp_rows(%L,''{}''::jsonb)',pg_temp.fx('T1')))->'people' ? pg_temp.fx('u_edit')::text);
select pg_temp.expect('lookup_email',pg_temp.cvt('T2','row_acc','f_lk_email')->0->>'v','a@x.io');
select pg_temp.expect('lookup_created_by',pg_temp.cvt('T2','row_acc','f_lk_cby')->0->>'v',pg_temp.fx('u_edit')::text);
select pg_temp.assert('lookup_created_by_people',
  pg_temp.as_json('admin',format('select public.app_erp_rows(%L,''{}''::jsonb)',pg_temp.fx('T2')))->'people' ? pg_temp.fx('u_edit')::text);

-- ---------------------------------------------------------------- sort
select pg_temp.expect('sort_by_created_at_asc',pg_temp.qo('u_edit','T1','{"sort":[{"field":"{f_cat}","dir":"asc"}]}'),'row_d,row_b,row_a,row_c');
select pg_temp.expect('sort_by_created_at_desc',pg_temp.qo('u_edit','T1','{"sort":[{"field":"{f_cat}","dir":"desc"}]}'),'row_c,row_a,row_b,row_d');
select pg_temp.expect('sort_rating',pg_temp.qo('u_edit','T1','{"sort":[{"field":"{f_prio}","dir":"asc"},{"field":"{f_cat}","dir":"asc"}]}'),'row_d,row_a,row_b,row_c');
update public.erp_rows set created_by=pg_temp.fx('admin') where id=pg_temp.fx('row_b');
select pg_temp.assert('sort_created_by',pg_temp.qo('u_edit','T1','{"sort":[{"field":"{f_cby}","dir":"asc"}]}') like 'row_b,%');
select pg_temp.assert('sort_created_by_desc',pg_temp.qo('u_edit','T1','{"sort":[{"field":"{f_cby}","dir":"desc"}]}') like '%,row_b');
update public.erp_rows set created_by=pg_temp.fx('u_edit') where id=pg_temp.fx('row_b');

-- ---------------------------------------------------------------- filters
select pg_temp.expect('filter_percent_gt_10',pg_temp.q('u_edit','T1','{"filter":{"mode":"and","conds":[{"field":"{f_disc}","op":"gt","value":10}]}}'),'row_a');
select pg_temp.expect('filter_created_at_on_day',pg_temp.q('u_edit','T1','{"filter":{"mode":"and","conds":[{"field":"{f_cat}","op":"is","value":"2026-12-10"}]}}'),'row_a,row_c');
select pg_temp.expect('filter_created_at_other_day',pg_temp.q('u_edit','T1','{"filter":{"mode":"and","conds":[{"field":"{f_cat}","op":"is","value":"2026-12-09"}]}}'),'');
select pg_temp.expect('filter_created_at_before',pg_temp.q('u_edit','T1','{"filter":{"mode":"and","conds":[{"field":"{f_cat}","op":"before","value":"2026-12-10"}]}}'),'row_b,row_d');
select pg_temp.expect('filter_created_at_empty_refused',pg_temp.qd('u_edit','T1','{"filter":{"mode":"and","conds":[{"field":"{f_cat}","op":"empty"}]}}'),'bad_query');
select pg_temp.expect('filter_created_by_me',pg_temp.q('u_edit','T1','{"filter":{"mode":"and","conds":[{"field":"{f_cby}","op":"me"}]}}'),'row_a,row_b,row_c,row_d');
select pg_temp.expect('filter_created_by_any_of',pg_temp.q('u_edit','T1','{"filter":{"mode":"and","conds":[{"field":"{f_cby}","op":"any_of","value":["{u_edit}"]}]}}'),'row_a,row_b,row_c,row_d');
select pg_temp.expect('filter_created_by_none_of',pg_temp.q('u_edit','T1','{"filter":{"mode":"and","conds":[{"field":"{f_cby}","op":"none_of","value":["{u_edit}"]}]}}'),'');
update public.erp_rows set created_by=null where id=pg_temp.fx('row_d');
select pg_temp.expect('filter_created_by_empty',pg_temp.q('u_edit','T1','{"filter":{"mode":"and","conds":[{"field":"{f_cby}","op":"empty"}]}}'),'row_d');
update public.erp_rows set created_by=pg_temp.fx('u_edit') where id=pg_temp.fx('row_d');
select pg_temp.expect('filter_email_contains',pg_temp.q('u_edit','T1','{"filter":{"mode":"and","conds":[{"field":"{f_email}","op":"contains","value":"a@x"}]}}'),'row_a');
select pg_temp.expect('search_phone_ascii',pg_temp.q('u_edit','T1','{"search":"0912"}'),'row_a');
select pg_temp.expect('search_phone_persian',pg_temp.q('u_edit','T1','{"search":"۰۹۱۲"}'),'row_a');

-- ---------------------------------------------------------------- formulas
select pg_temp.mkfx('fm_pct','Amount times discount',jsonb_build_object('op','*','a',jsonb_build_object('f',pg_temp.fx('f_amount')),'b',jsonb_build_object('f',pg_temp.fx('f_disc'))));
select pg_temp.mkfx('fm_dur','Time plus priority',jsonb_build_object('op','+','a',jsonb_build_object('f',pg_temp.fx('f_time')),'b',jsonb_build_object('f',pg_temp.fx('f_prio'))));
select pg_temp.mkfx('fm_cat','Created plus one',jsonb_build_object('op','+','a',jsonb_build_object('f',pg_temp.fx('f_cat')),'b',jsonb_build_object('n','1')));
select pg_temp.expect('formula_reads_percent',pg_temp.cvt('T1','row_d','fm_pct')::text,'20');
select pg_temp.expect('formula_reads_duration_rating',pg_temp.cvt('T1','row_d','fm_dur')::text,'94');
select pg_temp.expect('formula_reads_created_at',pg_temp.cvt('T1','row_a','fm_cat')::text,'"2026-12-11"');
select pg_temp.expect('formula_refuses_email_reason',
  pg_temp.det('admin',format('select public.app_erp_save_field(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'type','formula','name_fa','Bad','name_en','Bad',
    'config',jsonb_build_object('ast',jsonb_build_object('f',pg_temp.fx('f_email'))))::text))->>'reason','bad_formula');
select pg_temp.expect('formula_refuses_email_kind',
  pg_temp.det('admin',format('select public.app_erp_save_field(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'type','formula','name_fa','Bad','name_en','Bad',
    'config',jsonb_build_object('ast',jsonb_build_object('f',pg_temp.fx('f_email'))))::text))->'names'->>0,'bad_kind');

-- ---------------------------------------------------------------- rollups
select pg_temp.expect('rollup_sum_duration',pg_temp.cvt('T2','row_acc','f_r_dur')::text,'120');
select pg_temp.expect('rollup_avg_rating',pg_temp.cvt('T2','row_acc','f_r_prio')::text,'4.7');
select pg_temp.expect('rollup_avg_percent',pg_temp.cvt('T2','row_acc','f_r_disc')::text,'0.088');
select pg_temp.assert('rollup_max_created_at',(pg_temp.cvt('T2','row_acc','f_r_cat') #>> '{}')::timestamptz = timestamptz '2026-12-10T10:00:00Z');

rollback;
