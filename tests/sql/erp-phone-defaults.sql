-- ERP phone format / search and default values (FR-104) Task 1.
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

-- the shared phone cases (tests/fixtures/erp-phone-cases.json, copied verbatim; a unit test keeps the two equal)
create temp table ph_cases as select e->>'in' as inp, e->>'out' as outp, e->>'key' as k from jsonb_array_elements($fx$
[
  {
    "in": "09123456789",
    "out": "0912-345-6789",
    "key": "09123456789"
  },
  {
    "in": "0912 345 6789",
    "out": "0912-345-6789",
    "key": "09123456789"
  },
  {
    "in": "۰۹۱۲۳۴۵۶۷۸۹",
    "out": "0912-345-6789",
    "key": "09123456789"
  },
  {
    "in": "02188776655",
    "out": "021-8877-6655",
    "key": "02188776655"
  },
  {
    "in": "(021) 88776655",
    "out": "021-8877-6655",
    "key": "02188776655"
  },
  {
    "in": "1234567890",
    "out": "123-456-7890",
    "key": "1234567890"
  },
  {
    "in": "+989123456789",
    "out": "+98-912-345-6789",
    "key": "09123456789"
  },
  {
    "in": "00989123456789",
    "out": "+98-912-345-6789",
    "key": "09123456789"
  },
  {
    "in": "+982188776655",
    "out": "+98-21-8877-6655",
    "key": "02188776655"
  },
  {
    "in": "0912-345-6789",
    "out": "0912-345-6789",
    "key": "09123456789"
  },
  {
    "in": "+98-912-345-6789",
    "out": "+98-912-345-6789",
    "key": "09123456789"
  },
  {
    "in": "+98-21-8877-6655",
    "out": "+98-21-8877-6655",
    "key": "02188776655"
  },
  {
    "in": "1234",
    "out": "1234",
    "key": "1234"
  },
  {
    "in": "88 77 66 55",
    "out": "88 77 66 55",
    "key": "88776655"
  },
  {
    "in": "+1 212 555 0199",
    "out": "+1 212 555 0199",
    "key": "12125550199"
  },
  {
    "in": "+4412345678",
    "out": "+4412345678",
    "key": "4412345678"
  },
  {
    "in": "0123456789",
    "out": "0123456789",
    "key": "0123456789"
  },
  {
    "in": "021 88776655 (12)",
    "out": "021 88776655 (12)",
    "key": "0218877665512"
  },
  {
    "in": "+98912",
    "out": "+98912",
    "key": "0912"
  },
  {
    "in": "989123456789",
    "out": "989123456789",
    "key": "989123456789"
  }
]
$fx$::jsonb) e;

-- ---------------------------------------------------------------- phone rule: the shared fixture
select pg_temp.assert('fixture has cases',(select count(*) from ph_cases)>=20);
select pg_temp.expect('format: every case',
  (select coalesce(string_agg(inp||' -> '||coalesce(private.erp_tidy('phone',inp),'null'),'; '),'') from ph_cases
    where private.erp_tidy('phone',inp) is distinct from outp),'');
select pg_temp.expect('key: every case',
  (select coalesce(string_agg(inp||' -> '||coalesce(private.erp_phone_key(inp),'null'),'; '),'') from ph_cases
    where private.erp_phone_key(inp) is distinct from k),'');
select pg_temp.expect('format of a formatted number is itself',
  (select coalesce(string_agg(outp,'; '),'') from ph_cases where private.erp_tidy('phone',outp) is distinct from outp),'');
select pg_temp.expect('key of a formatted number is the same key',
  (select coalesce(string_agg(outp,'; '),'') from ph_cases where private.erp_phone_key(outp) is distinct from k),'');

