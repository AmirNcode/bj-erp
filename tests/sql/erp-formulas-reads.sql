-- ERP tables engine (FR-102 c) Task 2: formula values on read (rows, lookups, rollups), linked defs, query refusals, size caps.
-- Run ONLY in a disposable database clone (every ERP migration up to 20261208140002 applied), as supabase_admin.
-- Starts and rolls back its own transaction; fails on the first incorrect assertion.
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

do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP formulas fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Formulas HQ','office','EL');
  for who in select * from (values
    ('admin','9990401001'),('u_view','9990401002'),('u_edit','9990401003'),('u_cust','9990401004'),
    ('u_none','9990401005'),('u_test','9990401006')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.user_roles(user_id,role) values(pg_temp.fx('u_test'),'test-emp');
  for who in select * from (values ('r_view','u_view'),('r_edit','u_edit'),('r_cust','u_cust'),('r_none','u_none')) t(r,u) loop
    insert into public.roles(company_id,kind,name) values(v_c,'custom','Links'||replace(initcap(who.r),'_','')) returning id into v_role;
    insert into sl_fx values(who.r,v_role);
    insert into public.role_permissions values(v_role,'erp','read');
    insert into public.user_roles(user_id,role_id) values(pg_temp.fx(who.u),v_role);
  end loop;
end $$;


-- ---------------------------------------------------------------- helpers of this file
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
-- 'ok' for a result, else the reason / error text
create function pg_temp.rs(p_d jsonb) returns text language sql as $$
  select case when p_d ? 'id' or p_d->>'ok'='true' then 'ok' else coalesce(p_d->>'reason',p_d->>'error',p_d::text) end;
$$;
-- 'bad_formula:<code>' for a formula refusal, else like rs
create function pg_temp.fc(p_d jsonb) returns text language sql as $$
  select pg_temp.rs(p_d)||coalesce(':'||(p_d->'names'->>0),'');
$$;
create function pg_temp.ids(variadic p_keys text[]) returns jsonb language sql as $$
  select coalesce(jsonb_agg(pg_temp.fx(k) order by o),'[]'::jsonb) from unnest(p_keys) with ordinality t(k,o);
$$;
-- tree builders (field keys are filled in by pg_temp.sub)
create function pg_temp.a_f(p_key text) returns text language sql as $$ select '{"f":"{'||p_key||'}"}' $$;
create function pg_temp.a_n(p_n text) returns text language sql as $$ select '{"n":"'||p_n||'"}' $$;
create function pg_temp.a_op(p_op text,p_a text,p_b text) returns text language sql as $$
  select '{"op":"'||p_op||'","a":'||p_a||',"b":'||p_b||'}' $$;
create function pg_temp.a_neg(p_a text) returns text language sql as $$ select '{"neg":'||p_a||'}' $$;
create function pg_temp.a_fn(p_fn text,variadic p_args text[]) returns text language sql as $$
  select '{"fn":"'||p_fn||'","args":['||coalesce(array_to_string(p_args,','),'')||']}' $$;
-- {"f": "<name of an Items field>"} -> {"f": "<id>"} all through a fixture tree; everything else is left alone
create function pg_temp.idmap(p jsonb) returns jsonb language plpgsql as $$
declare k text; e jsonb; o jsonb; v_id uuid;
begin
  if jsonb_typeof(p)='object' then
    if (select count(*) from jsonb_object_keys(p))=1 and p ? 'f' and jsonb_typeof(p->'f')='string' then
      select id into v_id from public.erp_fields where table_id=pg_temp.fx('T1') and name_fa=p->>'f' and active;
      if v_id is not null then return jsonb_build_object('f',v_id); end if;
      return p;
    end if;
    o:='{}'::jsonb;
    for k,e in select * from jsonb_each(p) loop o:=o||jsonb_build_object(k,pg_temp.idmap(e)); end loop;
    return o;
  elsif jsonb_typeof(p)='array' then
    return coalesce((select jsonb_agg(pg_temp.idmap(x) order by o2) from jsonb_array_elements(p) with ordinality t(x,o2)),'[]'::jsonb);
  end if;
  return p;
end; $$;
-- save a formula on Items as the admin from a tree (jsonb): the new field or the error detail
create function pg_temp.sffj(p_name text,p_ast jsonb,p_extra jsonb default '{}') returns jsonb language sql as $$
  select pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
    jsonb_build_object('table_id',pg_temp.fx('T1'),'type','formula','name_fa',p_name,'name_en',p_name,
      'config',jsonb_build_object('ast',p_ast)||p_extra)::text));
