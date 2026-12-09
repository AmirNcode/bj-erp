-- ERP tables engine (FR-102 c) Task 1: formula field save, validation and protection.
-- Run ONLY in a disposable database clone (every ERP migration up to 20261208140001 applied), as supabase_admin.
-- Starts and rolls back its own transaction; fails on the first incorrect assertion.
-- The kind / error cases are tests/fixtures/erp-formula-cases.json, pasted verbatim between the dollar markers below
-- (tests/unit/erp-formula-fixture-sync.test.ts keeps both in step).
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

create temp table fxj as select $fx${
 "fields": [
  {
   "name": "Qty",
   "type": "number",
   "config": {
    "decimals": 0
   }
  },
  {
   "name": "Cur",
   "type": "currency"
  },
  {
   "name": "Unit price",
   "type": "money",
   "config": {
    "currency": "Cur",
    "show_rial": true
   }
  },
  {
   "name": "Fee",
   "type": "money",
   "config": {
    "currency": "Cur"
   }
  },
  {
   "name": "Cur2",
   "type": "currency"
  },
  {
   "name": "Other price",
   "type": "money",
   "config": {
    "currency": "Cur2"
   }
  },
  {
   "name": "Deadline",
   "type": "date"
  },
  {
   "name": "Note",
   "type": "text"
  },
  {
   "name": "No",
   "type": "auto_number"
  }
 ],
 "cases": [
  {
   "name": "qty_times_price",
   "ast": {
    "op": "*",
    "a": {
     "f": "Qty"
    },
    "b": {
     "f": "Unit price"
    }
   },
   "expect": {
    "kind": "money",
    "currency": "Cur"
   }
  },
  {
   "name": "price_plus_fee",
   "ast": {
    "op": "+",
    "a": {
     "f": "Unit price"
    },
    "b": {
     "f": "Fee"
    }
   },
   "expect": {
    "kind": "money",
    "currency": "Cur"
   }
  },
  {
   "name": "price_plus_other",
   "ast": {
    "op": "+",
    "a": {
     "f": "Unit price"
    },
    "b": {
     "f": "Other price"
    }
   },
   "error": "currency_mismatch"
  },
  {
   "name": "price_times_fee",
   "ast": {
    "op": "*",
    "a": {
     "f": "Unit price"
    },
    "b": {
     "f": "Fee"
    }
   },
   "error": "bad_kind"
  },
  {
   "name": "price_plus_one",
   "ast": {
    "op": "+",
    "a": {
     "f": "Unit price"
    },
    "b": {
     "n": "1"
    }
   },
   "error": "bad_kind"
  },
  {
   "name": "one_div_price",
   "ast": {
    "op": "/",
    "a": {
     "n": "1"
    },
    "b": {
     "f": "Unit price"
    }
   },
   "error": "bad_kind"
  },
  {
   "name": "price_div_two",
   "ast": {
    "op": "/",
    "a": {
     "f": "Unit price"
    },
    "b": {
     "n": "2"
    }
   },
   "expect": {
    "kind": "money",
    "currency": "Cur"
   }
  },
  {
   "name": "neg_price",
   "ast": {
    "neg": {
     "f": "Unit price"
    }
   },
   "expect": {
    "kind": "money",
    "currency": "Cur"
   }
  },
  {
   "name": "deadline_minus_today",
   "ast": {
    "op": "-",
    "a": {
     "f": "Deadline"
    },
    "b": {
     "fn": "TODAY",
     "args": []
    }
   },
   "expect": {
    "kind": "number",
    "currency": null
   }
  },
  {
   "name": "deadline_plus_3",
   "ast": {
    "op": "+",
    "a": {
     "f": "Deadline"
    },
    "b": {
     "n": "3"
    }
   },
   "expect": {
    "kind": "date",
    "currency": null
   }
  },
  {
   "name": "three_plus_deadline",
   "ast": {
    "op": "+",
    "a": {
     "n": "3"
    },
    "b": {
     "f": "Deadline"
    }
   },
   "error": "bad_kind"
  },
  {
   "name": "deadline_plus_deadline",
   "ast": {
    "op": "+",
    "a": {
     "f": "Deadline"
    },
    "b": {
     "f": "Deadline"
    }
   },
   "error": "bad_kind"
  },
  {
   "name": "neg_deadline",
   "ast": {
    "neg": {
     "f": "Deadline"
    }
   },
   "error": "bad_kind"
  },
  {
   "name": "days_deadline",
   "ast": {
    "fn": "DAYS",
    "args": [
     {
      "f": "Deadline"
     }
    ]
   },
   "expect": {
    "kind": "number",
    "currency": null
   }
  },
  {
   "name": "workdays_deadline",
   "ast": {
    "fn": "WORKDAYS",
    "args": [
     {
      "f": "Deadline"
     }
    ]
   },
   "expect": {
    "kind": "number",
    "currency": null
   }
  },
  {
   "name": "days_qty",
   "ast": {
    "fn": "DAYS",
    "args": [
     {
      "f": "Qty"
     }
    ]
   },
   "error": "bad_args"
  },
  {
   "name": "today_with_arg",
   "ast": {
    "fn": "TODAY",
    "args": [
     {
      "n": "1"
     }
    ]
   },
   "error": "bad_args"
  },
  {
   "name": "round_price_2",
   "ast": {
    "fn": "ROUND",
    "args": [
     {
      "f": "Unit price"
     },
     {
      "n": "2"
     }
    ]
   },
   "expect": {
    "kind": "money",
    "currency": "Cur"
   }
  },
  {
   "name": "round_qty_5",
   "ast": {
    "fn": "ROUND",
    "args": [
     {
      "f": "Qty"
     },
     {
      "n": "5"
     }
    ]
   },
   "error": "bad_args"
  },
  {
   "name": "round_qty_qty",
   "ast": {
    "fn": "ROUND",
    "args": [
     {
      "f": "Qty"
     },
     {
      "f": "Qty"
     }
    ]
   },
   "error": "bad_args"
  },
  {
   "name": "round_qty_1_5",
   "ast": {
    "fn": "ROUND",
    "args": [
     {
      "f": "Qty"
     },
     {
      "n": "1.5"
     }
    ]
   },
   "error": "bad_args"
  },
  {
   "name": "abs_deadline",
   "ast": {
    "fn": "ABS",
    "args": [
     {
      "f": "Deadline"
     }
    ]
   },
   "error": "bad_args"
  },
  {
   "name": "min_qty_2_no",
   "ast": {
    "fn": "MIN",
    "args": [
     {
      "f": "Qty"
     },
     {
      "n": "2"
     },
     {
      "f": "No"
     }
    ]
   },
   "expect": {
    "kind": "number",
    "currency": null
   }
  },
  {
   "name": "min_deadline_today",
   "ast": {
    "fn": "MIN",
    "args": [
     {
      "f": "Deadline"
     },
     {
      "fn": "TODAY",
      "args": []
     }
    ]
   },
   "expect": {
    "kind": "date",
    "currency": null
   }
  },
  {
   "name": "max_price_other",
   "ast": {
    "fn": "MAX",
    "args": [
     {
      "f": "Unit price"
     },
     {
      "f": "Other price"
     }
    ]
   },
   "error": "currency_mismatch"
  },
  {
   "name": "min_qty_price",
   "ast": {
    "fn": "MIN",
    "args": [
     {
      "f": "Qty"
     },
     {
      "f": "Unit price"
     }
    ]
   },
   "error": "bad_args"
  },
  {
   "name": "min_single",
   "ast": {
    "fn": "MIN",
    "args": [
     {
      "f": "Qty"
     }
    ]
   },
   "error": "bad_args"
  },
  {
   "name": "foo",
   "ast": {
    "fn": "FOO",
    "args": [
     {
      "n": "1"
     }
    ]
   },
   "error": "unknown_function"
  },
  {
   "name": "note_times_2",
   "ast": {
    "op": "*",
    "a": {
     "f": "Note"
    },
    "b": {
     "n": "2"
    }
   },
   "error": "bad_kind"
  },
  {
   "name": "injection_literal",
   "ast": {
    "n": "1);select 1"
   },
   "error": "bad_node"
  },
  {
   "name": "extra_key",
   "ast": {
    "f": "Qty",
    "x": 1
   },
   "error": "bad_node"
  },
  {
   "name": "one_plus_two",
   "ast": {
    "op": "+",
    "a": {
     "n": "1"
    },
    "b": {
     "n": "2"
    }
   },
   "expect": {
    "kind": "number",
    "currency": null
   }
  },
  {
   "name": "nodes_100",
   "ast": {
    "fn": "MIN",
    "args": [
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       }
      ]
     }
    ]
   },
   "expect": {
    "kind": "number",
    "currency": null
   }
  },
  {
   "name": "nodes_101",
   "ast": {
    "fn": "MIN",
    "args": [
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     },
     {
      "fn": "MIN",
      "args": [
       {
        "n": "1"
       },
       {
        "n": "2"
       },
       {
        "n": "3"
       },
       {
        "n": "4"
       },
       {
        "n": "5"
       },
       {
        "n": "6"
       },
       {
        "n": "7"
       },
       {
        "n": "8"
       },
       {
        "n": "9"
       }
      ]
     }
    ]
   },
   "error": "too_long"
  },
  {
   "name": "depth_20",
   "ast": {
    "neg": {
     "neg": {
      "neg": {
       "neg": {
        "neg": {
         "neg": {
          "neg": {
           "neg": {
            "neg": {
             "neg": {
              "neg": {
               "neg": {
                "neg": {
                 "neg": {
                  "neg": {
                   "neg": {
                    "neg": {
                     "neg": {
                      "neg": {
                       "n": "1"
                      }
                     }
                    }
                   }
                  }
                 }
                }
               }
              }
             }
            }
           }
          }
         }
        }
       }
      }
     }
    }
   },
   "expect": {
    "kind": "number",
    "currency": null
   }
  },
  {
   "name": "depth_21",
   "ast": {
    "neg": {
     "neg": {
      "neg": {
       "neg": {
        "neg": {
         "neg": {
          "neg": {
           "neg": {
            "neg": {
             "neg": {
              "neg": {
               "neg": {
                "neg": {
                 "neg": {
                  "neg": {
                   "neg": {
                    "neg": {
                     "neg": {
                      "neg": {
                       "neg": {
                        "n": "1"
                       }
                      }
                     }
                    }
                   }
                  }
                 }
                }
               }
              }
             }
            }
           }
          }
         }
        }
       }
      }
     }
    }
   },
   "error": "too_long"
  }
 ]
}
$fx$::jsonb as doc;

