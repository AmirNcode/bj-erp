-- ERP tables engine (FR-102 g) Task 2: form access level, erp_forms, form building and reads.
-- Run ONLY in a disposable database clone (every ERP migration up to 20261207130001 applied), as supabase_admin.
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
create function pg_temp.fidn(p_table text,p_name text) returns uuid language sql as $$
  select id from public.erp_fields where table_id=pg_temp.fx(p_table) and name_fa=p_name and active;
$$;
create function pg_temp.expect(p_label text,p_actual jsonb,p_expected jsonb) returns void language sql as $$
  select pg_temp.expect(p_label,p_actual::text,p_expected::text);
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
-- reason of a failed call, or 'ok'
create function pg_temp.rs(p_d jsonb) returns text language sql as $$
  select case when p_d->>'ok'='true' then 'ok' else coalesce(p_d->>'reason',p_d->>'error') end;
$$;
-- save_form as p_user; p_json may hold {T1} style table keys through %T (table id of p_table)
create function pg_temp.sfm(p_user text,p_table text,p_json jsonb) returns jsonb language sql as $$
  select pg_temp.det(p_user,format('select public.app_erp_save_form(%L::jsonb)',
    (jsonb_build_object('table_id',pg_temp.fx(p_table))||p_json)::text));
$$;
-- create a form as the admin, keep its id under p_key
create function pg_temp.mkform(p_key text,p_table text,p_json jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format('select public.app_erp_save_form(%L::jsonb)',
    (jsonb_build_object('table_id',pg_temp.fx(p_table))||p_json)::text))->>'id')::uuid);
end; $$;
-- item of a fixture field
create function pg_temp.fi(p_field text,p_req boolean) returns jsonb language sql as $$
  select jsonb_build_object('t','field','field_id',pg_temp.fx(p_field),'required',p_req);
$$;
create function pg_temp.fv(p_key text) returns text language sql as $$
  select version::text from public.erp_forms where id=pg_temp.fx(p_key);