$$;
create function pg_temp.sff(p_name text,p_ast text,p_extra jsonb default '{}') returns jsonb language sql as $$
  select pg_temp.sffj(p_name,pg_temp.sub(p_ast)::jsonb,p_extra);
$$;
-- create a formula and keep its id under p_key
create function pg_temp.mkl(p_key text,p_name text,p_ast text,p_extra jsonb default '{}') returns void language plpgsql as $$
declare d jsonb;
begin
  d:=pg_temp.sff(p_name,p_ast,p_extra);
  if not d ? 'id' then raise exception 'mkl % failed: %',p_key,d; end if;
  insert into sl_fx values(p_key,(d->>'id')::uuid);
end; $$;
-- edit a formula's tree
create function pg_temp.el(p_key text,p_ast text) returns jsonb language sql as $$
  select pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
    jsonb_build_object('table_id',pg_temp.fx('T1'),'id',pg_temp.fx(p_key),
      'config',jsonb_build_object('ast',pg_temp.sub(p_ast)::jsonb))::text));
$$;
create function pg_temp.cfg(p_key text) returns jsonb language sql as $$
  select config from public.erp_fields where id=pg_temp.fx(p_key);
$$;
-- retire (false) / restore (true) several fields as the admin; fails loudly
create function pg_temp.rall(p_active boolean,variadic p_keys text[]) returns void language plpgsql as $$
declare k text; d jsonb;
begin
  foreach k in array p_keys loop
    d:=pg_temp.rt(k,p_active);
    if d->>'ok' is distinct from 'true' then raise exception 'rall % % failed: %',k,p_active,d; end if;
  end loop;
end; $$;
create function pg_temp.rt_id(p_id uuid,p_active boolean) returns jsonb language sql as $$
  select pg_temp.det('admin',format('select public.app_erp_retire_field(%L,%s)',p_id,p_active::text));
$$;
-- rollup / lookup save on Records as the admin: the new field or the error detail
create function pg_temp.mkr(p_name text,p_type text,p_fn text,p_target text) returns jsonb language sql as $$
  select pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
    jsonb_build_object('table_id',pg_temp.fx('T2'),'type',p_type,'name_fa',p_name,'name_en',p_name,
      'config',jsonb_build_object('link_field_id',pg_temp.fx('f_items'),'target_field_id',pg_temp.fx(p_target))
        ||case when p_fn is null then '{}'::jsonb else jsonb_build_object('fn',p_fn) end)::text));
$$;
create function pg_temp.fi(p_field text,p_req boolean) returns jsonb language sql as $$
  select jsonb_build_object('t','field','field_id',pg_temp.fx(p_field),'required',p_req);
$$;
create function pg_temp.mkform(p_key text,p_table text,p_json jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format('select public.app_erp_save_form(%L::jsonb)',
    (jsonb_build_object('table_id',pg_temp.fx(p_table))||p_json)::text))->>'id')::uuid);
end; $$;
-- the error detail of a private call run as the superuser
create function pg_temp.pdet(p_sql text) returns jsonb language plpgsql as $$
declare d text;
begin
  begin execute p_sql; return '{"ok": true}'::jsonb;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    return case when d like '{%' then d::jsonb else jsonb_build_object('error',sqlstate||' '||sqlerrm) end;
  end;