-- ---------------------------------------------------------------- fixture
do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP phone defaults fixture');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','EQ');
  for who in select * from (values ('admin','9990903001'),('u_edit','9990903002')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),v_c,v_d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.roles(company_id,kind,name) values(v_c,'custom','PhoneEdit') returning id into v_role;
  insert into sl_fx values('r_edit',v_role);
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('u_edit'),v_role);
end $$;
insert into sl_fx select 'M1',(pg_temp.rd('admin',$q$select public.app_erp_save_module('{"name_fa":"PD M1","name_en":"PD M1 EN"}')$q$)->>'id')::uuid;
create function pg_temp.tbl(p_key text,p_fa text) returns void language plpgsql as $$
begin
  insert into sl_fx values(p_key,(pg_temp.rd('admin',format('select public.app_erp_save_table(%L::jsonb)',
    jsonb_build_object('module_id',pg_temp.fx('M1'),'name_fa',p_fa,'name_en',p_fa)::text))->>'id')::uuid);
end; $$;
select pg_temp.tbl('T1','Contacts');
select pg_temp.tbl('T2','Visits');
select pg_temp.runr('admin',format('select public.app_erp_set_access(%L,%L::jsonb)',pg_temp.fx('T1'),
  format('[{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_edit'))));
select pg_temp.runr('admin',format('select public.app_erp_set_access(%L,%L::jsonb)',pg_temp.fx('T2'),
  format('[{"role_id":"%s","level":"edit"}]',pg_temp.fx('r_edit'))));
select pg_temp.mkf('f_phone','T1','phone','Phone','{}');
select pg_temp.mkf('f_note','T1','text','Note','{}');
create function pg_temp.opts(p_a boolean,p_b boolean) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('id','a','name_fa','Alef','name_en','Alef','active',p_a),
                           jsonb_build_object('id','b','name_fa','Be','name_en','Be','active',p_b));
$$;
select pg_temp.mkf('f_sel','T1','single_select','Level',jsonb_build_object('options',pg_temp.opts(true,true),'default','a'));
select pg_temp.mkf('f_multi','T1','multi_select','Tags',jsonb_build_object('options',pg_temp.opts(true,true),'default',jsonb_build_array('a','b')));
select pg_temp.mkf('f_chk','T1','checkbox','Active','{"default":true}');
select pg_temp.mkf('f_plain','T1','single_select','Plain',jsonb_build_object('options',pg_temp.opts(true,true)));
create function pg_temp.cfg(p_field text) returns text language sql as $$
  select config::text from public.erp_fields where id=pg_temp.fx(p_field);
$$;

-- ---------------------------------------------------------------- phone: values, history, search
select pg_temp.mk('p1','T1',jsonb_build_object(pg_temp.k('f_phone'),'۰۹۱۲ ۳۴۵ ۶۷۸۹'));
select pg_temp.expect('stored with dashes',pg_temp.cell('p1','f_phone'),'0912-345-6789');
-- old rows hold what was typed: insert them as the superuser
create function pg_temp.old(p_key text,p_val text) returns void language plpgsql as $$
declare v_id uuid:=gen_random_uuid();
begin
  insert into public.erp_rows(id,company_id,table_id,cells,version,created_by,updated_by)
    values(v_id,pg_temp.fx('company'),pg_temp.fx('T1'),jsonb_build_object(pg_temp.k('f_phone'),p_val),1,pg_temp.fx('admin'),pg_temp.fx('admin'));
  insert into sl_fx values(p_key,v_id);
end; $$;
select pg_temp.old('o1','0912 345 6789');
select pg_temp.old('o2','+98 912 111 2233');
select pg_temp.old('o3','021-88776655');
select pg_temp.old('o4','02188776655(12)');
select pg_temp.expect('re-save of an old number, formatted: no change',
  pg_temp.rr(pg_temp.sr('o1',jsonb_build_object(pg_temp.k('f_phone'),'0912-345-6789'))),'ok');
select pg_temp.expect('... version unchanged',(select version::text from public.erp_rows where id=pg_temp.fx('o1')),'1');
select pg_temp.expect('... cell stays as typed',pg_temp.cell('o1','f_phone'),'0912 345 6789');
select pg_temp.expect('... no history',(select count(*)::text from public.erp_changes where row_id=pg_temp.fx('o1')),'0');
select pg_temp.expect('re-save, typed the old way: not a change either',
  pg_temp.rr(pg_temp.sr('o1',jsonb_build_object(pg_temp.k('f_phone'),'0912 345 6789'))),'ok');