-- ================================================================ fixture_*: every shared case, saved as a formula on Items
do $$
declare c jsonb; i int:=0; d jsonb; v_exp text; v_act text; v_val text;
begin
  for c in select x from jsonb_array_elements((select doc from fxj)->'cases') x loop
    i:=i+1;
    d:=pg_temp.sffj('fx '||i,pg_temp.idmap(c->'ast'));
    if c ? 'error' then
      v_exp:='bad_formula:'||(c->>'error'); v_act:=pg_temp.fc(d);
    else
      v_exp:=(c->'expect'->>'kind')||':'||coalesce(c->'expect'->>'currency','-');
      v_act:=coalesce(d->'config'->>'kind','?')||':'||coalesce(
        (select name_fa from public.erp_fields where id=(d->'config'->>'currency_field_id')::uuid),'-');
    end if;
    perform pg_temp.expect('fixture_'||(c->>'name'),v_act,v_exp);
    if not (c ? 'error') then
      -- the compiled expression runs against a real row (syntax and type errors surface here)
      begin
        execute format('select (%s)::text from public.erp_rows r where r.id = %L',
          private.erp_formula_sql((d->>'id')::uuid,'r'),pg_temp.fx('row_s')) into v_val;
      exception when others then raise exception 'FAIL fixture_smoke_%: %',c->>'name',sqlerrm; end;
      if c->>'name'='qty_times_price' then
        perform pg_temp.expect('fixture_smoke_qty_times_price',v_val,'100.01'); end if;
      d:=pg_temp.rt_id((d->>'id')::uuid,false);
      if d->>'ok' is distinct from 'true' then raise exception 'FAIL fixture_retire_%: %',c->>'name',d; end if;
    end if;
  end loop;
