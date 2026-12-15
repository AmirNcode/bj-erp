-- ERP Province / City field types and Settings > Cities (FR-104) Task 1.
-- Run ONLY in a disposable database clone (every migration up to 20261214120002 applied), as supabase_admin.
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
-- Runs p_sql as p_key: the result as jsonb, or the error detail ({"reason":..}) or {"error": "<sqlstate> <message>"}.
create function pg_temp.rd(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare d text; v_out jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql into v_out;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v_out:=case when d like '{%' then (d::jsonb)||jsonb_build_object('error',sqlstate) else jsonb_build_object('error',sqlstate||' '||sqlerrm) end;
  end;
  execute 'reset role'; return v_out;
end; $$;
-- like rd for a call that returns void: {"ok":true} or the error detail
create function pg_temp.runr(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare d text; v_out jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql; v_out:='{"ok": true}'::jsonb;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v_out:=case when d like '{%' then (d::jsonb)||jsonb_build_object('error',sqlstate) else jsonb_build_object('error',sqlstate||' '||sqlerrm) end;
  end;
  execute 'reset role'; return v_out;
end; $$;
-- 'ok' for a result, else the reason or the error text
create function pg_temp.rr(p_d jsonb) returns text language sql as $$
  select case when p_d ? 'error' then coalesce(p_d->>'reason',p_d->>'error') else 'ok' end;
$$;
create function pg_temp.expect(p_label text,p_actual jsonb,p_expected text) returns void language sql as $$
  select pg_temp.expect(p_label,p_actual::text,p_expected);
$$;
create function pg_temp.mkf(p_key text,p_table text,p_type text,p_name text,p_cfg jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
    jsonb_build_object('table_id',pg_temp.fx(p_table),'type',p_type,'name_fa',p_name,'name_en',p_name,'config',p_cfg)::text))->>'id')::uuid);
end; $$;
-- save_field as admin: error reason or 'ok'
create function pg_temp.sf(p_table text,p_json jsonb) returns text language sql as $$
  select pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',
    (jsonb_build_object('table_id',pg_temp.fx(p_table))||p_json)::text)));
$$;
create function pg_temp.city(p_key text,p_prov text,p_fa text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.rd('admin',format('select public.app_erp_save_city(%L::jsonb)',
    jsonb_build_object('province_code',p_prov,'name_fa',p_fa,'name_en',p_fa||' EN')::text))->>'id')::uuid);
end; $$;
-- create_row as p_user; cells given as json with {key} -> fixture id for KEYS only via jsonb_object
create function pg_temp.cr(p_user text,p_table text,p_cells jsonb) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select public.app_erp_create_row(%L,null,%L::jsonb)',pg_temp.fx(p_table),p_cells::text));
$$;
create function pg_temp.mk(p_key text,p_table text,p_cells jsonb) returns void language plpgsql as $$
declare d jsonb;
begin
  d:=pg_temp.cr('admin',p_table,p_cells);
  if not (d ? 'id') then raise exception 'mk % failed: %',p_key,d; end if;
  insert into sl_fx values(p_key,(d->>'id')::uuid);
end; $$;
create function pg_temp.sr(p_row text,p_cells jsonb) returns jsonb language sql as $$
  select pg_temp.rd('admin',format('select public.app_erp_save_row(%L,%s,1000000,%L::jsonb)',pg_temp.fx(p_row),
    (select version from public.erp_rows where id=pg_temp.fx(p_row)),p_cells::text));
$$;
create function pg_temp.sr_old(p_row text,p_base int,p_cells jsonb) returns jsonb language sql as $$
  select pg_temp.rd('admin',format('select public.app_erp_save_row(%L,%s,1000000,%L::jsonb)',pg_temp.fx(p_row),p_base,p_cells::text));
$$;
create function pg_temp.cell(p_row text,p_field text) returns text language sql as $$
  select cells->>pg_temp.fx(p_field)::text from public.erp_rows where id=pg_temp.fx(p_row);
$$;
create function pg_temp.k(p_field text) returns text language sql as $$ select pg_temp.fx(p_field)::text $$;
create function pg_temp.nchg(p_row text,p_field text) returns text language sql as $$
  select count(*)::text from public.erp_changes where row_id=pg_temp.fx(p_row) and field_id=pg_temp.fx(p_field);
$$;

