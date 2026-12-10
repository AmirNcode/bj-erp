-- ERP tables engine (FR-102 b) Task 2: link writes on create / save / delete rows.
-- Run ONLY in a disposable database clone (every ERP migration up to 20261207120001 applied), as supabase_admin.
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
  insert into public.companies(id,name) values(v_c,'ERP links rows fixture');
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
-- live edges of an OWNER field from a row: keys of the targets in position order
create function pg_temp.lst(p_field text,p_row text) returns text language sql as $$
  select coalesce(string_agg(coalesce(f.k,'?'),',' order by l.position,l.created_at),'')
    from public.erp_links l left join sl_fx f on f.id=l.to_row
   where l.field_id=pg_temp.fx(p_field) and l.from_row=pg_temp.fx(p_row) and l.deleted_at is null;
$$;
create function pg_temp.nlive(p_field text,p_row text) returns text language sql as $$
  select count(*)::text from public.erp_links
   where field_id=pg_temp.fx(p_field) and from_row=pg_temp.fx(p_row) and deleted_at is null;
$$;
create function pg_temp.nrev(p_field text,p_row text) returns text language sql as $$
  select count(*)::text from public.erp_links
   where field_id=pg_temp.fx(p_field) and to_row=pg_temp.fx(p_row) and deleted_at is null;
$$;
-- newest log entry of a row + field as {old,new}
create function pg_temp.lastlog(p_row text,p_field text) returns jsonb language sql as $$
  select jsonb_build_object('old',old,'new',new) from public.erp_changes
   where row_id=pg_temp.fx(p_row) and field_id=pg_temp.fx(p_field) order by seq desc limit 1;
$$;
create function pg_temp.ids(variadic p_keys text[]) returns jsonb language sql as $$
  select coalesce(jsonb_agg(pg_temp.fx(k) order by o),'[]'::jsonb) from unnest(p_keys) with ordinality t(k,o);
$$;
create function pg_temp.dl(p_added jsonb,p_removed jsonb) returns jsonb language sql as $$
  select jsonb_build_object('added',p_added,'removed',p_removed);
$$;
-- bulk rows (direct as supabase_admin): n rows in table p_table, keys p_prefix||1 .. n kept only for the first
create function pg_temp.bulk(p_prefix text,p_table text,p_n int) returns void language plpgsql as $$
begin
  with ins as (insert into public.erp_rows(id,company_id,table_id,cells,version,created_by,updated_by)
    select gen_random_uuid(),pg_temp.fx('company'),pg_temp.fx(p_table),'{}',1,pg_temp.fx('admin'),pg_temp.fx('admin')
      from generate_series(1,p_n) returning id)
  insert into sl_fx select p_prefix||'_'||row_number() over (),id from ins;
end; $$;
-- delete_rows as p_user
create function pg_temp.del(p_user text,variadic p_keys text[]) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_delete_rows(%L::uuid[])',
    (select '{'||string_agg(pg_temp.fx(k)::text,',')||'}' from unnest(p_keys) k)));
$$;

-- ---------------------------------------------------------------- fixture
-- modules, tables, access
insert into sl_fx select 'M1',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"Sales M","name_en":"Sales M EN"}')$q$)->>'id')::uuid;
insert into sl_fx select 'M2',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"Base M","name_en":"Base M EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Records','Records EN');
select pg_temp.tbl('T2','M2','Customers','Customers EN');
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T1'),
  format('[{"role_id":"%s","level":"view"},{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_view'),pg_temp.fx('r_edit'))));
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T2'),
  format('[{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_cust'))));