end $$;

-- ================================================================ save_derives
select pg_temp.mkl('f_l','L',
  pg_temp.a_op('+',pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_f('f_price')),pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_f('f_fee'))),
  jsonb_build_object('kind','date','reads','[]'::jsonb,'currency_field_id',pg_temp.fx('f_cur2'),'junk',1));
select pg_temp.expect('save_derives: stored keys',(select string_agg(k,',' order by k) from jsonb_object_keys(pg_temp.cfg('f_l')) k),
  'ast,currency_field_id,decimals,kind,reads,show_rial');
select pg_temp.expect('save_derives: kind',pg_temp.cfg('f_l')->>'kind','money');
select pg_temp.expect('save_derives: currency field',pg_temp.cfg('f_l')->>'currency_field_id',pg_temp.fx('f_cur')::text);
select pg_temp.expect('save_derives: reads distinct, first-use order',pg_temp.cfg('f_l')->'reads',pg_temp.ids('f_qty','f_price','f_fee'));
select pg_temp.expect('save_derives: defaults',(pg_temp.cfg('f_l')->>'decimals')||','||(pg_temp.cfg('f_l')->>'show_rial'),'0,false');

-- ================================================================ formula_reads_formula
select pg_temp.mkl('f_a','A',pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_f('f_price')));
select pg_temp.mkl('f_b','B',pg_temp.a_op('*',pg_temp.a_f('f_a'),pg_temp.a_n('2')));
select pg_temp.expect('formula_reads_formula: kind',pg_temp.cfg('f_b')->>'kind','money');
select pg_temp.expect('formula_reads_formula: currency',pg_temp.cfg('f_b')->>'currency_field_id',pg_temp.fx('f_cur')::text);
select pg_temp.expect('formula_reads_formula: reads',pg_temp.cfg('f_b')->'reads',pg_temp.ids('f_a'));

