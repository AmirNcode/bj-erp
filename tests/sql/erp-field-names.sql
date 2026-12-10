-- ERP: English names required, Farsi optional (fields, tables, forms, modules). Migration 20261209100002.
-- Run ONLY in a disposable database clone (every ERP migration applied), as supabase_admin.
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
create function pg_temp.rs(p_d jsonb) returns text language sql as $$
  select coalesce(p_d->>'reason',p_d->>'error',case when p_d->>'ok'='true' then 'ok' end);
$$;
create function pg_temp.save(p_fn text,p_json jsonb) returns jsonb language sql as $$
  select pg_temp.det('admin',format('select public.%I(%L::jsonb)',p_fn,p_json::text));
$$;
create function pg_temp.try_sql(p_sql text) returns text language plpgsql as $$
begin execute p_sql; return 'ok'; exception when others then return sqlstate; end; $$;
create function pg_temp.mk(p_key text,p_fn text,p_json jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.as_json('admin',format('select public.%I(%L::jsonb)',p_fn,p_json::text))->>'id')::uuid);
end; $$;

do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid();
begin
  insert into public.companies(id,name) values(v_c,'ERP field names fixture');
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','EN');
  insert into sl_fx values('company',v_c);
  insert into sl_fx values('admin',gen_random_uuid());
  insert into auth.users(id,email) values(pg_temp.fx('admin'),'9990601001@erp-fixture.invalid');
  insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
    values(pg_temp.fx('admin'),v_c,v_d,'9990601001','9990601001','Fixture admin',false,true);
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'employee'),(pg_temp.fx('admin'),'admin');
end $$;

-- ---- columns: English NOT NULL, Farsi nullable on all four tables
select pg_temp.expect('schema: '||t||'.name_en not null',
  (select is_nullable from information_schema.columns where table_schema='public' and table_name=t and column_name='name_en'),'NO')
  from unnest(array['erp_fields','erp_tables','erp_forms','erp_modules']) t;
select pg_temp.expect('schema: '||t||'.name_fa nullable',
  (select is_nullable from information_schema.columns where table_schema='public' and table_name=t and column_name='name_fa'),'YES')
  from unnest(array['erp_fields','erp_tables','erp_forms','erp_modules']) t;

-- ---- name_en_required: all four save functions
select pg_temp.expect('name_en_required: module',pg_temp.rs(pg_temp.save('app_erp_save_module','{"name_fa":"فقط فارسی"}')),'name_required');
select pg_temp.expect('name_en_required: module blank en',pg_temp.rs(pg_temp.save('app_erp_save_module','{"name_fa":"x","name_en":"  "}')),'name_required');
select pg_temp.mk('M','app_erp_save_module','{"name_en":"Only English"}');
select pg_temp.expect('name_fa_optional: module',(select coalesce(name_fa,'-') from public.erp_modules where id=pg_temp.fx('M')),'-');
select pg_temp.expect('name_en_required: table',pg_temp.rs(pg_temp.save('app_erp_save_table',
  jsonb_build_object('module_id',pg_temp.fx('M'),'name_fa','فقط فارسی'))),'name_required');
select pg_temp.mk('T','app_erp_save_table',jsonb_build_object('module_id',pg_temp.fx('M'),'name_en','Leads'));
select pg_temp.expect('name_fa_optional: table',(select coalesce(name_fa,'-') from public.erp_tables where id=pg_temp.fx('T')),'-');
select pg_temp.expect('name_en_required: field',pg_temp.rs(pg_temp.save('app_erp_save_field',
  jsonb_build_object('table_id',pg_temp.fx('T'),'type','text','name_fa','فقط فارسی'))),'name_required');
select pg_temp.mk('F1','app_erp_save_field',jsonb_build_object('table_id',pg_temp.fx('T'),'type','text','name_en','Phone note'));
select pg_temp.expect('name_fa_optional: field',(select coalesce(name_fa,'-') from public.erp_fields where id=pg_temp.fx('F1')),'-');
select pg_temp.expect('name_en_required: form',pg_temp.rs(pg_temp.save('app_erp_save_form',
  jsonb_build_object('table_id',pg_temp.fx('T'),'kind','create','name_fa','فقط فارسی'))),'name_required');
select pg_temp.mk('FM','app_erp_save_form',jsonb_build_object('table_id',pg_temp.fx('T'),'kind','create','name_en','New lead'));
select pg_temp.expect('name_fa_optional: form',(select coalesce(name_fa,'-') from public.erp_forms where id=pg_temp.fx('FM')),'-');

