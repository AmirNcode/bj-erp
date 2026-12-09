-- ERP tables engine (FR-102 h) Task 1: field types, automatic columns, Next number, type changes (writes).
-- Run ONLY in a disposable database clone (every ERP migration up to 20261209100000 applied), as supabase_admin.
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
select pg_temp.expect('email_ok',pg_temp.put('f_email','" Ali@Example.com "'),'"Ali@Example.com"');
select pg_temp.expect('email_refused',pg_temp.puts('f_email',array['"ali@"','"a b@x.io"','"ali@x"']),
  'bad_email/f_email|bad_email/f_email|bad_email/f_email');
select pg_temp.expect('url_scheme_added',pg_temp.puts('f_web',array['"example.com"','"example.com:8080/x"']),
  '"https://example.com"|"https://example.com:8080/x"');
select pg_temp.expect('url_kept',pg_temp.put('f_web','"HTTP://A.io"'),'"HTTP://A.io"');
select pg_temp.expect('url_refused',pg_temp.puts('f_web',array['"javascript:alert(1)"','"JAVASCRIPT:alert(1)"','" data:text/html,x"',
  '"ftp://x.io"','"mailto:a@b.io"','"http://"','"https://a b.io"']),
  'bad_url/f_web|bad_url/f_web|bad_url/f_web|bad_url/f_web|bad_url/f_web|bad_url/f_web|bad_url/f_web');
select pg_temp.expect('phone_persian_digits',pg_temp.put('f_phone','"۰۹۱۲ ۳۴۵ ۶۷۸۹"'),'"0912 345 6789"');
select pg_temp.expect('phone_ok',pg_temp.put('f_phone','"+98 (21) 1234-5678"'),'"+98 (21) 1234-5678"');
select pg_temp.expect('phone_refused',pg_temp.puts('f_phone',array['"123"','"12a45"','"++98 1234"']),
  'bad_phone/f_phone|bad_phone/f_phone|bad_phone/f_phone');
select pg_temp.expect('percent_negative_ok',pg_temp.put('f_disc','-0.05'),'-0.05');
select pg_temp.expect('percent_rounded',pg_temp.put('f_disc','0.12345678'),'0.123457');
select pg_temp.expect('percent_string_refused',pg_temp.put('f_disc','"0.1"'),'bad_percent/f_disc');
select pg_temp.expect('duration_ok',pg_temp.puts('f_time',array['90','599999']),'90|599999');
select pg_temp.expect('duration_refused',pg_temp.puts('f_time',array['600000','1.5','-1']),
  'bad_duration/f_time|bad_duration/f_time|bad_duration/f_time');
select pg_temp.expect('rating_ok',pg_temp.put('f_prio','4'),'4');
select pg_temp.expect('rating_refused',pg_temp.puts('f_prio',array['6','0','2.5']),
  'bad_rating/f_prio|bad_rating/f_prio|bad_rating/f_prio');
select pg_temp.expect('automatic_in_cells_refused',pg_temp.put('f_cby','"x"'),'bad_value/f_cby');

-- rating max
select pg_temp.mk('row_p4','u_edit','T1','{"{f_prio2}":4}');
select pg_temp.mk('row_p5','u_edit','T1','{"{f_prio2}":5}');
select pg_temp.expect('rating_max_lower_refused_count',
  (select d->>'reason'||'/'||(d->>'count')||'/'||(d->>'max') from (select pg_temp.cfg('T1','f_prio2','{"max":3}') d) x),'rating_above_max/2/3');
select pg_temp.expect('rating_max_too_high',pg_temp.rr(pg_temp.cfg('T1','f_prio2','{"max":11}')),'bad_value');
select pg_temp.expect('rating_max_same_ok',pg_temp.rr(pg_temp.cfg('T1','f_prio2','{"max":5}')),'ok');