-- ================================================================ cycle
select pg_temp.expect('cycle: A reads B',pg_temp.fc(pg_temp.el('f_a',pg_temp.a_f('f_b'))),'bad_formula:cycle');
select pg_temp.expect('cycle: chain names',pg_temp.el('f_a',pg_temp.a_f('f_b'))->'names','["cycle","A","B","A"]'::jsonb);
select pg_temp.expect('cycle: field id',pg_temp.el('f_a',pg_temp.a_f('f_b'))->>'field_id',pg_temp.fx('f_a')::text);
select pg_temp.expect('cycle: itself',pg_temp.el('f_a',pg_temp.a_f('f_a'))->'names','["cycle","A","A"]'::jsonb);
select pg_temp.expect('cycle: A unchanged',pg_temp.cfg('f_a')->'reads',pg_temp.ids('f_qty','f_price'));

-- ================================================================ chain_depth_6
select pg_temp.mkl('f_f1','F1',pg_temp.a_f('f_qty'));
select pg_temp.mkl('f_f2','F2',pg_temp.a_op('+',pg_temp.a_f('f_f1'),pg_temp.a_n('1')));
select pg_temp.mkl('f_f3','F3',pg_temp.a_op('+',pg_temp.a_f('f_f2'),pg_temp.a_n('1')));
select pg_temp.mkl('f_f4','F4',pg_temp.a_op('+',pg_temp.a_f('f_f3'),pg_temp.a_n('1')));
select pg_temp.mkl('f_f5','F5',pg_temp.a_op('+',pg_temp.a_f('f_f4'),pg_temp.a_n('1')));
select pg_temp.expect('chain_depth_6: sixth refused',pg_temp.fc(pg_temp.sff('F6',pg_temp.a_op('+',pg_temp.a_f('f_f5'),pg_temp.a_n('1')))),'bad_formula:too_long');
select pg_temp.expect('chain_depth_6: names',pg_temp.sff('F6',pg_temp.a_op('+',pg_temp.a_f('f_f5'),pg_temp.a_n('1')))->'names','["too_long","chain"]'::jsonb);
select pg_temp.mkl('f_f0','F0',pg_temp.a_f('f_qty'));
select pg_temp.expect('chain_depth_6: edit below a chain refused',pg_temp.fc(pg_temp.el('f_f1',pg_temp.a_f('f_f0'))),'bad_formula:too_long');
select pg_temp.rall(false,'f_f5','f_f4','f_f3','f_f2','f_f1','f_f0');

-- ================================================================ bad_node_injection
select pg_temp.expect('bad_node_injection: literal',pg_temp.fc(pg_temp.sffj('zz','{"n":"1);select 1"}'::jsonb)),'bad_formula:bad_node');
select pg_temp.expect('bad_node_injection: field id',pg_temp.fc(pg_temp.sffj('zz','{"f":"not-a-uuid"}'::jsonb)),'bad_formula:bad_node');
select pg_temp.expect('bad_node_injection: extra key',pg_temp.fc(pg_temp.sffj('zz','{"fn":"DAYS","args":[],"x":1}'::jsonb)),'bad_formula:bad_node');
select pg_temp.expect('bad_node_injection: not an object',pg_temp.fc(pg_temp.sffj('zz','"x"'::jsonb)),'bad_formula:bad_node');
select pg_temp.expect('bad_node_injection: bad operator',pg_temp.fc(pg_temp.sffj('zz','{"op":"^","a":{"n":"1"},"b":{"n":"1"}}'::jsonb)),'bad_formula:bad_node');