$$;
create function pg_temp.nform(p_key text) returns text language sql as $$
  select count(*)::text from public.erp_changes where entity='form' and entity_id=pg_temp.fx(p_key);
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
create function pg_temp.rf(p_user text,p_key text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select public.app_erp_form(%L)',pg_temp.fx(p_key)));
$$;
create function pg_temp.fl(p_user text,p_table text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select public.app_erp_forms(%L)',pg_temp.fx(p_table)));
$$;
create function pg_temp.can(p_key text,p_table text,p_level text) returns text language plpgsql as $$
begin
  perform pg_temp.login(p_key);
  return private.erp_can(pg_temp.fx(p_table),p_level)::text;
end; $$;

create function pg_temp.mk(p_key text,p_user text,p_table text,p_cells text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json(p_user,format('select public.app_erp_create_row(%L,null,%L::jsonb)',
    pg_temp.fx(p_table),p_cells))->>'id')::uuid);
end; $$;

-- ---------------------------------------------------------------- fixture
do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP forms schema fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','EF');
  for who in select * from (values
    ('admin','9990501001'),('u_view','9990501002'),('u_form','9990501003'),('u_edit','9990501004'),('u_none','9990501005'),
    ('u_noerp','9990501006'),('u_test','9990501007'),('p_a','9990501008')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.user_roles(user_id,role) values(pg_temp.fx('u_test'),'test-emp');
  for who in select * from (values ('r_view','u_view',true),('r_form','u_form',true),('r_edit','u_edit',true),
      ('r_none','u_none',true),('r_noerp','u_noerp',false)) t(r,u,erp) loop
    insert into public.roles(company_id,kind,name) values(v_c,'custom','FSchema'||replace(initcap(who.r),'_','')) returning id into v_role;
    insert into sl_fx values(who.r,v_role);
    if who.erp then insert into public.role_permissions values(v_role,'erp','read'); end if;
    insert into public.user_roles(user_id,role_id) values(pg_temp.fx(who.u),v_role);
  end loop;
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_test'),pg_temp.fx('r_form'));
end $$;

insert into sl_fx select 'M1',(pg_temp.as_json('admin',$q$select public.app_erp_save_module('{"name_fa":"FS M","name_en":"FS M EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('T1','M1','Records','Records EN');
select pg_temp.tbl('T2','M1','Customers','Customers EN');
select pg_temp.as_scalar('admin',format('select public.app_erp_set_access(%L,%L::jsonb)::text',pg_temp.fx('T1'),
  format('[{"role_id":"%s","level":"view"},{"role_id":"%s","level":"form"},{"role_id":"%s","level":"edit"},{"role_id":"%s","level":"form"}]',
    pg_temp.fx('r_view'),pg_temp.fx('r_form'),pg_temp.fx('r_edit'),pg_temp.fx('r_noerp'))));
insert into sl_fx select 'f_name',primary_field_id from public.erp_tables where id=pg_temp.fx('T1');
select pg_temp.mkx('f_amount','T1','number','Amount','{}');
select pg_temp.mkx('f_owner','T1','person','Owner','{"assign":true}');
select pg_temp.mkx('f_no','T1','auto_number','No','{}');
select pg_temp.mkx('f_city','T2','text','City','{}');
select pg_temp.mkx('f_cust','T1','link','Customer',jsonb_build_object('target_table_id',pg_temp.fx('T2')));
select pg_temp.mkx('f_lk','T1','lookup','Customer city',jsonb_build_object('link_field_id',pg_temp.fx('f_cust'),'target_field_id',pg_temp.fx('f_city')));
select pg_temp.mkx('f_other','T2','text','Other','{}');

-- ---------------------------------------------------------------- tests
-- access_form_level
select pg_temp.expect('access_form_level u_view view',pg_temp.can('u_view','T1','view'),'true');
select pg_temp.expect('access_form_level u_view form',pg_temp.can('u_view','T1','form'),'false');
select pg_temp.expect('access_form_level u_form view',pg_temp.can('u_form','T1','view'),'true');
select pg_temp.expect('access_form_level u_form form',pg_temp.can('u_form','T1','form'),'true');
select pg_temp.expect('access_form_level u_form edit',pg_temp.can('u_form','T1','edit'),'false');
select pg_temp.expect('access_form_level u_edit form',pg_temp.can('u_edit','T1','form'),'true');
select pg_temp.expect('access_form_level u_edit edit',pg_temp.can('u_edit','T1','edit'),'true');
select pg_temp.expect('access_form_level u_none',pg_temp.can('u_none','T1','form'),'false');
select pg_temp.expect('access_form_level u_noerp',pg_temp.can('u_noerp','T1','form'),'false');
select pg_temp.expect('access_form_level test account',pg_temp.can('u_test','T1','form'),'false');
select pg_temp.expect('access_form_level admin',pg_temp.can('admin','T1','form'),'true');
select pg_temp.expect('access_form_level all',pg_temp.can('admin','T1','all'),'false');
-- set_access_form
select pg_temp.expect('set_access_form logged',(select count(*)::text from public.erp_changes where entity='access' and table_id=pg_temp.fx('T1')),'1');
select pg_temp.expect('set_access_form owner bad_value',pg_temp.rs(pg_temp.det('admin',format('select public.app_erp_set_access(%L,%L::jsonb)',
  pg_temp.fx('T1'),format('[{"role_id":"%s","level":"owner"}]',pg_temp.fx('r_view'))))),'bad_value');
-- table_access
select pg_temp.expect('table_access u_form',pg_temp.as_json('u_form',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->>'access','form');
select pg_temp.expect('table_access u_view',pg_temp.as_json('u_view',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->>'access','view');
select pg_temp.expect('table_access u_edit',pg_temp.as_json('u_edit',format('select public.app_erp_table(%L)',pg_temp.fx('T1')))->>'access','edit');

-- save_form_create
select pg_temp.mkform('fm1','T1',jsonb_build_object('kind','create','name_fa','فرم یک','name_en','Form one','intro_fa','intro',
  'items',jsonb_build_array(pg_temp.fi('f_name',true),pg_temp.fi('f_amount',false),
    jsonb_build_object('t','heading','id','h1','text_fa','Section','extra','dropped'))));
select pg_temp.expect('save_form_create version',pg_temp.fv('fm1'),'1');
select pg_temp.expect('save_form_create log',(select op||'/'||coalesce(form_id::text,'null')||'/'||row_version from public.erp_changes
  where entity='form' and entity_id=pg_temp.fx('fm1')),'create/null/1');
select pg_temp.expect('save_form_create position',(select position::text from public.erp_forms where id=pg_temp.fx('fm1')),'0');
select pg_temp.mkform('fm2','T1',jsonb_build_object('kind','update','name_fa','فرم دو','name_en','فرم دو','items',jsonb_build_array(pg_temp.fi('f_amount',true))));
select pg_temp.expect('save_form_create position 2',(select position::text from public.erp_forms where id=pg_temp.fx('fm2')),'1');
select pg_temp.expect('save_form_items normalised',(select items from public.erp_forms where id=pg_temp.fx('fm1'))->2,
  '{"t":"heading","id":"h1","text_fa":"Section"}'::jsonb);
select pg_temp.expect('save_form_items required kept',(select items from public.erp_forms where id=pg_temp.fx('fm1'))->0->>'required','true');

-- save_form_items
select pg_temp.expect('items unknown field',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X1','name_en','X1','items',
  jsonb_build_array(jsonb_build_object('t','field','field_id',gen_random_uuid()))))),'bad_item');
select pg_temp.expect('items other table',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X2','name_en','X2','items',
  jsonb_build_array(pg_temp.fi('f_city',false))))),'bad_item');
select pg_temp.expect('items other table field_id',pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X2','name_en','X2','items',
  jsonb_build_array(pg_temp.fi('f_city',false))))->>'field_id',pg_temp.fx('f_city')::text);
