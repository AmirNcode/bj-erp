-- ERP automations (FR-105) Task 1: who can use a form (erp_forms.restricted, erp_form_access, erp_can_form).
-- Run ONLY in a disposable database clone (every migration up to 20261215120000 applied), as supabase_admin.
-- Starts and rolls back its own transaction; fails on the first incorrect assertion.
\set ON_ERROR_STOP on
begin;
drop index public.user_roles_one_admin;
create temp table sl_fx(k text primary key,id uuid not null);
grant select on sl_fx to authenticated;
create function pg_temp.fx(p_key text) returns uuid language sql as $$ select id from sl_fx where k=p_key; $$;
create function pg_temp.login(p_key text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.fx(p_key),'role','authenticated')::text,true);
end; $$;
create function pg_temp.expect(p_label text,p_actual text,p_expected text) returns void language plpgsql as $$
begin
  if p_actual is distinct from p_expected then raise exception 'FAIL %: expected %, got %',p_label,p_expected,p_actual; end if;
  raise notice 'PASS %',p_label;
end; $$;
create function pg_temp.assert(p_label text,p_condition boolean) returns void language plpgsql as $$
begin
  if p_condition is not true then raise exception 'FAIL %',p_label; end if;
  raise notice 'PASS %',p_label;
end; $$;
-- runs p_sql as p_key; returns its jsonb result, or the error detail ({"error": "<sqlstate> <message>"} when none)
create function pg_temp.rd(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare d text; v_out jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql into v_out;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v_out:=jsonb_build_object('error',sqlstate||' '||sqlerrm,'detail',d);
  end;
  execute 'reset role'; return v_out;
end; $$;
-- 'ERROR <sqlstate> <message>' or 'ok' for a statement run as p_key
create function pg_temp.run(p_key text,p_sql text) returns text language plpgsql as $$
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql;
  exception when others then execute 'reset role'; return 'ERROR '||sqlstate||' '||sqlerrm; end;
  execute 'reset role'; return 'ok';
end; $$;
create function pg_temp.fv(p_key text) returns text language sql as $$ select version::text from public.erp_forms where id=pg_temp.fx(p_key); $$;
create function pg_temp.mkx(p_key text,p_table text,p_type text,p_name text,p_cfg jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
    jsonb_build_object('table_id',pg_temp.fx(p_table),'type',p_type,'name_fa',p_name,'name_en',p_name,'config',p_cfg)::text))->>'id')::uuid);
end; $$;
create function pg_temp.tbl(p_key text,p_module text,p_fa text,p_en text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.rd('admin',format('select public.app_erp_save_table(%L::jsonb)',
    jsonb_build_object('module_id',pg_temp.fx(p_module),'name_fa',p_fa,'name_en',p_en)::text))->>'id')::uuid);
end; $$;
create function pg_temp.mkform(p_key text,p_table text,p_json jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',
    (jsonb_build_object('table_id',pg_temp.fx(p_table))||p_json)::text))->>'id')::uuid);
end; $$;
create function pg_temp.fi(p_field text,p_req boolean) returns jsonb language sql as $$
  select jsonb_build_object('t','field','field_id',pg_temp.fx(p_field),'required',p_req);
$$;
create function pg_temp.setacc(p_form text,p_restricted boolean,p_roles text[]) returns text language plpgsql as $$
begin return pg_temp.setaccas('admin',p_form,p_restricted,p_roles); end; $$;
create function pg_temp.setaccas(p_user text,p_form text,p_restricted boolean,p_roles text[]) returns text language sql as $$
  select pg_temp.run(p_user,format('select public.app_erp_set_form_access(%L,%L,%L::uuid[])',pg_temp.fx(p_form),p_restricted,
    (select coalesce(array_agg(pg_temp.fx(x)),'{}') from unnest(p_roles) x)::text));
$$;
-- the form's ids in a form list result
create function pg_temp.ids(p_d jsonb) returns text language sql as $$
  select coalesce((select string_agg(coalesce(f.k,'?'),',' order by coalesce(f.k,'?'))
    from jsonb_array_elements(case when jsonb_typeof(p_d)='array' then p_d else '[]'::jsonb end) e left join sl_fx f on f.id=(e->>'id')::uuid),'');
$$;
create function pg_temp.sub(p text) returns text language plpgsql as $$
declare r record;
begin
  for r in select k,id from sl_fx loop p:=replace(p,'{'||r.k||'}',r.id::text); end loop;
  return p;