select pg_temp.expect('... version still 1',(select version::text from public.erp_rows where id=pg_temp.fx('o1')),'1');
select pg_temp.expect('a different number is saved',pg_temp.rr(pg_temp.sr('o1',jsonb_build_object(pg_temp.k('f_phone'),'09129998877'))),'ok');
select pg_temp.expect('... formatted',pg_temp.cell('o1','f_phone'),'0912-999-8877');
select pg_temp.expect('a spacing fix on a number kept as typed is saved',
  pg_temp.rr(pg_temp.sr('o4',jsonb_build_object(pg_temp.k('f_phone'),'02188776655 (12)'))),'ok');
select pg_temp.expect('... as typed',pg_temp.cell('o4','f_phone'),'02188776655 (12)');
select pg_temp.expect('... a history row',(select count(*)::text from public.erp_changes where row_id=pg_temp.fx('o4')),'1');

create function pg_temp.q(p_query jsonb) returns text language sql as $$
  select coalesce(string_agg(coalesce(f.k,'?'),',' order by coalesce(f.k,'?')),'')
    from jsonb_array_elements(pg_temp.rd('admin',format('select public.app_erp_rows(%L,%L::jsonb)',pg_temp.fx('T1'),p_query::text))->'rows') e
    left join sl_fx f on f.id=(e->>'id')::uuid where f.k like 'o%' or f.k like 'p%';
$$;
create function pg_temp.fl(p_op text,p_val text) returns jsonb language sql as $$
  select jsonb_build_object('filter',jsonb_build_object('mode','and','conds',
    jsonb_build_array(jsonb_build_object('field',pg_temp.fx('f_phone'),'op',p_op,'value',p_val))));
$$;
-- p1 0912-345-6789 · o1 0912-999-8877 · o2 '+98 912 111 2233' · o3 '021-88776655' · o4 '02188776655 (12)'
select pg_temp.expect('search: 0912 finds 0912... and +98912...',pg_temp.q(jsonb_build_object('search','0912')),'o1,o2,p1');
select pg_temp.expect('search: +98912 finds the same',pg_temp.q(jsonb_build_object('search','+98912')),'o1,o2,p1');
select pg_temp.expect('search: with dashes',pg_temp.q(jsonb_build_object('search','0912-345')),'p1');
select pg_temp.expect('search: Persian digits',pg_temp.q(jsonb_build_object('search','۰۹۱۲۳۴۵')),'p1');
select pg_temp.expect('search: 021 finds the landline and the extension one',pg_temp.q(jsonb_build_object('search','021')),'o3,o4');
select pg_temp.expect('search: 2 digits are plain text',pg_temp.q(jsonb_build_object('search','88')),'o1,o3,o4');
select pg_temp.expect('filter contains digits',pg_temp.q(pg_temp.fl('contains','+98912')),'o1,o2,p1');
select pg_temp.expect('filter contains (spaced, +98)',pg_temp.q(pg_temp.fl('contains','+98 912 111')),'o2');
select pg_temp.expect('filter is, other format',pg_temp.q(pg_temp.fl('is','09121112233')),'o2');
select pg_temp.expect('filter is, +98 and spaces',pg_temp.q(pg_temp.fl('is','+98 (912) 345 6789')),'p1');
select pg_temp.expect('filter is not',pg_temp.q(pg_temp.fl('is_not','09121112233')),'o1,o3,o4,p1');
select pg_temp.expect('filter not contains',pg_temp.q(pg_temp.fl('not_contains','0912')),'o3,o4');
select pg_temp.expect('filter contains, 2 digits: as today (text)',pg_temp.q(pg_temp.fl('contains','-8')),'o1,o3');
select pg_temp.expect('filter contains, letters: as today',pg_temp.q(pg_temp.fl('contains','x')),'');