-- ================================================================ other_table_field / retired_field
select pg_temp.expect('other_table_field',pg_temp.sffj('zz',jsonb_build_object('f',pg_temp.fx('f_pn2')))->'names','["unknown_field","نام"]'::jsonb);
select pg_temp.mkx('f_gone','T1','number','Gone','{}');
select pg_temp.rall(false,'f_gone');
select pg_temp.expect('retired_field',pg_temp.sffj('zz',jsonb_build_object('f',pg_temp.fx('f_gone')))->'names','["unknown_field","Gone"]'::jsonb);
select pg_temp.expect('unknown_id',pg_temp.sffj('zz','{"f":"11111111-1111-1111-1111-111111111111"}'::jsonb)->'names',
  '["unknown_field","11111111-1111-1111-1111-111111111111"]'::jsonb);

-- ================================================================ decimals_5
select pg_temp.expect('decimals_5',pg_temp.rs(pg_temp.sff('zz',pg_temp.a_f('f_qty'),'{"decimals":5}')),'bad_value');
select pg_temp.expect('decimals_text',pg_temp.rs(pg_temp.sff('zz',pg_temp.a_f('f_qty'),'{"decimals":"2"}')),'bad_value');
select pg_temp.expect('show_rial_text',pg_temp.rs(pg_temp.sff('zz',pg_temp.a_f('f_qty'),'{"show_rial":"yes"}')),'bad_value');

-- ================================================================ f_keep (used by later steps), logged
select pg_temp.mkl('f_keep','Keep',pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_n('2')));
select pg_temp.expect('logged: one create entry',(select count(*)::text from public.erp_changes
  where entity='field' and entity_id=pg_temp.fx('f_keep') and op='create'),'1');
select pg_temp.expect('logged: tree holds ids',(select (new->'config'->'ast')::text like '%'||pg_temp.fx('f_qty')::text||'%'
  from public.erp_changes where entity='field' and entity_id=pg_temp.fx('f_keep') and op='create')::text,'true');
select pg_temp.expect('logged: edit saves',pg_temp.rs(pg_temp.el('f_keep',pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_n('3')))),'ok');
select pg_temp.expect('logged: one update entry',(select count(*)::text from public.erp_changes
  where entity='field' and entity_id=pg_temp.fx('f_keep') and op='update'),'1');

-- ================================================================ retire_read_field
select pg_temp.expect('retire_read_field: refused',pg_temp.rs(pg_temp.rt('f_qty',false)),'in_use');
select pg_temp.expect('retire_read_field: names the formula',(pg_temp.rt('f_qty',false)->'names' ? 'Items › L')::text,'true');

-- ================================================================ restore_formula_read_retired
select pg_temp.mkx('f_rd','T1','number','Rd','{}');
select pg_temp.mkl('f_r1','R1',pg_temp.a_f('f_rd'));
select pg_temp.rall(false,'f_r1','f_rd');
select pg_temp.expect('restore_formula_read_retired',pg_temp.rs(pg_temp.rt('f_r1',true)),'retired');
select pg_temp.rall(true,'f_rd','f_r1');
select pg_temp.rall(false,'f_r1','f_rd');

-- ================================================================ restore_rollup_kind_changed
select pg_temp.mkl('f_l2','L2',pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_f('f_fee')));
insert into sl_fx values('f_r',(pg_temp.mkr('R','rollup','sum','f_l2')->>'id')::uuid);
select pg_temp.rall(false,'f_r');
select pg_temp.expect('restore_rollup_kind_changed: edit while retired',pg_temp.rs(pg_temp.el('f_l2',pg_temp.a_f('f_dl'))),'ok');
select pg_temp.expect('restore_rollup_kind_changed: restore refused',pg_temp.rs(pg_temp.rt('f_r',true)),'link_target');
select pg_temp.rall(false,'f_l2');