end; $$;
-- submit as p_user; {key} in the text is a fixture id; the form version is filled in
create function pg_temp.submit(p_user text,p_form text,p_cells text,p_new text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select public.app_erp_submit_form(%L,%s,1000000,%L::jsonb,null,null,null,%L::jsonb)',
    pg_temp.fx(p_form),pg_temp.fv(p_form),pg_temp.sub(p_cells),pg_temp.sub(p_new)));
$$;
-- ---------------------------------------------------------------- fixture
do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP form access fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','FA');
  for who in select * from (values ('admin','9991501001'),('u_a','9991501002'),('u_b','9991501003'),('u_edit','9991501004'),
      ('u_view','9991501005'),('u_ab','9991501006')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  for who in select * from (values ('r_a','u_a'),('r_b','u_b'),('r_edit','u_edit'),('r_view','u_view')) t(r,u) loop
    insert into public.roles(company_id,kind,name) values(v_c,'custom','FAcc'||replace(who.r,'_','')) returning id into v_role;
    insert into sl_fx values(who.r,v_role);
    insert into public.role_permissions values(v_role,'erp','read');
    insert into public.user_roles(user_id,role_id) values(pg_temp.fx(who.u),v_role);
  end loop;
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_ab'),pg_temp.fx('r_a'));
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_ab'),pg_temp.fx('r_b'));
end $$;
insert into sl_fx select 'M1',(pg_temp.rd('admin',$q$select public.app_erp_save_module('{"name_fa":"FA M1","name_en":"FA M1 EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Records','Records EN');
select pg_temp.tbl('T2','M1','Customers','Customers EN');
select pg_temp.run('admin',format('select public.app_erp_set_access(%L,%L::jsonb)',pg_temp.fx('T1'),
  format('[{"role_id":"%s","level":"form"},{"role_id":"%s","level":"form"},{"role_id":"%s","level":"edit"},{"role_id":"%s","level":"view"}]',
    pg_temp.fx('r_a'),pg_temp.fx('r_b'),pg_temp.fx('r_edit'),pg_temp.fx('r_view'))));
select pg_temp.run('admin',format('select public.app_erp_set_access(%L,%L::jsonb)',pg_temp.fx('T2'),
  format('[{"role_id":"%s","level":"form"},{"role_id":"%s","level":"form"}]',pg_temp.fx('r_a'),pg_temp.fx('r_b'))));
insert into sl_fx select 'f_name',primary_field_id from public.erp_tables where id=pg_temp.fx('T1');
insert into sl_fx select 'f_cname',primary_field_id from public.erp_tables where id=pg_temp.fx('T2');
select pg_temp.mkx('f_cust','T1','link','Customer',jsonb_build_object('target_table_id',pg_temp.fx('T2')));
select pg_temp.mkform('fm_child','T2',jsonb_build_object('kind','create','name_fa','New customer','name_en','New customer','items',
  jsonb_build_array(pg_temp.fi('f_cname',true))));
select pg_temp.mkform('fm_new','T1',jsonb_build_object('kind','create','name_fa','New record','name_en','New record','items',
  jsonb_build_array(pg_temp.fi('f_name',true),pg_temp.fi('f_cust',false)||jsonb_build_object('new_form',pg_temp.fx('fm_child')))));
select pg_temp.mkform('fm_upd','T1',jsonb_build_object('kind','update','name_fa','Update record','name_en','Update record','items',
  jsonb_build_array(pg_temp.fi('f_name',false))));
select pg_temp.mkform('fm_other','T1',jsonb_build_object('kind','create','name_fa','Other record','name_en','Other record','items',
  jsonb_build_array(pg_temp.fi('f_name',true))));
insert into sl_fx select 'row_1',(pg_temp.rd('admin',format('select public.app_erp_create_row(%L,null,%L::jsonb)',pg_temp.fx('T1'),
  jsonb_build_object(pg_temp.fx('f_name')::text,'Existing')::text))->>'id')::uuid;

-- ---------------------------------------------------------------- tests
create function pg_temp.err(p_d jsonb) returns text language sql as $$ select coalesce(p_d->>'error','ok'); $$;
create function pg_temp.formcall(p_user text,p_form text) returns text language sql as $$
  select case when pg_temp.rd(p_user,format('select public.app_erp_form(%L)',pg_temp.fx(p_form)))?'error' then 'ERROR '||pg_temp.err(pg_temp.rd(p_user,format('select public.app_erp_form(%L)',pg_temp.fx(p_form)))) else 'ok' end;
$$;
create function pg_temp.rowscall(p_user text,p_form text) returns text language sql as $$
  select case when pg_temp.rd(p_user,format('select public.app_erp_form_rows(%L)',pg_temp.fx(p_form)))?'error' then 'ERROR '||pg_temp.err(pg_temp.rd(p_user,format('select public.app_erp_form_rows(%L)',pg_temp.fx(p_form)))) else 'ok' end;
$$;
create function pg_temp.flist(p_user text) returns text language sql as $$
  select pg_temp.ids(pg_temp.rd(p_user,format('select public.app_erp_forms(%L)',pg_temp.fx('T1'))));
$$;
create function pg_temp.boot(p_user text) returns text language sql as $$
  select pg_temp.ids(pg_temp.rd(p_user,'select public.app_erp_bootstrap()')->'forms');
$$;
create function pg_temp.subs(p_user text,p_form text) returns text language sql as $$
  select coalesce((select string_agg(coalesce(f.k,'?'),',' order by f.k) from jsonb_object_keys(
    pg_temp.rd(p_user,format('select public.app_erp_form(%L)',pg_temp.fx(p_form)))->'subforms') s left join sl_fx f on f.id=s::uuid),'');
$$;
create function pg_temp.hasaccess(p_d jsonb) returns text language sql as $$
  select (case when jsonb_typeof(p_d)='array' then exists(select 1 from jsonb_array_elements(p_d) e where e ? 'access') else p_d ? 'access' end)::text;
$$;
create function pg_temp.nlog() returns text language sql as $$
  select count(*)::text from public.erp_changes where entity='access' and entity_id=pg_temp.fx('fm_new');
$$;

-- unrestricted = as today
select pg_temp.expect('open: u_b lists',pg_temp.flist('u_b'),'fm_new,fm_other,fm_upd');
select pg_temp.expect('open: u_b bootstrap',pg_temp.boot('u_b'),'fm_child,fm_new,fm_other,fm_upd');
select pg_temp.expect('open: u_b reads form',pg_temp.formcall('u_b','fm_new'),'ok');
select pg_temp.expect('open: u_b submit',(pg_temp.submit('u_b','fm_other','{"{f_name}":"b1"}',null) ? 'id')::text,'true');
select pg_temp.expect('default restricted false',(select restricted::text from public.erp_forms where id=pg_temp.fx('fm_new')),'false');
select pg_temp.expect('open: builder sees access',(select (e->'access')::text from jsonb_array_elements(
  pg_temp.rd('admin',format('select public.app_erp_forms(%L)',pg_temp.fx('T1')))) e where e->>'id'=pg_temp.fx('fm_new')::text),
  '{"roles": [], "restricted": false}');

-- set access: refusals first
select pg_temp.expect('set: non-builder refused',pg_temp.setaccas('u_edit','fm_new',true,'{r_a}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('set: form holder refused',pg_temp.setaccas('u_a','fm_new',true,'{r_a}'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('set: nothing changed',(select restricted::text from public.erp_forms where id=pg_temp.fx('fm_new')),'false');
select pg_temp.expect('set: repeated role',pg_temp.setacc('fm_new',true,'{r_a,r_a}'),'ERROR 22023 erp: invalid input');
do $$ declare v uuid:=gen_random_uuid(); begin
  insert into public.companies(id,name) values(v,'Other co');
  insert into public.roles(id,company_id,kind,name) values(gen_random_uuid(),v,'custom','ForeignRole') returning id into v;
  insert into sl_fx values('r_foreign',v);
end $$;
select pg_temp.expect('set: role of another company',pg_temp.setacc('fm_new',true,'{r_foreign}'),'ERROR 22023 erp: invalid input');
select pg_temp.expect('set: null roles',pg_temp.run('admin',format('select public.app_erp_set_form_access(%L,true,null)',pg_temp.fx('fm_new'))),'ERROR 22023 erp: invalid input');
select pg_temp.expect('set: unknown form',pg_temp.run('admin',format('select public.app_erp_set_form_access(%L,true,%L::uuid[])',gen_random_uuid(),'{}')),'ERROR P0002 erp: not found');
select pg_temp.expect('set: still open',(select restricted::text from public.erp_forms where id=pg_temp.fx('fm_new')),'false');
select pg_temp.expect('set: no log yet',pg_temp.nlog(),'0');

-- restrict fm_new and fm_upd to r_a; fm_other stays open
create temp table fa_v(k text primary key,v text);
insert into fa_v select 'new',pg_temp.fv('fm_new');
select pg_temp.expect('set: restrict fm_new',pg_temp.setacc('fm_new',true,'{r_a}'),'ok');
select pg_temp.expect('set: restrict fm_upd',pg_temp.setacc('fm_upd',true,'{r_a}'),'ok');
select pg_temp.expect('set: version unchanged',pg_temp.fv('fm_new'),(select v from fa_v where k='new'));
select pg_temp.expect('set: one log line',pg_temp.nlog(),'1');
select pg_temp.expect('set: same again = no log',pg_temp.setacc('fm_new',true,'{r_a}'),'ok');
select pg_temp.expect('set: no second log line',pg_temp.nlog(),'1');
select pg_temp.expect('set: builder reads access',(select (e->'access')::text from jsonb_array_elements(
  pg_temp.rd('admin',format('select public.app_erp_forms(%L)',pg_temp.fx('T1')))) e where e->>'id'=pg_temp.fx('fm_new')::text),
  format('{"roles": ["%s"], "restricted": true}',pg_temp.fx('r_a')));
select pg_temp.expect('set: builder form read has access',(pg_temp.rd('admin',format('select public.app_erp_form(%L)',pg_temp.fx('fm_new')))->'access')::text,
  format('{"roles": ["%s"], "restricted": true}',pg_temp.fx('r_a')));

-- listed role
select pg_temp.expect('listed: lists',pg_temp.flist('u_a'),'fm_new,fm_other,fm_upd');
select pg_temp.expect('listed: bootstrap',pg_temp.boot('u_a'),'fm_child,fm_new,fm_other,fm_upd');
select pg_temp.expect('listed: opens create form',pg_temp.formcall('u_a','fm_new'),'ok');
select pg_temp.expect('listed: opens update form',pg_temp.formcall('u_a','fm_upd'),'ok');
select pg_temp.expect('listed: picks rows',pg_temp.rowscall('u_a','fm_upd'),'ok');
select pg_temp.expect('listed: submits',(pg_temp.submit('u_a','fm_new','{"{f_name}":"a1"}',null) ? 'id')::text,'true');
-- a holder of both roles passes
select pg_temp.expect('listed: two roles, one listed',pg_temp.formcall('u_ab','fm_new'),'ok');

-- other role
select pg_temp.expect('other: not in list',pg_temp.flist('u_b'),'fm_other');
select pg_temp.expect('other: not in bootstrap',pg_temp.boot('u_b'),'fm_child,fm_other');
select pg_temp.expect('other: form closed',pg_temp.formcall('u_b','fm_new'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('other: update form closed',pg_temp.formcall('u_b','fm_upd'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('other: rows closed',pg_temp.rowscall('u_b','fm_upd'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('other: submit closed',pg_temp.err(pg_temp.submit('u_b','fm_new','{"{f_name}":"b2"}',null)),'42501 erp: forbidden');
select pg_temp.expect('other: nothing saved',(select count(*)::text from public.erp_rows where cells->>(pg_temp.fx('f_name')::text)='b2'),'0');
select pg_temp.expect('other: open form still works',pg_temp.formcall('u_b','fm_other'),'ok');
-- Edit holders and the admin always pass
select pg_temp.expect('edit holder: lists all',pg_temp.flist('u_edit'),'fm_new,fm_other,fm_upd');
select pg_temp.expect('edit holder: opens',pg_temp.formcall('u_edit','fm_new'),'ok');
select pg_temp.expect('edit holder: rows',pg_temp.rowscall('u_edit','fm_upd'),'ok');
select pg_temp.expect('edit holder: submits',(pg_temp.submit('u_edit','fm_new','{"{f_name}":"e1"}',null) ? 'id')::text,'true');
select pg_temp.expect('admin: opens',pg_temp.formcall('admin','fm_new'),'ok');
select pg_temp.expect('admin: lists all',pg_temp.flist('admin'),'fm_new,fm_other,fm_upd');
-- a View holder never gets in
select pg_temp.expect('view holder: closed',pg_temp.formcall('u_view','fm_other'),'ERROR 42501 erp: forbidden');

-- no non-builder answer holds access
select pg_temp.expect('no access key: forms list',pg_temp.hasaccess(pg_temp.rd('u_a',format('select public.app_erp_forms(%L)',pg_temp.fx('T1')))),'false');
select pg_temp.expect('no access key: form',pg_temp.hasaccess(pg_temp.rd('u_a',format('select public.app_erp_form(%L)',pg_temp.fx('fm_new')))),'false');
select pg_temp.expect('no access key: edit holder form',pg_temp.hasaccess(pg_temp.rd('u_edit',format('select public.app_erp_form(%L)',pg_temp.fx('fm_new')))),'false');
select pg_temp.expect('no access key: edit holder list',pg_temp.hasaccess(pg_temp.rd('u_edit',format('select public.app_erp_forms(%L)',pg_temp.fx('T1')))),'false');
select pg_temp.expect('no access key: bootstrap',pg_temp.hasaccess(pg_temp.rd('u_a','select public.app_erp_bootstrap()')->'forms'),'false');
select pg_temp.expect('no access key: builder bootstrap is unchanged shape',pg_temp.hasaccess(pg_temp.rd('admin','select public.app_erp_bootstrap()')->'forms'),'false');

-- sub-forms: a child the caller can't use is left out of subforms and refused in p_new
select pg_temp.expect('child open: u_b gets it',pg_temp.subs('u_a','fm_new'),'fm_child');
select pg_temp.expect('child restrict',pg_temp.setacc('fm_child',true,'{r_b}'),'ok');
select pg_temp.expect('child: u_a (not listed on child) gets no sub-form',pg_temp.subs('u_a','fm_new'),'');
select pg_temp.expect('child: u_ab holds r_b, gets it',pg_temp.subs('u_ab','fm_new'),'fm_child');
select pg_temp.expect('child: edit holder on parent only (T2 form) gets none',pg_temp.subs('u_edit','fm_new'),'');
select pg_temp.expect('child: admin gets it',pg_temp.subs('admin','fm_new'),'fm_child');
insert into sl_fx values('n1',gen_random_uuid()),('n2',gen_random_uuid());
select pg_temp.expect('child: u_a refused in p_new',pg_temp.err(pg_temp.submit('u_a','fm_new','{"{f_name}":"n1","{f_cust}":["{n1}"]}',
  format('[{"id":"{n1}","form":"{fm_child}","form_version":%s,"field":"{f_cust}","cells":{"{f_cname}":"C1"}}]',pg_temp.fv('fm_child')))),
  '42501 erp: forbidden');
select pg_temp.expect('child: nothing saved',(select count(*)::text from public.erp_rows where cells->>(pg_temp.fx('f_name')::text)='n1'),'0');
select pg_temp.expect('child: u_ab may submit it',(pg_temp.submit('u_ab','fm_new','{"{f_name}":"n2","{f_cust}":["{n2}"]}',
  format('[{"id":"{n2}","form":"{fm_child}","form_version":%s,"field":"{f_cust}","cells":{"{f_cname}":"C2"}}]',pg_temp.fv('fm_child'))) ? 'id')::text,'true');
select pg_temp.expect('child: row made',(select count(*)::text from public.erp_rows where cells->>(pg_temp.fx('f_cname')::text)='C2'),'1');

-- deleting the last listed role leaves the form closed to Form holders
select pg_temp.expect('delete role: setup',pg_temp.setacc('fm_other',true,'{r_b}'),'ok');
select pg_temp.expect('delete role: u_ab now only via r_a, closed',pg_temp.formcall('u_ab','fm_other'),'ok');
delete from public.roles where id=pg_temp.fx('r_b');
select pg_temp.expect('delete role: lines gone',(select count(*)::text from public.erp_form_access where form_id=pg_temp.fx('fm_other')),'0');
select pg_temp.expect('delete role: stays restricted',(select restricted::text from public.erp_forms where id=pg_temp.fx('fm_other')),'true');
select pg_temp.expect('delete role: Form holder closed',pg_temp.formcall('u_ab','fm_other'),'ERROR 42501 erp: forbidden');
select pg_temp.expect('delete role: not listed',pg_temp.flist('u_ab'),'fm_new,fm_upd');
select pg_temp.expect('delete role: edit holder passes',pg_temp.formcall('u_edit','fm_other'),'ok');
-- unrestricting again opens it
select pg_temp.expect('unrestrict',pg_temp.setacc('fm_other',false,'{}'),'ok');
select pg_temp.expect('unrestrict: open again',pg_temp.formcall('u_ab','fm_other'),'ok');
-- private function is closed to callers
select pg_temp.expect('erp_can_form not callable',pg_temp.run('u_a',format('select private.erp_can_form(%L)',pg_temp.fx('fm_new'))),'ERROR 42501 permission denied for function erp_can_form');
-- read-only transaction (View as): the writer fails
set local transaction_read_only = on;
select pg_temp.expect('read-only: set fails 25006',left(pg_temp.setacc('fm_new',false,'{}'),11),'ERROR 25006');
select pg_temp.expect('read-only: reads work',pg_temp.formcall('u_a','fm_new'),'ok');
rollback;