end; $$;
create function pg_temp.nrows(p_table text) returns text language sql as $$
  select count(*)::text from public.erp_rows where table_id=pg_temp.fx(p_table) and deleted_at is null;
$$;

-- ---------------------------------------------------------------- fixture
insert into sl_fx select 'M1',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"Sales M","name_en":"Sales M EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Items','Items EN');
select pg_temp.tbl('T2','M1','Records','Records EN');
insert into sl_fx select 'f_pn2',primary_field_id from public.erp_tables where id=pg_temp.fx('T2');
select pg_temp.mkx('f_qty','T1','number','Qty','{"decimals":0}');
select pg_temp.mkx('f_cur','T1','currency','Cur','{}');
select pg_temp.mkx('f_price','T1','money','Unit price',jsonb_build_object('currency_field_id',pg_temp.fx('f_cur'),'show_rial',true));
select pg_temp.mkx('f_fee','T1','money','Fee',jsonb_build_object('currency_field_id',pg_temp.fx('f_cur')));
select pg_temp.mkx('f_cur2','T1','currency','Cur2','{}');
select pg_temp.mkx('f_other','T1','money','Other price',jsonb_build_object('currency_field_id',pg_temp.fx('f_cur2')));
select pg_temp.mkx('f_dl','T1','date','Deadline','{}');
select pg_temp.mkx('f_note','T1','text','Note','{}');
select pg_temp.mkx('f_no','T1','auto_number','No','{}');
select pg_temp.mkx('f_items','T2','link','Items',jsonb_build_object('target_table_id',pg_temp.fx('T1'),'multiple',true));
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000f0001","iso_code":"EUR","name_fa":"EUR","decimals":2,"general_rate":600000}'));
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000f0002","iso_code":"IRR","name_fa":"IRR","decimals":0,"general_rate":1}'));
select pg_temp.as_scalar('admin',format('select public.app_erp_save_currency(%L::jsonb)::text',
  '{"id":"00000000-0000-0000-0000-0000000f0003","iso_code":"USD","name_fa":"USD","decimals":2}'));
insert into sl_fx values('cur_eur','00000000-0000-0000-0000-0000000f0001'),('cur_irr','00000000-0000-0000-0000-0000000f0002'),
  ('cur_usd','00000000-0000-0000-0000-0000000f0003');
-- working days: Friday = weekend, 2026-12-13 (a Sunday) a holiday
select pg_temp.login('admin');
insert into public.work_settings(company_id,weekend_days,work_start,work_end)
  values(pg_temp.fx('company'),'{5}','07:00','15:00');
insert into public.holidays(company_id,holiday_date,name_fa) values(pg_temp.fx('company'),'2026-12-13','تست');
-- one Items row to run compiled formulas against
select pg_temp.mk('row_s','admin','T1',
  '{"{f_qty}":3,"{f_cur}":{"c":"{cur_eur}","r":null},"{f_price}":33.335,"{f_fee}":1,"{f_dl}":"2026-12-20"}');

-- ---------------------------------------------------------------- helpers of this file
create function pg_temp.today() returns date language sql as $$ select (now() at time zone 'Asia/Tehran')::date $$;
create function pg_temp.q() returns text language sql as $$
  select '{"sort":[],"filter":{"mode":"and","conds":[]},"search":"","offset":0,"limit":100}' $$;
-- computed[field] of a row, read through app_erp_rows of its table (null when absent)
create function pg_temp.cv(p_table text,p_row text,p_field text) returns jsonb language sql as $$
  select r->'computed'->(pg_temp.fx(p_field)::text)
    from jsonb_array_elements(pg_temp.as_json('admin',format('select public.app_erp_rows(%L,%L::jsonb)',
      pg_temp.fx(p_table),pg_temp.q()))->'rows') r
   where r->>'id'=pg_temp.fx(p_row)::text;