-- ================================================================ restore_rederives
select pg_temp.mkl('f_x','X',pg_temp.a_f('f_qty'));
select pg_temp.mkl('f_f','F',pg_temp.a_f('f_x'));
select pg_temp.rall(false,'f_f');
select pg_temp.expect('restore_rederives: X edit allowed',pg_temp.rs(pg_temp.el('f_x',pg_temp.a_f('f_fee'))),'ok');
select pg_temp.expect('restore_rederives: restore',pg_temp.rs(pg_temp.rt('f_f',true)),'ok');
select pg_temp.expect('restore_rederives: kind',pg_temp.cfg('f_f')->>'kind','money');
select pg_temp.expect('restore_rederives: currency',pg_temp.cfg('f_f')->>'currency_field_id',pg_temp.fx('f_cur')::text);
select pg_temp.rall(false,'f_f','f_x');

-- ================================================================ change_type
select pg_temp.expect('change_type_read_field: dry run',pg_temp.rs(pg_temp.ct('f_qty','text',true)),'in_use');
select pg_temp.expect('change_type_read_field: apply',pg_temp.rs(pg_temp.ct('f_qty','text',false)),'in_use');
select pg_temp.expect('change_type_to_formula',pg_temp.rs(pg_temp.ct('f_note','formula',true)),'type_unsupported');
select pg_temp.expect('change_type_from_formula',pg_temp.rs(pg_temp.ct('f_l','text',true)),'type_unsupported');

-- ================================================================ kind_change_with_dependent
insert into sl_fx values('f_rs',(pg_temp.mkr('Total','rollup','sum','f_l')->>'id')::uuid);
select pg_temp.expect('kind_change_with_dependent: kind change refused',pg_temp.rs(pg_temp.el('f_l',pg_temp.a_f('f_dl'))),'in_use');
select pg_temp.expect('kind_change_with_dependent: names',(pg_temp.el('f_l',pg_temp.a_f('f_dl'))->'names' ? 'Records › Total')::text,'true');
select pg_temp.expect('kind_change_with_dependent: same kind ok',
  pg_temp.rs(pg_temp.el('f_l',pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_f('f_fee')))),'ok');

-- ================================================================ currency_change_with_dependent
insert into sl_fx values('f_lkp',(pg_temp.mkr('LK','lookup',null,'f_l')->>'id')::uuid);
select pg_temp.expect('currency_change_with_dependent',
  pg_temp.rs(pg_temp.el('f_l',pg_temp.a_op('*',pg_temp.a_f('f_qty'),pg_temp.a_f('f_other')))),'in_use');

-- ================================================================ rollup_target_formula_rules
select pg_temp.expect('rollup_target_formula_rules: avg of money',pg_temp.rs(pg_temp.mkr('RA','rollup','avg','f_l')),'link_target');
select pg_temp.mkl('f_d','D',pg_temp.a_op('+',pg_temp.a_f('f_dl'),pg_temp.a_n('3')));
select pg_temp.expect('rollup_target_formula_rules: sum of date',pg_temp.rs(pg_temp.mkr('RS','rollup','sum','f_d')),'link_target');
select pg_temp.expect('rollup_target_formula_rules: min of date',pg_temp.rs(pg_temp.mkr('RM','rollup','min','f_d')),'ok');
select pg_temp.expect('rollup_target_formula_rules: lookup of date',pg_temp.rs(pg_temp.mkr('LD','lookup',null,'f_d')),'ok');
select pg_temp.expect('rollup_target_formula_rules: count_filled',pg_temp.rs(pg_temp.mkr('RC','rollup','count_filled','f_d')),'ok');

-- ================================================================ retire_currency_used_by_formula
select pg_temp.expect('retire_currency_used_by_formula',pg_temp.rs(pg_temp.rt('f_cur',false)),'currency_in_use');
select pg_temp.expect('retire_currency_used_by_formula: names the formula',(pg_temp.rt('f_cur',false)->'names' ? 'L')::text,'true');

-- ================================================================ money_currency_change_refused
select pg_temp.expect('money_currency_change_refused: Unit price',
  pg_temp.rs(pg_temp.sfe('admin','T1','f_price',jsonb_build_object('config',jsonb_build_object('currency_field_id',pg_temp.fx('f_cur2'),'show_rial',true)))),'in_use');