-- ---------------------------------------------------------------- defaults: field rules
select pg_temp.expect('default stored (single)',pg_temp.cfg('f_sel')::jsonb->>'default','a');
select pg_temp.expect('default stored (multi)',(pg_temp.cfg('f_multi')::jsonb->'default')::text,'["a", "b"]');
select pg_temp.expect('default stored (checkbox)',(pg_temp.cfg('f_chk')::jsonb->'default')::text,'true');
select pg_temp.expect('no default stays absent',(pg_temp.cfg('f_plain')::jsonb ? 'default')::text,'false');
select pg_temp.expect('default: unknown option',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_plain'),'config',jsonb_build_object('options',pg_temp.opts(true,true),'default','zz'))),'bad_option');
select pg_temp.expect('default: hidden option',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_plain'),'config',jsonb_build_object('options',pg_temp.opts(true,false),'default','b'))),'bad_option');
select pg_temp.expect('default: multi needs a list',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_multi'),'config',jsonb_build_object('options',pg_temp.opts(true,true),'default','a'))),'bad_value');
select pg_temp.expect('default: single needs a string',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_sel'),'config',jsonb_build_object('options',pg_temp.opts(true,true),'default',jsonb_build_array('a')))),'bad_value');
select pg_temp.expect('default: checkbox only true',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_chk'),'config',jsonb_build_object('default','yes'))),'bad_value');
select pg_temp.expect('rename without config keeps the defaults',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_sel'),'name_en','Level two')),'ok');
select pg_temp.expect('... still a',pg_temp.cfg('f_sel')::jsonb->>'default','a');
select pg_temp.expect('multi default is deduplicated',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_multi'),'config',jsonb_build_object('options',pg_temp.opts(true,true),'default',jsonb_build_array('b','a','b')))),'ok');
select pg_temp.expect('... order kept',(pg_temp.cfg('f_multi')::jsonb->'default')::text,'["b", "a"]');
select pg_temp.expect('config without default clears it',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_multi'),'config',jsonb_build_object('options',pg_temp.opts(true,true)))),'ok');
select pg_temp.expect('... gone',(pg_temp.cfg('f_multi')::jsonb ? 'default')::text,'false');
select pg_temp.expect('null / [] / false / empty string = none',
  (select string_agg(pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx(f),'config',c)),',' order by o) from (values
     (1,'f_sel',jsonb_build_object('options',pg_temp.opts(true,true),'default',null)),
     (2,'f_multi',jsonb_build_object('options',pg_temp.opts(true,true),'default','[]'::jsonb)),
     (3,'f_chk',jsonb_build_object('default',false)),
     (4,'f_plain',jsonb_build_object('options',pg_temp.opts(true,true),'default',''))) t(o,f,c)),'ok,ok,ok,ok');
select pg_temp.assert('... none stored',not (pg_temp.cfg('f_sel')::jsonb ? 'default') and not (pg_temp.cfg('f_chk')::jsonb ? 'default'));
-- put the defaults back
select pg_temp.expect('restore sel default',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_sel'),'config',jsonb_build_object('options',pg_temp.opts(true,true),'default','a'))),'ok');
select pg_temp.expect('restore multi default',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_multi'),'config',jsonb_build_object('options',pg_temp.opts(true,true),'default',jsonb_build_array('a','b')))),'ok');
select pg_temp.expect('restore checkbox default',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_chk'),'config',jsonb_build_object('default',true))),'ok');
select pg_temp.expect('a default on a text field is ignored',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_note'),'config',jsonb_build_object('default','x'))),'ok');
select pg_temp.expect('... not stored',pg_temp.cfg('f_note'),'{}');

-- ---------------------------------------------------------------- defaults: row creation
select pg_temp.mk('d1','T1','{}'::jsonb);
select pg_temp.expect('grid row: single default',pg_temp.cell('d1','f_sel'),'a');
select pg_temp.expect('grid row: multi default',(select (cells->(pg_temp.k('f_multi')))::text from public.erp_rows where id=pg_temp.fx('d1')),'["a", "b"]');
select pg_temp.expect('grid row: checkbox default',(select (cells->(pg_temp.k('f_chk')))::text from public.erp_rows where id=pg_temp.fx('d1')),'true');
select pg_temp.assert('grid row: a field without a default stays empty',pg_temp.cell('d1','f_plain') is null);
select pg_temp.assert('the create log entry holds the defaults',
  exists (select 1 from public.erp_changes where row_id=pg_temp.fx('d1') and op='create' and new->>(pg_temp.k('f_sel'))='a'
            and new ? (pg_temp.k('f_chk'))));
select pg_temp.mk('d2','T1',jsonb_build_object(pg_temp.k('f_sel'),null,pg_temp.k('f_multi'),null));
select pg_temp.assert('explicit null beats the default (single)',pg_temp.cell('d2','f_sel') is null);
select pg_temp.assert('explicit null beats the default (multi)',(select not (cells ? pg_temp.k('f_multi')) from public.erp_rows where id=pg_temp.fx('d2')));
select pg_temp.expect('... the unsent one still gets its default',(select (cells->(pg_temp.k('f_chk')))::text from public.erp_rows where id=pg_temp.fx('d2')),'true');
select pg_temp.mk('d3','T1',jsonb_build_object(pg_temp.k('f_sel'),'b',pg_temp.k('f_chk'),null));
select pg_temp.expect('a sent value wins',pg_temp.cell('d3','f_sel'),'b');
select pg_temp.assert('sent null checkbox stays unticked',pg_temp.cell('d3','f_chk') is null);
select pg_temp.expect('a sent false checkbox stays unticked',pg_temp.rr(pg_temp.cr('admin','T1',jsonb_build_object(pg_temp.k('f_chk'),false))),'ok');
select pg_temp.assert('existing rows are untouched',pg_temp.cell('o2','f_sel') is null and pg_temp.cell('o3','f_sel') is null);
-- a hidden option drops out of the row default
select pg_temp.expect('hide option b of the multi list (default a,b -> a)',
  pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_multi'),'config',jsonb_build_object('options',pg_temp.opts(true,false),'default',jsonb_build_array('a')))),'ok');
select pg_temp.mk('d4','T1','{}'::jsonb);
select pg_temp.expect('multi default after hiding',(select (cells->(pg_temp.k('f_multi')))::text from public.erp_rows where id=pg_temp.fx('d4')),'["a"]');
select pg_temp.expect('an edit that leaves the hidden option in the default is refused',
  pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_multi'),'config',jsonb_build_object('options',pg_temp.opts(true,false),'default',jsonb_build_array('a','b')))),'bad_option');
select pg_temp.expect('restore the option',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_multi'),'config',jsonb_build_object('options',pg_temp.opts(true,true),'default',jsonb_build_array('a','b')))),'ok');

-- through a form (a field that is not on it still gets its default)
select pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','create','name_fa','Quick','name_en','Quick',
  'items',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_note'),'required',false),
                            jsonb_build_object('t','field','field_id',pg_temp.fx('f_sel'),'required',false)))::text));
insert into sl_fx select 'fm1',id from public.erp_forms where table_id=pg_temp.fx('T1') and name_en='Quick';
create function pg_temp.sub(p_form text,p_cells jsonb) returns jsonb language sql as $$
  select pg_temp.rd('admin',format('select public.app_erp_submit_form(%L,%s,1000000,%L::jsonb)',pg_temp.fx(p_form),
    (select version from public.erp_forms where id=pg_temp.fx(p_form)),p_cells::text));
$$;
select pg_temp.expect('form: submit with a note only',pg_temp.rr(pg_temp.sub('fm1',jsonb_build_object(pg_temp.k('f_note'),'x'))),'ok');
select pg_temp.assert('form: the default of a field on the form (not sent) is filled',
  exists (select 1 from public.erp_rows r where r.table_id=pg_temp.fx('T1') and r.cells->>(pg_temp.k('f_note'))='x' and r.cells->>(pg_temp.k('f_sel'))='a'));
select pg_temp.assert('form: and the one that is not on it',
  exists (select 1 from public.erp_rows r where r.table_id=pg_temp.fx('T1') and r.cells->>(pg_temp.k('f_note'))='x' and r.cells->(pg_temp.k('f_chk'))='true'::jsonb));
select pg_temp.expect('form: a sent null (cleared) wins',pg_temp.rr(pg_temp.sub('fm1',jsonb_build_object(pg_temp.k('f_note'),'y',pg_temp.k('f_sel'),null))),'ok');
select pg_temp.assert('form: cleared stays empty',
  exists (select 1 from public.erp_rows r where r.table_id=pg_temp.fx('T1') and r.cells->>(pg_temp.k('f_note'))='y' and not (r.cells ? pg_temp.k('f_sel'))));

-- a sub-form's new row (p_new): link Visits -> Contacts, the child form is Quick's table
select pg_temp.mkf('f_link','T2','link','Contact',jsonb_build_object('target_table_id',pg_temp.fx('T1'),'multiple',true));
select pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T1'),'kind','create','name_fa','Child','name_en','Child',
  'items',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_note'),'required',false)))::text));
insert into sl_fx select 'fm_child',id from public.erp_forms where table_id=pg_temp.fx('T1') and name_en='Child';
select pg_temp.rd('admin',format('select public.app_erp_save_form(%L::jsonb)',jsonb_build_object('table_id',pg_temp.fx('T2'),'kind','create','name_fa','Visit','name_en','Visit',
  'items',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('f_link'),'required',false,'new_form',pg_temp.fx('fm_child'))))::text));
insert into sl_fx select 'fm_visit',id from public.erp_forms where table_id=pg_temp.fx('T2') and name_en='Visit';
select pg_temp.expect('sub-form: submit with one new row',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_submit_form(%L,%s,1000000,%L::jsonb,null,null,null,%L::jsonb)',
  pg_temp.fx('fm_visit'),(select version from public.erp_forms where id=pg_temp.fx('fm_visit')),
  jsonb_build_object(pg_temp.k('f_link'),jsonb_build_array('00000000-0000-4000-8000-0000000000a1'))::text,
  jsonb_build_array(jsonb_build_object('id','00000000-0000-4000-8000-0000000000a1','form',pg_temp.fx('fm_child'),
    'form_version',(select version from public.erp_forms where id=pg_temp.fx('fm_child')),'field',pg_temp.fx('f_link'),
    'cells',jsonb_build_object(pg_temp.k('f_note'),'child')))::text))),'ok');
select pg_temp.assert('sub-form: the new row got the defaults',
  exists (select 1 from public.erp_rows r where r.id='00000000-0000-4000-8000-0000000000a1' and r.cells->>(pg_temp.k('f_sel'))='a'
            and r.cells->(pg_temp.k('f_chk'))='true'::jsonb));

-- ---------------------------------------------------------------- change type keeps / drops the default
select pg_temp.mkf('f_sw','T1','single_select','Switch',jsonb_build_object('options',pg_temp.opts(true,true),'default','b'));
select pg_temp.expect('single -> multi',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,false)',pg_temp.fx('f_sw'),'multi_select'))),'ok');
select pg_temp.expect('... the default became a one-item list',(pg_temp.cfg('f_sw')::jsonb->'default')::text,'["b"]');
select pg_temp.expect('multi -> single (one id)',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,false)',pg_temp.fx('f_sw'),'single_select'))),'ok');
select pg_temp.expect('... back to the id',pg_temp.cfg('f_sw')::jsonb->>'default','b');
select pg_temp.expect('widen it to two ids',pg_temp.sf('T1',jsonb_build_object('id',pg_temp.fx('f_multi'),'config',jsonb_build_object('options',pg_temp.opts(true,true),'default',jsonb_build_array('a','b')))),'ok');
select pg_temp.expect('dry run of multi -> single',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,true)',pg_temp.fx('f_multi'),'single_select'))),'ok');
select pg_temp.mkf('f_sw2','T1','multi_select','Switch two',jsonb_build_object('options',pg_temp.opts(true,true),'default',jsonb_build_array('a','b')));
select pg_temp.expect('dry run: rows with several tags cannot become single, none here',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,false)',pg_temp.fx('f_sw2'),'single_select'))),'ok');
select pg_temp.assert('... default dropped (two ids)',not (pg_temp.cfg('f_sw2')::jsonb ? 'default'));
select pg_temp.mkf('f_sw3','T1','single_select','Switch three',jsonb_build_object('options',pg_temp.opts(true,true),'default','a'));
select pg_temp.expect('single -> text',pg_temp.rr(pg_temp.rd('admin',format('select public.app_erp_change_type(%L,%L,null,false)',pg_temp.fx('f_sw3'),'text'))),'ok');
select pg_temp.expect('... no config left',pg_temp.cfg('f_sw3'),'{}');

rollback;