-- ---- editing: clearing English is refused, clearing Farsi is allowed, absent keys keep the stored name
select pg_temp.expect('name_en_required: edit clears en',pg_temp.rs(pg_temp.save('app_erp_save_field',
  jsonb_build_object('table_id',pg_temp.fx('T'),'id',pg_temp.fx('F1'),'name_en',''))),'name_required');
select pg_temp.expect('name_fa_optional: edit sets fa',pg_temp.rs(pg_temp.save('app_erp_save_field',
  jsonb_build_object('table_id',pg_temp.fx('T'),'id',pg_temp.fx('F1'),'name_fa','یادداشت'))),'ok');
select pg_temp.expect('edit keeps en',(select name_en from public.erp_fields where id=pg_temp.fx('F1')),'Phone note');
select pg_temp.expect('name_fa_optional: edit clears fa',pg_temp.rs(pg_temp.save('app_erp_save_field',
  jsonb_build_object('table_id',pg_temp.fx('T'),'id',pg_temp.fx('F1'),'name_fa',''))),'ok');
select pg_temp.expect('edit cleared fa is null',(select coalesce(name_fa,'-') from public.erp_fields where id=pg_temp.fx('F1')),'-');

-- ---- clash_on_en: two fields without Farsi clash on English only; a missing Farsi never clashes with another missing Farsi
select pg_temp.expect('clash_on_en: same English',pg_temp.rs(pg_temp.save('app_erp_save_field',
  jsonb_build_object('table_id',pg_temp.fx('T'),'type','text','name_en','phone  NOTE'))),'name_taken');
select pg_temp.expect('clash_on_en: other English, both without Farsi',pg_temp.rs(pg_temp.save('app_erp_save_field',
  jsonb_build_object('table_id',pg_temp.fx('T'),'type','text','name_en','Second note'))),'ok');
select pg_temp.expect('clash_on_en: Farsi equal to other English',pg_temp.rs(pg_temp.save('app_erp_save_field',
  jsonb_build_object('table_id',pg_temp.fx('T'),'type','text','name_fa','Phone note','name_en','Third note'))),'name_taken');
select pg_temp.expect('clash_on_en: form',pg_temp.rs(pg_temp.save('app_erp_save_form',
  jsonb_build_object('table_id',pg_temp.fx('T'),'kind','create','name_en','new LEAD'))),'name_taken');

-- ---- reverse link name copies the table's English name when the table has no Farsi name
select pg_temp.mk('T2','app_erp_save_table',jsonb_build_object('module_id',pg_temp.fx('M'),'name_en','Accounts'));
select pg_temp.mk('LK','app_erp_save_field',jsonb_build_object('table_id',pg_temp.fx('T2'),'type','link','name_en','Leads link',
  'config',jsonb_build_object('target_table_id',pg_temp.fx('T'),'multiple',true)));
select pg_temp.expect('reverse link: en from table, fa null',
  (select f.name_en||'/'||coalesce(f.name_fa,'-') from public.erp_fields f where f.table_id=pg_temp.fx('T') and f.type='link'),'Accounts/-');
select pg_temp.expect('reverse link: second link gets a numbered name',pg_temp.rs(pg_temp.save('app_erp_save_field',
  jsonb_build_object('table_id',pg_temp.fx('T2'),'type','link','name_en','Leads link 2',
    'config',jsonb_build_object('target_table_id',pg_temp.fx('T'),'multiple',true)))),'ok');
select pg_temp.expect('reverse link: numbered en',
  (select string_agg(f.name_en,',' order by f.name_en) from public.erp_fields f where f.table_id=pg_temp.fx('T') and f.type='link'),'Accounts,Accounts 2');
select pg_temp.expect('reverse link: numbered fa stays null',
  (select count(*)::text from public.erp_fields f where f.table_id=pg_temp.fx('T') and f.type='link' and f.name_fa is null),'2');

-- ---- backfill: a direct insert without English is refused by the column itself
select pg_temp.expect('backfill_en_from_fa: insert without name_en refused',
  (select case when pg_temp.try_sql(format('insert into public.erp_fields(id,company_id,table_id,type,name_fa,config,position) values (gen_random_uuid(),%L,%L,''text'',''x'',''{}'',99)',
     pg_temp.fx('company'),pg_temp.fx('T')))  like '23502%' then 'refused' else 'accepted' end),'refused');

rollback;