-- ---------------------------------------------------------------- fixture
do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP places fixture');
  insert into sl_fx values('company',v_c);
  -- a company that never had its lists seeded (the insert trigger seeds new ones)
  delete from public.sales_cities where company_id=v_c;
  delete from public.sales_contractor_categories where company_id=v_c;
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','EP');
  for who in select * from (values ('admin','9990902001'),('u_edit','9990902002'),('s_set','9990902003'),('s_none','9990902004')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.roles(company_id,kind,name) values(v_c,'custom','PlacesEdit') returning id into v_role;
  insert into sl_fx values('r_edit',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_edit'),v_role);
  insert into public.roles(company_id,kind,name) values(v_c,'custom','PlacesSales') returning id into v_role;
  insert into public.role_permissions values(v_role,'sales','edit'),(v_role,'sales_settings','edit');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('s_set'),v_role);
end $$;

insert into sl_fx select 'M1',(pg_temp.rd('admin',$q$select public.app_erp_save_module('{"name_fa":"PL M1","name_en":"PL M1 EN"}')$q$)->>'id')::uuid;
insert into sl_fx select 'T1',(pg_temp.rd('admin',format('select public.app_erp_save_table(%L::jsonb)',
  jsonb_build_object('module_id',pg_temp.fx('M1'),'name_fa','Sites','name_en','Sites EN')::text))->>'id')::uuid;
select pg_temp.runr('admin',format('select public.app_erp_set_access(%L,%L::jsonb)',pg_temp.fx('T1'),
  format('[{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_edit'))));

-- ---------------------------------------------------------------- bootstrap, seeding
select pg_temp.assert('no places before a Province / City field',
  pg_temp.rd('admin','select public.app_erp_bootstrap()')->'places' = 'null'::jsonb);
select pg_temp.assert('company has no city list yet',not exists (select 1 from public.sales_cities where company_id=pg_temp.fx('company')));
select pg_temp.mkf('f_prov','T1','province','Province','{}');
select pg_temp.assert('creating a Province field seeds the city list',
  (select count(*) from public.sales_cities where company_id=pg_temp.fx('company'))>100);
select pg_temp.assert('places = 31 provinces + the company cities',
  (select jsonb_array_length(p->'provinces')=31 and jsonb_array_length(p->'cities')=(select count(*) from public.sales_cities where company_id=pg_temp.fx('company'))
     from (select pg_temp.rd('admin','select public.app_erp_bootstrap()')->'places' p) x));

-- ---------------------------------------------------------------- city field config
select pg_temp.expect('city: needs a province field',pg_temp.sf('T1',jsonb_build_object('type','city','name_fa','City','name_en','City','config','{}'::jsonb)),'bad_value');
select pg_temp.expect('city: a made-up province field id',
  pg_temp.sf('T1',jsonb_build_object('type','city','name_fa','City','name_en','City','config',jsonb_build_object('province_field_id',gen_random_uuid()))),'bad_value');
select pg_temp.mkf('f_city','T1','city','City',jsonb_build_object('province_field_id',pg_temp.fx('f_prov')));
select pg_temp.expect('province field config is empty',(select config::text from public.erp_fields where id=pg_temp.fx('f_prov')),'{}');
select pg_temp.assert('city config keeps its province',(select config->>'province_field_id' from public.erp_fields where id=pg_temp.fx('f_city'))=pg_temp.fx('f_prov')::text);

-- cities made through Settings
select pg_temp.city('c_a1','AE','شهر الف');
select pg_temp.city('c_a2','AE','شهر ب');
select pg_temp.city('c_e1','ES','شهر ج');