select pg_temp.expect('money_currency_change_refused: Fee still read by L',
  pg_temp.rs(pg_temp.sfe('admin','T1','f_fee',jsonb_build_object('config',jsonb_build_object('currency_field_id',pg_temp.fx('f_cur2'))))),'in_use');
select pg_temp.rall(false,'f_rs','f_lkp','f_l');
select pg_temp.expect('money_currency_change_refused: Fee once unread',
  pg_temp.rs(pg_temp.sfe('admin','T1','f_fee',jsonb_build_object('config',jsonb_build_object('currency_field_id',pg_temp.fx('f_cur2'))))),'ok');

-- ================================================================ formula_key_refused
select pg_temp.mk('row_i1','admin','T1','{}');
select pg_temp.nrows('T1') as n_rows \gset
select pg_temp.expect('formula_key_refused: create',pg_temp.rs(pg_temp.crd('admin','T1','{"{f_keep}":5}')),'bad_value');
select pg_temp.expect('formula_key_refused: no row created',pg_temp.nrows('T1'),:'n_rows');
select pg_temp.expect('formula_key_refused: save',
  pg_temp.rs(pg_temp.srd('admin','row_i1',pg_temp.ver('row_i1')::int,'1000000','{"{f_keep}":5}')),'bad_value');
select pg_temp.expect('formula_key_refused: not in cells',(select (cells ? pg_temp.fx('f_keep')::text)::text
  from public.erp_rows where id=pg_temp.fx('row_i1')),'false');
select pg_temp.mkform('fm_c','T1',jsonb_build_object('kind','create','name_fa','Create','name_en','Create','items',
  jsonb_build_array(pg_temp.fi('f_note',false),pg_temp.fi('f_keep',false))));
select pg_temp.expect('formula_key_refused: form submit',pg_temp.rs(pg_temp.rd('admin',format(
  'select public.app_erp_submit_form(%L,%s,1000000,%L::jsonb,null,null,null)',pg_temp.fx('fm_c'),
  (select version from public.erp_forms where id=pg_temp.fx('fm_c')),pg_temp.sub('{"{f_note}":"x","{f_keep}":5}')))),'bad_value');
select pg_temp.expect('formula_key_refused: form submit made no row',pg_temp.nrows('T1'),:'n_rows');
select pg_temp.expect('formula_key_refused: form submit without it',pg_temp.rs(pg_temp.rd('admin',format(
  'select public.app_erp_submit_form(%L,%s,1000000,%L::jsonb,null,null,null)',pg_temp.fx('fm_c'),
  (select version from public.erp_forms where id=pg_temp.fx('fm_c')),pg_temp.sub('{"{f_note}":"x"}')))),'ok');

-- ================================================================ form_required_refused
select pg_temp.expect('form_required_refused',pg_temp.rs(pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','create','name_fa','Req','name_en','Req','items',
    jsonb_build_array(pg_temp.fi('f_keep',true)))::text))),'bad_item');

-- ================================================================ error_details
select pg_temp.expect('error_details: field kind',
  pg_temp.sff('zz',pg_temp.a_op('+',pg_temp.a_f('f_note'),pg_temp.a_n('1')))->'names','["bad_kind","field","Note","text"]'::jsonb);
select pg_temp.expect('error_details: operator kinds',
  pg_temp.sff('zz',pg_temp.a_op('*',pg_temp.a_f('f_dl'),pg_temp.a_n('2')))->'names','["bad_kind","*","date","number"]'::jsonb);
select pg_temp.expect('error_details: unary minus',
  pg_temp.sff('zz',pg_temp.a_neg(pg_temp.a_f('f_dl')))->'names','["bad_kind","neg","date"]'::jsonb);
select pg_temp.expect('error_details: currency names',
  pg_temp.sff('zz',pg_temp.a_op('+',pg_temp.a_f('f_price'),pg_temp.a_f('f_other')))->'names','["currency_mismatch","Cur","Cur2"]'::jsonb);
select pg_temp.expect('error_details: MIN currency names',
  pg_temp.sff('zz',pg_temp.a_fn('MIN',pg_temp.a_f('f_price'),pg_temp.a_f('f_other')))->'names','["currency_mismatch","Cur","Cur2"]'::jsonb);
select pg_temp.expect('error_details: ROUND',
  pg_temp.sff('zz',pg_temp.a_fn('ROUND',pg_temp.a_f('f_qty'),pg_temp.a_n('9')))->'names','["bad_args","ROUND"]'::jsonb);
