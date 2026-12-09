-- ERP tables engine (FR-102 b) Task 1: link pairs, lookup / rollup config, retire and type-change rules.
-- Run ONLY in a disposable database clone (every ERP migration up to 20261207120000 applied), as supabase_admin.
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
create temp table sv0(k text primary key,v int);
create function pg_temp.expect(p_label text,p_actual jsonb,p_expected jsonb) returns void language sql as $$
  select pg_temp.expect(p_label,p_actual::text,p_expected::text);
$$;

do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP links schema fixture');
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

-- ---------------------------------------------------------------- modules, tables, access, currencies, fields
insert into sl_fx select 'M1',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"Sales M","name_en":"Sales M EN"}')$q$)->>'id')::uuid;
insert into sl_fx select 'M2',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"Base M","name_en":"Base M EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Records','Records EN');
select pg_temp.tbl('T2','M2','Customers','Customers EN');
select pg_temp.tbl('T3','M1','Deals','Deals EN');
select pg_temp.tbl('T4','M1','Full','Full EN');
select pg_temp.tbl('T5','M2','Notes','Notes EN');
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T1'),
  format('[{"role_id":"%s","level":"view"},{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_view'),pg_temp.fx('r_edit'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T2'),
  format('[{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_cust'))));
select pg_temp.as_scalar('admin',$q$select public.app_erp_save_currency('{"id":"00000000-0000-0000-0000-0000000d0001","iso_code":"EUR","name_fa":"EUR","decimals":2,"general_rate":1050000}')::text$q$);
select pg_temp.as_scalar('admin',$q$select public.app_erp_save_currency('{"id":"00000000-0000-0000-0000-0000000d0002","iso_code":"IRR","name_fa":"IRR","decimals":0,"general_rate":1}')::text$q$);
select pg_temp.as_scalar('admin',$q$select public.app_erp_save_currency('{"id":"00000000-0000-0000-0000-0000000d0003","iso_code":"USD","name_fa":"USD","decimals":2}')::text$q$);
insert into sl_fx values('cur_eur','00000000-0000-0000-0000-0000000d0001'),('cur_irr','00000000-0000-0000-0000-0000000d0002'),
  ('cur_usd','00000000-0000-0000-0000-0000000d0003');
-- Records: Name (primary, made with the table), Amount, Value + Cur, Stage, Owner, Received
select pg_temp.mkx('f_amt','T1','number','Amount','{"decimals":2}');
select pg_temp.mkx('f_cur','T1','currency','Cur','{}');
select pg_temp.mkx('f_val','T1','money','Value',jsonb_build_object('currency_field_id',pg_temp.fx('f_cur'),'show_rial',true));
select pg_temp.mkx('f_stage','T1','single_select','Stage','{"options":[{"id":"won","name_fa":"Won"},{"id":"lost","name_fa":"Lost"}]}');
select pg_temp.mkx('f_owner','T1','person','Owner','{}');
select pg_temp.mkx('f_recv','T1','date','Received','{}');
-- Customers: Name (primary), City, No (auto-number) + typed fields for the rollup matrix
select pg_temp.mkx('f_city','T2','text','City','{}');
select pg_temp.mkx('f_no','T2','auto_number','No','{}');
select pg_temp.mkx('f_score','T2','number','Score','{"decimals":2}');
select pg_temp.mkx('f_since','T2','date','Since','{}');
select pg_temp.mkx('f_ccur','T2','currency','FeeCur','{}');
select pg_temp.mkx('f_fee','T2','money','Fee',jsonb_build_object('currency_field_id',pg_temp.fx('f_ccur'),'show_rial',false));
select pg_temp.mkx('f_rep','T2','person','Rep','{}');
-- Notes: for the in-use rules
select pg_temp.mkx('f_ntext','T5','text','NText','{}');
select pg_temp.mkx('f_ncond','T5','text','NCond','{}');
select pg_temp.mkx('f_nnum','T5','number','NNum','{"decimals":1}');
-- two rows per side for the edge fixtures (made before any link exists)
select pg_temp.mk('row_r1','admin','T1','{}');
select pg_temp.mk('row_r2','admin','T1','{}');
select pg_temp.mk('row_c1','admin','T2','{}');
select pg_temp.mk('row_c2','admin','T2','{}');
select pg_temp.mk('row_n1','admin','T5','{}');
insert into sv0 select 'T1',schema_version from public.erp_tables where id=pg_temp.fx('T1');
insert into sv0 select 'T2',schema_version from public.erp_tables where id=pg_temp.fx('T2');

-- ================================================================ pair_create
select pg_temp.mkx('f_cust','T1','link','Customer',jsonb_build_object('target_table_id',pg_temp.fx('T2')));
select pg_temp.keyrev('f_rev','f_cust');
select pg_temp.expect('pair_create: owner field is a link in Records',
  (select type||'/'||(table_id=pg_temp.fx('T1'))::text||'/'||active::text from public.erp_fields where id=pg_temp.fx('f_cust')),'link/true/true');