select pg_temp.expect('items duplicate',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X3','name_en','X3','items',
  jsonb_build_array(pg_temp.fi('f_amount',false),pg_temp.fi('f_amount',false))))),'bad_item');
select pg_temp.expect('items 201',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X4','name_en','X4','items',
  (select jsonb_agg(jsonb_build_object('t','heading','id','h'||g,'text_fa','H')) from generate_series(1,201) g)))),'bad_item');
select pg_temp.expect('items 200 ok',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X4b','name_en','X4b','items',
  (select jsonb_agg(jsonb_build_object('t','heading','id','h'||g,'text_fa','H')) from generate_series(1,200) g)))),'ok');
select pg_temp.expect('items required lookup',pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X5','name_en','X5','items',
  jsonb_build_array(pg_temp.fi('f_lk',true))))->>'field_id',pg_temp.fx('f_lk')::text);
select pg_temp.expect('items required auto_number',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X6','name_en','X6','items',
  jsonb_build_array(pg_temp.fi('f_no',true))))),'bad_item');
select pg_temp.expect('items required assign',pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X7','name_en','X7','items',
  jsonb_build_array(pg_temp.fi('f_owner',true))))->>'field_id',pg_temp.fx('f_owner')::text);
select pg_temp.expect('items optional assign ok',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X7b','name_en','X7b','items',
  jsonb_build_array(pg_temp.fi('f_owner',false))))),'ok');
select pg_temp.expect('items long label',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X8','name_en','X8','items',
  jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_amount'),'label_fa',repeat('a',81)))))),'bad_item');
select pg_temp.expect('items dup heading',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X9','name_en','X9','items',
  jsonb_build_array(jsonb_build_object('t','heading','id','h','text_fa','A'),jsonb_build_object('t','heading','id','h','text_fa','B'))))),'bad_item');
select pg_temp.expect('items bad heading id',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X10','name_en','X10','items',
  jsonb_build_array(jsonb_build_object('t','heading','id','a b','text_fa','A'))))),'bad_item');
