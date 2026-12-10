-- ERP tables engine (FR-102 b) Task 3: computed link / lookup / rollup values, linked defs, picker, row links, history refs, query rules.
-- Run ONLY in a disposable database clone (every ERP migration up to 20261207120002 applied), as supabase_admin.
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

do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP links reads fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','EL');
  for who in select * from (values
    ('admin','9990301001'),('u_view','9990301002'),('u_edit','9990301003'),('u_cust','9990301004'),
    ('u_none','9990301005'),('u_test','9990301006')) t(k,code) loop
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
-- computed value of one field of one row (read as the admin)
create function pg_temp.cv(p_row text,p_field text) returns jsonb language plpgsql as $$
begin
  perform pg_temp.login('admin');
  return private.erp_computed((select table_id from public.erp_rows where id=pg_temp.fx(p_row)),array[pg_temp.fx(p_row)])
    ->(pg_temp.fx(p_row)::text)->(pg_temp.fx(p_field)::text);
end; $$;
create function pg_temp.rowsj(p_user text,p_table text,p_query text) returns jsonb language sql as $$
  select pg_temp.as_json(p_user,format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx(p_table),pg_temp.sub(p_query)));
$$;
create function pg_temp.rowsd(p_user text,p_table text,p_query text) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx(p_table),pg_temp.sub(p_query)));
$$;
create function pg_temp.rowj(p_user text,p_row text) returns jsonb language sql as $$
  select pg_temp.as_json(p_user,format('select public.app_erp_row(%L)',pg_temp.fx(p_row)));
$$;
create function pg_temp.lo(p_user text,p_field text,p_search text,p_off int,p_lim int,p_row text,p_only boolean) returns jsonb language sql as $$
  select pg_temp.as_json(p_user,format('select public.app_erp_link_options(%L,%L,%s,%s,%L,%s)',pg_temp.fx(p_field),p_search,p_off,p_lim,
    pg_temp.fx(p_row),p_only::text));
$$;
create function pg_temp.lod(p_user text,p_field text,p_search text,p_off int,p_lim int,p_row text,p_only boolean) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_link_options(%L,%L,%s,%s,%L,%s)',pg_temp.fx(p_field),p_search,p_off,p_lim,
    pg_temp.fx(p_row),p_only::text));
$$;
create function pg_temp.idlist(variadic p_keys text[]) returns text language sql as $$
  select '{'||string_agg(pg_temp.fx(k)::text,',' order by o)||'}' from unnest(p_keys) with ordinality t(k,o);
$$;
create function pg_temp.rl(p_user text,variadic p_keys text[]) returns jsonb language sql as $$
  select pg_temp.as_json(p_user,format('select public.app_erp_row_links(%L::uuid[])',pg_temp.idlist(variadic p_keys)));
$$;
create function pg_temp.rld(p_user text,variadic p_keys text[]) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_row_links(%L::uuid[])',pg_temp.idlist(variadic p_keys)));
$$;
create function pg_temp.hist(p_user text,p_row text) returns jsonb language sql as $$
  select pg_temp.as_json(p_user,format('select public.app_erp_row_history(%L,null,100)',pg_temp.fx(p_row)));
$$;
-- ids of an array of {id,…} objects, in array order
create function pg_temp.idsof(p_arr jsonb) returns jsonb language sql as $$
  select coalesce(jsonb_agg(x.e->'id' order by x.o),'[]'::jsonb) from jsonb_array_elements(p_arr) with ordinality x(e,o);
$$;
create function pg_temp.byid(p_arr jsonb,p_key text) returns jsonb language sql as $$
  select e from jsonb_array_elements(p_arr) e where e->>'id'=pg_temp.fx(p_key)::text;
$$;
create function pg_temp.s(p_user text,p_row text,p_cells text) returns jsonb language sql as $$
  select pg_temp.srd(p_user,p_row,(select version from public.erp_rows where id=pg_temp.fx(p_row)),'1000000',p_cells);
$$;
create function pg_temp.ids(variadic p_keys text[]) returns jsonb language sql as $$
  select coalesce(jsonb_agg(pg_temp.fx(k) order by o),'[]'::jsonb) from unnest(p_keys) with ordinality t(k,o);
$$;
create function pg_temp.sj(p_user text,p_row text,p_cells text) returns jsonb language sql as $$
  select pg_temp.as_json(p_user,format('select public.app_erp_save_row(%L,%s,1000000,%L::jsonb)',pg_temp.fx(p_row),
    (select version from public.erp_rows where id=pg_temp.fx(p_row)),pg_temp.sub(p_cells)));
$$;
create function pg_temp.rs(p_d jsonb) returns text language sql as $$
  select case when p_d->>'ok'='true' then 'ok' else coalesce(p_d->>'reason',p_d->>'error') end;
$$;
create function pg_temp.bulk(p_prefix text,p_table text,p_n int) returns void language plpgsql as $$
begin
  with ins as (insert into public.erp_rows(id,company_id,table_id,cells,version,created_by,updated_by)
    select gen_random_uuid(),pg_temp.fx('company'),pg_temp.fx(p_table),'{}',1,pg_temp.fx('admin'),pg_temp.fx('admin')
      from generate_series(1,p_n) returning id)
  insert into sl_fx select p_prefix||'_'||row_number() over (),id from ins;
end; $$;
create function pg_temp.del(p_user text,variadic p_keys text[]) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_delete_rows(%L::uuid[])',pg_temp.idlist(variadic p_keys)));
$$;
-- link field filter / sort query text
create function pg_temp.fq(p_field text,p_op text,p_value text) returns text language sql as $$
  select format('{"filter":{"mode":"and","conds":[{"field":"{%s}","op":"%s","value":%s}]}}',p_field,p_op,p_value);
$$;
create function pg_temp.sq(p_field text) returns text language sql as $$
  select format('{"sort":[{"field":"{%s}","dir":"asc"}]}',p_field);
$$;

-- ---------------------------------------------------------------- fixture
insert into sl_fx select 'M1',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"Sales M","name_en":"Sales M EN"}')$q$)->>'id')::uuid;
insert into sl_fx select 'M2',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"Base M","name_en":"Base M EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Records','Records EN');
select pg_temp.tbl('T2','M2','Customers','Customers EN');
insert into sl_fx select 'f_pn1',primary_field_id from public.erp_tables where id=pg_temp.fx('T1');
insert into sl_fx select 'f_pn2',primary_field_id from public.erp_tables where id=pg_temp.fx('T2');
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T1'),
  format('[{"role_id":"%s","level":"view"},{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_view'),pg_temp.fx('r_edit'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T2'),
  format('[{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_cust'))));