select pg_temp.expect('pair_create: owner config',pg_temp.fld('f_cust')->'config',
  jsonb_build_object('target_table_id',pg_temp.fx('T2'),'reverse_field_id',pg_temp.fx('f_rev'),'multiple',false,'owner',true));
select pg_temp.expect('pair_create: reverse config',pg_temp.fld('f_rev')->'config',
  jsonb_build_object('target_table_id',pg_temp.fx('T1'),'reverse_field_id',pg_temp.fx('f_cust'),'multiple',true,'owner',false));
select pg_temp.expect('pair_create: reverse lives in Customers',
  (select (table_id=pg_temp.fx('T2'))::text from public.erp_fields where id=pg_temp.fx('f_rev')),'true');
select pg_temp.expect('pair_create: reverse is named after the Records table',
  (select name_fa||'/'||name_en from public.erp_fields where id=pg_temp.fx('f_rev')),'Records/Records EN');
select pg_temp.expect('pair_create: both schema versions +1',
  (select schema_version-(select v from sv0 where k='T1') from public.erp_tables where id=pg_temp.fx('T1'))::text||','||
  (select schema_version-(select v from sv0 where k='T2') from public.erp_tables where id=pg_temp.fx('T2'))::text,'1,1');
select pg_temp.expect('pair_create: one field create entry per table, at that table''s version',
  (select count(*)::text from public.erp_changes c join public.erp_tables t on t.id=c.table_id
    where c.entity='field' and c.op='create' and c.field_id in (pg_temp.fx('f_cust'),pg_temp.fx('f_rev')) and c.row_version=t.schema_version),'2');
select pg_temp.expect('pair_create: the two entries sit on two tables',
  (select count(distinct table_id)::text from public.erp_changes where entity='field' and op='create'
    and field_id in (pg_temp.fx('f_cust'),pg_temp.fx('f_rev'))),'2');
select pg_temp.expect('pair_create: reverse is last in Customers',
  (select (position=(select max(position) from public.erp_fields where table_id=pg_temp.fx('T2')))::text from public.erp_fields where id=pg_temp.fx('f_rev')),'true');

-- ================================================================ pair_name_collision
select pg_temp.mkx('f_dealname','T2','text','Deals','{}');
select pg_temp.mkx('f_dcust','T3','link','DCust',jsonb_build_object('target_table_id',pg_temp.fx('T2')));
select pg_temp.keyrev('f_drev','f_dcust');
select pg_temp.expect('pair_name_collision: a taken name gets " 2" on both names',
  (select name_fa||'/'||name_en from public.erp_fields where id=pg_temp.fx('f_drev')),'Deals 2/Deals EN 2');
select pg_temp.mkx('f_dcust2','T3','link','DCust2',jsonb_build_object('target_table_id',pg_temp.fx('T2')));
select pg_temp.keyrev('f_drev2','f_dcust2');
select pg_temp.expect('pair_name_collision: the next free number is used',
  (select name_fa||'/'||name_en from public.erp_fields where id=pg_temp.fx('f_drev2')),'Deals 3/Deals EN 3');

-- ================================================================ self_link_refused, retired_target_refused
select pg_temp.expect('self_link_refused',pg_temp.sfr('admin','T1','link','Self',jsonb_build_object('target_table_id',pg_temp.fx('T1'))),'link_target');
select pg_temp.expect('self_link_refused: unknown target table',
  pg_temp.sfr('admin','T1','link','Ghost',jsonb_build_object('target_table_id',gen_random_uuid())),'link_target');
select pg_temp.expect('self_link_refused: target id that is not a uuid',
  pg_temp.sfr('admin','T1','link','Bad','{"target_table_id":"x"}'),'bad_value');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_module(%L,true)::text',pg_temp.fx('M2')));
select pg_temp.expect('retired_target_refused: module retired',
  pg_temp.sfr('admin','T1','link','ToRetired',jsonb_build_object('target_table_id',pg_temp.fx('T2'))),'link_target');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_module(%L,false)::text',pg_temp.fx('M2')));
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,true)::text',pg_temp.fx('T2')));
select pg_temp.expect('retired_target_refused: table retired',
  pg_temp.sfr('admin','T1','link','ToRetired',jsonb_build_object('target_table_id',pg_temp.fx('T2'))),'link_target');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,false)::text',pg_temp.fx('T2')));

-- ================================================================ field_cap_both_tables
insert into public.erp_fields(id,company_id,table_id,type,name_fa,name_en,position)
  select gen_random_uuid(),pg_temp.fx('company'),pg_temp.fx('T4'),'text','fill '||g,'fill '||g,g from generate_series(1,199) g;