select pg_temp.expect('error_details: function name as sent',
  pg_temp.sffj('zz','{"fn":"FOO","args":[]}'::jsonb)->'names','["unknown_function","FOO"]'::jsonb);
select pg_temp.expect('error_details: lower-case function',
  pg_temp.sffj('zz','{"fn":"days","args":[]}'::jsonb)->'names','["unknown_function","days"]'::jsonb);
select pg_temp.expect('error_details: nodes',pg_temp.sffj('zz',pg_temp.idmap((select c->'ast' from jsonb_array_elements((select doc from fxj)->'cases') c
  where c->>'name'='nodes_101')))->'names','["too_long","nodes"]'::jsonb);
select pg_temp.expect('error_details: depth',pg_temp.sffj('zz',pg_temp.idmap((select c->'ast' from jsonb_array_elements((select doc from fxj)->'cases') c
  where c->>'name'='depth_21')))->'names','["too_long","depth"]'::jsonb);

-- ================================================================ workdays_fixed
select pg_temp.expect('workdays_fixed: forward',private.erp_workdays(pg_temp.fx('company'),'2026-12-08','2026-12-15')::text,'5');
select pg_temp.expect('workdays_fixed: backward',private.erp_workdays(pg_temp.fx('company'),'2026-12-15','2026-12-08')::text,'-5');
select pg_temp.expect('workdays_fixed: same day',private.erp_workdays(pg_temp.fx('company'),'2026-12-08','2026-12-08')::text,'0');
select pg_temp.expect('workdays_fixed: onto a weekend',private.erp_workdays(pg_temp.fx('company'),'2026-12-10','2026-12-11')::text,'0');
select pg_temp.expect('workdays_fixed: 3660 days',(private.erp_workdays(pg_temp.fx('company'),'2026-12-08',date '2026-12-08'+3660) is not null)::text,'true');
select pg_temp.expect('workdays_fixed: 3661 days',(private.erp_workdays(pg_temp.fx('company'),'2026-12-08',date '2026-12-08'+3661) is null)::text,'true');
select pg_temp.expect('workdays_fixed: null date',(private.erp_workdays(pg_temp.fx('company'),null,'2026-12-08') is null)::text,'true');

-- ================================================================ compiled_quotes
select private.erp_formula_sql(pg_temp.fx('f_a'),'r') as v_sql \gset
select pg_temp.expect('compiled_quotes: ids only inside literals',
  (regexp_replace(:'v_sql','''[^'']*''','','g') !~ '[0-9a-f]{8}-[0-9a-f]{4}')::text,'true');
select pg_temp.expect('compiled_quotes: reads quoted',(:'v_sql' like '%'''||pg_temp.fx('f_qty')::text||'''%')::text,'true');
select pg_temp.expect('compiled_quotes: bad alias',
  pg_temp.pdet(format('select private.erp_formula_sql(%L,%L)',pg_temp.fx('f_a'),'r; drop')),'{"reason":"bad_value"}'::jsonb);
select pg_temp.expect('compiled_quotes: missing field',private.erp_formula_sql(gen_random_uuid(),'r'),'null::numeric');
select pg_temp.expect('compiled_quotes: not a formula',private.erp_formula_sql(pg_temp.fx('f_qty'),'r'),'null::numeric');
select pg_temp.expect('compiled_quotes: retired formula',private.erp_formula_sql(pg_temp.fx('f_l'),'r'),'null::numeric');
select pg_temp.expect('compiled_quotes: date kind',(private.erp_formula_sql(pg_temp.fx('f_d'),'r') like '%::date%')::text,'true');
select pg_temp.expect('compiled_quotes: depth cap',private.erp_formula_sql(pg_temp.fx('f_b'),'r',6),'null::numeric');
select pg_temp.expect('compiled_quotes: nested formula runs',
  (select (private.erp_formula_sql(pg_temp.fx('f_b'),'r') is not null)::text),'true');

-- ================================================================ readonly (View as): last
set local transaction_read_only = on;
select pg_temp.expect('readonly: save formula',left(pg_temp.as_scalar('admin',format('select public.app_erp_save_field(%L::jsonb)::text',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'type','formula','name_fa','ro','name_en','ro','config',jsonb_build_object('ast',pg_temp.sub(pg_temp.a_f('f_qty'))::jsonb))::text)),11),'ERROR 25006');
rollback;