$$;
-- an Items row: qty, price, currency key (null = no currency cell), deadline (null = none)
create function pg_temp.item(p_key text,p_qty text,p_price text,p_cur text,p_dl text default null) returns void language plpgsql as $$
declare v_c text:='{';
begin
  if p_qty is not null then v_c:=v_c||'"{f_qty}":'||p_qty||','; end if;
  if p_price is not null then v_c:=v_c||'"{f_price}":'||p_price||','; end if;
  if p_cur is not null then v_c:=v_c||'"{f_cur}":{"c":"{'||p_cur||'}","r":null},'; end if;
  if p_dl is not null then v_c:=v_c||'"{f_dl}":"'||p_dl||'",'; end if;
  perform pg_temp.mk(p_key,'admin','T1',rtrim(v_c,',')||'}');
end; $$;
-- balanced tree of n references (2n-1 nodes, depth about log2 n)
create function pg_temp.sumof(p_key text,n int) returns text language plpgsql as $$
begin
  if n<=1 then return pg_temp.a_f(p_key); end if;
  return pg_temp.a_op('+',pg_temp.sumof(p_key,n/2),pg_temp.sumof(p_key,n-n/2));
end; $$;

create function pg_temp.rowj_c(p_row text,p_field text) returns jsonb language sql as $$
  select pg_temp.as_json('admin',format('select public.app_erp_row(%L)',pg_temp.fx(p_row)))->'row'->'computed'->(pg_temp.fx(p_field)::text)
$$;

-- ================================================================ fixture formulas and rows
select pg_temp.mkl('f_l','L',pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_f('f_price')),'{"show_rial":true}');
select pg_temp.mkl('f_l1','L1',pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_f('f_price')),'{"decimals":1}');
select pg_temp.item('r_a','3','33.335','cur_eur');
select pg_temp.item('r_b','3','33.36',null);
select pg_temp.item('r_c',null,'5','cur_eur');

-- ================================================================ line_total
select pg_temp.expect('line_total',pg_temp.cv('T1','r_a','f_l'),
  jsonb_build_object('v',100.01,'c',pg_temp.fx('cur_eur'),'rial','60006000'));