select pg_temp.expect('items bad type',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','X11','name_en','X11','items',
  jsonb_build_array(jsonb_build_object('t','other'))))),'bad_item');
select pg_temp.expect('items labels trimmed, empty dropped',(select (pg_temp.as_json('admin',format('select public.app_erp_save_form(%L::jsonb)',
  jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','create','name_fa','X12','name_en','X12','items',jsonb_build_array(
    jsonb_build_object('t','field','field_id',pg_temp.fx('f_amount'),'label_fa','  L  ','label_en','  ','help_fa','H')))::text))->'items')->0)::text,
  jsonb_build_object('t','field','field_id',pg_temp.fx('f_amount'),'label_fa','L','help_fa','H','required',false)::text);
select pg_temp.expect('items created nothing on refusal',(select count(*)::text from public.erp_forms where name_fa in ('X1','X2','X3','X4','X5','X6','X7','X8')),'0');

-- save_form_names
select pg_temp.expect('names required',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','  ','name_en','  '))),'name_required');
select pg_temp.expect('names too long fa',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa',repeat('a',81),'name_en',repeat('a',81)))),'too_long');
select pg_temp.expect('names too long en',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','N1','name_en',repeat('a',81)))),'too_long');
select pg_temp.expect('names intro too long',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','N2','name_en','N2','intro_fa',repeat('a',2001)))),'too_long');
select pg_temp.expect('names bad kind',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','x','name_fa','N3','name_en','N3'))),'bad_value');
select pg_temp.expect('names taken same fa',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','فرم یک','name_en','فرم یک'))),'name_taken');
select pg_temp.expect('names taken fa vs en',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','form ONE','name_en','form ONE'))),'name_taken');
select pg_temp.expect('names taken en vs fa',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','N4','name_en','فرم دو'))),'name_taken');
select pg_temp.expect('names other table ok',pg_temp.rs(pg_temp.sfm('admin','T2',jsonb_build_object('kind','create','name_fa','فرم یک','name_en','فرم یک'))),'ok');
select pg_temp.expect('names after retire',(pg_temp.det('admin',format('select public.app_erp_retire_form(%L,false)',pg_temp.fx('fm2')))->>'ok'),'true');
select pg_temp.expect('names same after retire ok',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','فرم دو','name_en','فرم دو'))),'ok');

-- save_form_update_version
select pg_temp.expect('update before',pg_temp.fv('fm1'),'1');
select pg_temp.as_scalar('admin',format('select public.app_erp_save_form(%L::jsonb)::text',
  jsonb_build_object('id',pg_temp.fx('fm1'),'name_fa','فرم یک (ویرایش)')::text));
select pg_temp.expect('update version',pg_temp.fv('fm1'),'2');
select pg_temp.expect('update log',(select old->>'name_fa'||' -> '||(new->>'name_fa') from public.erp_changes
  where entity='form' and entity_id=pg_temp.fx('fm1') and op='update'),'فرم یک -> فرم یک (ویرایش)');
select pg_temp.expect('update kept items',(select jsonb_array_length(items)::text from public.erp_forms where id=pg_temp.fx('fm1')),'3');
select pg_temp.expect('update table change refused',pg_temp.rs(pg_temp.det('admin',format('select public.app_erp_save_form(%L::jsonb)',
  jsonb_build_object('id',pg_temp.fx('fm1'),'table_id',pg_temp.fx('T2'))::text))),'bad_value');
select pg_temp.as_scalar('admin',format('select public.app_erp_save_form(%L::jsonb)::text',
  jsonb_build_object('id',pg_temp.fx('fm1'),'position',5)::text));
select pg_temp.expect('reorder keeps version',pg_temp.fv('fm1'),'2');
select pg_temp.expect('reorder position',(select position::text from public.erp_forms where id=pg_temp.fx('fm1')),'5');
select pg_temp.as_scalar('admin',format('select public.app_erp_save_form(%L::jsonb)::text',
  jsonb_build_object('id',pg_temp.fx('fm1'),'name_fa','فرم یک (ویرایش)')::text));
select pg_temp.expect('noop no version',pg_temp.fv('fm1'),'2');
select pg_temp.expect('noop no log',pg_temp.nform('fm1'),'3');

-- save_form_replay
select pg_temp.expect('replay',(
  select (a = b)::text from (select
    pg_temp.as_scalar('admin',format('select public.app_erp_save_form(%L::jsonb)::text',
      jsonb_build_object('table_id',pg_temp.fx('T2'),'kind','create','name_fa','Replay','name_en','Replay','client_op','11111111-1111-4111-8111-111111111111')::text)) a,
    pg_temp.as_scalar('admin',format('select public.app_erp_save_form(%L::jsonb)::text',
      jsonb_build_object('table_id',pg_temp.fx('T2'),'kind','create','name_fa','Replay','name_en','Replay','client_op','11111111-1111-4111-8111-111111111111')::text)) b) x),'true');
select pg_temp.expect('replay one form',(select count(*)::text from public.erp_forms where name_fa='Replay'),'1');
select pg_temp.expect('replay one log',(select count(*)::text from public.erp_changes where client_op='11111111-1111-4111-8111-111111111111'),'1');

-- too_many_forms (T2 holds 2 forms now: فرم یک + Replay)
select pg_temp.as_scalar('admin',format('select public.app_erp_save_form(%L::jsonb)::text',
  jsonb_build_object('table_id',pg_temp.fx('T2'),'kind','create','name_fa','Bulk '||g,'name_en','Bulk '||g)::text)) from generate_series(1,48) g;
select pg_temp.expect('too_many_forms count',(select count(*)::text from public.erp_forms where table_id=pg_temp.fx('T2')),'50');
select pg_temp.expect('too_many_forms',pg_temp.rs(pg_temp.sfm('admin','T2',jsonb_build_object('kind','create','name_fa','One more','name_en','One more'))),'too_many_forms');

-- save_form_non_admin
select pg_temp.expect('non-admin edit',pg_temp.rs(pg_temp.sfm('u_edit','T1',jsonb_build_object('kind','create','name_fa','NA','name_en','NA'))),'42501 erp: forbidden');
select pg_temp.expect('non-admin form',pg_temp.rs(pg_temp.sfm('u_form','T1',jsonb_build_object('kind','create','name_fa','NA','name_en','NA'))),'42501 erp: forbidden');
select pg_temp.expect('non-admin retire',pg_temp.rs(pg_temp.det('u_edit',format('select public.app_erp_retire_form(%L,false)',pg_temp.fx('fm1')))),'42501 erp: forbidden');
select pg_temp.expect('save unknown table',pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('table_id',gen_random_uuid(),'kind','create','name_fa','NF','name_en','NF'))),'P0002 erp: not found');

-- retire_restore_form
select pg_temp.expect('retire ok',(pg_temp.det('admin',format('select public.app_erp_retire_form(%L,false)',pg_temp.fx('fm1')))->>'ok'),'true');
select pg_temp.expect('retire inactive',(select active::text||'/'||version from public.erp_forms where id=pg_temp.fx('fm1')),'false/3');
select pg_temp.expect('retire log',(select count(*)::text from public.erp_changes where entity='form' and entity_id=pg_temp.fx('fm1') and op='retire'),'1');
select pg_temp.det('admin',format('select public.app_erp_retire_form(%L,false)',pg_temp.fx('fm1')));
select pg_temp.expect('retire again no-op',pg_temp.fv('fm1'),'3');
select pg_temp.mkform('fm3','T1',jsonb_build_object('kind','create','name_fa','فرم یک (ویرایش)','name_en','فرم یک (ویرایش)'));
select pg_temp.expect('restore name clash',pg_temp.rs(pg_temp.det('admin',format('select public.app_erp_retire_form(%L,true)',pg_temp.fx('fm1')))),'name_taken');
select pg_temp.det('admin',format('select public.app_erp_retire_form(%L,false)',pg_temp.fx('fm3')));
select pg_temp.expect('restore ok',(pg_temp.det('admin',format('select public.app_erp_retire_form(%L,true)',pg_temp.fx('fm1')))->>'ok'),'true');
select pg_temp.expect('restore active',(select active::text||'/'||version from public.erp_forms where id=pg_temp.fx('fm1')),'true/4');
select pg_temp.expect('restore log',(select count(*)::text from public.erp_changes where entity='form' and entity_id=pg_temp.fx('fm1') and op='restore'),'1');

-- bootstrap_access_and_forms
select pg_temp.expect('bootstrap u_form access',(select e->>'access' from jsonb_array_elements(pg_temp.as_json('u_form','select public.app_erp_bootstrap()')->'tables') e
  where e->>'id'=pg_temp.fx('T1')::text),'form');
select pg_temp.expect('bootstrap u_form forms active only',(select count(*)::text from jsonb_array_elements(pg_temp.as_json('u_form','select public.app_erp_bootstrap()')->'forms') e
  where e->>'active'='false'),'0');
select pg_temp.expect('bootstrap u_form sees T1 forms',(select count(*)::text from jsonb_array_elements(pg_temp.as_json('u_form','select public.app_erp_bootstrap()')->'forms') e
  where e->>'id'=pg_temp.fx('fm1')::text),'1');
select pg_temp.expect('bootstrap u_form retired form hidden',(select count(*)::text from jsonb_array_elements(pg_temp.as_json('u_form','select public.app_erp_bootstrap()')->'forms') e
  where e->>'id'=pg_temp.fx('fm2')::text),'0');
select pg_temp.expect('bootstrap u_view no forms',jsonb_array_length(pg_temp.as_json('u_view','select public.app_erp_bootstrap()')->'forms')::text,'0');
select pg_temp.expect('bootstrap u_edit access',(select e->>'access' from jsonb_array_elements(pg_temp.as_json('u_edit','select public.app_erp_bootstrap()')->'tables') e
  where e->>'id'=pg_temp.fx('T1')::text),'edit');
select pg_temp.expect('bootstrap admin sees retired',(select count(*)::text from jsonb_array_elements(pg_temp.as_json('admin','select public.app_erp_bootstrap()')->'forms') e
  where e->>'id'=pg_temp.fx('fm2')::text),'1');
select pg_temp.expect('bootstrap form keys',(select (select string_agg(k,',' order by k) from jsonb_object_keys(e) k) from jsonb_array_elements(
  pg_temp.as_json('admin','select public.app_erp_bootstrap()')->'forms') e limit 1),'active,id,kind,name_en,name_fa,position,table_id');

-- forms_list
select pg_temp.expect('forms u_view',pg_temp.rs(pg_temp.fl('u_view','T1')),'42501 erp: forbidden');
select pg_temp.expect('forms u_none',pg_temp.rs(pg_temp.fl('u_none','T1')),'42501 erp: forbidden');
select pg_temp.expect('forms u_form no retired',(select count(*)::text from jsonb_array_elements(pg_temp.fl('u_form','T1')) e where e->>'active'='false'),'0');
select pg_temp.expect('forms u_form active count',jsonb_array_length(pg_temp.fl('u_form','T1'))::text,(select count(*)::text from public.erp_forms where table_id=pg_temp.fx('T1') and active));
select pg_temp.expect('forms admin all',jsonb_array_length(pg_temp.fl('admin','T1'))::text,(select count(*)::text from public.erp_forms where table_id=pg_temp.fx('T1')));
select pg_temp.expect('forms ordered by position',(select (jsonb_agg(e->>'position' order by o) = jsonb_agg(e->>'position' order by (e->>'position')::int, o))::text
  from jsonb_array_elements(pg_temp.fl('admin','T1')) with ordinality t(e,o)),'true');

-- form_read
select pg_temp.expect('read u_form table access',pg_temp.rf('u_form','fm1')->'table'->>'access','form');
select pg_temp.expect('read u_form field count',jsonb_array_length(pg_temp.rf('u_form','fm1')->'fields')::text,'2');
select pg_temp.expect('read u_form no other fields',(select count(*)::text from jsonb_array_elements(pg_temp.rf('u_form','fm1')->'fields') e
  where e->>'id' in (pg_temp.fx('f_owner')::text,pg_temp.fx('f_no')::text)),'0');
select pg_temp.expect('read admin fields all',jsonb_array_length(pg_temp.rf('admin','fm1')->'fields')::text,'10');
select pg_temp.expect('read table primary',pg_temp.rf('u_form','fm1')->'table'->>'primary_field_id',pg_temp.fx('f_name')::text);
select pg_temp.expect('read retired u_form',pg_temp.rf('u_form','fm2')->>'error','42501 erp: forbidden');
select pg_temp.expect('read retired admin',pg_temp.rf('admin','fm2')->>'active','false');
select pg_temp.expect('read u_view',pg_temp.rs(pg_temp.rf('u_view','fm1')),'42501 erp: forbidden');
select pg_temp.expect('read unknown',pg_temp.rs(pg_temp.det('u_form',format('select public.app_erp_form(%L)',gen_random_uuid()))),'P0002 erp: not found');
select pg_temp.mkform('fm_lk','T1',jsonb_build_object('kind','create','name_fa','With lookup','name_en','With lookup','items',
  jsonb_build_array(pg_temp.fi('f_cust',false),pg_temp.fi('f_lk',false))));
select pg_temp.expect('read linked keys',(select string_agg(k,',') from jsonb_object_keys(pg_temp.rf('u_form','fm_lk')->'linked') k),pg_temp.fx('T2')::text);
select pg_temp.expect('read linked none without link item',(select count(*)::text from jsonb_object_keys(pg_temp.rf('u_form','fm1')->'linked') k),'0');
select pg_temp.expect('read doc keys',(pg_temp.rf('u_form','fm1') ?& array['id','items','version','table','fields','linked','kind','name_fa'])::text,'true');

-- log_form_id_null: a grid save as u_edit logs form_id null
select pg_temp.mk('row_a','u_edit','T1','{}');
select pg_temp.expect('grid save form_id null',(select count(*) filter (where form_id is not null)::text from public.erp_changes where row_id=pg_temp.fx('row_a')),'0');
-- form_id is copied from the setting when set
select set_config('erp.form_id',pg_temp.fx('fm1')::text,true);
select pg_temp.mk('row_b','u_edit','T1','{}');
select pg_temp.expect('setting copied',(select count(*) filter (where form_id=pg_temp.fx('fm1'))::text from public.erp_changes where row_id=pg_temp.fx('row_b')),'1');
select set_config('erp.form_id','',true);
select pg_temp.mk('row_c','u_edit','T1','{}');
select pg_temp.expect('setting cleared',(select count(*) filter (where form_id is not null)::text from public.erp_changes where row_id=pg_temp.fx('row_c')),'0');

-- erp_forms_no_grant
select pg_temp.expect('erp_forms no grant',has_table_privilege('authenticated','public.erp_forms','select')::text,'false');
select pg_temp.expect('erp_forms no grant insert',has_table_privilege('authenticated','public.erp_forms','insert')::text,'false');
select pg_temp.expect('no direct form fn private',has_function_privilege('authenticated','private.erp_form_items(uuid,jsonb)','execute')::text,'false');

-- view as (read-only transaction) last
set local transaction_read_only = on;
select pg_temp.expect('view_as save_form refused',left(pg_temp.rs(pg_temp.sfm('admin','T1',jsonb_build_object('kind','create','name_fa','RO','name_en','RO'))),5),'25006');
select pg_temp.expect('view_as read ok',pg_temp.rf('u_form','fm1')->>'version','4');
rollback;