-- ---------------------------------------------------------------- row create
select pg_temp.expect('row: province + its city',pg_temp.rr(pg_temp.cr('admin','T1',jsonb_build_object(pg_temp.k('f_prov'),'AE',pg_temp.k('f_city'),pg_temp.fx('c_a1')))),'ok');
select pg_temp.expect('row: city of another province',pg_temp.cr('admin','T1',jsonb_build_object(pg_temp.k('f_prov'),'AE',pg_temp.k('f_city'),pg_temp.fx('c_e1')))->>'reason','bad_city');
select pg_temp.expect('row: city without province',pg_temp.cr('admin','T1',jsonb_build_object(pg_temp.k('f_city'),pg_temp.fx('c_a1')))->>'reason','city_needs_province');
select pg_temp.expect('row: unknown province code',pg_temp.cr('admin','T1',jsonb_build_object(pg_temp.k('f_prov'),'ZZ'))->>'reason','bad_option');
select pg_temp.expect('row: a number is not a province',pg_temp.cr('admin','T1',jsonb_build_object(pg_temp.k('f_prov'),5))->>'reason','bad_value');
select pg_temp.expect('row: made-up city id',pg_temp.cr('admin','T1',jsonb_build_object(pg_temp.k('f_prov'),'AE',pg_temp.k('f_city'),gen_random_uuid()))->>'reason','bad_city');
select pg_temp.expect('row: not a uuid',pg_temp.cr('admin','T1',jsonb_build_object(pg_temp.k('f_prov'),'AE',pg_temp.k('f_city'),'abc'))->>'reason','bad_city');
select pg_temp.mk('r1','T1',jsonb_build_object(pg_temp.k('f_prov'),'AE',pg_temp.k('f_city'),pg_temp.fx('c_a1')));
select pg_temp.mk('r2','T1',jsonb_build_object(pg_temp.k('f_prov'),'ES',pg_temp.k('f_city'),pg_temp.fx('c_e1')));
select pg_temp.mk('r3','T1',jsonb_build_object(pg_temp.k('f_prov'),'AE'));

-- ---------------------------------------------------------------- row save: automatic clear
select pg_temp.expect('save: the city alone, wrong province',pg_temp.sr('r3',jsonb_build_object(pg_temp.k('f_city'),pg_temp.fx('c_e1')))->>'reason','bad_city');
select pg_temp.expect('save: the city alone, right province',pg_temp.rr(pg_temp.sr('r3',jsonb_build_object(pg_temp.k('f_city'),pg_temp.fx('c_a2')))),'ok');
select pg_temp.expect('save: province unchanged keeps the city',pg_temp.cell('r3','f_city'),pg_temp.fx('c_a2')::text);
select pg_temp.expect('save: same province sent again, city kept',pg_temp.rr(pg_temp.sr('r3',jsonb_build_object(pg_temp.k('f_prov'),'AE'))),'ok');
select pg_temp.expect('save: ... still there',pg_temp.cell('r3','f_city'),pg_temp.fx('c_a2')::text);
-- r1 holds AE + c_a1; change the province only
select pg_temp.expect('clear: province changed alone',pg_temp.rr(pg_temp.sr('r1',jsonb_build_object(pg_temp.k('f_prov'),'ES'))),'ok');
select pg_temp.assert('clear: the city cell is gone',pg_temp.cell('r1','f_city') is null);
select pg_temp.expect('clear: logged once, as its own entry',pg_temp.nchg('r1','f_city'),'1');
select pg_temp.assert('clear: the entry holds old city -> null',
  exists (select 1 from public.erp_changes where row_id=pg_temp.fx('r1') and field_id=pg_temp.fx('f_city') and op='update'
            and old=to_jsonb(pg_temp.fx('c_a1')::text) and new is null));
select pg_temp.expect('clear: the province change is logged too',pg_temp.nchg('r1','f_prov'),'1');
-- province and city in one save
select pg_temp.expect('both: new province with a city of it',pg_temp.rr(pg_temp.sr('r1',jsonb_build_object(pg_temp.k('f_prov'),'AE',pg_temp.k('f_city'),pg_temp.fx('c_a2')))),'ok');
select pg_temp.expect('both: the sent city is kept',pg_temp.cell('r1','f_city'),pg_temp.fx('c_a2')::text);
select pg_temp.expect('both: new province with a city of the old one',
  pg_temp.sr('r1',jsonb_build_object(pg_temp.k('f_prov'),'ES',pg_temp.k('f_city'),pg_temp.fx('c_a2')))->>'reason','bad_city');
