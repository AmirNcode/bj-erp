-- ERP › Sales record fields bulk save (FR-100, 2026-11-30): catalog, grant, gates, all-or-nothing batch,
-- name rules, type-in-use rule, log, bootstrap caps / used, ledger import no longer creates fields.
-- Run ONLY in a disposable synthetic test database, as the image superuser (supabase_admin).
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
-- save_fields as p_user: jsonb result as text (or 'ERROR …').
create function pg_temp.sf(p_user text,p_rows text,p_import boolean default false) returns text language sql as $$
  select pg_temp.as_scalar(p_user,format('select public.app_sales_save_fields(%L::jsonb,%L)::text',p_rows,p_import));
$$;
create function pg_temp.fid(p_key text) returns uuid language sql as $$
  select id from public.sales_field_defs where company_id=pg_temp.fx('company') and entity='rfp' and key=p_key;
$$;
create function pg_temp.nfield(p_name text) returns bigint language sql as $$
  select count(*) from public.sales_field_defs where company_id=pg_temp.fx('company') and entity='rfp' and label_en=p_name;
$$;

do $$
declare v_company uuid:=gen_random_uuid(); v_dept uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_company,'Fields bulk fixture');
  insert into sl_fx values('company',v_company);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code)
    values(v_dept,v_company,'آزمایش','Fixture HQ','office','FB');
  for who in select * from (values
    ('set','9990990001'),('fld','9990990002'),('io','9990990003'),('rd','9990990004')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@fields-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password)
      values(pg_temp.fx(who.k),v_company,v_dept,who.code,who.code,'Fixture '||who.k,false);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  -- set: sales_settings without sales_fields (on purpose)
  insert into public.roles(company_id,kind,name) values(v_company,'custom','FbSet') returning id into v_role;
  insert into public.role_permissions values(v_role,'sales','edit'),(v_role,'sales_settings','edit');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('set'),v_role);
  insert into public.roles(company_id,kind,name) values(v_company,'custom','FbFld') returning id into v_role;
  insert into public.role_permissions values(v_role,'sales','edit'),(v_role,'sales_fields','edit');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('fld'),v_role);
  insert into public.roles(company_id,kind,name) values(v_company,'custom','FbIo') returning id into v_role;
  insert into public.role_permissions values(v_role,'sales','edit'),(v_role,'sales_fields','edit'),(v_role,'sales_fields_io','edit');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('io'),v_role);
  insert into public.roles(company_id,kind,name) values(v_company,'custom','FbRd') returning id into v_role;
  insert into public.role_permissions values(v_role,'sales','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('rd'),v_role);
  perform private.sales_ensure(v_company);
end $$;

-- ================================================================ catalog
select pg_temp.expect('catalog has 41 keys',(select count(*)::text from private.permission_keys()),'41');
select pg_temp.expect('sales_fields edit allowed',private.permission_allows('sales_fields','edit')::text,'true');
select pg_temp.expect('sales_fields read not allowed',private.permission_allows('sales_fields','read')::text,'false');
select pg_temp.expect('sales_fields_io edit allowed',private.permission_allows('sales_fields_io','edit')::text,'true');
select pg_temp.expect('sales_fields_io read not allowed',private.permission_allows('sales_fields_io','read')::text,'false');
select pg_temp.expect('sales_fields needs sales',(select count(*)::text from private.permission_deps()
  where key='sales_fields' and key_level='read' and needs='sales'),'1');
select pg_temp.expect('sales_fields_io needs sales_fields',(select count(*)::text from private.permission_deps()
  where key='sales_fields_io' and key_level='read' and needs='sales_fields'),'1');

-- ================================================================ grant (real roles on the clone)
select pg_temp.expect('every sales_settings role of other companies got sales_fields',
  (select count(*)::text from public.role_permissions a join public.roles r on r.id=a.role_id
    where r.company_id<>pg_temp.fx('company') and a.permission='sales_settings' and a.level='edit'
      and not exists (select 1 from public.role_permissions b where b.role_id=a.role_id
                       and b.permission='sales_fields' and b.level='edit')),'0');
select pg_temp.expect('sales_fields_io is granted to no role outside the fixture',
  (select count(*)::text from public.role_permissions a join public.roles r on r.id=a.role_id
    where r.company_id<>pg_temp.fx('company') and a.permission='sales_fields_io'),'0');

-- ================================================================ gates
select pg_temp.expect('settings-only role cannot save fields',
  pg_temp.msg(pg_temp.sf('set','[{"id":null,"label_fa":"الف","label_en":"Alpha","type":"text"}]')),'sales: not allowed');
select pg_temp.expect('settings-only role cannot save an rfp field one by one',
  pg_temp.msg(pg_temp.as_scalar('set',$q$select public.app_sales_save_field(null,'{"entity":"rfp","label_en":"Region"}')::text$q$)),
  'sales: not allowed');
select pg_temp.expect('settings-only role still saves an item column',
  pg_temp.msg(pg_temp.as_scalar('set',$q$select public.app_sales_save_field(null,'{"entity":"item","label_en":"Body","label_fa":"بدنه"}')::text$q$)),
  'ok');
select pg_temp.expect('sales_fields without io cannot import',
  pg_temp.msg(pg_temp.sf('fld','[{"id":null,"label_en":"Imp A","type":"text"}]',true)),'sales: not allowed');
select pg_temp.expect('sales_fields saves',
  (pg_temp.sf('fld','[{"id":null,"label_en":"Table A","label_fa":"جدول","type":"text"}]')::jsonb)->>'ok','true');
select pg_temp.expect('sales_fields_io imports',
  (pg_temp.sf('io','[{"id":null,"label_en":"Import A","label_fa":"ورود","type":"text"}]',true)::jsonb)->>'ok','true');
select pg_temp.expect('reader cannot save fields',
  pg_temp.msg(pg_temp.sf('rd','[]')),'sales: not allowed');
select pg_temp.expect('non-array is invalid',
  pg_temp.msg(pg_temp.sf('fld','{"a":1}')),'sales: invalid input');
select pg_temp.expect('duplicate id is invalid',
  pg_temp.msg(pg_temp.sf('fld',format('[{"id":"%s"},{"id":"%s"}]',pg_temp.fid('x_table_a'),pg_temp.fid('x_table_a')))),
  'sales: invalid input');

-- ================================================================ atomic
select pg_temp.expect('a bad third row refuses the whole batch',
  pg_temp.sf('fld','[{"id":null,"label_en":"AtomA","type":"text"},{"id":null,"label_en":"AtomB","type":"text"},
     {"id":null,"label_en":"AtomC","type":"select","options":[]}]')::jsonb::text,
  '{"ok": false, "errors": [{"code": "values_required", "index": 2}]}');
select pg_temp.expect('rows 1 and 2 were not written',
  (pg_temp.nfield('AtomA')+pg_temp.nfield('AtomB')+pg_temp.nfield('AtomC'))::text,'0');

-- ================================================================ names
insert into public.sales_field_defs(company_id,entity,key,label_fa,label_en,type,position) values
  (pg_temp.fx('company'),'rfp','x_inq1','Inquiry Type','Inquiry Type','text',101),
  (pg_temp.fx('company'),'rfp','x_inq2','Inquiry Type','Inquiry Type','text',102),
  (pg_temp.fx('company'),'rfp','x_third','Third','Third','text',103),
  (pg_temp.fx('company'),'rfp','x_company','Company','Company','text',104);
insert into public.sales_field_defs(company_id,entity,key,label_fa,label_en,type,position,active) values
  (pg_temp.fx('company'),'rfp','x_company_old','Company','Company','text',105,false);
select pg_temp.expect('toggling Show on one of two same-name fields saves',
  (pg_temp.sf('fld',format('[{"id":"%s","show_in_list":true}]',pg_temp.fid('x_inq1')))::jsonb)->>'ok','true');
select pg_temp.expect('renaming a third field to an existing name fails',
  pg_temp.sf('fld',format('[{"id":"%s","label_en":"inquiry type","label_fa":"inquiry type"}]',pg_temp.fid('x_third')))::jsonb::text,
  '{"ok": false, "errors": [{"code": "name_taken", "index": 0}]}');
select pg_temp.expect('switching on a retired duplicate fails',
  pg_temp.sf('fld',format('[{"id":"%s","active":true}]',pg_temp.fid('x_company_old')))::jsonb::text,
  '{"ok": false, "errors": [{"code": "name_taken", "index": 0}]}');
select pg_temp.expect('two new rows with one name both fail',
  (select string_agg(e->>'index'||':'||(e->>'code'),',' order by e->>'index')
     from jsonb_array_elements(pg_temp.sf('fld','[{"id":null,"label_en":"Dup","label_fa":"Dup"},{"id":null,"label_en":"Dup","label_fa":"Dup"}]')::jsonb->'errors') e),
  '0:name_taken,1:name_taken');
select pg_temp.expect('a built-in label is allowed as a name',
  (pg_temp.sf('fld','[{"id":null,"label_en":"Buyer","label_fa":"Buyer"}]')::jsonb)->>'ok','true');
select pg_temp.expect('an empty name fails',
  pg_temp.sf('fld','[{"id":null,"label_en":" ","label_fa":""}]')::jsonb::text,
  '{"ok": false, "errors": [{"code": "name_required", "index": 0}]}');
select pg_temp.expect('a bad type fails',
  pg_temp.sf('fld','[{"id":null,"label_en":"BadT","type":"money"}]')::jsonb::text,
  '{"ok": false, "errors": [{"code": "type_invalid", "index": 0}]}');
select pg_temp.expect('an unknown id fails',
  pg_temp.sf('fld',format('[{"id":"%s","label_en":"Ghost"}]',gen_random_uuid()))::jsonb::text,
  '{"ok": false, "errors": [{"code": "not_found", "index": 0}]}');
insert into public.sales_field_defs(company_id,entity,key,label_fa,label_en,type,position) values
  (pg_temp.fx('company'),'rfp','x_swap_a','SwapA','SwapA','text',106),
  (pg_temp.fx('company'),'rfp','x_swap_b','SwapB','SwapB','text',107);
select pg_temp.expect('two fields swap names in one batch',
  (pg_temp.sf('fld',format('[{"id":"%s","label_en":"SwapB","label_fa":"SwapB"},{"id":"%s","label_en":"SwapA","label_fa":"SwapA"}]',
    pg_temp.fid('x_swap_a'),pg_temp.fid('x_swap_b')))::jsonb)->>'ok','true');
select pg_temp.expect('the swap was stored',
  (select string_agg(key||'='||label_en,',' order by key) from public.sales_field_defs
    where company_id=pg_temp.fx('company') and key in ('x_swap_a','x_swap_b')),'x_swap_a=SwapB,x_swap_b=SwapA');

-- ================================================================ type rule
insert into public.sales_field_defs(company_id,entity,key,label_fa,label_en,type,position) values
  (pg_temp.fx('company'),'rfp','x_used','Used','Used','text',110),
  (pg_temp.fx('company'),'rfp','x_free','Free','Free','text',111);
insert into public.sales_rfps(company_id,record_no,title,flow_id,stage_id,custom,deleted_at)
  select pg_temp.fx('company'),9990001,'Deleted holder',f.id,s.id,'{"x_used":"v"}',now()
    from public.sales_flows f join public.sales_stages s on s.flow_id=f.id
   where f.company_id=pg_temp.fx('company') and f.kind='bid' order by s.position limit 1;
select pg_temp.expect('a value on a deleted record fixes the type',
  pg_temp.sf('fld',format('[{"id":"%s","type":"date"}]',pg_temp.fid('x_used')))::jsonb::text,
  '{"ok": false, "errors": [{"code": "type_in_use", "index": 0}]}');
select pg_temp.expect('an unused field becomes a List',
  (pg_temp.sf('fld',format('[{"id":"%s","type":"select","options":["a","b"]}]',pg_temp.fid('x_free')))::jsonb)->>'ok','true');
select pg_temp.expect('stored type and values',
  (select type||':'||options::text from public.sales_field_defs where id=pg_temp.fid('x_free')),'select:{a,b}');
select pg_temp.expect('back to text clears the values',
  (pg_temp.sf('fld',format('[{"id":"%s","type":"text"}]',pg_temp.fid('x_free')))::jsonb)->>'ok','true');
select pg_temp.expect('options emptied',
  (select type||':'||options::text from public.sales_field_defs where id=pg_temp.fid('x_free')),'text:{}');
select pg_temp.expect('single save also refuses a type change in use',
  pg_temp.msg(pg_temp.as_scalar('fld',format($q$select public.app_sales_save_field(%L,'{"type":"date"}')::text$q$,pg_temp.fid('x_used')))),
  'sales: type in use');

-- ================================================================ log
create temp table sl_n(k text primary key,n bigint not null);
insert into sl_n select 'audit',count(*) from public.sales_audit where company_id=pg_temp.fx('company') and action='field';
create temp table sl_r(k text primary key,j jsonb);
insert into sl_r select 'log',pg_temp.sf('fld',format(
  '[{"id":null,"label_en":"LogNew","label_fa":"LogNew"},{"id":"%s","label_en":"Third renamed","label_fa":"Third renamed"},
    {"id":"%s","label_en":"Used","label_fa":"Used","type":"text"}]',pg_temp.fid('x_third'),pg_temp.fid('x_used')))::jsonb;
select pg_temp.expect('counts',(select (j->>'added')||'/'||(j->>'updated')||'/'||(j->>'unchanged') from sl_r where k='log'),'1/1/1');
select pg_temp.expect('exactly 2 new field audit rows (the unchanged row logs nothing)',
  ((select count(*) from public.sales_audit where company_id=pg_temp.fx('company') and action='field')
   -(select n from sl_n where k='audit'))::text,'2');
select pg_temp.expect('both say via table',
  (select count(*)::text from (select body from public.sales_audit where company_id=pg_temp.fx('company') and action='field'
    order by at desc, id desc limit 2) t where body->>'via'='table'),'2');
select pg_temp.expect('import marks via import',
  (pg_temp.sf('io',format('[{"id":"%s","label_en":"Third imported","label_fa":"Third imported"}]',pg_temp.fid('x_third')),true)::jsonb)->>'ok','true');
select pg_temp.expect('the audit row says import',
  (select body->>'via' from public.sales_audit where company_id=pg_temp.fx('company') and action='field'
    order by at desc, id desc limit 1),'import');

-- ================================================================ bootstrap
select pg_temp.expect('fld caps',
  (select (j->'caps'->>'fields')||'/'||(j->'caps'->>'fields_io') from (select pg_temp.as_json('fld','select public.app_sales_bootstrap()') j) t),'true/false');
select pg_temp.expect('io caps',
  (select (j->'caps'->>'fields')||'/'||(j->'caps'->>'fields_io') from (select pg_temp.as_json('io','select public.app_sales_bootstrap()') j) t),'true/true');
select pg_temp.expect('set caps',
  (select (j->'caps'->>'fields')||'/'||(j->'caps'->>'fields_io') from (select pg_temp.as_json('set','select public.app_sales_bootstrap()') j) t),'false/false');
create temp table sl_b(j jsonb);
insert into sl_b select pg_temp.as_json('fld','select public.app_sales_bootstrap()');
select pg_temp.expect('used flags',
  (select string_agg(f->>'key'||'='||(f->>'used'),',' order by f->>'key')
     from sl_b, jsonb_array_elements(j->'fields') f where f->>'key' in ('x_used','x_free')),'x_free=false,x_used=true');
select pg_temp.expect('item columns carry no used key',
  (select count(*)::text from sl_b, jsonb_array_elements(j->'fields') f where f->>'entity'='item' and f ? 'used'),'0');

-- ================================================================ ledger import creates no fields
insert into public.sales_field_defs(company_id,entity,key,label_fa,label_en,type,position,active) values
  (pg_temp.fx('company'),'rfp','x_ledthird','Led Third','Led Third','text',120,true);
create temp table sl_c(k text primary key,n bigint not null);
insert into sl_c select 'defs',count(*) from public.sales_field_defs where company_id=pg_temp.fx('company') and entity='rfp';
insert into sl_c select 'audit',count(*) from public.sales_audit where company_id=pg_temp.fx('company') and action='field';
create temp table sl_i(k text primary key,j jsonb);
insert into sl_i values('one',pg_temp.as_json('set',$q$select public.app_sales_import('F1.xlsx','[
  {"rec":9990101,"buyer":"Ledger Buyer","description":"Valve","total_value":10,"currency":"EUR","status":"current",
   "custom":{"NoSuchField":"North","led third":"v"}}]','["NoSuchField","led third"]','{}')$q$));
select pg_temp.expect('no field was created',
  (select count(*)::text from public.sales_field_defs where company_id=pg_temp.fx('company') and entity='rfp'),
  (select n::text from sl_c where k='defs'));
select pg_temp.expect('the active field got its value, the unknown column none',
  (select coalesce(custom->>'x_ledthird','-')||'/'||(select count(*) from jsonb_object_keys(custom) k where k<>'x_ledthird')
     from public.sales_rfps where company_id=pg_temp.fx('company') and record_no=9990101),'v/0');
select pg_temp.expect('no field audit row from the import',
  (select count(*)::text from public.sales_audit where company_id=pg_temp.fx('company') and action='field'),
  (select n::text from sl_c where k='audit'));
update public.sales_field_defs set active=false where id=pg_temp.fid('x_ledthird');
select pg_temp.as_json('set',$q$select public.app_sales_import('F2.xlsx','[
  {"rec":9990102,"buyer":"Ledger Buyer","description":"Valve 2","total_value":10,"currency":"EUR","status":"current",
   "custom":{"led third":"w"}}]','["led third"]','{}')$q$);
select pg_temp.expect('an inactive field gets no value',
  (select coalesce(custom->>'x_ledthird','-') from public.sales_rfps where company_id=pg_temp.fx('company') and record_no=9990102),'-');

rollback;