-- ---------------------------------------------------------------- automatic columns
select pg_temp.tbl('T3','M1','Fresh','Fresh EN');
select pg_temp.expect('four_auto_on_new_table: fields',pg_temp.autos('T3'),
  'created_at:1:زمان ایجاد/Created time,created_by:2:ایجادکننده/Created by,updated_at:3:زمان آخرین تغییر/Last modified time,updated_by:4:آخرین تغییردهنده/Last modified by');
select pg_temp.expect('four_auto_on_new_table: schema_version',(select schema_version::text from public.erp_tables where id=pg_temp.fx('T3')),'1');
select pg_temp.expect('four_auto_on_new_table: six creates',(select count(*)::text from public.erp_changes
  where table_id=pg_temp.fx('T3') and op='create'),'6');

-- existing table, no JWT
select set_config('request.jwt.claims','',true);
select pg_temp.oldtbl('Old','Name','Name');
select pg_temp.expect('four_auto_on_existing_table: added',(select private.erp_auto_columns(pg_temp.fx('Old'))::text),'4');
select pg_temp.expect('four_auto_on_existing_table: fields',(select count(*)::text from public.erp_fields
  where table_id=pg_temp.fx('Old') and type in ('created_at','created_by','updated_at','updated_by')),'4');
select pg_temp.expect('four_auto_on_existing_table: log company',(select count(*)::text from public.erp_changes
  where table_id=pg_temp.fx('Old') and op='create' and entity='field' and company_id=pg_temp.fx('company')),'4');
select pg_temp.expect('four_auto_on_existing_table: second call',(select private.erp_auto_columns(pg_temp.fx('Old'))::text),'0');
select pg_temp.expect('four_auto_on_existing_table: still four',(select count(*)::text from public.erp_fields
  where table_id=pg_temp.fx('Old') and type in ('created_at','created_by','updated_at','updated_by')),'4');

-- takeover keeps the id
select pg_temp.oldtbl('Old2','Name','Name');
insert into sl_fx values('f_x',gen_random_uuid());
insert into public.erp_fields(id,company_id,table_id,type,name_fa,name_en,config,position)
  values(pg_temp.fx('f_x'),pg_temp.fx('company'),pg_temp.fx('Old2'),'text','ایجادکننده','Created by','{}',1);
insert into sl_fx values('row_x',gen_random_uuid());
insert into public.erp_rows(id,company_id,table_id,cells,updated_at)
  values(pg_temp.fx('row_x'),pg_temp.fx('company'),pg_temp.fx('Old2'),jsonb_build_object(pg_temp.fx('f_x')::text,'Ali'),'2026-01-01T00:00:00Z');
select pg_temp.expect('takeover_keeps_id: returns',(select private.erp_auto_columns(pg_temp.fx('Old2'))::text),'4');
select pg_temp.expect('takeover_keeps_id: field',(select type||':'||position||':'||name_fa||'/'||name_en||':'||config::text
  from public.erp_fields where id=pg_temp.fx('f_x')),'created_by:1:ایجادکننده/Created by:{}');
select pg_temp.expect('takeover_keeps_id: one created_by',(select count(*)::text from public.erp_fields
  where table_id=pg_temp.fx('Old2') and type='created_by'),'1');
select pg_temp.expect('takeover_keeps_id: cell gone',(select (cells ? pg_temp.fx('f_x')::text)::text from public.erp_rows where id=pg_temp.fx('row_x')),'false');
select pg_temp.expect('takeover_keeps_id: version',(select version::text from public.erp_rows where id=pg_temp.fx('row_x')),'2');
select pg_temp.expect('takeover_keeps_id: not stamped',(select updated_at::text from public.erp_rows where id=pg_temp.fx('row_x')),'2026-01-01 00:00:00+00');
select pg_temp.expect('takeover_keeps_id: logged',(select count(*)::text||'/'||min(old::text) from public.erp_changes
  where row_id=pg_temp.fx('row_x') and field_id=pg_temp.fx('f_x')),'1/"Ali"');