select pg_temp.mkx('f_amt','T1','number','Amount','{"decimals":2}');
select pg_temp.mkx('f_city','T2','text','City','{}');
select pg_temp.mkx('f_cust','T1','link','Customer',jsonb_build_object('target_table_id',pg_temp.fx('T2')));
select pg_temp.keyrev('f_rev','f_cust');
select pg_temp.mkx('f_part','T1','link','Partners',jsonb_build_object('target_table_id',pg_temp.fx('T2'),'multiple',true));
select pg_temp.keyrev('f_prev','f_part');
select pg_temp.mkx('f_lk','T1','lookup','Cust city',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_city')));
select pg_temp.mk('row_r1','admin','T1','{}');
select pg_temp.mk('row_r2','admin','T1','{}');
select pg_temp.mk('row_r3','admin','T1','{}');
select pg_temp.mk('row_r4','admin','T1','{}');
select pg_temp.mk('row_c1','admin','T2','{}');
select pg_temp.mk('row_c2','admin','T2','{}');
select pg_temp.mk('row_c3','admin','T2','{}');

-- ================================================================ link_owner_side
select pg_temp.snap('r1','row_r1'); select pg_temp.snap('c1','row_c1'); select pg_temp.snap('c1_0','row_c1');
select pg_temp.expect('link_owner_side: r_edit saves',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_cust}":["{row_c1}"]}')),'ok');
select pg_temp.expect('link_owner_side: one live edge',pg_temp.nlive('f_cust','row_r1'),'1');
select pg_temp.expect('link_owner_side: no cell value',(pg_temp.cell('row_r1','f_cust') is null)::text,'true');
select pg_temp.expect('link_owner_side: r1 version +1',pg_temp.dv('r1','row_r1')::text,'1');
select pg_temp.expect('link_owner_side: c1 version +1',pg_temp.dv('c1','row_c1')::text,'1');
select pg_temp.expect('link_owner_side: r1 log',pg_temp.lastlog('row_r1','f_cust'),
  jsonb_build_object('old',null,'new',pg_temp.ids('row_c1')));
select pg_temp.expect('link_owner_side: c1 log on the reverse field',pg_temp.lastlog('row_c1','f_rev'),
  jsonb_build_object('old',null,'new',pg_temp.dl(pg_temp.ids('row_r1'),'[]')));

-- ================================================================ link_both_sides
select pg_temp.snap('r2','row_r2');
select pg_temp.expect('link_both_sides: r_cust cannot edit Records',pg_temp.can('u_cust','T1','edit'),'false');
select pg_temp.expect('link_both_sides: reverse delta save',
  pg_temp.rs(pg_temp.s('u_cust','row_c2',format('{"%s":{"added":["%s"],"removed":[]}}',pg_temp.fx('f_rev'),pg_temp.fx('row_r2')))),'ok');
select pg_temp.expect('link_both_sides: r2 version +1',pg_temp.dv('r2','row_r2')::text,'1');
select pg_temp.expect('link_both_sides: r2 log',pg_temp.lastlog('row_r2','f_cust'),jsonb_build_object('old',null,'new',pg_temp.ids('row_c2')));
select pg_temp.expect('link_both_sides: c2 log',pg_temp.lastlog('row_c2','f_rev'),
  jsonb_build_object('old',null,'new',pg_temp.dl(pg_temp.ids('row_r2'),'[]')));
select pg_temp.expect('link_both_sides: edge on the owner field',pg_temp.lst('f_cust','row_r2'),'row_c2');

-- ================================================================ reverse_full_list
select pg_temp.expect('reverse_full_list: full list on the reverse side',
  pg_temp.rs(pg_temp.s('u_cust','row_c3','{"{f_rev}":["{row_r3}"]}')),'ok');
select pg_temp.expect('reverse_full_list: edge',pg_temp.lst('f_cust','row_r3'),'row_c3');
select pg_temp.expect('reverse_full_list: r3 log',pg_temp.lastlog('row_r3','f_cust'),jsonb_build_object('old',null,'new',pg_temp.ids('row_c3')));

-- ================================================================ reverse_delta_keeps_rest
select pg_temp.bulk('bk','T1',60);
insert into sl_fx select 'row_bulk',id from sl_fx where k='bk_1';
insert into public.erp_links(company_id,field_id,from_row,to_row,position)
  select pg_temp.fx('company'),pg_temp.fx('f_cust'),id,pg_temp.fx('row_c3'),0 from sl_fx where k like 'bk\_%';
select pg_temp.snap('bulk','row_bulk');
select pg_temp.expect('reverse_delta_keeps_rest: before',pg_temp.nrev('f_cust','row_c3'),'61');
select pg_temp.expect('reverse_delta_keeps_rest: remove one',
  pg_temp.rs(pg_temp.s('u_cust','row_c3',format('{"%s":{"added":[],"removed":["%s"]}}',pg_temp.fx('f_rev'),pg_temp.fx('row_bulk')))),'ok');
select pg_temp.expect('reverse_delta_keeps_rest: the rest stays',pg_temp.nrev('f_cust','row_c3'),'60');
select pg_temp.expect('reverse_delta_keeps_rest: removed row bumped',pg_temp.dv('bulk','row_bulk')::text,'1');

-- ================================================================ single_from_owner / single_from_reverse
select pg_temp.expect('single_from_owner',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_cust}":["{row_c1}","{row_c2}"]}')),'link_single');
select pg_temp.expect('single_from_reverse',
  pg_temp.rs(pg_temp.s('u_cust','row_c3',format('{"%s":{"added":["%s"],"removed":[]}}',pg_temp.fx('f_rev'),pg_temp.fx('row_r1')))),'link_single');

-- ================================================================ single_reverse_side
select pg_temp.expect('single_reverse_side: admin sets the reverse multiple off',
  pg_temp.sfe('admin','T2','f_prev','{"config":{"multiple":false}}')->>'ok','true');
select pg_temp.expect('single_reverse_side: first owner save ok',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_part}":["{row_c1}"]}')),'ok');
select pg_temp.expect('single_reverse_side: second record refused',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_part}":["{row_c1}"]}')),'link_single');
select pg_temp.expect('single_reverse_side: nothing written for r2',pg_temp.nlive('f_part','row_r2'),'0');
select pg_temp.expect('single_reverse_side: admin sets it back',
  pg_temp.sfe('admin','T2','f_prev','{"config":{"multiple":true}}')->>'ok','true');
select pg_temp.expect('single_reverse_side: owner field refused too many on a single reverse (full list of 2 on single owner)',
  pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_cust}":["{row_c1}","{row_c3}"]}')),'link_single');
select pg_temp.expect('single_reverse_side: clear r1 partners',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_part}":[]}')),'ok');

-- ================================================================ link_conflict / reverse_conflict
select pg_temp.snap('r1b','row_r1');
select pg_temp.expect('link_conflict: first save',pg_temp.rs(pg_temp.sb('u_edit','row_r1',(select v from v0 where k='r1b'),'{"{f_cust}":["{row_c2}"]}')),'ok');
select pg_temp.expect('link_conflict: stale save conflicts',
  pg_temp.sb('u_edit','row_r1',(select v from v0 where k='r1b'),'{"{f_cust}":["{row_c3}"]}')->>'reason','cell');
select pg_temp.expect('link_conflict: edges unchanged',pg_temp.lst('f_cust','row_r1'),'row_c2');
select pg_temp.expect('reverse_conflict: stale reverse save conflicts',
  pg_temp.sb('u_cust','row_c1',(select v from v0 where k='c1_0'),format('{"%s":{"added":[],"removed":[]}}',pg_temp.fx('f_rev')))->>'reason','cell');

-- ================================================================ link_merge
select pg_temp.snap('c1m','row_c1');
select pg_temp.expect('link_merge: r2 to c1',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_cust}":["{row_c1}"]}')),'ok');
select pg_temp.expect('link_merge: r3 to c1',pg_temp.rs(pg_temp.s('u_edit','row_r3','{"{f_cust}":["{row_c1}"]}')),'ok');
select pg_temp.expect('link_merge: c1 version +2',pg_temp.dv('c1m','row_c1')::text,'2');
select pg_temp.expect('link_merge: entry for r2',(select count(*)::text from public.erp_changes where row_id=pg_temp.fx('row_c1')
  and field_id=pg_temp.fx('f_rev') and new->'added'=pg_temp.ids('row_r2')),'1');
select pg_temp.expect('link_merge: entry for r3',(select count(*)::text from public.erp_changes where row_id=pg_temp.fx('row_c1')
  and field_id=pg_temp.fx('f_rev') and new->'added'=pg_temp.ids('row_r3')),'1');

-- ================================================================ order_kept
select pg_temp.snap('c1o','row_c1'); select pg_temp.snap('c2o','row_c2'); select pg_temp.snap('c3o','row_c3'); select pg_temp.snap('r1o','row_r1');
select pg_temp.expect('order_kept: first order',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_part}":["{row_c3}","{row_c1}","{row_c2}"]}')),'ok');
select pg_temp.expect('order_kept: edges in position order',pg_temp.lst('f_part','row_r1'),'row_c3,row_c1,row_c2');
select pg_temp.snap('r1p','row_r1');
select pg_temp.snap('lg','row_c1');
create temp table nlog0 as select count(*) n from public.erp_changes where row_id in (pg_temp.fx('row_c1'),pg_temp.fx('row_c2'),pg_temp.fx('row_c3'));
select pg_temp.expect('order_kept: reorder saves',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_part}":["{row_c1}","{row_c3}","{row_c2}"]}')),'ok');
select pg_temp.expect('order_kept: new order',pg_temp.lst('f_part','row_r1'),'row_c1,row_c3,row_c2');
select pg_temp.expect('order_kept: r1 bumped once',pg_temp.dv('r1p','row_r1')::text,'1');
select pg_temp.expect('order_kept: other side untouched',((select count(*)::text from public.erp_changes
  where row_id in (pg_temp.fx('row_c1'),pg_temp.fx('row_c2'),pg_temp.fx('row_c3')))=(select n::text from nlog0))::text,'true');
select pg_temp.expect('order_kept: r1 log',pg_temp.lastlog('row_r1','f_part'),
  jsonb_build_object('old',pg_temp.ids('row_c3','row_c1','row_c2'),'new',pg_temp.ids('row_c1','row_c3','row_c2')));

-- ================================================================ clear
select pg_temp.expect('clear: empty list',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_part}":[]}')),'ok');
select pg_temp.expect('clear: no live edges',pg_temp.nlive('f_part','row_r1'),'0');
select pg_temp.expect('clear: soft deleted with actor',(select count(*)::text from public.erp_links
  where field_id=pg_temp.fx('f_part') and from_row=pg_temp.fx('row_r1') and deleted_at is not null and deleted_by=pg_temp.fx('u_edit')),'4'); -- 3 here + 1 from single_reverse_side
select pg_temp.expect('clear: r1 log',pg_temp.lastlog('row_r1','f_part'),
  jsonb_build_object('old',pg_temp.ids('row_c1','row_c3','row_c2'),'new',null));
select pg_temp.expect('clear: c1 log on the reverse field',pg_temp.lastlog('row_c1','f_prev'),
  jsonb_build_object('old',null,'new',pg_temp.dl('[]',pg_temp.ids('row_r1'))));
select pg_temp.expect('clear: link r4',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":["{row_c2}"]}')),'ok');
select pg_temp.expect('clear: null clears',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":null}')),'ok');
select pg_temp.expect('clear: r4 empty',pg_temp.nlive('f_part','row_r4'),'0');

-- ================================================================ relink_new_edge
select pg_temp.expect('relink: link',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_part}":["{row_c1}"]}')),'ok');
select pg_temp.expect('relink: clear',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_part}":[]}')),'ok');
select pg_temp.expect('relink: link again',pg_temp.rs(pg_temp.s('u_edit','row_r1','{"{f_part}":["{row_c1}"]}')),'ok');
select pg_temp.expect('relink_new_edge: two edge rows, one live',(select count(*)||'/'||count(*) filter (where deleted_at is null)
  from public.erp_links where field_id=pg_temp.fx('f_part') and from_row=pg_temp.fx('row_r1') and to_row=pg_temp.fx('row_c1')),'4/1'); -- also the edge from single_reverse_side

-- ================================================================ bad_ids
select pg_temp.mk('row_cdel','admin','T2','{}');
select pg_temp.expect('bad_ids: deleted customer row first',pg_temp.rs(pg_temp.del('u_cust','row_cdel')),'ok');
select pg_temp.expect('bad_ids: unknown id',pg_temp.rs(pg_temp.s('u_edit','row_r4',format('{"%s":["%s"]}',pg_temp.fx('f_part'),gen_random_uuid()))),'bad_value');
select pg_temp.expect('bad_ids: wrong table',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":["{row_r2}"]}')),'bad_value');
select pg_temp.expect('bad_ids: duplicates',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":["{row_c1}","{row_c1}"]}')),'bad_value');
select pg_temp.expect('bad_ids: id in both added and removed',
  pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":{"added":["{row_c2}"],"removed":["{row_c2}"]}}')),'bad_value');
select pg_temp.expect('bad_ids: deleted customer',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":["{row_cdel}"]}')),'bad_value');
select pg_temp.expect('bad_ids: not an id',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":[5]}')),'bad_value');
select pg_temp.expect('bad_ids: object with a missing key',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":{"added":[]}}')),'bad_value');
select pg_temp.expect('bad_ids: a string',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":"x"}')),'bad_value');
select pg_temp.expect('bad_ids: nothing written',pg_temp.nlive('f_part','row_r4'),'0');

-- ================================================================ retired_target
select pg_temp.snap('r4','row_r4');
select pg_temp.expect('retired_target: link c2 first',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":["{row_c2}"]}')),'ok');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_module(%L,true)::text',pg_temp.fx('M2')));
select pg_temp.expect('retired_target: adding refused',pg_temp.rs(pg_temp.s('u_edit','row_r2','{"{f_part}":["{row_c3}"]}')),'retired');
select pg_temp.expect('retired_target: removing works',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":[]}')),'ok');
select pg_temp.as_scalar('admin',format('select public.app_erp_retire_module(%L,false)::text',pg_temp.fx('M2')));
select pg_temp.expect('retired_target: back after restore',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":["{row_c2}"]}')),'ok');
select pg_temp.expect('retired_target: clear again',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_part}":[]}')),'ok');

-- ================================================================ cap
-- 1 000 new customers linked to r3 through Partners (owner list full)
select pg_temp.bulk('cb','T2',1000);
insert into public.erp_links(company_id,field_id,from_row,to_row,position)
  select pg_temp.fx('company'),pg_temp.fx('f_part'),pg_temp.fx('row_r3'),id,(row_number() over ())-1 from sl_fx where k like 'cb\_%';
select pg_temp.expect('cap: owner side full',pg_temp.rs(pg_temp.s('u_edit','row_r3','{"{f_part}":{"added":["{row_c2}"],"removed":[]}}')),'too_many_links');
select pg_temp.mk('row_cx','admin','T2','{}');
select pg_temp.expect('cap: from the reverse side',
  pg_temp.rs(pg_temp.s('u_cust','row_cx',format('{"%s":{"added":["%s"],"removed":[]}}',pg_temp.fx('f_prev'),pg_temp.fx('row_r3')))),'too_many_links');
select pg_temp.expect('cap: still 1000',pg_temp.nlive('f_part','row_r3'),'1000');
-- 1 200 records linked to c2 through Customer: the reverse side has no cap
select pg_temp.bulk('rb','T1',1200);
insert into public.erp_links(company_id,field_id,from_row,to_row,position)
  select pg_temp.fx('company'),pg_temp.fx('f_cust'),id,pg_temp.fx('row_c2'),0 from sl_fx where k like 'rb\_%';
select pg_temp.expect('cap: reverse side beyond 1000 saves',
  pg_temp.rs(pg_temp.s('u_cust','row_c2',format('{"%s":{"added":["%s"],"removed":[]}}',pg_temp.fx('f_rev'),pg_temp.fx('row_r4')))),'ok');
delete from sl_fx where k like 'cb\_%' or k like 'rb\_%';

-- ================================================================ create_with_links
select pg_temp.snap('c1c','row_c1');
select pg_temp.mk('row_n1','u_edit','T1','{"{f_cust}":["{row_c1}"]}');
select pg_temp.expect('create_with_links: edge',pg_temp.lst('f_cust','row_n1'),'row_c1');
select pg_temp.expect('create_with_links: version 1',pg_temp.ver('row_n1'),'1');
select pg_temp.expect('create_with_links: create + link entries',(select string_agg(op||':'||coalesce(field_id::text,'-'),',' order by seq)
  from public.erp_changes where row_id=pg_temp.fx('row_n1')),'create:-,update:'||pg_temp.fx('f_cust'));
select pg_temp.expect('create_with_links: link entry at version 1',(select row_version::text from public.erp_changes
  where row_id=pg_temp.fx('row_n1') and field_id=pg_temp.fx('f_cust')),'1');
select pg_temp.expect('create_with_links: c1 bumped',pg_temp.dv('c1c','row_c1')::text,'1');
select pg_temp.expect('create_with_links: c1 log',pg_temp.lastlog('row_c1','f_rev'),
  jsonb_build_object('old',null,'new',pg_temp.dl(pg_temp.ids('row_n1'),'[]')));
select pg_temp.expect('create_with_links: single refused',pg_temp.rs(pg_temp.crd('u_edit','T1','{"{f_cust}":["{row_c1}","{row_c2}"]}')),'link_single');

-- ================================================================ computed_keys_refused
select pg_temp.expect('computed_keys_refused: save',pg_temp.rs(pg_temp.s('u_edit','row_r4','{"{f_lk}":"x"}')),'bad_value');
select pg_temp.expect('computed_keys_refused: create',pg_temp.rs(pg_temp.crd('u_edit','T1','{"{f_lk}":"x"}')),'bad_value');

-- ================================================================ delete_clears_links
select pg_temp.mk('row_dc','admin','T2','{}');
select pg_temp.mk('row_ra','admin','T1','{}');
select pg_temp.mk('row_rb','admin','T1','{}');
select pg_temp.expect('delete_clears_links: ra Customer',pg_temp.rs(pg_temp.s('u_edit','row_ra','{"{f_cust}":["{row_dc}"]}')),'ok');
select pg_temp.expect('delete_clears_links: ra Partners',pg_temp.rs(pg_temp.s('u_edit','row_ra','{"{f_part}":["{row_dc}","{row_c3}"]}')),'ok');
select pg_temp.expect('delete_clears_links: rb Customer',pg_temp.rs(pg_temp.s('u_edit','row_rb','{"{f_cust}":["{row_dc}"]}')),'ok');
select pg_temp.snap('ra','row_ra'); select pg_temp.snap('rb','row_rb');
select pg_temp.expect('delete_clears_links: r_cust deletes the customer',pg_temp.rs(pg_temp.del('u_cust','row_dc')),'ok');
select pg_temp.expect('delete_clears_links: no live edge to it',(select count(*)::text from public.erp_links
  where deleted_at is null and (to_row=pg_temp.fx('row_dc') or from_row=pg_temp.fx('row_dc'))),'0');
select pg_temp.expect('delete_clears_links: ra bumped once',pg_temp.dv('ra','row_ra')::text,'1');
select pg_temp.expect('delete_clears_links: rb bumped once',pg_temp.dv('rb','row_rb')::text,'1');
select pg_temp.expect('delete_clears_links: ra Customer log',pg_temp.lastlog('row_ra','f_cust'),
  jsonb_build_object('old',pg_temp.ids('row_dc'),'new',null));
select pg_temp.expect('delete_clears_links: ra Partners log',pg_temp.lastlog('row_ra','f_part'),
  jsonb_build_object('old',pg_temp.ids('row_dc','row_c3'),'new',pg_temp.ids('row_c3')));
select pg_temp.expect('delete_clears_links: rb Customer log',pg_temp.lastlog('row_rb','f_cust'),
  jsonb_build_object('old',pg_temp.ids('row_dc'),'new',null));
select pg_temp.expect('delete_clears_links: two entries on ra at its new version',(select count(*)::text from public.erp_changes
  where row_id=pg_temp.fx('row_ra') and row_version=(select version from public.erp_rows where id=pg_temp.fx('row_ra'))),'2');
select pg_temp.expect('delete_clears_links: delete entry',(select count(*)::text from public.erp_changes
  where row_id=pg_temp.fx('row_dc') and op='delete'),'1');
select pg_temp.expect('delete_clears_links: ra Partners keeps c3',pg_temp.lst('f_part','row_ra'),'row_c3');

-- ================================================================ delete_both_ends
select pg_temp.mk('row_x1','admin','T1','{}');
select pg_temp.mk('row_y1','admin','T2','{}');
select pg_temp.expect('delete_both_ends: link',pg_temp.rs(pg_temp.s('u_edit','row_x1','{"{f_cust}":["{row_y1}"]}')),'ok');
select pg_temp.snap('y1','row_y1');
select pg_temp.expect('delete_both_ends: delete the record',pg_temp.rs(pg_temp.del('u_edit','row_x1')),'ok');
select pg_temp.expect('delete_both_ends: customer bumped',pg_temp.dv('y1','row_y1')::text,'1');
select pg_temp.expect('delete_both_ends: customer log',pg_temp.lastlog('row_y1','f_rev'),
  jsonb_build_object('old',null,'new',pg_temp.dl('[]',pg_temp.ids('row_x1'))));
select pg_temp.expect('delete_both_ends: delete the customer',pg_temp.rs(pg_temp.del('u_cust','row_y1')),'ok');
select pg_temp.expect('delete_both_ends: no live edges',(select count(*)::text from public.erp_links
  where deleted_at is null and (to_row=any(array[pg_temp.fx('row_y1'),pg_temp.fx('row_x1')]) or from_row=any(array[pg_temp.fx('row_y1'),pg_temp.fx('row_x1')]))),'0');
select pg_temp.mk('row_x2','admin','T1','{}');
select pg_temp.mk('row_y2','admin','T2','{}');
select pg_temp.expect('delete_both_ends: link 2',pg_temp.rs(pg_temp.s('u_edit','row_x2','{"{f_cust}":["{row_y2}"]}')),'ok');
select pg_temp.expect('delete_both_ends: delete both at once',pg_temp.rs(pg_temp.det('admin',format('select public.app_erp_delete_rows(%L::uuid[])',
  '{'||pg_temp.fx('row_x2')||'}'))),'ok');

-- ================================================================ client_op_replay
select pg_temp.mk('row_op','admin','T1','{}');
select pg_temp.snap('op','row_op'); select pg_temp.snap('c3op','row_c3');
select pg_temp.as_scalar('u_edit',format('select public.app_erp_save_row(%L,%s,1000000,%L::jsonb,%L)::text',
  pg_temp.fx('row_op'),(select version from public.erp_rows where id=pg_temp.fx('row_op')),pg_temp.sub('{"{f_cust}":["{row_c3}"]}'),'00000000-0000-0000-0000-00000000aa01'));
select pg_temp.as_scalar('u_edit',format('select public.app_erp_save_row(%L,%s,1000000,%L::jsonb,%L)::text',
  pg_temp.fx('row_op'),(select v from v0 where k='op'),pg_temp.sub('{"{f_cust}":["{row_c3}"]}'),'00000000-0000-0000-0000-00000000aa01'));
select pg_temp.expect('client_op_replay: one edge',pg_temp.nlive('f_cust','row_op'),'1');
select pg_temp.expect('client_op_replay: one bump',pg_temp.dv('op','row_op')::text,'1');
select pg_temp.expect('client_op_replay: other side one bump',pg_temp.dv('c3op','row_c3')::text,'1');

-- ================================================================ save_returns_row_out
create temp table sro as select pg_temp.as_json('u_edit',format('select public.app_erp_save_row(%L,%s,1000000,%L::jsonb)',pg_temp.fx('row_op'),
    (select version from public.erp_rows where id=pg_temp.fx('row_op')),pg_temp.sub('{"{f_cust}":["{row_c1}"]}'))) j;
select pg_temp.expect('save_returns_row_out',(select j from sro),
  (select private.erp_row_out(r) from public.erp_rows r where r.id=pg_temp.fx('row_op')));

-- ================================================================ readonly_last
set local transaction_read_only = on;
select pg_temp.expect('readonly_last: link save refused',left(pg_temp.rs(pg_temp.s('u_edit','row_op','{"{f_cust}":["{row_c2}"]}')),5),'25006');

rollback;