-- ================================================================ money_no_entry
select pg_temp.expect('money_no_entry: L (decimals 0 fallback, no rial)',pg_temp.cv('T1','r_b','f_l'),'{"v":100,"c":null}'::jsonb);
select pg_temp.expect('money_no_entry: L1 rounded to 1',pg_temp.cv('T1','r_b','f_l1'),'{"v":100.1,"c":null}'::jsonb);
-- ================================================================ empty_input
select pg_temp.expect('empty_input',coalesce(pg_temp.cv('T1','r_c','f_l')::text,'absent'),'absent');
-- ================================================================ div_zero / cap_1e15 / number_decimals
select pg_temp.mkl('f_dz','DZ',pg_temp.a_op('/',pg_temp.a_f('f_qty'),pg_temp.a_n('0')));
select pg_temp.mkl('f_cp','CP',pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_n('1000000000000000')));
select pg_temp.mkl('f_nd','ND',pg_temp.a_op('/',pg_temp.a_f('f_qty'),pg_temp.a_n('3')),'{"decimals":2}');
select pg_temp.item('r_d','1',null,null);
select pg_temp.expect('div_zero',coalesce(pg_temp.cv('T1','r_d','f_dz')::text,'absent'),'absent');
select pg_temp.expect('cap_1e15',coalesce(pg_temp.cv('T1','r_d','f_cp')::text,'absent'),'absent');
select pg_temp.expect('number_decimals',pg_temp.cv('T1','r_d','f_nd'),'0.33'::jsonb);
-- ================================================================ days_signs / workdays_window / date_plus
select pg_temp.mkl('f_dy','DY',pg_temp.a_fn('DAYS',pg_temp.a_f('f_dl')));
select pg_temp.mkl('f_wd','WD',pg_temp.a_fn('WORKDAYS',pg_temp.a_f('f_dl')));
select pg_temp.mkl('f_dp','DP',pg_temp.a_op('+',pg_temp.a_f('f_dl'),pg_temp.a_n('3')));
select pg_temp.mkl('f_dp2','DP2',pg_temp.a_op('+',pg_temp.a_f('f_dl'),pg_temp.a_n('1.5')));
select pg_temp.item('r_m1',null,null,null,(pg_temp.today()-1)::text);
select pg_temp.item('r_z0',null,null,null,pg_temp.today()::text);
select pg_temp.item('r_p1',null,null,null,(pg_temp.today()+1)::text);
select pg_temp.item('r_e0',null,null,null,null);
select pg_temp.item('r_pf',null,null,null,(pg_temp.today()+10)::text);
select pg_temp.item('r_pb',null,null,null,(pg_temp.today()-10)::text);
select pg_temp.item('r_fx',null,null,null,'2026-12-20');
select pg_temp.expect('days_signs: overdue',pg_temp.cv('T1','r_m1','f_dy'),'-1'::jsonb);
select pg_temp.expect('days_signs: today',pg_temp.cv('T1','r_z0','f_dy'),'0'::jsonb);
select pg_temp.expect('days_signs: tomorrow',pg_temp.cv('T1','r_p1','f_dy'),'1'::jsonb);
select pg_temp.expect('days_signs: empty',coalesce(pg_temp.cv('T1','r_e0','f_dy')::text,'absent'),'absent');
select pg_temp.expect('workdays_window: forward',pg_temp.cv('T1','r_pf','f_wd'),
  to_jsonb(private.erp_workdays(pg_temp.fx('company'),pg_temp.today(),pg_temp.today()+10)));
select pg_temp.expect('workdays_window: backward',pg_temp.cv('T1','r_pb','f_wd'),
  to_jsonb(private.erp_workdays(pg_temp.fx('company'),pg_temp.today(),pg_temp.today()-10)));
select pg_temp.expect('workdays_window: today is 0',coalesce(pg_temp.cv('T1','r_z0','f_wd')::text,'absent'),'0');
select pg_temp.expect('date_plus',pg_temp.cv('T1','r_fx','f_dp'),'"2026-12-23"'::jsonb);
select pg_temp.expect('date_plus: 1.5 rounds to 2',pg_temp.cv('T1','r_fx','f_dp2'),'"2026-12-22"'::jsonb);
-- date_range: a date past 0001-01-01 .. 9999-12-31 is empty, never a read error (10 steps of -100000 days: before year 1)
select pg_temp.mkl('f_dr','DR',(select string_agg('{"op":"-","a":','')||'{"f":"{f_dl}"}'||string_agg(',"b":{"n":"100000"}}','')
  from generate_series(1,10)));