-- takeover skips the primary field
select pg_temp.oldtbl('Old3','زمان ایجاد','Created time');
select pg_temp.expect('takeover_skips_primary: returns',(select private.erp_auto_columns(pg_temp.fx('Old3'))::text),'4');
select pg_temp.expect('takeover_skips_primary: primary kept',(select type from public.erp_fields where id=pg_temp.fx('Old3_p')),'text');
select pg_temp.expect('takeover_skips_primary: new field',(select name_fa||'/'||name_en from public.erp_fields
  where table_id=pg_temp.fx('Old3') and type='created_at'),'زمان ایجاد ۲/Created time 2');

-- takeover skips a link
select pg_temp.oldtbl('Old4','Name','Name');
select pg_temp.oldtbl('Old4b','Name','Name');
insert into sl_fx values('f_l1',gen_random_uuid()),('f_l2',gen_random_uuid());
insert into public.erp_fields(id,company_id,table_id,type,name_fa,name_en,config,position) values
  (pg_temp.fx('f_l1'),pg_temp.fx('company'),pg_temp.fx('Old4'),'link','آخرین تغییردهنده','Last modified by',
   jsonb_build_object('target_table_id',pg_temp.fx('Old4b'),'reverse_field_id',pg_temp.fx('f_l2'),'multiple',true,'owner',true),1),
  (pg_temp.fx('f_l2'),pg_temp.fx('company'),pg_temp.fx('Old4b'),'link','Old4','Old4',
   jsonb_build_object('target_table_id',pg_temp.fx('Old4'),'reverse_field_id',pg_temp.fx('f_l1'),'multiple',true,'owner',false),1);
select pg_temp.expect('takeover_skips_link: returns',(select private.erp_auto_columns(pg_temp.fx('Old4'))::text),'4');
select pg_temp.expect('takeover_skips_link: link kept',(select type from public.erp_fields where id=pg_temp.fx('f_l1')),'link');
select pg_temp.expect('takeover_skips_link: new field',(select name_en from public.erp_fields
  where table_id=pg_temp.fx('Old4') and type='updated_by'),'Last modified by 2');

-- takeover skips a field a formula reads
select pg_temp.oldtbl('Old5','Name','Name');
insert into sl_fx values('f_n5',gen_random_uuid()),('f_fm5',gen_random_uuid());
insert into public.erp_fields(id,company_id,table_id,type,name_fa,name_en,config,position) values
  (pg_temp.fx('f_n5'),pg_temp.fx('company'),pg_temp.fx('Old5'),'number','زمان ایجاد','Created time','{"decimals":0}',1),
  (pg_temp.fx('f_fm5'),pg_temp.fx('company'),pg_temp.fx('Old5'),'formula','Calc','Calc',
   jsonb_build_object('kind','number','reads',jsonb_build_array(pg_temp.fx('f_n5'))),2);
select pg_temp.expect('takeover_skips_formula_read: returns',(select private.erp_auto_columns(pg_temp.fx('Old5'))::text),'4');
select pg_temp.expect('takeover_skips_formula_read: kept',(select type from public.erp_fields where id=pg_temp.fx('f_n5')),'number');
select pg_temp.expect('takeover_skips_formula_read: new field',(select name_en from public.erp_fields
  where table_id=pg_temp.fx('Old5') and type='created_at'),'Created time 2');