select pg_temp.assert('both: refused save changed nothing',pg_temp.cell('r1','f_prov')='AE' and pg_temp.cell('r1','f_city')=pg_temp.fx('c_a2')::text);
-- province removed: city clears; a city sent with no province is refused
select pg_temp.expect('province removed with its city',pg_temp.rr(pg_temp.sr('r1',jsonb_build_object(pg_temp.k('f_prov'),null))),'ok');
select pg_temp.assert('province removed: city gone',pg_temp.cell('r1','f_prov') is null and pg_temp.cell('r1','f_city') is null);
select pg_temp.expect('city with the province removed',pg_temp.sr('r1',jsonb_build_object(pg_temp.k('f_city'),pg_temp.fx('c_a1')))->>'reason','city_needs_province');
-- conflict: someone else changed the city after the base version; the automatic clear raises none
select pg_temp.mk('r4','T1',jsonb_build_object(pg_temp.k('f_prov'),'AE',pg_temp.k('f_city'),pg_temp.fx('c_a1')));
select pg_temp.expect('conflict: base version',(select version::text from public.erp_rows where id=pg_temp.fx('r4')),'1');
select pg_temp.expect('conflict: someone changes the city',pg_temp.rr(pg_temp.sr('r4',jsonb_build_object(pg_temp.k('f_city'),pg_temp.fx('c_a2')))),'ok');
select pg_temp.expect('conflict: a province change from the old base is not a conflict',
  pg_temp.rr(pg_temp.sr_old('r4',1,jsonb_build_object(pg_temp.k('f_prov'),'ES'))),'ok');
select pg_temp.assert('conflict: the changed city was cleared',pg_temp.cell('r4','f_city') is null and pg_temp.cell('r4','f_prov')='ES');
select pg_temp.assert('conflict: history keeps the other person''s city',
  exists (select 1 from public.erp_changes where row_id=pg_temp.fx('r4') and field_id=pg_temp.fx('f_city')
            and old=to_jsonb(pg_temp.fx('c_a2')::text) and new is null));

-- ---------------------------------------------------------------- hidden city
select pg_temp.expect('settings: hide c_a2',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_save_city(%L::jsonb)',
  jsonb_build_object('id',pg_temp.fx('c_a2'),'name_fa','شهر ب','name_en','شهر ب EN','active',false)::text))),'ok');
select pg_temp.expect('hidden city is refused on a new cell',pg_temp.cr('admin','T1',jsonb_build_object(pg_temp.k('f_prov'),'AE',pg_temp.k('f_city'),pg_temp.fx('c_a2')))->>'reason','bad_city');
select pg_temp.expect('hidden city kept where it already is (r3)',pg_temp.rr(pg_temp.sr('r3',jsonb_build_object(pg_temp.k('f_city'),pg_temp.fx('c_a2')))),'ok');
select pg_temp.assert('places still lists the hidden city, inactive',
  exists (select 1 from jsonb_array_elements(pg_temp.rd('admin','select public.app_erp_places()')->'cities') c
           where c->>'id'=pg_temp.fx('c_a2')::text and (c->>'active')::boolean=false));

-- ---------------------------------------------------------------- field rules
select pg_temp.expect('province field cannot be retired while a city follows',
  pg_temp.runr('admin',format('select public.app_erp_retire_field(%L,false)',pg_temp.fx('f_prov')))->>'reason','in_use');
select pg_temp.expect('province field cannot change type while a city follows',
  pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,false)',pg_temp.fx('f_prov'),'text'))->>'reason','in_use');