select pg_temp.expect('field_cap_both_tables: Full table holds 200 fields',
  (select count(*)::text from public.erp_fields where table_id=pg_temp.fx('T4')),'204');
select pg_temp.expect('field_cap_both_tables: target full',
  pg_temp.sfr('admin','T1','link','ToFull',jsonb_build_object('target_table_id',pg_temp.fx('T4'))),'too_many_fields');
select pg_temp.expect('field_cap_both_tables: host full',
  pg_temp.sfr('admin','T4','link','FromFull',jsonb_build_object('target_table_id',pg_temp.fx('T1'))),'too_many_fields');
select pg_temp.expect('field_cap_both_tables: nothing was created',
  (select count(*)::text from public.erp_fields where config->>'target_table_id' in (pg_temp.fx('T4')::text) or (table_id=pg_temp.fx('T4') and type='link')),'0');

-- ================================================================ link_edit_only_multiple
select pg_temp.expect('link_edit_only_multiple: target table cannot change',
  pg_temp.sfe('admin','T1','f_cust',jsonb_build_object('config',jsonb_build_object('target_table_id',pg_temp.fx('T3'))))->>'reason','link_target');
select pg_temp.expect('link_edit_only_multiple: reverse id cannot change',
  pg_temp.sfe('admin','T1','f_cust',jsonb_build_object('config',jsonb_build_object('reverse_field_id',pg_temp.fx('f_drev'))))->>'reason','link_target');
select pg_temp.expect('link_edit_only_multiple: owner flag cannot change',
  pg_temp.sfe('admin','T1','f_cust','{"config":{"owner":false}}')->>'reason','link_target');
select pg_temp.expect('link_edit_only_multiple: multiple must be a boolean',
  pg_temp.sfe('admin','T1','f_cust','{"config":{"multiple":"yes"}}')->>'reason','bad_value');
select pg_temp.expect('link_edit_only_multiple: same values are accepted',
  pg_temp.sfe('admin','T1','f_cust',jsonb_build_object('config',jsonb_build_object('target_table_id',pg_temp.fx('T2'),'owner',true)))->>'ok','true');
select pg_temp.expect('link_edit_only_multiple: rename works, pair config untouched',
  pg_temp.sfe('admin','T1','f_cust','{"name_fa":"Client","name_en":"Client EN"}')->>'ok','true');
select pg_temp.expect('link_edit_only_multiple: new name stored',
  (select name_fa||'/'||name_en from public.erp_fields where id=pg_temp.fx('f_cust')),'Client/Client EN');
select pg_temp.expect('link_edit_only_multiple: pair config unchanged by the rename',pg_temp.fld('f_cust')->'config',
  jsonb_build_object('target_table_id',pg_temp.fx('T2'),'reverse_field_id',pg_temp.fx('f_rev'),'multiple',false,'owner',true));
select pg_temp.expect('link_edit_only_multiple: reverse side keeps its own name',
  (select name_fa from public.erp_fields where id=pg_temp.fx('f_rev')),'Records');
select pg_temp.expect('link_edit_only_multiple: multiple on',
  pg_temp.sfe('admin','T1','f_cust','{"config":{"multiple":true}}')->>'ok','true');
select pg_temp.expect('link_edit_only_multiple: multiple stored',pg_temp.fld('f_cust')->'config'->>'multiple','true');

-- ================================================================ multiple_off_refused
select pg_temp.edge('f_cust','row_r1','row_c1',0);
select pg_temp.edge('f_cust','row_r1','row_c2',1);
select pg_temp.edge('f_cust','row_r2','row_c1',0);
select pg_temp.expect('multiple_off_refused: owner side, one record holds two customers',
  pg_temp.sfe('admin','T1','f_cust','{"config":{"multiple":false}}')->>'reason'||'/'||
  (pg_temp.sfe('admin','T1','f_cust','{"config":{"multiple":false}}')->>'count'),'link_single/1');
select pg_temp.expect('multiple_off_refused: owner side unchanged',pg_temp.fld('f_cust')->'config'->>'multiple','true');
select pg_temp.expect('multiple_off_refused: reverse side, one customer holds two records',
  pg_temp.sfe('admin','T2','f_rev','{"config":{"multiple":false}}')->>'reason'||'/'||
  (pg_temp.sfe('admin','T2','f_rev','{"config":{"multiple":false}}')->>'count'),'link_single/1');
select pg_temp.expect('multiple_off_refused: reverse side unchanged',pg_temp.fld('f_rev')->'config'->>'multiple','true');
update public.erp_links set deleted_at=now() where field_id=pg_temp.fx('f_cust') and to_row=pg_temp.fx('row_c2');
select pg_temp.expect('multiple_off_refused: soft-deleted edges do not count (owner side)',
  pg_temp.sfe('admin','T1','f_cust','{"config":{"multiple":false}}')->>'ok','true');