select pg_temp.expect('date_range: far past reads as empty, rows still load',
  coalesce(pg_temp.cv('T1','r_fx','f_dr')::text,'absent')||'/'||(pg_temp.cv('T1','r_fx','f_dp')#>>'{}'),'absent/2026-12-23');
select pg_temp.expect('date_range: 9999-12-31 + 1 is empty',coalesce(private.erp_date_add('9999-12-31',1)::text,'null'),'null');
select pg_temp.expect('date_range: 0001-01-01 is kept',private.erp_date_add('0001-01-02',-1)::text,'0001-01-01');
-- ================================================================ formula_of_formula (B reads L's finished value)
select pg_temp.mkl('f_b','B',pg_temp.a_op('*',pg_temp.a_f('f_l'),pg_temp.a_n('3')));
select pg_temp.item('r_e','1','0.335','cur_eur');
select pg_temp.expect('formula_of_formula: L',pg_temp.cv('T1','r_e','f_l')->'v','0.34'::jsonb);
select pg_temp.expect('formula_of_formula: B uses the rounded L',pg_temp.cv('T1','r_e','f_b')->'v','1.02'::jsonb);

-- ================================================================ rollups / lookups on Records
select pg_temp.mk('rec1','admin','T2','{"{f_pn2}":"R1"}');
select pg_temp.mk('rec2','admin','T2','{"{f_pn2}":"R2"}');
select pg_temp.mk('rec3','admin','T2','{"{f_pn2}":"R3"}');
select pg_temp.mk('rec4','admin','T2','{"{f_pn2}":"R4"}');
select pg_temp.mk('rec5','admin','T2','{"{f_pn2}":"R5"}');
select pg_temp.item('i1','1','33.335','cur_eur');
select pg_temp.item('i2','1','33.335','cur_eur');
select pg_temp.item('i3','1','33.335','cur_eur');
select pg_temp.item('j_eur','1','33.335','cur_eur');
select pg_temp.item('j_irr','2','10','cur_irr');
select pg_temp.item('j_usd','1','5','cur_usd');
select pg_temp.item('k1',null,null,null,'2026-12-20');
select pg_temp.item('k2',null,null,null,'2026-12-10');
select pg_temp.item('c1','2','1','cur_eur');
select pg_temp.item('c2',null,'1','cur_eur');
select pg_temp.edge('f_items','rec1','i1',1);
select pg_temp.edge('f_items','rec1','i2',2);
select pg_temp.edge('f_items','rec1','i3',3);
select pg_temp.edge('f_items','rec2','j_eur',1);
select pg_temp.edge('f_items','rec2','j_irr',2);
select pg_temp.edge('f_items','rec3','k1',1);
select pg_temp.edge('f_items','rec3','k2',2);
select pg_temp.edge('f_items','rec4','c1',1);
select pg_temp.edge('f_items','rec4','c2',2);
select pg_temp.edge('f_items','rec5','r_a',1);
insert into sl_fx values('f_total',(pg_temp.mkr('Total','rollup','sum','f_l')->>'id')::uuid);
insert into sl_fx values('f_mind',(pg_temp.mkr('MinDate','rollup','min','f_dp')->>'id')::uuid);
insert into sl_fx values('f_cnt',(pg_temp.mkr('Filled','rollup','count_filled','f_l')->>'id')::uuid);
insert into sl_fx values('f_lk',(pg_temp.mkr('LK','lookup',null,'f_l')->>'id')::uuid);
insert into sl_fx values('f_lkb',(pg_temp.mkr('LKB','lookup',null,'f_b')->>'id')::uuid);

select pg_temp.expect('rollup_sum_rounded_lines: sum of displayed lines, not of raw products',
  pg_temp.cv('T2','rec1','f_total'),
  jsonb_build_object('subtotals',jsonb_build_array(jsonb_build_object('c',pg_temp.fx('cur_eur'),'amount',100.02)),
    'rial','60012000','missing_rate',false));
select pg_temp.expect('rollup_money_formula_two_currencies',pg_temp.cv('T2','rec2','f_total'),
  jsonb_build_object('subtotals',jsonb_build_array(jsonb_build_object('c',pg_temp.fx('cur_eur'),'amount',33.34),
    jsonb_build_object('c',pg_temp.fx('cur_irr'),'amount',20)),'rial','20004020','missing_rate',false));
select pg_temp.edge('f_items','rec2','j_usd',3);
select pg_temp.expect('rollup_money_formula_two_currencies: a currency without a rate',pg_temp.cv('T2','rec2','f_total')->'rial','null'::jsonb);
select pg_temp.expect('rollup_money_formula_two_currencies: missing_rate',pg_temp.cv('T2','rec2','f_total')->'missing_rate','true'::jsonb);
select pg_temp.expect('rollup_min_date_formula',pg_temp.cv('T2','rec3','f_mind'),'"2026-12-13"'::jsonb);
select pg_temp.expect('rollup_count_filled_formula',pg_temp.cv('T2','rec4','f_cnt'),'1'::jsonb);
select pg_temp.expect('lookup_formula',pg_temp.cv('T2','rec5','f_lk'),
  jsonb_build_array(jsonb_build_object('row',pg_temp.fx('r_a'),'v',100.01,'c',pg_temp.fx('cur_eur'),'rial','60006000')));
select pg_temp.expect('lookup_formula: of a formula of a formula',pg_temp.cv('T2','rec5','f_lkb')->0->'v','300.03'::jsonb);

-- ================================================================ linked_defs_chain
select pg_temp.expect('linked_defs_chain: formula, the formula it reads and their inputs are present',
  (select string_agg(e->>'name_fa',',' order by e->>'name_fa')
     from jsonb_array_elements(pg_temp.as_json('admin',format('select public.app_erp_table(%L)',pg_temp.fx('T2')))
       ->'linked'->(pg_temp.fx('T1')::text)->'fields') e
    where e->>'name_fa' in ('L','B','Qty','Unit price','DP')),
  'B,DP,L,Qty,Unit price');

-- ================================================================ query_refuses_formula
select pg_temp.expect('query_refuses_formula: sort',pg_temp.rs(pg_temp.det('admin',format('select public.app_erp_rows(%L,%L::jsonb)',
  pg_temp.fx('T1'),pg_temp.sub('{"sort":[{"field":"{f_l}","dir":"asc"}],"filter":{"mode":"and","conds":[]},"search":"","offset":0,"limit":10}')))),'bad_query');
select pg_temp.expect('query_refuses_formula: filter',pg_temp.rs(pg_temp.det('admin',format('select public.app_erp_rows(%L,%L::jsonb)',
  pg_temp.fx('T1'),pg_temp.sub('{"sort":[],"filter":{"mode":"and","conds":[{"field":"{f_l}","op":"not_empty"}]},"search":"","offset":0,"limit":10}')))),'bad_query');
select pg_temp.as_scalar('admin',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)::text',pg_temp.fx('T1'),pg_temp.sub(
  '{"sort":[{"field":"{f_l}","dir":"asc"},{"field":"{f_qty}","dir":"desc"}],"filter":{"mode":"and","conds":[{"field":"{f_l}","op":"not_empty"}]},"hidden":[],"widths":{}}')));