select pg_temp.mkf('f_prov2','T1','province','Province two','{}');
select pg_temp.expect('city: switching province while a row holds a city',
  pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_city'),'config',jsonb_build_object('province_field_id',pg_temp.fx('f_prov2')))),'province_locked');
select pg_temp.expect('city: the same province is fine',
  pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_city'),'name_en','City renamed','name_fa','City renamed','config',jsonb_build_object('province_field_id',pg_temp.fx('f_prov')))),'ok');
select pg_temp.expect('city: a rename without config keeps its province',
  pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_city'),'name_en','City')),'ok');
select pg_temp.assert('city: province kept',(select config->>'province_field_id' from public.erp_fields where id=pg_temp.fx('f_city'))=pg_temp.fx('f_prov')::text);
-- a second pair, no rows: the province may be switched
select pg_temp.mkf('f_city2','T1','city','City two',jsonb_build_object('province_field_id',pg_temp.fx('f_prov')));
select pg_temp.expect('city two: switch province, no row holds a city',
  pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_city2'),'config',jsonb_build_object('province_field_id',pg_temp.fx('f_prov2')))),'ok');
-- retire / restore
select pg_temp.expect('retire city two',pg_temp.rr(pg_temp.runr('admin',format('select public.app_erp_retire_field(%L,false)',pg_temp.fx('f_city2')))),'ok');
select pg_temp.expect('retire the province it follows (no active city follows it now)',
  pg_temp.rr(pg_temp.runr('admin',format('select public.app_erp_retire_field(%L,false)',pg_temp.fx('f_prov2')))),'ok');
select pg_temp.expect('restore city two: its province is retired',
  pg_temp.runr('admin',format('select public.app_erp_retire_field(%L,true)',pg_temp.fx('f_city2')))->>'reason','retired');
select pg_temp.expect('restore the province',pg_temp.rr(pg_temp.runr('admin',format('select public.app_erp_retire_field(%L,true)',pg_temp.fx('f_prov2')))),'ok');
select pg_temp.expect('restore city two: now fine',pg_temp.rr(pg_temp.runr('admin',format('select public.app_erp_retire_field(%L,true)',pg_temp.fx('f_city2')))),'ok');
-- no defaults, no conversion into the types, no primary
select pg_temp.expect('no default on a province',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_prov'),'config',jsonb_build_object('default','AE'))),'ok');
select pg_temp.assert('... it is not stored',(select config='{}'::jsonb from public.erp_fields where id=pg_temp.fx('f_prov')));
select pg_temp.mkf('f_txt','T1','text','Plain text','{}');
select pg_temp.expect('change type into province is unsupported',
  pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,false)',pg_temp.fx('f_txt'),'province'))->>'reason','type_unsupported');
select pg_temp.expect('change type into city is unsupported',
  pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,false)',pg_temp.fx('f_txt'),'city'))->>'reason','type_unsupported');
select pg_temp.expect('a province cannot be primary',
  pg_temp.runr('admin',format('select public.app_erp_set_primary(%L,%L)',pg_temp.fx('T1'),pg_temp.fx('f_prov')))->>'reason','primary_type');

-- ---------------------------------------------------------------- filter, sort, search
create function pg_temp.rows(p_query jsonb) returns text language sql as $$
  select coalesce(string_agg(coalesce(f.k,'?'),',' order by coalesce(f.k,'?')),'')
    from jsonb_array_elements(pg_temp.rd('admin',format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx('T1'),p_query::text))->'rows') e
    left join sl_fx f on f.id=(e->>'id')::uuid where f.k in ('r1','r2','r3','r4');
$$;
-- r1: none / none, r2: ES + c_e1, r3: AE + c_a2 (hidden), r4: ES
select pg_temp.expect('filter: province any of ES',pg_temp.rows(jsonb_build_object('filter',jsonb_build_object('mode','and','conds',
  jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_prov'),'op','any_of','value',jsonb_build_array('ES')))))),'r2,r4');
select pg_temp.expect('filter: province none of ES',pg_temp.rows(jsonb_build_object('filter',jsonb_build_object('mode','and','conds',
  jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_prov'),'op','none_of','value',jsonb_build_array('ES')))))),'r1,r3');
select pg_temp.expect('filter: city not empty',pg_temp.rows(jsonb_build_object('filter',jsonb_build_object('mode','and','conds',
  jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_city'),'op','not_empty'))))),'r2,r3');
select pg_temp.expect('filter: city any of c_a2',pg_temp.rows(jsonb_build_object('filter',jsonb_build_object('mode','and','conds',
  jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_city'),'op','any_of','value',jsonb_build_array(pg_temp.fx('c_a2'))))))),'r3');
select pg_temp.expect('filter: city is not offered "contains"',pg_temp.rd('admin',format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx('T1'),
  jsonb_build_object('filter',jsonb_build_object('mode','and','conds',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_city'),'op','contains','value','x'))))::text))->>'reason','bad_query');
select pg_temp.expect('sort by city runs',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx('T1'),
  jsonb_build_object('sort',jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_city'),'dir','asc'),jsonb_build_object('field',pg_temp.fx('f_prov'),'dir','desc')))::text))),'ok');
select pg_temp.expect('search: English province name',pg_temp.rows(jsonb_build_object('search','isfahan')),'r2,r4');
select pg_temp.expect('search: Farsi city name',pg_temp.rows(jsonb_build_object('search','شهر ج')),'r2');
select pg_temp.expect('search: English city name',pg_temp.rows(jsonb_build_object('search','شهر ب en')),'r3');

-- ---------------------------------------------------------------- change type to text
select pg_temp.mk('r5','T1',jsonb_build_object(pg_temp.k('f_prov'),'ES',pg_temp.k('f_city'),pg_temp.fx('c_e1')));
select pg_temp.mkf('f_p3','T1','province','Prov three','{}');
select pg_temp.mkf('f_c3','T1','city','City three',jsonb_build_object('province_field_id',pg_temp.fx('f_p3')));
select pg_temp.expect('rows for the conversion',pg_temp.rr(pg_temp.sr('r5',jsonb_build_object(pg_temp.k('f_p3'),'AE',pg_temp.k('f_c3'),pg_temp.fx('c_a1')))),'ok');
select pg_temp.expect('city -> text',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,false)',pg_temp.fx('f_c3'),'text'))),'ok');
select pg_temp.expect('city text = the Farsi name',pg_temp.cell('r5','f_c3'),'شهر الف');
select pg_temp.expect('province -> text (no city follows now)',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,false)',pg_temp.fx('f_p3'),'text'))),'ok');
select pg_temp.expect('province text = the Farsi name',pg_temp.cell('r5','f_p3'),(select name_fa from public.iran_provinces where code='AE'));

-- ---------------------------------------------------------------- forms
select pg_temp.expect('create form: city without its province',
  pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','create','name_fa','F1','name_en','F1',
    'items',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_city'),'required',false)))::text))->>'reason','form_needs_province');
select pg_temp.expect('create form: the error names the province',
  pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','create','name_fa','F1','name_en','F1',
    'items',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_city'),'required',false)))::text))->'names','["Province"]');
select pg_temp.expect('create form: city + province',
  pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','create','name_fa','F2','name_en','F2',
    'items',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_prov'),'required',false),
                              jsonb_build_object('t','field','field_id',pg_temp.fx('f_city'),'required',false)))::text))),'ok');
select pg_temp.expect('update form: city alone is fine',
  pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','update','name_fa','F3','name_en','F3',
    'items',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_city'),'required',false)))::text))),'ok');
select pg_temp.expect('update form: province without its city',
  pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','update','name_fa','F4','name_en','F4',
    'items',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_prov'),'required',false)))::text))->>'reason','form_needs_city');
select pg_temp.expect('update form: the error names the missing city',
  pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','update','name_fa','F4','name_en','F4',
    'items',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_prov'),'required',false)))::text))->'names','["City renamed"]');
select pg_temp.expect('update form: province + city',
  pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','update','name_fa','F5','name_en','F5',
    'items',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_prov'),'required',false),
                              jsonb_build_object('t','field','field_id',pg_temp.fx('f_city'),'required',false)))::text))),'ok');

-- ---------------------------------------------------------------- app_erp_places / app_erp_save_city: who may call
select pg_temp.expect('places: builder',pg_temp.rr(pg_temp.rd('admin','select public.app_erp_places()')),'ok');
select pg_temp.expect('places: an ERP reader is refused',pg_temp.rd('u_edit','select public.app_erp_places()')->>'error','42501 erp: forbidden');
select pg_temp.expect('save_city: an ERP reader is refused',pg_temp.rd('u_edit',$q$select public.app_erp_save_city('{"province_code":"AE","name_fa":"x"}')$q$)->>'error','42501 erp: forbidden');
select pg_temp.expect('save_city: Sales settings holder is refused (not a builder)',
  pg_temp.rd('s_set',$q$select public.app_erp_save_city('{"province_code":"AE","name_fa":"x"}')$q$)->>'error','42501 erp: forbidden');
select pg_temp.expect('places: Sales holder is refused',pg_temp.rd('s_set','select public.app_erp_places()')->>'error','42501 erp: forbidden');
select pg_temp.expect('places: anon cannot execute',has_function_privilege('anon','public.app_erp_places()','execute')::text,'false');
select pg_temp.expect('save_city: anon cannot execute',has_function_privilege('anon','public.app_erp_save_city(jsonb)','execute')::text,'false');
select pg_temp.expect('helper is private',has_function_privilege('authenticated','private.sales_city_save(uuid,jsonb)','execute')::text,'false');
-- builder: rules
select pg_temp.expect('save_city: blank name',pg_temp.rd('admin',$q$select public.app_erp_save_city('{"province_code":"AE","name_fa":"  "}')$q$)->>'reason','name_required');
select pg_temp.expect('save_city: 81 characters',pg_temp.rd('admin',format('select public.app_erp_save_city(%L::jsonb)',
  jsonb_build_object('province_code','AE','name_fa',repeat('ب',81))::text))->>'reason','too_long');
select pg_temp.expect('save_city: 80 characters are fine',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_save_city(%L::jsonb)',
  jsonb_build_object('province_code','AE','name_fa',repeat('پ',80))::text))),'ok');
select pg_temp.expect('save_city: the same name in the province',pg_temp.rd('admin',format('select public.app_erp_save_city(%L::jsonb)',
  jsonb_build_object('province_code','AE','name_fa','شهر الف')::text))->>'reason','city_exists');
select pg_temp.expect('save_city: the same name in another province is fine',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_save_city(%L::jsonb)',
  jsonb_build_object('province_code','ES','name_fa','شهر الف')::text))),'ok');
select pg_temp.expect('save_city: bad province',pg_temp.rd('admin',$q$select public.app_erp_save_city('{"province_code":"ZZ","name_fa":"x"}')$q$)->>'reason','bad_value');
select pg_temp.expect('save_city: unknown id',pg_temp.rd('admin',format('select public.app_erp_save_city(%L::jsonb)',
  jsonb_build_object('id',gen_random_uuid(),'name_fa','x')::text))->>'error','P0002 erp: not found');
select pg_temp.expect('save_city: result shape',(select string_agg(k,',' order by k) from jsonb_object_keys(pg_temp.rd('admin',format('select public.app_erp_save_city(%L::jsonb)',
  jsonb_build_object('province_code','AE','name_fa','شکل')::text))) k),'active,id,name_en,name_fa,province_code');
select pg_temp.expect('save_city: rename',pg_temp.rd('admin',format('select public.app_erp_save_city(%L::jsonb)',
  jsonb_build_object('id',pg_temp.fx('c_a1'),'name_fa','شهر الف نو','name_en','Alef')::text))->>'name_fa','شهر الف نو');
select pg_temp.assert('save_city: the audit row is written (one path with Sales)',
  exists (select 1 from public.sales_audit where entity='settings' and action='city' and entity_id=pg_temp.fx('c_a1')
            and body->>'name'='شهر الف نو'));
select pg_temp.expect('save_city: Sales sees the rename',(select name_fa from public.sales_cities where id=pg_temp.fx('c_a1')),'شهر الف نو');

-- ---------------------------------------------------------------- old Sales path is unchanged
select pg_temp.expect('sales: settings holder renames',pg_temp.rr(pg_temp.rd('s_set',format('select public.app_sales_save_city(%L::jsonb)',
  jsonb_build_object('id',pg_temp.fx('c_e1'),'name_fa','شهر ج نو','name_en','Jim')::text))),'ok');
select pg_temp.expect('sales: settings holder adds',pg_temp.rr(pg_temp.rd('s_set',format('select public.app_sales_save_city(%L::jsonb)',
  jsonb_build_object('province_code','ES','name_fa','شهر تازه')::text))),'ok');
select pg_temp.expect('sales: duplicate answers as before',pg_temp.rd('s_set',format('select public.app_sales_save_city(%L::jsonb)',
  jsonb_build_object('province_code','ES','name_fa','شهر تازه')::text))->>'error','23505 sales: duplicate name');
select pg_temp.expect('sales: no permission',pg_temp.rd('s_none',format('select public.app_sales_save_city(%L::jsonb)',
  jsonb_build_object('province_code','ES','name_fa','هیچ')::text))->>'error','42501 sales: not allowed');
select pg_temp.expect('sales: bad id',pg_temp.rd('s_set',$q$select public.app_sales_save_city('{"id":"nope","name_fa":"x"}')$q$)->>'error','22023 sales: invalid input');
select pg_temp.expect('sales: unknown id',pg_temp.rd('s_set',format('select public.app_sales_save_city(%L::jsonb)',
  jsonb_build_object('id',gen_random_uuid(),'name_fa','x')::text))->>'error','P0002 sales: not found');
select pg_temp.expect('sales: result still has the whole row',(select string_agg(k,',' order by k) from jsonb_object_keys(pg_temp.rd('s_set',format('select public.app_sales_save_city(%L::jsonb)',
  jsonb_build_object('province_code','ES','name_fa','شهر چهارم')::text))) k),'active,created_at,id,name_en,name_fa,province_code');

rollback;