-- currencies: EUR (general rate), IRR (rate 1), USD (no rate)
select pg_temp.as_scalar('admin','select public.app_erp_save_currency(''{"id":"00000000-0000-0000-0000-0000000d0001","iso_code":"EUR","name_fa":"EUR","decimals":2,"general_rate":1050000}'')::text');
select pg_temp.as_scalar('admin','select public.app_erp_save_currency(''{"id":"00000000-0000-0000-0000-0000000d0002","iso_code":"IRR","name_fa":"IRR","decimals":0,"general_rate":1}'')::text');
select pg_temp.as_scalar('admin','select public.app_erp_save_currency(''{"id":"00000000-0000-0000-0000-0000000d0003","iso_code":"USD","name_fa":"USD","decimals":2}'')::text');
insert into sl_fx values('cur_eur','00000000-0000-0000-0000-0000000d0001'),('cur_irr','00000000-0000-0000-0000-0000000d0002'),
  ('cur_usd','00000000-0000-0000-0000-0000000d0003');
-- Records
select pg_temp.mkx('f_amt','T1','number','Amount','{"decimals":2}');
select pg_temp.mkx('f_cur','T1','currency','Cur','{}');
select pg_temp.mkx('f_val','T1','money','Value',jsonb_build_object('currency_field_id',pg_temp.fx('f_cur'),'show_rial',true));
select pg_temp.mkx('f_stage','T1','single_select','Stage','{"options":[{"id":"won","name_fa":"Won"},{"id":"lost","name_fa":"Lost"}]}');
select pg_temp.mkx('f_owner','T1','person','Owner','{}');
select pg_temp.mkx('f_recv','T1','date','Received','{}');
-- Customers: one field of every (a) type
select pg_temp.mkx('f_city','T2','text','City','{}');
select pg_temp.mkx('f_no','T2','auto_number','No','{}');
select pg_temp.mkx('f_kind','T2','single_select','Kind','{"options":[{"id":"a","name_fa":"A"},{"id":"b","name_fa":"B"}]}');
select pg_temp.mkx('f_tags','T2','multi_select','Tags','{"options":[{"id":"x","name_fa":"X"},{"id":"y","name_fa":"Y"},{"id":"z","name_fa":"Z"}]}');
select pg_temp.mkx('f_since','T2','date','Since','{}');
select pg_temp.mkx('f_rep','T2','person','Rep','{}');
select pg_temp.mkx('f_act','T2','checkbox','Active','{}');
select pg_temp.mkx('f_score','T2','number','Score','{"decimals":1}');
select pg_temp.mkx('f_ccur','T2','currency','Cur2','{}');
select pg_temp.mkx('f_limit','T2','money','Limit',jsonb_build_object('currency_field_id',pg_temp.fx('f_ccur'),'show_rial',true));
-- the pair: Records.Customer (single) <-> Customers.Records
select pg_temp.mkx('f_cust','T1','link','Customer',jsonb_build_object('target_table_id',pg_temp.fx('T2')));
select pg_temp.keyrev('f_rev','f_cust');
-- lookups on Records through Customer, one per (a) type (Name = primary, No = auto-number)
select pg_temp.mkx('f_lk_name','T1','lookup','L Name',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_pn2')));
select pg_temp.mkx('f_lk_city','T1','lookup','L City',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_city')));
select pg_temp.mkx('f_lk_no','T1','lookup','L No',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_no')));
select pg_temp.mkx('f_lk_kind','T1','lookup','L Kind',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_kind')));
select pg_temp.mkx('f_lk_tags','T1','lookup','L Tags',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_tags')));
select pg_temp.mkx('f_lk_since','T1','lookup','L Since',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_since')));
select pg_temp.mkx('f_lk_rep','T1','lookup','L Rep',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_rep')));
select pg_temp.mkx('f_lk_act','T1','lookup','L Active',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_act')));
select pg_temp.mkx('f_lk_score','T1','lookup','L Score',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_score')));
select pg_temp.mkx('f_lk_ccur','T1','lookup','L Cur2',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_ccur')));
select pg_temp.mkx('f_lk_limit','T1','lookup','L Limit',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_limit')));
-- Customers: a lookup through the reverse side + rollups through Records
select pg_temp.mkx('f_lk_ramt','T2','lookup','L Amt',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'target_field_id',pg_temp.fx('f_amt')));
select pg_temp.mkx('f_ro_count','T2','rollup','R count',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','count'));
select pg_temp.mkx('f_ro_cf','T2','rollup','R filled',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','count_filled','target_field_id',pg_temp.fx('f_amt')));
select pg_temp.mkx('f_ro_sum','T2','rollup','R sum',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','sum','target_field_id',pg_temp.fx('f_amt')));
select pg_temp.mkx('f_ro_avg','T2','rollup','R avg',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','avg','target_field_id',pg_temp.fx('f_amt'),'decimals',2));
select pg_temp.mkx('f_ro_min','T2','rollup','R min',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','min','target_field_id',pg_temp.fx('f_amt')));
select pg_temp.mkx('f_ro_max','T2','rollup','R max',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','max','target_field_id',pg_temp.fx('f_amt')));
select pg_temp.mkx('f_ro_rmin','T2','rollup','R first',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','min','target_field_id',pg_temp.fx('f_recv')));
select pg_temp.mkx('f_ro_rmax','T2','rollup','R last',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','max','target_field_id',pg_temp.fx('f_recv')));
select pg_temp.mkx('f_ro_vsum','T2','rollup','R value',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','sum','target_field_id',pg_temp.fx('f_val')));
select pg_temp.mkx('f_ro_won','T2','rollup','R won',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','sum','target_field_id',pg_temp.fx('f_amt'),
  'condition',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_stage'),'op','any_of','value',jsonb_build_array('won'))))));
-- rows: customers
select pg_temp.mk('row_c1','admin','T2',$j${"{f_pn2}":"Alpha","{f_city}":"تهران","{f_kind}":"a","{f_tags}":["x","y"],"{f_since}":"2026-01-05","{f_rep}":"{u_edit}","{f_act}":true,"{f_score}":4.5,"{f_ccur}":{"c":"{cur_eur}","r":null},"{f_limit}":1000}$j$);
select pg_temp.mk('row_c2','admin','T2','{"{f_pn2}":"Beta"}');
select pg_temp.mk('row_c3','admin','T2','{"{f_pn2}":"Gamma"}');
select pg_temp.mk('row_c4','admin','T2','{}');
select pg_temp.mk('row_c5','admin','T2','{"{f_pn2}":"Epsilon"}');
select pg_temp.mk('row_c6','admin','T2','{"{f_pn2}":"Zeta"}');
select pg_temp.del('admin','row_c6');
-- rows: records
select pg_temp.mk('row_r1','admin','T1',$j${"{f_pn1}":"r1","{f_amt}":100,"{f_recv}":"2026-03-01","{f_stage}":"won","{f_cur}":{"c":"{cur_eur}","r":null},"{f_val}":10,"{f_cust}":["{row_c1}"]}$j$);
select pg_temp.mk('row_r2','admin','T1',$j${"{f_pn1}":"r2","{f_amt}":50.5,"{f_recv}":"2026-02-01","{f_stage}":"lost","{f_cur}":{"c":"{cur_irr}","r":null},"{f_val}":2000,"{f_cust}":["{row_c1}"]}$j$);
select pg_temp.mk('row_r3','admin','T1',$j${"{f_pn1}":"r3","{f_stage}":"won","{f_cur}":{"c":"{cur_usd}","r":null},"{f_val}":7,"{f_cust}":["{row_c1}"]}$j$);
select pg_temp.mk('row_x','admin','T1',$j${"{f_pn1}":"rx","{f_stage}":"lost","{f_cust}":["{row_c4}"]}$j$);
select pg_temp.mk('row_n','admin','T1',$j${"{f_pn1}":"rn","{f_val}":5,"{f_cust}":["{row_c5}"]}$j$);
select pg_temp.mk('row_z','admin','T1','{"{f_pn1}":"rz"}');
select pg_temp.mk('row_del','admin','T1',$j${"{f_pn1}":"rd","{f_amt}":999,"{f_cust}":["{row_c1}"]}$j$);
select pg_temp.del('admin','row_del');
-- 60 records for C2, edges inserted directly with a known creation order
select pg_temp.bulk('r2','T1',60);
insert into public.erp_links(company_id,field_id,from_row,to_row,position,created_at)
  select pg_temp.fx('company'),pg_temp.fx('f_cust'),pg_temp.fx('r2_'||n),pg_temp.fx('row_c2'),0,timestamptz '2026-01-01 00:00:00+00'+n*interval '1 second'
    from generate_series(1,60) n;
-- Amount on 55 of C2's records (more than the 50 a reverse link cell shows)
update public.erp_rows r set cells=jsonb_build_object(pg_temp.fx('f_amt')::text,s.n)
  from (select n,pg_temp.fx('r2_'||n) id from generate_series(1,55) n) s where r.id=s.id;

-- ================================================================ link_computed
select pg_temp.expect('link_computed: owner side',pg_temp.cv('row_r1','f_cust'),
  jsonb_build_object('rows',jsonb_build_array(jsonb_build_object('id',pg_temp.fx('row_c1'),'p','Alpha')),'total',1));
select pg_temp.expect('link_computed: no auto_no key for a text primary',
  (pg_temp.cv('row_r1','f_cust')->'rows'->0 ? 'auto_no')::text,'false');
select pg_temp.expect('link_computed: reverse side total ignores the deleted record',(pg_temp.cv('row_c1','f_rev')->>'total'),'3');
select pg_temp.expect('link_computed: reverse side order = created_at, from_row',pg_temp.idsof(pg_temp.cv('row_c1','f_rev')->'rows'),
  (select jsonb_agg(l.from_row order by l.created_at,l.from_row) from public.erp_links l
    where l.field_id=pg_temp.fx('f_cust') and l.to_row=pg_temp.fx('row_c1') and l.deleted_at is null));
select pg_temp.expect('link_computed: reverse side carries the primary values',
  (select jsonb_agg(e->>'p' order by e->>'p') from jsonb_array_elements(pg_temp.cv('row_c1','f_rev')->'rows') e),'["r1", "r2", "r3"]'::jsonb);
select pg_temp.expect('link_computed: deleted record absent',
  (select count(*)::text from jsonb_array_elements(pg_temp.cv('row_c1','f_rev')->'rows') e where e->>'id'=pg_temp.fx('row_del')::text),'0');
select pg_temp.expect('link_computed: C2 reverse side shows the first 50',jsonb_array_length(pg_temp.cv('row_c2','f_rev')->'rows')::text,'50');
select pg_temp.expect('link_computed: C2 total 60',pg_temp.cv('row_c2','f_rev')->>'total','60');
select pg_temp.expect('link_computed: C2 first and last by creation order',
  jsonb_build_array(pg_temp.cv('row_c2','f_rev')->'rows'->0->>'id',pg_temp.cv('row_c2','f_rev')->'rows'->49->>'id'),
  jsonb_build_array(pg_temp.fx('r2_1')::text,pg_temp.fx('r2_50')::text));
select pg_temp.expect('link_computed: no edges, no key',(pg_temp.cv('row_c3','f_rev') is null)::text,'true');
select pg_temp.as_scalar('admin',format('select public.app_erp_set_primary(%L,%L)::text',pg_temp.fx('T2'),pg_temp.fx('f_no')));
select pg_temp.expect('link_computed: auto-number primary gives auto_no and null p',pg_temp.cv('row_r1','f_cust')->'rows'->0,
  jsonb_build_object('id',pg_temp.fx('row_c1'),'p','null'::jsonb,'auto_no',(select auto_no from public.erp_rows where id=pg_temp.fx('row_c1'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_primary(%L,%L)::text',pg_temp.fx('T2'),pg_temp.fx('f_pn2')));

-- ================================================================ lookup_types
select pg_temp.expect('lookup_types: primary text',pg_temp.cv('row_r1','f_lk_name'),jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v','Alpha')));
select pg_temp.expect('lookup_types: text',pg_temp.cv('row_r1','f_lk_city'),jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v','تهران')));
select pg_temp.expect('lookup_types: auto-number gives auto_no',pg_temp.cv('row_r1','f_lk_no'),
  jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v',(select auto_no from public.erp_rows where id=pg_temp.fx('row_c1')))));
select pg_temp.expect('lookup_types: single select',pg_temp.cv('row_r1','f_lk_kind'),jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v','a')));
select pg_temp.expect('lookup_types: multi select',pg_temp.cv('row_r1','f_lk_tags'),jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v',jsonb_build_array('x','y'))));
select pg_temp.expect('lookup_types: date',pg_temp.cv('row_r1','f_lk_since'),jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v','2026-01-05')));
select pg_temp.expect('lookup_types: person',pg_temp.cv('row_r1','f_lk_rep'),jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v',pg_temp.fx('u_edit')::text)));
select pg_temp.expect('lookup_types: checkbox',pg_temp.cv('row_r1','f_lk_act'),jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v',true)));
select pg_temp.expect('lookup_types: number',pg_temp.cv('row_r1','f_lk_score'),jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v',4.5)));
select pg_temp.expect('lookup_types: currency',pg_temp.cv('row_r1','f_lk_ccur'),
  jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v',jsonb_build_object('c',pg_temp.fx('cur_eur')::text,'r','null'::jsonb))));
select pg_temp.expect('lookup_types: money carries its currency and the Rial value',pg_temp.cv('row_r1','f_lk_limit'),
  jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v',1000,'c',pg_temp.fx('cur_eur')::text,'rial','1050000000')));
select pg_temp.expect('lookup_types: empty target cells skipped, key left out',(pg_temp.cv('row_x','f_lk_city') is null)::text,'true');
select pg_temp.expect('lookup_types: empty primary skipped',(pg_temp.cv('row_x','f_lk_name') is null)::text,'true');
select pg_temp.expect('lookup_types: no link, no key',(pg_temp.cv('row_z','f_lk_name') is null)::text,'true');
select pg_temp.expect('lookup_types: reverse side lookup lists every linked row, empties skipped, link order',pg_temp.cv('row_c1','f_lk_ramt'),
  (select jsonb_agg(jsonb_build_object('row',x.id,'v',x.v) order by x.id) from
    (select r.id,r.cells->(pg_temp.fx('f_amt')::text) v from public.erp_rows r where r.id in (pg_temp.fx('row_r1'),pg_temp.fx('row_r2'))) x));
select pg_temp.expect('lookup_types: reverse lookup is not capped at 50',jsonb_array_length(pg_temp.cv('row_c2','f_lk_ramt'))::text,'55');
select pg_temp.expect('lookup_types: reverse lookup follows the link order',pg_temp.cv('row_c2','f_lk_ramt')->0->>'row',pg_temp.fx('r2_1')::text);

-- ================================================================ rollup_fns
select pg_temp.expect('rollup_fns: count',pg_temp.cv('row_c1','f_ro_count'),'3'::jsonb);
select pg_temp.expect('rollup_fns: count_filled',pg_temp.cv('row_c1','f_ro_cf'),'2'::jsonb);
select pg_temp.expect('rollup_fns: sum',pg_temp.cv('row_c1','f_ro_sum'),'150.5'::jsonb);
select pg_temp.expect('rollup_fns: avg rounded to decimals',pg_temp.cv('row_c1','f_ro_avg'),'75.25'::jsonb);
select pg_temp.expect('rollup_fns: min',pg_temp.cv('row_c1','f_ro_min'),'50.5'::jsonb);
select pg_temp.expect('rollup_fns: max',pg_temp.cv('row_c1','f_ro_max'),'100'::jsonb);
select pg_temp.expect('rollup_fns: min date',pg_temp.cv('row_c1','f_ro_rmin'),'"2026-02-01"'::jsonb);
select pg_temp.expect('rollup_fns: max date',pg_temp.cv('row_c1','f_ro_rmax'),'"2026-03-01"'::jsonb);
select pg_temp.expect('rollup_fns: count over 0 rows is 0',pg_temp.cv('row_c3','f_ro_count'),'0'::jsonb);
select pg_temp.expect('rollup_fns: count_filled over 0 rows is 0',pg_temp.cv('row_c3','f_ro_cf'),'0'::jsonb);
select pg_temp.expect('rollup_fns: sum over 0 rows leaves the key out',(pg_temp.cv('row_c3','f_ro_sum') is null)::text,'true');
select pg_temp.expect('rollup_fns: min over 0 rows leaves the key out',(pg_temp.cv('row_c3','f_ro_min') is null)::text,'true');
select pg_temp.expect('rollup_fns: C2 counts all 60',pg_temp.cv('row_c2','f_ro_count'),'60'::jsonb);
select pg_temp.expect('rollup_fns: C2 sum of 55 amounts',pg_temp.cv('row_c2','f_ro_sum'),'1540'::jsonb);
select pg_temp.expect('rollup_fns: C2 count_filled',pg_temp.cv('row_c2','f_ro_cf'),'55'::jsonb);
select pg_temp.expect('rollup_fns: records with no numbers leave sum out, count stays',
  (pg_temp.cv('row_c4','f_ro_sum') is null)::text||'/'||(pg_temp.cv('row_c4','f_ro_count')::text),'true/1');

-- ================================================================ rollup_money
select pg_temp.expect('rollup_money: subtotals per currency, never one sum; USD has no rate',pg_temp.cv('row_c1','f_ro_vsum'),
  jsonb_build_object('subtotals',jsonb_build_array(jsonb_build_object('c',pg_temp.fx('cur_eur')::text,'amount',10),
    jsonb_build_object('c',pg_temp.fx('cur_irr')::text,'amount',2000),jsonb_build_object('c',pg_temp.fx('cur_usd')::text,'amount',7)),
    'rial','null'::jsonb,'missing_rate',true));
select pg_temp.expect('rollup_money: an amount with no currency is the c:null subtotal',pg_temp.cv('row_c5','f_ro_vsum'),
  jsonb_build_object('subtotals',jsonb_build_array(jsonb_build_object('c','null'::jsonb,'amount',5)),'rial','null'::jsonb,'missing_rate',true));
select pg_temp.as_scalar('admin','select public.app_erp_save_currency(''{"id":"00000000-0000-0000-0000-0000000d0003","general_rate":3}'')::text');
select pg_temp.expect('rollup_money: with every rate known the Rial total is exact',pg_temp.cv('row_c1','f_ro_vsum'),
  jsonb_build_object('subtotals',jsonb_build_array(jsonb_build_object('c',pg_temp.fx('cur_eur')::text,'amount',10),
    jsonb_build_object('c',pg_temp.fx('cur_irr')::text,'amount',2000),jsonb_build_object('c',pg_temp.fx('cur_usd')::text,'amount',7)),
    'rial','10502021','missing_rate',false));

-- ================================================================ rollup_condition
select pg_temp.expect('rollup_condition: only Won records are summed',pg_temp.cv('row_c1','f_ro_won'),'100'::jsonb);

-- ================================================================ page_people
create temp table pg1 as select pg_temp.rowsj('admin','T1','{"limit":100}') j;
select pg_temp.expect('page_people: the lookup person is in people',(select (j->'people' ? pg_temp.fx('u_edit')::text)::text from pg1),'true');
select pg_temp.expect('page_people: 66 live records',(select j->>'total' from pg1),'66');
select pg_temp.expect('page_people: computed merged into the row',
  (select pg_temp.byid(j->'rows','row_r1')->'computed'->(pg_temp.fx('f_lk_name')::text) from pg1),
  jsonb_build_array(jsonb_build_object('row',pg_temp.fx('row_c1'),'v','Alpha')));
select pg_temp.expect('page_people: row without computed values has no computed key',
  (select (pg_temp.byid(j->'rows','row_z') ? 'computed')::text from pg1),'false');
select pg_temp.expect('page_people: rows keep the grid order',(select pg_temp.idsof(j->'rows')->>0 from pg1),
  (select id::text from public.erp_rows where table_id=pg_temp.fx('T1') and deleted_at is null order by auto_no asc nulls last,created_at,id limit 1));

-- ================================================================ save_returns_computed
select pg_temp.expect('save_returns_computed: save returns the link value',
  (pg_temp.sj('u_edit','row_r2','{"{f_stage}":"won"}')->'computed'->(pg_temp.fx('f_cust')::text)->'rows'->0->>'id'),pg_temp.fx('row_c1')::text);
select pg_temp.expect('save_returns_computed: and the lookups',
  (pg_temp.sj('u_edit','row_r2','{"{f_stage}":"lost"}')->'computed'->(pg_temp.fx('f_lk_name')::text)->0->>'v'),'Alpha');
create temp table cr1 as select pg_temp.as_json('u_edit',format('select public.app_erp_create_row(%L,null,%L::jsonb)',pg_temp.fx('T1'),
  pg_temp.sub('{"{f_cust}":["{row_c3}"]}'))) j;
select pg_temp.expect('save_returns_computed: create returns computed too',(select j->'computed'->(pg_temp.fx('f_cust')::text)->>'total' from cr1),'1');
insert into sl_fx select 'row_tmp',(j->>'id')::uuid from cr1;
select pg_temp.del('admin','row_tmp');

-- ================================================================ row_any_reader
select pg_temp.expect('row_any_reader: no access row, still reads',pg_temp.rowj('u_none','row_c1')->'row'->>'id',pg_temp.fx('row_c1')::text);
select pg_temp.expect('row_any_reader: can_edit false',pg_temp.rowj('u_none','row_c1')->>'can_edit','false');
select pg_temp.expect('row_any_reader: can_edit true for an editor',pg_temp.rowj('u_cust','row_c1')->>'can_edit','true');
select pg_temp.expect('row_any_reader: table block',pg_temp.rowj('u_none','row_c1')->'table'->>'id',pg_temp.fx('T2')::text);
select pg_temp.expect('row_any_reader: table block names the primary and schema version',
  (pg_temp.rowj('u_none','row_c1')->'table'->>'primary_field_id')||'/'||(pg_temp.rowj('u_none','row_c1')->'table'->>'schema_version'),
  pg_temp.fx('f_pn2')::text||'/'||pg_temp.sv('T2'));
select pg_temp.expect('row_any_reader: fields are the active fields',jsonb_array_length(pg_temp.rowj('u_none','row_c1')->'table'->'fields')::text,
  (select count(*)::text from public.erp_fields where table_id=pg_temp.fx('T2') and active));
select pg_temp.expect('row_any_reader: linked defs',(select jsonb_object_keys(pg_temp.rowj('u_none','row_c1')->'linked')),pg_temp.fx('T1')::text);
select pg_temp.expect('row_any_reader: computed present',
  (pg_temp.rowj('u_none','row_c1')->'row'->'computed'->(pg_temp.fx('f_ro_count')::text))::text,'3');
select pg_temp.expect('row_any_reader: test account forbidden',pg_temp.as_scalar('u_test',format('select public.app_erp_row(%L)::text',pg_temp.fx('row_c1'))),'ERROR 42501 erp: forbidden');

-- ================================================================ row_can_edit_retired
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,true)::text',pg_temp.fx('T2')));
select pg_temp.expect('row_can_edit_retired: admin on a retired table cannot edit',pg_temp.rowj('admin','row_c1')->>'can_edit','false');
select pg_temp.expect('row_can_edit_retired: table block says retired',pg_temp.rowj('admin','row_c1')->'table'->>'retired','true');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,false)::text',pg_temp.fx('T2')));
select pg_temp.expect('row_can_edit_retired: restored, admin edits again',pg_temp.rowj('admin','row_c1')->>'can_edit','true');

-- ================================================================ row_deleted_not_found
select pg_temp.expect('row_deleted_not_found',pg_temp.as_scalar('admin',format('select public.app_erp_row(%L)::text',pg_temp.fx('row_del'))),'ERROR P0002 erp: not found');

-- ================================================================ table_linked_defs
select pg_temp.expect('table_linked_defs: Records reaches Customers only',
  (select string_agg(k,',') from jsonb_object_keys(pg_temp.as_json('u_view',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->'linked') k),pg_temp.fx('T2')::text);
select pg_temp.expect('table_linked_defs: Customers fields = primary + every looked-up field',
  (select jsonb_agg(e->>'id' order by e->>'id') from jsonb_array_elements(pg_temp.as_json('u_view',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->'linked'->(pg_temp.fx('T2')::text)->'fields') e),
  (select jsonb_agg(id::text order by id::text) from sl_fx where k in ('f_pn2','f_city','f_no','f_kind','f_tags','f_since','f_rep','f_act','f_score','f_ccur','f_limit')));
select pg_temp.expect('table_linked_defs: Customers side = primary + target and condition fields',
  (select jsonb_agg(e->>'id' order by e->>'id') from jsonb_array_elements(pg_temp.as_json('u_cust',format('select public.app_erp_table(%L)',pg_temp.fx('T2')))->'linked'->(pg_temp.fx('T1')::text)->'fields') e),
  (select jsonb_agg(id::text order by id::text) from sl_fx where k in ('f_pn1','f_amt','f_recv','f_val','f_stage')));
select pg_temp.expect('table_linked_defs: block carries names and retired',
  (pg_temp.as_json('u_view',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->'linked'->(pg_temp.fx('T2')::text))->>'name_fa','Customers');
select pg_temp.expect('table_linked_defs: block carries the primary field id',
  (pg_temp.as_json('u_view',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->'linked'->(pg_temp.fx('T2')::text))->>'primary_field_id',pg_temp.fx('f_pn2')::text);

-- ================================================================ link_options
select pg_temp.expect('link_options: reader without access rows, live rows only, primary order (empty last)',
  pg_temp.idsof(pg_temp.lo('u_none','f_cust','',0,20,null,false)->'rows'),
  pg_temp.ids('row_c1','row_c2','row_c5','row_c3','row_c4'));
select pg_temp.expect('link_options: no more',pg_temp.lo('u_none','f_cust','',0,20,null,false)->>'more','false');
select pg_temp.expect('link_options: p carries the primary value',pg_temp.byid(pg_temp.lo('u_none','f_cust','',0,20,null,false)->'rows','row_c1')->>'p','Alpha');
select pg_temp.expect('link_options: search is case-folded contains',pg_temp.idsof(pg_temp.lo('u_none','f_cust','ALP',0,20,null,false)->'rows'),pg_temp.ids('row_c1'));
select pg_temp.expect('link_options: search with no match',jsonb_array_length(pg_temp.lo('u_none','f_cust','zzz',0,20,null,false)->'rows')::text,'0');
select pg_temp.expect('link_options: linked flag against p_row',
  (select string_agg(e->>'linked',',' order by o) from jsonb_array_elements(pg_temp.lo('u_none','f_cust','',0,20,'row_r1',false)->'rows') with ordinality t(e,o)),
  'true,false,false,false,false');
select pg_temp.expect('link_options: no p_row, nothing linked',
  (select count(*)::text from jsonb_array_elements(pg_temp.lo('u_none','f_cust','',0,20,null,false)->'rows') e where e->>'linked'='true'),'0');
select pg_temp.expect('link_options: limit and more',
  pg_temp.lo('u_none','f_cust','',0,2,null,false)->>'more'||'/'||jsonb_array_length(pg_temp.lo('u_none','f_cust','',0,2,null,false)->'rows'),'true/2');
select pg_temp.expect('link_options: offset, last page',
  pg_temp.lo('u_none','f_cust','',4,2,null,false)->>'more'||'/'||jsonb_array_length(pg_temp.lo('u_none','f_cust','',4,2,null,false)->'rows'),'false/1');
select pg_temp.expect('link_options: linked_only, reverse side, first page = first 50 in link order',
  pg_temp.lo('u_none','f_rev','',0,50,'row_c2',true)->>'more'||'/'||jsonb_array_length(pg_temp.lo('u_none','f_rev','',0,50,'row_c2',true)->'rows')
    ||'/'||(pg_temp.lo('u_none','f_rev','',0,50,'row_c2',true)->'rows'->0->>'id'=pg_temp.fx('r2_1')::text)::text
    ||'/'||(pg_temp.lo('u_none','f_rev','',0,50,'row_c2',true)->'rows'->49->>'id'=pg_temp.fx('r2_50')::text)::text,'true/50/true/true');
select pg_temp.expect('link_options: linked_only second page',
  pg_temp.lo('u_none','f_rev','',50,50,'row_c2',true)->>'more'||'/'||jsonb_array_length(pg_temp.lo('u_none','f_rev','',50,50,'row_c2',true)->'rows')
    ||'/'||(pg_temp.lo('u_none','f_rev','',50,50,'row_c2',true)->'rows'->0->>'id'=pg_temp.fx('r2_51')::text)::text,'false/10/true');
select pg_temp.expect('link_options: linked_only marks every row linked',
  (select count(*)::text from jsonb_array_elements(pg_temp.lo('u_none','f_rev','',50,50,'row_c2',true)->'rows') e where e->>'linked'='true'),'10');
select pg_temp.expect('link_options: linked_only owner side',pg_temp.idsof(pg_temp.lo('u_none','f_cust','',0,50,'row_r1',true)->'rows'),pg_temp.ids('row_c1'));
select pg_temp.expect('link_options: linked_only needs p_row',pg_temp.rs(pg_temp.lod('u_none','f_cust','',0,20,null,true)),'bad_value');
select pg_temp.expect('link_options: limit 0 refused',pg_temp.rs(pg_temp.lod('u_none','f_cust','',0,0,null,false)),'bad_value');
select pg_temp.expect('link_options: limit 51 refused',pg_temp.rs(pg_temp.lod('u_none','f_cust','',0,51,null,false)),'bad_value');
select pg_temp.expect('link_options: negative offset refused',pg_temp.rs(pg_temp.lod('u_none','f_cust','',-1,20,null,false)),'bad_value');
select pg_temp.expect('link_options: not a link field',pg_temp.rs(pg_temp.lod('u_none','f_amt','',0,20,null,false)),'P0002 erp: not found');
select pg_temp.expect('link_options: test account forbidden',pg_temp.rs(pg_temp.lod('u_test','f_cust','',0,20,null,false)),'42501 erp: forbidden');

-- ================================================================ row_links
select pg_temp.expect('row_links: C1 has one group',jsonb_array_length(pg_temp.rl('u_cust','row_c1')->(pg_temp.fx('row_c1')::text))::text,'1');
select pg_temp.expect('row_links: group names the field, table, total (deleted record excluded)',
  (select concat_ws('/',(g->>'field_id'=pg_temp.fx('f_cust')::text)::text,(g->>'table_id'=pg_temp.fx('T1')::text)::text,g->>'total',g->>'table_name_fa',g->>'field_name_fa')
     from jsonb_array_elements(pg_temp.rl('u_cust','row_c1')->(pg_temp.fx('row_c1')::text)) g),'true/true/3/Records/Customer');
select pg_temp.expect('row_links: rows are the linked records',
  (select jsonb_agg(e->>'p' order by e->>'p') from jsonb_array_elements(pg_temp.rl('u_cust','row_c1')->(pg_temp.fx('row_c1')::text)->0->'rows') e),'["r1", "r2", "r3"]'::jsonb);
select pg_temp.expect('row_links: primary field of the other table',pg_temp.rl('u_cust','row_c1')->(pg_temp.fx('row_c1')::text)->0->'primary'->>'id',pg_temp.fx('f_pn1')::text);
select pg_temp.expect('row_links: via lists the lookups through Customer',
  (select string_agg(distinct v->>'type',',') from jsonb_array_elements(pg_temp.rl('u_cust','row_c1')->(pg_temp.fx('row_c1')::text)->0->'via') v)||'/'||
  jsonb_array_length(pg_temp.rl('u_cust','row_c1')->(pg_temp.fx('row_c1')::text)->0->'via')::text,'lookup/11');
select pg_temp.expect('row_links: C2 shows at most 5 rows, total 60',
  jsonb_array_length(pg_temp.rl('u_cust','row_c2')->(pg_temp.fx('row_c2')::text)->0->'rows')::text||'/'||(pg_temp.rl('u_cust','row_c2')->(pg_temp.fx('row_c2')::text)->0->>'total'),'5/60');
select pg_temp.expect('row_links: C3 has no links, absent',(pg_temp.rl('u_cust','row_c1','row_c3') ? pg_temp.fx('row_c3')::text)::text,'false');
select pg_temp.expect('row_links: reverse direction, a record points at its customer',
  (select concat_ws('/',(g->>'field_id'=pg_temp.fx('f_rev')::text)::text,g->>'total',jsonb_array_length(g->'via')::text)
     from jsonb_array_elements(pg_temp.rl('admin','row_r1')->(pg_temp.fx('row_r1')::text)) g),'true/1/11');
select pg_temp.expect('row_links: reverse via lists lookups and rollups',
  (select string_agg(distinct v->>'type',',' order by v->>'type') from jsonb_array_elements(pg_temp.rl('admin','row_r1')->(pg_temp.fx('row_r1')::text)->0->'via') v),'lookup,rollup');
select pg_temp.expect('row_links: ids from two tables forbidden',pg_temp.rs(pg_temp.rld('admin','row_c1','row_r1')),'42501 erp: forbidden');
select pg_temp.expect('row_links: reader without view on the table forbidden',pg_temp.rs(pg_temp.rld('u_none','row_c1')),'42501 erp: forbidden');
select pg_temp.expect('row_links: editor allowed',pg_temp.rs(pg_temp.rld('u_cust','row_c1')),'ok');
select pg_temp.expect('row_links: test account forbidden',pg_temp.rs(pg_temp.rld('u_test','row_c1')),'42501 erp: forbidden');
select pg_temp.expect('row_links: unknown id not found',pg_temp.rs(pg_temp.det('admin','select public.app_erp_row_links(array[''00000000-0000-0000-0000-00000000dead'']::uuid[])')),'P0002 erp: not found');
select pg_temp.expect('row_links: empty list is empty',pg_temp.as_json('admin','select public.app_erp_row_links(array[]::uuid[])'),'{}'::jsonb);

-- ================================================================ query_refuses_computed
select pg_temp.expect('query_refuses_computed: sort on a lookup',pg_temp.rs(pg_temp.rowsd('admin','T1',pg_temp.sq('f_lk_city'))),'bad_query');
select pg_temp.expect('query_refuses_computed: sort on a rollup',pg_temp.rs(pg_temp.rowsd('admin','T2',pg_temp.sq('f_ro_sum'))),'bad_query');
select pg_temp.expect('query_refuses_computed: sort on a link',pg_temp.rs(pg_temp.rowsd('admin','T1',pg_temp.sq('f_cust'))),'bad_query');
select pg_temp.expect('query_refuses_computed: sort on a reverse link',pg_temp.rs(pg_temp.rowsd('admin','T2',pg_temp.sq('f_rev'))),'bad_query');
select pg_temp.expect('query_refuses_computed: filter on a lookup',pg_temp.rs(pg_temp.rowsd('admin','T1',pg_temp.fq('f_lk_city','contains','"x"'))),'bad_query');
select pg_temp.expect('query_refuses_computed: filter on a rollup',pg_temp.rs(pg_temp.rowsd('admin','T2',pg_temp.fq('f_ro_count','gte','1'))),'bad_query');
select pg_temp.expect('query_refuses_computed: link with a text op',pg_temp.rs(pg_temp.rowsd('admin','T1',pg_temp.fq('f_cust','contains','"x"'))),'bad_query');
select pg_temp.expect('query_refuses_computed: rollup condition on a link field',
  pg_temp.sfr('admin','T2','rollup','R bad',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','count',
    'condition',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_cust'),'op','empty'))))),'bad_query');
select pg_temp.expect('query_refuses_computed: search still works',(pg_temp.rowsj('admin','T1','{"search":"r1"}')->>'total'),'1');

-- ================================================================ link_filters
select pg_temp.expect('link_filters: owner side empty',pg_temp.idsof(pg_temp.rowsj('admin','T1',pg_temp.fq('f_cust','empty','null'))->'rows'),pg_temp.ids('row_z'));
select pg_temp.expect('link_filters: owner side not_empty',pg_temp.rowsj('admin','T1',pg_temp.fq('f_cust','not_empty','null'))->>'total','65');
select pg_temp.expect('link_filters: owner side any_of',pg_temp.rowsj('admin','T1',pg_temp.fq('f_cust','any_of','["{row_c1}"]'))->>'total','3');
select pg_temp.expect('link_filters: owner side any_of two',pg_temp.rowsj('admin','T1',pg_temp.fq('f_cust','any_of','["{row_c1}","{row_c5}"]'))->>'total','4');
select pg_temp.expect('link_filters: reverse side empty',pg_temp.idsof(pg_temp.rowsj('admin','T2',pg_temp.fq('f_rev','empty','null'))->'rows'),pg_temp.ids('row_c3'));
select pg_temp.expect('link_filters: reverse side not_empty',pg_temp.rowsj('admin','T2',pg_temp.fq('f_rev','not_empty','null'))->>'total','4');
select pg_temp.expect('link_filters: reverse side any_of',pg_temp.idsof(pg_temp.rowsj('admin','T2',pg_temp.fq('f_rev','any_of','["{row_r1}","{row_x}"]'))->'rows'),
  (select jsonb_agg(id::text order by auto_no) from public.erp_rows where id in (pg_temp.fx('row_c1'),pg_temp.fx('row_c4'))));
select pg_temp.expect('link_filters: any_of empty list refused',pg_temp.rs(pg_temp.rowsd('admin','T1',pg_temp.fq('f_cust','any_of','[]'))),'bad_query');
select pg_temp.expect('link_filters: any_of not a uuid refused',pg_temp.rs(pg_temp.rowsd('admin','T1',pg_temp.fq('f_cust','any_of','["nope"]'))),'bad_query');
select pg_temp.expect('link_filters: any_of 101 ids refused',
  pg_temp.rs(pg_temp.rowsd('admin','T1',pg_temp.fq('f_cust','any_of',(select jsonb_agg(gen_random_uuid())::text from generate_series(1,101))))),'bad_query');
select pg_temp.expect('link_filters: any_of 100 ids accepted',
  pg_temp.rs(pg_temp.rowsd('admin','T1',pg_temp.fq('f_cust','any_of',(select jsonb_agg(gen_random_uuid())::text from generate_series(1,100))))),'ok');

-- ================================================================ prefs_drop_computed
select pg_temp.as_scalar('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)::text',pg_temp.fx('T1'),pg_temp.sub(
  '{"sort":[{"field":"{f_lk_city}","dir":"asc"},{"field":"{f_cust}","dir":"asc"},{"field":"{f_amt}","dir":"desc"}],'
  ||'"filter":{"mode":"and","conds":[{"field":"{f_lk_name}","op":"contains","value":"x"},{"field":"{f_cust}","op":"not_empty"}]},"hidden":[],"widths":{}}')));
select pg_temp.expect('prefs_drop_computed: save stores sort without lookup and link entries',
  (select prefs->'sort' from public.erp_grid_prefs where user_id=pg_temp.fx('u_view') and table_id=pg_temp.fx('T1')),
  jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_amt')::text,'dir','desc')));
select pg_temp.expect('prefs_drop_computed: save keeps the link filter, drops the lookup filter',
  (select prefs->'filter'->'conds' from public.erp_grid_prefs where user_id=pg_temp.fx('u_view') and table_id=pg_temp.fx('T1')),
  jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_cust')::text,'op','not_empty')));
select pg_temp.expect('prefs_drop_computed: a still-malformed entry still fails',
  pg_temp.rs(pg_temp.det('u_view',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T1'),
    '{"sort":[{"field":"nope","dir":"asc"}],"filter":{"mode":"and","conds":[]},"hidden":[],"widths":{}}'))),'bad_query');
insert into public.erp_grid_prefs(user_id,table_id,prefs) values(pg_temp.fx('u_edit'),pg_temp.fx('T1'),pg_temp.sub(
  '{"sort":[{"field":"{f_lk_city}","dir":"asc"},{"field":"{f_cust}","dir":"asc"},{"field":"{f_amt}","dir":"asc"}],'
  ||'"filter":{"mode":"and","conds":[{"field":"{f_lk_city}","op":"empty"},{"field":"{f_cust}","op":"empty"}]},"hidden":[],"widths":{}}')::jsonb);
select pg_temp.expect('prefs_drop_computed: app_erp_table drops stored sort entries on computed fields',
  pg_temp.as_json('u_edit',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->'prefs'->'sort',
  jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_amt')::text,'dir','asc')));
select pg_temp.expect('prefs_drop_computed: app_erp_table drops the lookup filter, keeps the link filter',
  pg_temp.as_json('u_edit',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->'prefs'->'filter'->'conds',
  jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_cust')::text,'op','empty')));

-- ================================================================ history_refs
select pg_temp.expect('history_refs: owner save',pg_temp.rs(pg_temp.s('u_edit','row_z','{"{f_cust}":["{row_c3}"]}')),'ok');
select pg_temp.expect('history_refs: owner entry carries refs',
  (select (e->'refs'->(pg_temp.fx('row_c3')::text))::text from jsonb_array_elements(pg_temp.hist('u_none','row_z')) e where e->>'field_id'=pg_temp.fx('f_cust')::text),
  '{"p": "Gamma", "deleted": false}');
select pg_temp.expect('history_refs: reverse entry carries refs',
  (select (e->'refs'->(pg_temp.fx('row_z')::text))::text from jsonb_array_elements(pg_temp.hist('u_none','row_c3')) e where e->>'field_id'=pg_temp.fx('f_rev')::text
     and e->'refs' ? pg_temp.fx('row_z')::text),
  '{"p": "rz", "deleted": false}');
select pg_temp.expect('history_refs: a non-link entry has no refs',
  (select count(*)::text from jsonb_array_elements(pg_temp.hist('u_none','row_z')) e where e ? 'refs' and e->>'field_id' is distinct from pg_temp.fx('f_cust')::text),'0');
select pg_temp.expect('history_refs: any ERP reader reads history of any table',(jsonb_typeof(pg_temp.hist('u_none','row_c1')))::text,'array');
select pg_temp.expect('history_refs: test account forbidden',
  pg_temp.as_scalar('u_test',format('select public.app_erp_row_history(%L)::text',pg_temp.fx('row_c3'))),'ERROR 42501 erp: forbidden');
select pg_temp.del('admin','row_z');
select pg_temp.expect('history_refs: deleted row flagged in the other side''s history',
  (select string_agg(distinct e->'refs'->(pg_temp.fx('row_z')::text)->>'deleted',',') from jsonb_array_elements(pg_temp.hist('admin','row_c3')) e
    where e->>'field_id'=pg_temp.fx('f_rev')::text and e->'refs' ? pg_temp.fx('row_z')::text),'true');
select pg_temp.expect('history_refs: deleted record, deleted flag in C1''s own history (removed entry)',
  (select count(*)::text from jsonb_array_elements(pg_temp.hist('admin','row_c1')) e
    where e->>'field_id'=pg_temp.fx('f_rev')::text and (e->'refs'->(pg_temp.fx('row_del')::text)->>'deleted')='true'),
  (select count(*)::text from jsonb_array_elements(pg_temp.hist('admin','row_c1')) e
    where e->>'field_id'=pg_temp.fx('f_rev')::text and e->'refs' ? pg_temp.fx('row_del')::text));

-- ================================================================ readonly_reads
set local transaction_read_only = on;
select pg_temp.expect('readonly_reads: app_erp_rows',pg_temp.rs(pg_temp.rowsd('u_view','T1','{"limit":10}')),'ok');
select pg_temp.expect('readonly_reads: app_erp_row',(pg_temp.as_scalar('u_none',format('select public.app_erp_row(%L)::text',pg_temp.fx('row_c1'))) like '{%')::text,'true');
select pg_temp.expect('readonly_reads: app_erp_link_options',pg_temp.rs(pg_temp.lod('u_none','f_cust','',0,20,null,false)),'ok');
select pg_temp.expect('readonly_reads: app_erp_row_links',pg_temp.rs(pg_temp.rld('u_cust','row_c1')),'ok');
select pg_temp.expect('readonly_reads: app_erp_row_history',pg_temp.rs(pg_temp.det('u_none',format('select public.app_erp_row_history(%L)',pg_temp.fx('row_c3')))),'ok');
select pg_temp.expect('readonly_reads: app_erp_table',pg_temp.rs(pg_temp.det('u_view',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))),'ok');

rollback;