select pg_temp.expect('query_refuses_formula: prefs drop the formula sort',
  (select prefs->'sort' from public.erp_grid_prefs where user_id=pg_temp.fx('admin') and table_id=pg_temp.fx('T1')),
  jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_qty')::text,'dir','desc')));
select pg_temp.expect('query_refuses_formula: prefs drop the formula filter',
  (select prefs->'filter'->'conds' from public.erp_grid_prefs where user_id=pg_temp.fx('admin') and table_id=pg_temp.fx('T1')),'[]'::jsonb);
select pg_temp.expect('query_refuses_formula: table prefs.sort',
  pg_temp.as_json('admin',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->'prefs'->'sort',
  jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_qty')::text,'dir','desc')));

-- ================================================================ rows_and_row
select pg_temp.expect('rows_and_row: app_erp_row',pg_temp.rowj_c('r_a','f_l')->'v','100.01'::jsonb);
select pg_temp.expect('rows_and_row: app_erp_save_row',
  (pg_temp.as_json('admin',format('select public.app_erp_save_row(%L,%s,%s,%L::jsonb)',pg_temp.fx('r_a'),
    (select version from public.erp_rows where id=pg_temp.fx('r_a')),pg_temp.sv('T1'),pg_temp.sub('{"{f_qty}":4}')))
    ->'computed'->(pg_temp.fx('f_l')::text))->'v','133.34'::jsonb);

-- ================================================================ size caps
select pg_temp.mkl('f_c1','C1',pg_temp.a_f('f_qty'));
select pg_temp.mkl('f_c2','C2',pg_temp.sumof('f_c1',50));
select pg_temp.expect('cap: 6 refs of the 149-node formula (905 nodes) is allowed',
  pg_temp.rs(pg_temp.sff('C3',pg_temp.sumof('f_c2',6))),'ok');
select pg_temp.expect('cap: 7 refs (1056 nodes) refused',pg_temp.fc(pg_temp.sff('C3b',pg_temp.sumof('f_c2',7))),'bad_formula:too_long');
select pg_temp.expect('cap: 7 refs names',pg_temp.sff('C3b',pg_temp.sumof('f_c2',7))->'names','["too_long","expanded"]'::jsonb);
select pg_temp.expect('cap: 50 refs refused',pg_temp.fc(pg_temp.sff('C3c',pg_temp.sumof('f_c2',50))),'bad_formula:too_long');
select pg_temp.mkl('f_c3','C3x',pg_temp.sumof('f_c2',5));
select pg_temp.expect('cap: compiled text of a 905-node formula stays under 200000 characters',
  (char_length(private.erp_formula_sql(pg_temp.fx('f_c3'),'r'))<200000)::text,'true');
-- (C3 and C3x both read C2: names[2] is whichever comes first by id)
select pg_temp.expect('cap: reverse, an edit that grows C1 would push C3 / C3x over 1000',
  (select (n - 2) || jsonb_build_array(n->>2 in ('C3','C3x'))
     from (select pg_temp.sfe('admin','T1','f_c1',jsonb_build_object('config',jsonb_build_object('ast',
             pg_temp.sub(pg_temp.a_op('+',pg_temp.a_f('f_qty'),pg_temp.a_f('f_qty')))::jsonb)))->'names' as n) q),
  '["too_long","expanded",true]'::jsonb);
select pg_temp.expect('cap: reverse refusal leaves C1 unchanged',pg_temp.cfg('f_c1')->'ast',pg_temp.sub(pg_temp.a_f('f_qty'))::jsonb);
select pg_temp.expect('cap: reverse, a same-size edit is fine',pg_temp.rs(pg_temp.el('f_c1',pg_temp.a_f('f_no'))),'ok');
-- read path: a stored formula whose compiled text is over the limit reads as empty, the page still loads
select pg_temp.try(format($s$update public.erp_fields set config=jsonb_set(config,'{ast}',%L::jsonb) where id=%L$s$,
  pg_temp.sub(pg_temp.sumof('f_c2',50)),pg_temp.fx('f_c3')));
select pg_temp.expect('cap: over-limit formula is refused by the compiler',
  (select pg_temp.pdet(format('select private.erp_formula_sql(%L,%L)',pg_temp.fx('f_c3'),'r'))->'names'),'["too_long","expanded"]'::jsonb);
select pg_temp.expect('cap: over-limit formula reads as empty, rows still load',
  coalesce(pg_temp.cv('T1','r_a','f_c3')::text,'absent')||'/'||(pg_temp.cv('T1','r_a','f_l')->>'v'),'absent/133.34');

-- ================================================================ view_as_read: last
set local transaction_read_only = on;
select pg_temp.expect('view_as_read: rows T1',pg_temp.cv('T1','r_e','f_b')->'v','1.02'::jsonb);
select pg_temp.expect('view_as_read: rows T2',pg_temp.cv('T2','rec1','f_total')->'rial','"60012000"'::jsonb);
select pg_temp.expect('view_as_read: row',pg_temp.rowj_c('r_e','f_b')->'v','1.02'::jsonb);
select pg_temp.expect('view_as_read: table T1 has fields',
  (jsonb_array_length(pg_temp.as_json('admin',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->'fields')>0)::text,'true');
select pg_temp.expect('view_as_read: table T2 linked',
  (pg_temp.as_json('admin',format('select public.app_erp_table(%L)',pg_temp.fx('T2')))->'linked' ? pg_temp.fx('T1')::text)::text,'true');
rollback;