select pg_temp.expect('multiple_off_refused: reverse side still 1 customer with 2 records',
  pg_temp.sfe('admin','T2','f_rev','{"config":{"multiple":false}}')->>'count','1');
delete from public.erp_links where field_id=pg_temp.fx('f_cust');

-- ================================================================ lookup_config
select pg_temp.mkx('lu_city','T1','lookup','LU city',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_city')));
select pg_temp.expect('lookup_config: valid, stored with exactly its two keys',pg_temp.fld('lu_city')->'config',
  jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_city')));
select pg_temp.mkx('lu_no','T1','lookup','LU no',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_no')));
select pg_temp.expect('lookup_config: auto-number target allowed',(select count(*)::text from public.erp_fields where id=pg_temp.fx('lu_no')),'1');
select pg_temp.mkx('lu_amt','T2','lookup','LU amt',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'target_field_id',pg_temp.fx('f_amt')));
select pg_temp.expect('lookup_config: reverse side link usable',(select count(*)::text from public.erp_fields where id=pg_temp.fx('lu_amt')),'1');
select pg_temp.expect('lookup_config: target is a link field',
  pg_temp.sfr('admin','T1','lookup','x1',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_rev'))),'link_target');
select pg_temp.expect('lookup_config: target is a lookup field',
  pg_temp.sfr('admin','T1','lookup','x2',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('lu_amt'))),'link_target');
select pg_temp.mkx('ru_in_t2','T2','rollup','RU cnt T2',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','count'));
select pg_temp.expect('lookup_config: target is a rollup field',
  pg_temp.sfr('admin','T1','lookup','x3',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('ru_in_t2'))),'link_target');
select pg_temp.expect('lookup_config: link field of another table',
  pg_temp.sfr('admin','T1','lookup','x4',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'target_field_id',pg_temp.fx('f_amt'))),'link_target');
select pg_temp.expect('lookup_config: link_field_id is not a link',
  pg_temp.sfr('admin','T1','lookup','x5',jsonb_build_object('link_field_id',pg_temp.fx('f_amt'),'target_field_id',pg_temp.fx('f_city'))),'link_target');
select pg_temp.expect('lookup_config: target field of another table than the link target',
  pg_temp.sfr('admin','T1','lookup','x6',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_amt'))),'link_target');
select pg_temp.expect('lookup_config: target field missing',
  pg_temp.sfr('admin','T1','lookup','x7',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'))),'bad_value');
select pg_temp.expect('lookup_config: link id not a uuid',
  pg_temp.sfr('admin','T1','lookup','x8','{"link_field_id":"x","target_field_id":"y"}'),'bad_value');
select pg_temp.expect('lookup_config: retire a field nobody reads yet',
  (select pg_temp.rt('f_since',false)->>'ok'),'true');
select pg_temp.expect('lookup_config: a retired target field is refused',
  pg_temp.sfr('admin','T1','lookup','x9',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_since'))),'link_target');
select pg_temp.rt('f_since',true);
select pg_temp.expect('lookup_config: edit may point at another field',
  pg_temp.sfe('admin','T1','lu_no',jsonb_build_object('config',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_since'))))->>'ok','true');

-- ================================================================ rollup_config
select pg_temp.expect('rollup_config: count ok',
  pg_temp.sfr('admin','T1','rollup','r1',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count')),'ok');
select pg_temp.expect('rollup_config: count with a target',
  pg_temp.sfr('admin','T1','rollup','r2',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count','target_field_id',pg_temp.fx('f_city'))),'bad_value');
select pg_temp.expect('rollup_config: unknown fn',
  pg_temp.sfr('admin','T1','rollup','r3',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','median','target_field_id',pg_temp.fx('f_score'))),'bad_value');
select pg_temp.expect('rollup_config: sum without a target',
  pg_temp.sfr('admin','T1','rollup','r4',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','sum')),'bad_value');
select pg_temp.expect('rollup_config: count_filled on text',
  pg_temp.sfr('admin','T1','rollup','r5',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count_filled','target_field_id',pg_temp.fx('f_city'))),'ok');
select pg_temp.expect('rollup_config: count_filled on a link',
  pg_temp.sfr('admin','T1','rollup','r6',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count_filled','target_field_id',pg_temp.fx('f_rev'))),'link_target');
select pg_temp.expect('rollup_config: sum on number',
  pg_temp.sfr('admin','T1','rollup','r7',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','sum','target_field_id',pg_temp.fx('f_score'))),'ok');
select pg_temp.expect('rollup_config: sum on money',
  pg_temp.sfr('admin','T1','rollup','r8',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','sum','target_field_id',pg_temp.fx('f_fee'))),'ok');
select pg_temp.expect('rollup_config: sum on text',
  pg_temp.sfr('admin','T1','rollup','r9',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','sum','target_field_id',pg_temp.fx('f_city'))),'link_target');
select pg_temp.expect('rollup_config: sum on date',
  pg_temp.sfr('admin','T1','rollup','r10',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','sum','target_field_id',pg_temp.fx('f_since'))),'link_target');
select pg_temp.expect('rollup_config: avg on number',
  pg_temp.sfr('admin','T1','rollup','r11',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','avg','target_field_id',pg_temp.fx('f_score'))),'ok');
select pg_temp.expect('rollup_config: avg on money',
  pg_temp.sfr('admin','T1','rollup','r12',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','avg','target_field_id',pg_temp.fx('f_fee'))),'link_target');
select pg_temp.expect('rollup_config: min on number',
  pg_temp.sfr('admin','T1','rollup','r13',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','min','target_field_id',pg_temp.fx('f_score'))),'ok');
select pg_temp.expect('rollup_config: max on date',
  pg_temp.sfr('admin','T1','rollup','r14',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','max','target_field_id',pg_temp.fx('f_since'))),'ok');
select pg_temp.expect('rollup_config: min on auto-number',
  pg_temp.sfr('admin','T1','rollup','r15',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','min','target_field_id',pg_temp.fx('f_no'))),'ok');
select pg_temp.expect('rollup_config: min on money',
  pg_temp.sfr('admin','T1','rollup','r16',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','min','target_field_id',pg_temp.fx('f_fee'))),'link_target');
select pg_temp.expect('rollup_config: max on text',
  pg_temp.sfr('admin','T1','rollup','r17',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','max','target_field_id',pg_temp.fx('f_city'))),'link_target');
select pg_temp.expect('rollup_config: link field of another table',
  pg_temp.sfr('admin','T1','rollup','r18',jsonb_build_object('link_field_id',pg_temp.fx('f_rev'),'fn','count')),'link_target');
select pg_temp.expect('rollup_config: decimals out of range',
  pg_temp.sfr('admin','T1','rollup','r19',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count','decimals',5)),'bad_value');
select pg_temp.mkx('ru_sum','T1','rollup','RU sum',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','sum','target_field_id',pg_temp.fx('f_score')));
select pg_temp.mkx('ru_avg','T1','rollup','RU avg',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','avg','target_field_id',pg_temp.fx('f_score')));
select pg_temp.mkx('ru_cnt','T1','rollup','RU cnt',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count'));
select pg_temp.expect('rollup_config: default decimals (sum = target 2, avg 2, count 0)',
  (pg_temp.fld('ru_sum')->'config'->>'decimals')||'/'||(pg_temp.fld('ru_avg')->'config'->>'decimals')||'/'||(pg_temp.fld('ru_cnt')->'config'->>'decimals'),'2/2/0');
select pg_temp.expect('rollup_config: stored config has only its keys',pg_temp.fld('ru_cnt')->'config',
  jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count','decimals',0));
select pg_temp.expect('rollup_config: condition on a target field',
  pg_temp.sfr('admin','T1','rollup','c1',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count',
    'condition',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_city'),'op','is','value','Tehran'))))),'ok');
select pg_temp.expect('rollup_config: condition null = none',
  pg_temp.sfr('admin','T1','rollup','c2',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count','condition','null'::jsonb)),'ok');
select pg_temp.expect('rollup_config: condition on an unknown field',
  pg_temp.sfr('admin','T1','rollup','c3',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count',
    'condition',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',gen_random_uuid(),'op','is','value','x'))))),'bad_query');
select pg_temp.expect('rollup_config: condition on a link field of the target',
  pg_temp.sfr('admin','T1','rollup','c4',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count',
    'condition',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_rev'),'op','empty'))))),'bad_query');
select pg_temp.expect('rollup_config: condition on a field of the host table',
  pg_temp.sfr('admin','T1','rollup','c5',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count',
    'condition',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_amt'),'op','empty'))))),'bad_query');
select pg_temp.expect('rollup_config: condition op "me"',
  pg_temp.sfr('admin','T1','rollup','c6',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count',
    'condition',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_rep'),'op','me'))))),'bad_query');
select pg_temp.expect('rollup_config: 10 conditions pass',
  pg_temp.sfr('admin','T1','rollup','c7',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count',
    'condition',jsonb_build_object('mode','or','conds',(select jsonb_agg(jsonb_build_object('field',pg_temp.fx('f_city'),'op','is','value','x'||g)) from generate_series(1,10) g)))),'ok');
select pg_temp.expect('rollup_config: 11 conditions',
  pg_temp.sfr('admin','T1','rollup','c8',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count',
    'condition',jsonb_build_object('mode','or','conds',(select jsonb_agg(jsonb_build_object('field',pg_temp.fx('f_city'),'op','is','value','x'||g)) from generate_series(1,11) g)))),'bad_query');
select pg_temp.expect('rollup_config: condition with a wrong value shape (checked by the query builder)',
  pg_temp.sfr('admin','T1','rollup','c9',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'fn','count',
    'condition',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_score'),'op','eq','value','x'))))),'bad_query');

-- ================================================================ query_refuses_new_types (Task 3: grid prefs drop these entries instead of failing; the query refusals are in erp-links-reads.sql)
select pg_temp.expect('prefs_drop_new_types: sort on a link field',
  pg_temp.det('admin',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T1'),
    jsonb_build_object('sort',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_cust'),'dir','asc')))::text))->>'ok','true');
select pg_temp.expect('prefs_drop_new_types: sort on a lookup field',
  pg_temp.det('admin',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T1'),
    jsonb_build_object('sort',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('lu_city'),'dir','asc')))::text))->>'ok','true');
select pg_temp.expect('prefs_drop_new_types: filter on a rollup field',
  pg_temp.det('admin',format('select public.app_erp_save_grid_prefs(%L,%L::jsonb)',pg_temp.fx('T1'),
    jsonb_build_object('filter',jsonb_build_object('mode','and','conds',jsonb_build_array(
      jsonb_build_object('field',pg_temp.fx('ru_cnt'),'op','empty'))))::text))->>'ok','true');

-- ================================================================ notes pair, lookups and rollups for the in-use rules
select pg_temp.mkx('f_note','T1','link','Note',jsonb_build_object('target_table_id',pg_temp.fx('T5')));
select pg_temp.keyrev('f_nrev','f_note');
select pg_temp.mkx('lu_note','T1','lookup','lu_note',jsonb_build_object('link_field_id',pg_temp.fx('f_note'),'target_field_id',pg_temp.fx('f_ntext')));
select pg_temp.mkx('ru_note','T1','rollup','ru_note',jsonb_build_object('link_field_id',pg_temp.fx('f_note'),'fn','count'));
select pg_temp.mkx('ru_cond','T1','rollup','ru_cond',jsonb_build_object('link_field_id',pg_temp.fx('f_note'),'fn','count',
  'condition',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_ncond'),'op','is','value','x')))));
select pg_temp.mkx('ru_nsum','T1','rollup','ru_sum',jsonb_build_object('link_field_id',pg_temp.fx('f_note'),'fn','sum','target_field_id',pg_temp.fx('f_nnum')));

-- ================================================================ in_use_link
select pg_temp.expect('in_use_link: retire owner side refused with the readers',
  pg_temp.rt('f_note',false)->>'reason'||'/'||(pg_temp.rt('f_note',false)->>'count')||'/'||(pg_temp.rt('f_note',false)->'names')::text,
  'in_use/4/["Records › lu_note", "Records › ru_cond", "Records › ru_note", "Records › ru_sum"]');
select pg_temp.expect('in_use_link: retire reverse side refused too',pg_temp.rt('f_nrev',false)->>'reason','in_use');
select pg_temp.expect('in_use_link: pair untouched',
  (select count(*)::text from public.erp_fields where id in (pg_temp.fx('f_note'),pg_temp.fx('f_nrev')) and active),'2');

-- ================================================================ in_use_target, in_use_condition
select pg_temp.expect('in_use_target: looked-up field',pg_temp.rt('f_ntext',false)->>'reason'||'/'||(pg_temp.rt('f_ntext',false)->'names')::text,
  'in_use/["Records › lu_note"]');
select pg_temp.expect('in_use_target: rolled-up field',pg_temp.rt('f_nnum',false)->>'reason'||'/'||(pg_temp.rt('f_nnum',false)->'names')::text,
  'in_use/["Records › ru_sum"]');
select pg_temp.expect('in_use_condition: field named in a condition',
  pg_temp.rt('f_ncond',false)->>'reason'||'/'||(pg_temp.rt('f_ncond',false)->'names')::text,'in_use/["Records › ru_cond"]');
select pg_temp.expect('in_use_target: a field read by several rollups',pg_temp.rt('f_score',false)->>'reason','in_use');
-- (f_score is read by ru_sum / ru_avg / r7 ... of the earlier rollups: refused; f_since by lu_no)
select pg_temp.expect('in_use_target: change type of a looked-up field',pg_temp.ct('f_city','long_text',false)->>'reason','in_use');
select pg_temp.expect('in_use_target: change type dry run says the same',pg_temp.ct('f_city','long_text',true)->>'reason','in_use');
select pg_temp.expect('in_use_target: change type names the readers',(pg_temp.ct('f_city','long_text',true)->'names')::text,
  '["Records › LU city", "Records › c1", "Records › c7", "Records › r5"]');

-- ================================================================ pair_retire_restore
select pg_temp.expect('pair_retire_restore: retire the readers first',
  (pg_temp.rt('lu_note',false)->>'ok')||(pg_temp.rt('ru_note',false)->>'ok')||(pg_temp.rt('ru_cond',false)->>'ok')||(pg_temp.rt('ru_nsum',false)->>'ok'),'truetruetruetrue');
select pg_temp.edge('f_note','row_r1','row_n1',0);
insert into sv0 select 'T1b',schema_version from public.erp_tables where id=pg_temp.fx('T1');
insert into sv0 select 'T5b',schema_version from public.erp_tables where id=pg_temp.fx('T5');
select pg_temp.expect('pair_retire_restore: retire the pair through the reverse side',(pg_temp.rt('f_nrev',false)->>'ok'),'true');
select pg_temp.expect('pair_retire_restore: both sides inactive',
  (select count(*)::text from public.erp_fields where id in (pg_temp.fx('f_note'),pg_temp.fx('f_nrev')) and not active),'2');
select pg_temp.expect('pair_retire_restore: edges untouched',
  (select count(*)::text from public.erp_links where field_id=pg_temp.fx('f_note') and deleted_at is null),'1');
select pg_temp.expect('pair_retire_restore: both schema versions +1',
  (select (t1.schema_version-(select v from sv0 where k='T1b'))||'/'||(t5.schema_version-(select v from sv0 where k='T5b'))
     from public.erp_tables t1,public.erp_tables t5 where t1.id=pg_temp.fx('T1') and t5.id=pg_temp.fx('T5')),'1/1');
select pg_temp.expect('pair_retire_restore: two retire entries',
  (select count(*)::text from public.erp_changes where entity='field' and op='retire' and field_id in (pg_temp.fx('f_note'),pg_temp.fx('f_nrev'))),'2');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,true)::text',pg_temp.fx('T5')));
select pg_temp.expect('pair_retire_restore: restore refused while a table is retired',pg_temp.rt('f_note',true)->>'reason','retired');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_table(%L,false)::text',pg_temp.fx('T5')));
select pg_temp.mkx('f_clash','T5','text','Records','{}');
select pg_temp.expect('pair_retire_restore: restore refused when a name is taken on the other table',pg_temp.rt('f_note',true)->>'reason','name_taken');
select pg_temp.rt('f_clash',false);
select pg_temp.expect('pair_retire_restore: restore through the owner side',pg_temp.rt('f_note',true)->>'ok','true');
select pg_temp.expect('pair_retire_restore: both sides active again',
  (select count(*)::text from public.erp_fields where id in (pg_temp.fx('f_note'),pg_temp.fx('f_nrev')) and active),'2');
select pg_temp.expect('pair_retire_restore: two restore entries',
  (select count(*)::text from public.erp_changes where entity='field' and op='restore' and field_id in (pg_temp.fx('f_note'),pg_temp.fx('f_nrev'))),'2');
select pg_temp.expect('pair_retire_restore: edges still there',
  (select count(*)::text from public.erp_links where field_id=pg_temp.fx('f_note') and deleted_at is null),'1');

-- ================================================================ restore_lookup_needs_link
select pg_temp.rt('f_nrev',false);
select pg_temp.expect('restore_lookup_needs_link: link pair retired',pg_temp.rt('lu_note',true)->>'reason','retired');
select pg_temp.rt('f_note',true);
select pg_temp.expect('restore_lookup_needs_link: ok with the link back',pg_temp.rt('lu_note',true)->>'ok','true');
select pg_temp.rt('lu_note',false);
select pg_temp.rt('f_ntext',false);
select pg_temp.expect('restore_lookup_needs_link: looked-up field retired',pg_temp.rt('lu_note',true)->>'reason','retired');
select pg_temp.rt('f_ntext',true);
select pg_temp.expect('restore_lookup_needs_link: ok once the field is back',pg_temp.rt('lu_note',true)->>'ok','true');
select pg_temp.rt('f_ncond',false);
select pg_temp.expect('restore_lookup_needs_link: condition field retired',pg_temp.rt('ru_cond',true)->>'reason','retired');
select pg_temp.rt('f_ncond',true);
select pg_temp.expect('restore_lookup_needs_link: ok once the condition field is back',pg_temp.rt('ru_cond',true)->>'ok','true');
select pg_temp.rt('f_nnum',false);
select pg_temp.expect('restore_lookup_needs_link: rolled-up field retired',pg_temp.rt('ru_nsum',true)->>'reason','retired');
select pg_temp.expect('restore_lookup_needs_link: nothing was restored',
  (select count(*)::text from public.erp_fields where id=pg_temp.fx('ru_nsum') and active),'0');

-- ================================================================ type_change_refused
select pg_temp.expect('type_change_refused: link to text',pg_temp.ct('f_cust','text',false)->>'reason','type_unsupported');
select pg_temp.expect('type_change_refused: reverse link to text',pg_temp.ct('f_rev','text',false)->>'reason','type_unsupported');
select pg_temp.expect('type_change_refused: lookup to text',pg_temp.ct('lu_city','text',false)->>'reason','type_unsupported');
select pg_temp.expect('type_change_refused: rollup to number',pg_temp.ct('ru_cnt','number',true)->>'reason','type_unsupported');
select pg_temp.expect('type_change_refused: text to link',pg_temp.ct('f_city','link',false)->>'reason','type_unsupported');
select pg_temp.expect('type_change_refused: text to lookup, dry run',pg_temp.ct('f_city','lookup',true)->>'reason','type_unsupported');
select pg_temp.expect('type_change_refused: text to rollup',pg_temp.ct('f_city','rollup',false)->>'reason','type_unsupported');

-- ================================================================ primary_refused
select pg_temp.expect('primary_refused: link',pg_temp.det('admin',format('select public.app_erp_set_primary(%L,%L)',pg_temp.fx('T1'),pg_temp.fx('f_cust')))->>'reason','primary_type');
select pg_temp.expect('primary_refused: lookup',pg_temp.det('admin',format('select public.app_erp_set_primary(%L,%L)',pg_temp.fx('T1'),pg_temp.fx('lu_city')))->>'reason','primary_type');
select pg_temp.expect('primary_refused: rollup',pg_temp.det('admin',format('select public.app_erp_set_primary(%L,%L)',pg_temp.fx('T1'),pg_temp.fx('ru_cnt')))->>'reason','primary_type');

-- ================================================================ cell_refused
select pg_temp.expect('cell_refused: lookup key in create_row',
  pg_temp.crd('admin','T1',format('{"%s":"x"}',pg_temp.fx('lu_city')))->>'reason','bad_value');
select pg_temp.expect('cell_refused: rollup key in create_row',
  pg_temp.crd('admin','T1',format('{"%s":1}',pg_temp.fx('ru_cnt')))->>'reason','bad_value');
select pg_temp.expect('cell_refused: lookup key in save_row',
  pg_temp.srd('admin','row_r1',1,pg_temp.sv('T1'),format('{"%s":"x"}',pg_temp.fx('lu_city')))->>'reason','bad_value');
select pg_temp.expect('cell_refused: private.erp_cell refuses a link value',
  pg_temp.try(format($q$select private.erp_cell((select f from public.erp_fields f where id=%L),'["x"]'::jsonb)$q$,pg_temp.fx('f_cust'))),
  'ERROR 22023 erp: invalid input');
select pg_temp.expect('cell_refused: nothing reached cells',
  (select count(*)::text from public.erp_rows where cells ? (pg_temp.fx('lu_city')::text) or cells ? (pg_temp.fx('ru_cnt')::text)),'0');

-- ================================================================ non_admin_refused
select pg_temp.expect('non_admin_refused: row editor creating a link',
  pg_temp.msg(pg_temp.as_scalar('u_edit',format('select public.app_erp_save_field(%L::jsonb)::text',
    jsonb_build_object('table_id',pg_temp.fx('T1'),'type','link','name_fa','Nope','name_en','Nope','config',jsonb_build_object('target_table_id',pg_temp.fx('T2')))::text))),
  'erp: forbidden');
select pg_temp.expect('non_admin_refused: row editor creating a lookup',
  pg_temp.msg(pg_temp.as_scalar('u_edit',format('select public.app_erp_save_field(%L::jsonb)::text',
    jsonb_build_object('table_id',pg_temp.fx('T1'),'type','lookup','name_fa','Nope','name_en','Nope','config',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_city')))::text))),
  'erp: forbidden');
select pg_temp.expect('non_admin_refused: row editor retiring a link',
  pg_temp.msg(pg_temp.as_scalar('u_edit',format('select public.app_erp_retire_field(%L,false)::text',pg_temp.fx('f_cust')))),'erp: forbidden');

-- ================================================================ erp_links_no_grant
select pg_temp.expect('erp_links_no_grant: select as authenticated',
  pg_temp.msg(pg_temp.as_scalar('admin','select count(*)::text from public.erp_links')),'permission denied for table erp_links');
select pg_temp.expect('erp_links_no_grant: RLS on, no policies',
  (select relrowsecurity::text||'/'||(select count(*) from pg_policy where polrelid='public.erp_links'::regclass)::text from pg_class where oid='public.erp_links'::regclass),'true/0');

-- ================================================================ view_as_readonly (goes last)
set local transaction_read_only = on;
select pg_temp.expect('view_as_readonly: creating a link fails read-only',
  left(pg_temp.as_scalar('admin',format('select public.app_erp_save_field(%L::jsonb)::text',
    jsonb_build_object('table_id',pg_temp.fx('T3'),'type','link','name_fa','RO','name_en','RO','config',jsonb_build_object('target_table_id',pg_temp.fx('T5')))::text)),11),'ERROR 25006');

rollback;