-- save_field / retire refuse automatic columns
select pg_temp.expect('auto_not_creatable',pg_temp.rr(pg_temp.det('admin',format('select public.app_erp_save_field(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'type','created_at','name_fa','Another','name_en','Another')::text))),'automatic_column');
select pg_temp.expect('auto_not_retirable',pg_temp.rr(pg_temp.det('admin',format('select public.app_erp_retire_field(%L,false)',
  pg_temp.fx('f_cby')))),'automatic_column');
select pg_temp.expect('auto_rename_ok',pg_temp.rr(pg_temp.det('admin',format('select public.app_erp_save_field(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'id',pg_temp.fx('f_cby'),'name_fa','سازنده')::text))),'ok');
select pg_temp.expect('auto_rename_ok: name',(select name_fa from public.erp_fields where id=pg_temp.fx('f_cby')),'سازنده');

-- the four do not count toward the 200-field limit
select pg_temp.tbl('Lim','M1','Lim','Lim EN');
insert into public.erp_fields(id,company_id,table_id,type,name_fa,name_en,config,position)
  select gen_random_uuid(),pg_temp.fx('company'),pg_temp.fx('Lim'),'text','lim'||g,'lim'||g,'{}',10+g from generate_series(1,198) g;
select pg_temp.expect('auto_not_in_limit: 200th ok',pg_temp.rr(pg_temp.det('admin',format('select public.app_erp_save_field(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('Lim'),'type','text','name_fa','lim199','name_en','lim199')::text))),'ok');
select pg_temp.expect('auto_not_in_limit: 201st refused',pg_temp.rr(pg_temp.det('admin',format('select public.app_erp_save_field(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('Lim'),'type','text','name_fa','lim200','name_en','lim200')::text))),'too_many_fields');

-- ---------------------------------------------------------------- Next number
select pg_temp.expect('next_number_sets_seq: save',pg_temp.rr(pg_temp.cfg('T1','f_no','{"next_number":8100}')),'ok');
select pg_temp.mk('row_nn1','u_edit','T1','{}');
select pg_temp.expect('next_number_sets_seq: 8100',(select auto_no::text from public.erp_rows where id=pg_temp.fx('row_nn1')),'8100');
select pg_temp.expect('next_number_sets_seq: save 9900',pg_temp.rr(pg_temp.cfg('T1','f_no','{"next_number":9900}')),'ok');
select pg_temp.mk('row_nn2','u_edit','T1','{}');
select pg_temp.expect('next_number_sets_seq: 9900',(select auto_no::text from public.erp_rows where id=pg_temp.fx('row_nn2')),'9900');
select pg_temp.expect('next_number_low_refused',(select d->>'reason'||'/'||(d->>'max') from (select pg_temp.cfg('T1','f_no','{"next_number":9000}') d) x),
  'next_number_low/9900');
select pg_temp.expect('next_number_counts_deleted: delete',(select pg_temp.as_scalar('u_edit',
  format('select public.app_erp_delete_rows(array[%L]::uuid[])::text',pg_temp.fx('row_nn2')))),'1');
select pg_temp.expect('next_number_counts_deleted: 9900 refused',(select d->>'reason'||'/'||(d->>'max') from (select pg_temp.cfg('T1','f_no','{"next_number":9900}') d) x),
  'next_number_low/9900');
select pg_temp.expect('next_number_counts_deleted: 9901 ok',pg_temp.rr(pg_temp.cfg('T1','f_no','{"next_number":9901}')),'ok');
select pg_temp.expect('next_number_bad',(select string_agg(pg_temp.rr(pg_temp.cfg('T1','f_no',v)),'|' order by o)
  from unnest(array['{"next_number":0}','{"next_number":1000000000}','{"next_number":1.5}','{"next_number":"x"}']) with ordinality t(v,o)),
  'bad_value|bad_value|bad_value|bad_value');
select pg_temp.expect('next_number_bad: not an autonumber',pg_temp.rr(pg_temp.cfg('T1','f_amount','{"decimals":2,"next_number":5000}')),'bad_value');
select pg_temp.expect('next_number_logged',(select new->>'next_number' from public.erp_changes
  where field_id=pg_temp.fx('f_no') and entity='field' order by seq desc limit 1),'9901');
select pg_temp.assert('next_number_lock_order',(select strpos(prosrc,'private.erp_lock_tables(')>0
    and strpos(prosrc,'max(r.auto_no)')>0
    and strpos(prosrc,'private.erp_lock_tables(')<strpos(prosrc,'max(r.auto_no)')
    and (length(prosrc)-length(replace(prosrc,'max(r.auto_no)','')))/length('max(r.auto_no)')=1
  from pg_proc where oid='public.app_erp_save_field(jsonb)'::regprocedure));

-- start number on creation
select pg_temp.tbl('TS','M1','Numbered','Numbered EN');
select pg_temp.mk('row_s1','admin','TS','{}');
select pg_temp.mk('row_s2','admin','TS','{}');
select pg_temp.mk('row_s3','admin','TS','{}');
update public.erp_rows set created_at='2026-01-03T00:00:00Z' where id=pg_temp.fx('row_s1');
update public.erp_rows set created_at='2026-01-01T00:00:00Z' where id=pg_temp.fx('row_s2');
update public.erp_rows set created_at='2026-01-02T00:00:00Z' where id=pg_temp.fx('row_s3');
select pg_temp.mkx('f_sno','TS','auto_number','Seq','{"start_number":500}');
select pg_temp.expect('start_number_backfill',(select string_agg(auto_no::text,',' order by k) from (
  select 's'||right(f.k,1) k,r.auto_no from public.erp_rows r join sl_fx f on f.id=r.id where f.k like 'row\_s_') x),'502,500,501');
select pg_temp.mk('row_s4','admin','TS','{}');
select pg_temp.expect('start_number_backfill: next',(select auto_no::text from public.erp_rows where id=pg_temp.fx('row_s4')),'503');

-- ---------------------------------------------------------------- type changes
select pg_temp.mk('row_w1','u_edit','T1','{"{f_name}":"Row A","{f_wtext}":"a.io"}');
select pg_temp.mk('row_w2','u_edit','T1','{"{f_name}":"Row B","{f_wtext}":"a b"}');
select pg_temp.expect('change_type_failing_names',(select (d->>'failing_count')||'/'||(d#>>'{failing,0,name}')||'/'||(d#>>'{failing,0,reason}')||'/'||(d#>>'{failing,0,value}')
  from (select pg_temp.ct('f_wtext','url',null,true) d) x),'1/Row B/bad_url/a b');
select pg_temp.expect('change_type_tidies: clear',pg_temp.rr(pg_temp.s('u_edit','row_w2','{"{f_wtext}":null}')),'ok');
select pg_temp.expect('change_type_tidies: apply',pg_temp.rr(pg_temp.ct('f_wtext','url',null,false)),'ok');
select pg_temp.expect('change_type_tidies',pg_temp.cell('row_w1','f_wtext'),'"https://a.io"');

select pg_temp.mk('row_n1','u_edit','T1','{"{f_amount}":12.5}');
select pg_temp.expect('change_type_number_percent: apply',pg_temp.rr(pg_temp.ct('f_amount','percent','{"decimals":1}',false)),'ok');
select pg_temp.expect('change_type_number_percent',pg_temp.cell('row_n1','f_amount'),'0.125');
select pg_temp.expect('change_type_number_percent: back',pg_temp.rr(pg_temp.ct('f_amount','number',null,false)),'ok');
select pg_temp.expect('change_type_number_percent: back value',pg_temp.cell('row_n1','f_amount'),'12.5');

select pg_temp.mk('row_pc','u_edit','T1','{"{f_pc2}":0.125}');
select pg_temp.expect('change_type_percent_text: apply',pg_temp.rr(pg_temp.ct('f_pc2','text',null,false)),'ok');
select pg_temp.expect('change_type_percent_text',pg_temp.cell('row_pc','f_pc2'),'"12.5%"');

select pg_temp.mk('row_du','u_edit','T1','{"{f_du2}":90}');
select pg_temp.expect('change_type_duration_text: apply',pg_temp.rr(pg_temp.ct('f_du2','text',null,false)),'ok');
select pg_temp.expect('change_type_duration_text',pg_temp.cell('row_du','f_du2'),'"1:30"');

select pg_temp.mk('row_r1','u_edit','T1','{"{f_n3}":4}');
select pg_temp.mk('row_r2','u_edit','T1','{"{f_n3}":7}');
select pg_temp.mk('row_r3','u_edit','T1','{"{f_n3}":2.5}');
select pg_temp.expect('change_type_number_rating',(select (d->>'failing_count')||'/'||(select string_agg(distinct x->>'reason',',') from jsonb_array_elements(d->'failing') x)
  from (select pg_temp.ct('f_n3','rating','{"max":5}',true) d) q),'2/bad_rating');

select pg_temp.mk('row_pl','u_edit','T1','{"{f_plain}":"abc"}');
select pg_temp.expect('change_type_old_pair_reason',(select d#>>'{failing,0,reason}' from (select pg_temp.ct('f_plain','number',null,true) d) x),'not_number');

select pg_temp.expect('change_type_automatic_refused',pg_temp.rr(pg_temp.ct('f_cby','text',null,true))||'|'||pg_temp.rr(pg_temp.ct('f_plain','created_at',null,true)),
  'automatic_column|automatic_column');

select pg_temp.mk('row_ks','u_edit','T1','{"{f_t3}":"5"}');
update public.erp_rows set updated_at='2026-01-01T00:00:00Z' where id=pg_temp.fx('row_ks');
select pg_temp.expect('change_type_keeps_updated_by: apply',pg_temp.rr(pg_temp.ct('f_t3','number',null,false)),'ok');
select pg_temp.expect('change_type_keeps_updated_by',(select (updated_by=pg_temp.fx('u_edit'))::text||'/'||updated_at::text||'/'||version::text
  from public.erp_rows where id=pg_temp.fx('row_ks')),'true/2026-01-01 00:00:00+00/2');

select pg_temp.mk('row_pe','u_edit','T1','{"{f_per}":"{u_edit}"}');
update public.erp_rows set updated_at='2026-01-01T00:00:00Z' where id=pg_temp.fx('row_pe');
select pg_temp.expect('person_switch_keeps_updated_by: apply',pg_temp.rr(pg_temp.cfg('T1','f_per','{"multiple":true,"assign":false}')),'ok');
select pg_temp.expect('person_switch_keeps_updated_by',(select (updated_by=pg_temp.fx('u_edit'))::text||'/'||updated_at::text||'/'||version::text
  from public.erp_rows where id=pg_temp.fx('row_pe')),'true/2026-01-01 00:00:00+00/2');

-- regression guard: a link added from the other side stamps the linked row
select pg_temp.mk('row_ll','u_edit','T1','{"{f_name}":"Linked"}');
select pg_temp.mk('row_aa','u_edit','T2','{}');
update public.erp_rows set updated_at='2026-01-01T00:00:00Z',updated_by=null where id=pg_temp.fx('row_ll');
select pg_temp.expect('link_from_other_side_stamps: save',pg_temp.rr(pg_temp.s('u_edit','row_aa','{"{f_link}":["{row_ll}"]}')),'ok');
select pg_temp.expect('link_from_other_side_stamps',(select (updated_at>'2026-01-01T00:00:00Z')::text||'/'||(updated_by=pg_temp.fx('u_edit'))::text
  from public.erp_rows where id=pg_temp.fx('row_ll')),'true/true');

-- forms: an automatic column cannot be required
select pg_temp.expect('form_auto_not_required',pg_temp.rr(pg_temp.det('admin',format('select public.app_erp_save_form(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','create','name_fa','Auto form','name_en','Auto form','items',
    jsonb_build_array(pg_temp.fi('f_cat',true)))::text))),'bad_item');

rollback;
