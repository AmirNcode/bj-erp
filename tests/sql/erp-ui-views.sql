-- ERP UI redesign readers (views, ui prefs, counts, totals, groups, work tabs). Run only on a disposable clone through 20261218120000.
-- As supabase_admin. These fixtures use their own company.
-- Starts and rolls back its own transaction; fails on the first incorrect assertion.
\set ON_ERROR_STOP on
-- As in the API's sessions: an UPDATE or DELETE without WHERE is refused.
load 'safeupdate';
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
create function pg_temp.sub(p text) returns text language plpgsql as $$
declare r record;
begin
  for r in select k,id from sl_fx loop p:=replace(p,'{'||r.k||'}',r.id::text); end loop;
  return p;
end; $$;

create function pg_temp.work(who text) returns jsonb language sql as $$
  select pg_temp.rd(who,'select public.app_erp_work()');
$$;
create function pg_temp.edit_field(k text,cfg jsonb) returns void language sql as $$
  select public.app_erp_save_field(jsonb_build_object('table_id',pg_temp.fx('S'),'id',pg_temp.fx(k),'name_en',k,'config',cfg));
$$;
create function pg_temp.parity(label text) returns void language sql as $$
  select pg_temp.assert(label,not exists (
    select from public.erp_rows r join public.profiles p on p.company_id=r.company_id
      where r.company_id=pg_temp.fx('co') and private.erp_is_assigned(r.id,p.id) is distinct from
        exists(select from public.erp_assignments a where a.row_id=r.id and a.user_id=p.id)));
$$;
create function pg_temp.make_row(k text, patch jsonb) returns void language plpgsql as $$
begin
  insert into sl_fx values (k,gen_random_uuid());
  perform public.app_erp_create_row(pg_temp.fx('S'),pg_temp.fx(k),patch || jsonb_build_object(pg_temp.fx('name'),k));
end; $$;
do $$
declare c uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); rid uuid; who record;
begin
  insert into public.companies(id,name) values(c,'ERP UI');
  insert into sl_fx values('co',c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(d,c,'آزمایش','Fixture HQ','office','UI');
  for who in select * from (values ('admin','9991804001'),('a','9991804002'),('b','9991804003')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),c,d,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
    if who.k in ('a','b') then
      insert into public.roles(company_id,kind,name) values(c,'custom','UI '||who.k) returning id into rid;
      insert into sl_fx values('r_'||who.k,rid);
      insert into public.role_permissions values(rid,'erp','read');
      insert into public.user_roles(user_id,role_id) values(pg_temp.fx(who.k),rid);
    end if;
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
end $$;
select pg_temp.login('admin');
insert into sl_fx select 'M',(public.app_erp_save_module('{"name_en":"UI"}')->>'id')::uuid;
select pg_temp.tbl('S','M','Sales','Sales');
select public.app_erp_set_access(pg_temp.fx('S'),pg_temp.sub('[{"role_id":"{r_a}","level":"edit"},{"role_id":"{r_b}","level":"view"}]')::jsonb);
insert into sl_fx select 'name',primary_field_id from public.erp_tables where id=pg_temp.fx('S');
select pg_temp.mkx('stage','S','single_select','stage','{"options":[{"id":"open","name_fa":"Open"},{"id":"won","name_fa":"Won"}]}');
select pg_temp.mkx('qty','S','number','qty','{"decimals":1}');
select pg_temp.mkx('due','S','date','due','{}');
select pg_temp.mkx('lead','S','person','lead','{"assign":true}');

-- ---------------------------------------------------------------- views
create function pg_temp.view(who text, p text) returns jsonb language sql as $$
  select pg_temp.rd(who, format('select public.app_erp_save_view(%L::jsonb)', pg_temp.sub(p)));
$$;
insert into sl_fx select 'shared',(pg_temp.view('admin','{"table_id":"{S}","shared":true,"name_en":"Open","config":{"kind":"group","group":"{stage}","order":["{qty}","{name}"]}}')->>'id')::uuid;
select pg_temp.assert('shared view saved',pg_temp.fx('shared') is not null);
select pg_temp.expect('shared needs a builder',pg_temp.view('a','{"table_id":"{S}","shared":true,"name_en":"X","config":{}}')->>'error','42501 erp: forbidden');
insert into sl_fx select 'mine',(pg_temp.view('a','{"table_id":"{S}","name_en":"Mine","config":{"kind":"calendar","date":"{due}"}}')->>'id')::uuid;
select pg_temp.assert('own view saved',pg_temp.fx('mine') is not null);
select pg_temp.expect('own view is not shared',(pg_temp.rd('a',pg_temp.sub('select public.app_erp_table(''{S}'')'))->'views'->1->>'shared'),'false');
select pg_temp.expect('a sees shared + own',jsonb_array_length(pg_temp.rd('a',pg_temp.sub('select public.app_erp_table(''{S}'')'))->'views')::text,'2');
select pg_temp.expect('b sees shared only',jsonb_array_length(pg_temp.rd('b',pg_temp.sub('select public.app_erp_table(''{S}'')'))->'views')::text,'1');
select pg_temp.expect('b cannot change a''s view',pg_temp.view('b','{"id":"{mine}","name_en":"Hijack"}')->>'error','42501 erp: forbidden');
select pg_temp.expect('a cannot change shared',pg_temp.view('a','{"id":"{shared}","name_en":"Hijack"}')->>'error','42501 erp: forbidden');
select pg_temp.expect('group on a number is refused',pg_temp.view('admin','{"table_id":"{S}","shared":true,"name_en":"Bad","config":{"group":"{qty}"}}')->>'error','22023 erp: invalid input');
select pg_temp.expect('calendar on a text field is refused',pg_temp.view('a','{"table_id":"{S}","name_en":"Bad","config":{"date":"{name}"}}')->>'error','22023 erp: invalid input');
select pg_temp.expect('unknown kind refused',pg_temp.view('a','{"table_id":"{S}","name_en":"Bad","config":{"kind":"map"}}')->>'error','22023 erp: invalid input');
-- names are optional (FR-107): null in the table, '' on the wire for the app before this change
insert into sl_fx select 'unnamed',(pg_temp.view('a','{"table_id":"{S}","name_en":"  ","config":{"kind":"grid"}}')->>'id')::uuid;
select pg_temp.expect('a view without a name is saved as null',(select coalesce(name_en,'null')||'/'||coalesce(name_fa,'null') from public.erp_views where id=pg_temp.fx('unnamed')),'null/null');
select pg_temp.expect('its English name is empty text on the wire',(select v->>'name_en' from jsonb_array_elements(pg_temp.rd('a',pg_temp.sub('select public.app_erp_table(''{S}'')'))->'views') v where v->>'id'=pg_temp.fx('unnamed')::text),'');
select pg_temp.expect('a view with neither key sent',pg_temp.view('a','{"id":"{unnamed}","config":{"kind":"grid"}}')->>'name_en','');
select pg_temp.expect('only a Farsi name',pg_temp.view('a','{"id":"{unnamed}","name_en":"","name_fa":"نما"}')->>'name_fa','نما');
select pg_temp.expect('a name can be given later',pg_temp.view('a','{"id":"{unnamed}","name_en":"Later"}')->>'name_en','Later');
select pg_temp.expect('a layout save keeps the names',(select (v->>'name_en')||'/'||(v->>'name_fa') from pg_temp.view('a','{"id":"{unnamed}","config":{"kind":"group","group":"{stage}"}}') v),'Later/نما');
select pg_temp.expect('an emptied name goes, the other stays',(select (v->>'name_en')||'/'||(v->>'name_fa') from pg_temp.view('a','{"id":"{unnamed}","name_en":" "}') v),'/نما');
select pg_temp.expect('null clears a name too',pg_temp.view('a','{"id":"{unnamed}","name_fa":null}')->>'name_fa',null);
select pg_temp.expect('a long name is still refused',pg_temp.view('a',format('{"id":"{unnamed}","name_en":"%s"}',repeat('x',81)))->>'error','22023 erp: invalid input');
select pg_temp.expect('delete the unnamed view',pg_temp.run('a',pg_temp.sub('select public.app_erp_delete_view(''{unnamed}'')')),'ok');
select pg_temp.expect('rename own view',pg_temp.view('a','{"id":"{mine}","name_en":"Mine 2","name_fa":"من"}')->>'name_fa','من');
select pg_temp.expect('config kept on rename',pg_temp.view('a','{"id":"{mine}","name_en":"Mine 3"}')#>>'{config,kind}','calendar');

-- own settings point at a view
select pg_temp.expect('prefs with a view',pg_temp.run('a',pg_temp.sub('select public.app_erp_save_grid_prefs(''{S}'',''{"view_id":"{shared}","tweaked":true,"kind":"grid","order":["{qty}"]}''::jsonb)')),'ok');
select pg_temp.expect('prefs keep view_id',pg_temp.rd('a',pg_temp.sub('select public.app_erp_table(''{S}'')'))#>>'{prefs,view_id}',pg_temp.fx('shared')::text);
select pg_temp.expect('prefs keep tweaked',pg_temp.rd('a',pg_temp.sub('select public.app_erp_table(''{S}'')'))#>>'{prefs,tweaked}','true');
select pg_temp.expect('prefs keep order',pg_temp.rd('a',pg_temp.sub('select public.app_erp_table(''{S}'')'))#>>'{prefs,order,0}',pg_temp.fx('qty')::text);
select pg_temp.expect('someone else''s view refused in prefs',pg_temp.run('b',pg_temp.sub('select public.app_erp_save_grid_prefs(''{S}'',''{"view_id":"{mine}"}''::jsonb)')),'ERROR 22023 erp: invalid input');
select pg_temp.expect('old prefs shape still saves',pg_temp.run('b',pg_temp.sub('select public.app_erp_save_grid_prefs(''{S}'',''{"sort":[],"filter":{"mode":"and","conds":[]},"hidden":[],"widths":{}}''::jsonb)')),'ok');
select pg_temp.expect('b cannot delete a''s view',pg_temp.run('b',pg_temp.sub('select public.app_erp_delete_view(''{mine}'')')),'ERROR 42501 erp: forbidden');
select pg_temp.expect('a deletes own view',pg_temp.run('a',pg_temp.sub('select public.app_erp_delete_view(''{mine}'')')),'ok');
select pg_temp.expect('a cannot delete shared',pg_temp.run('a',pg_temp.sub('select public.app_erp_delete_view(''{shared}'')')),'ERROR 42501 erp: forbidden');

-- ---------------------------------------------------------------- ui prefs
select pg_temp.expect('ui prefs save',pg_temp.run('b','select public.app_erp_save_ui_prefs(''{"home":"list","sections":{"tables":false}}''::jsonb)'),'ok');
select pg_temp.expect('ui prefs merge',pg_temp.run('b','select public.app_erp_save_ui_prefs(''{"sections":{"forms":true}}''::jsonb)'),'ok');
select pg_temp.expect('ui prefs in bootstrap',(pg_temp.rd('b','select public.app_erp_bootstrap()')->'ui')::text,'{"home": "list", "sections": {"forms": true, "tables": false}}');
select pg_temp.expect('bad home refused',pg_temp.run('b','select public.app_erp_save_ui_prefs(''{"home":"grid"}''::jsonb)'),'ERROR 22023 erp: invalid input');
select pg_temp.expect('bad section refused',pg_temp.run('b','select public.app_erp_save_ui_prefs(''{"sections":{"x":1}}''::jsonb)'),'ERROR 22023 erp: invalid input');

-- ---------------------------------------------------------------- rows: totals, groups, counts
create function pg_temp.row_as(who text, k text, patch text) returns text language plpgsql as $$
begin
  insert into sl_fx values (k,gen_random_uuid());
  return pg_temp.run(who,format('select public.app_erp_create_row(%L,%L,%L::jsonb)',pg_temp.fx('S'),pg_temp.fx(k),
    pg_temp.sub(patch)::jsonb || jsonb_build_object(pg_temp.fx('name'),k)));
end; $$;
select pg_temp.expect('row 1',pg_temp.row_as('a','r1','{"{stage}":"open","{qty}":2,"{lead}":"{a}","{due}":"2000-01-01"}'),'ok');
select pg_temp.expect('row 2',pg_temp.row_as('a','r2','{"{stage}":"open","{qty}":3.5}'),'ok');
select pg_temp.expect('row 3',pg_temp.row_as('admin','r3','{"{stage}":"won","{lead}":"{a}"}'),'ok');
select pg_temp.expect('row 4',pg_temp.row_as('admin','r4','{}'),'ok');
create function pg_temp.rows(who text, q text) returns jsonb language sql as $$
  select pg_temp.rd(who, format('select public.app_erp_rows(%L,%L::jsonb)', pg_temp.fx('S'), pg_temp.sub(q)));
$$;
select pg_temp.expect('total over all rows',pg_temp.rows('b','{"limit":1,"totals":["{qty}"]}')#>>pg_temp.sub('{totals,{qty},""}')::text[],'5.5');
select pg_temp.expect('total follows the filter',pg_temp.rows('b','{"limit":1,"totals":["{qty}"],"filter":{"mode":"and","conds":[{"field":"{qty}","op":"gt","value":3}]}}')#>>pg_temp.sub('{totals,{qty},""}')::text[],'3.5');
select pg_temp.expect('no number = empty total',(pg_temp.rows('b','{"limit":1,"totals":["{qty}"],"filter":{"mode":"and","conds":[{"field":"{stage}","op":"any_of","value":["won"]}]}}')#>pg_temp.sub('{totals,{qty}}')::text[])::text,'{}');
select pg_temp.expect('total on text refused',pg_temp.rows('b','{"totals":["{name}"]}')->>'error','22023 erp: invalid input');
select pg_temp.expect('groups',(select string_agg(coalesce(g->>'v','-')||'='||(g->>'n'),',' order by coalesce(g->>'v','-') collate "C") from jsonb_array_elements(pg_temp.rows('b','{"limit":1,"group":"{stage}"}')->'groups') g),'-=1,open=2,won=1');
select pg_temp.expect('group on number refused',pg_temp.rows('b','{"group":"{qty}"}')->>'error','22023 erp: invalid input');
select pg_temp.expect('no totals key unless asked',(pg_temp.rows('b','{"limit":1}') ? 'totals')::text,'false');
select pg_temp.expect('month limits both sides of an OR before paging',pg_temp.rows('b','{
  "limit":1,"filter":{"mode":"or","conds":[{"field":"{qty}","op":"gt","value":3},{"field":"{stage}","op":"any_of","value":["open"]}]},
  "calendar":{"conds":[{"field":"{due}","op":"on_or_after","value":"1999-12-22"},{"field":"{due}","op":"on_or_before","value":"2000-01-20"}]}
}')->>'total','1');
select pg_temp.expect('calendar validates the date operator',pg_temp.rows('b','{
  "calendar":{"conds":[{"field":"{due}","op":"gt","value":3}]}
}')->>'error','22023 erp: invalid input');
select pg_temp.expect('bootstrap row count',(select e#>>'{counts,rows}' from jsonb_array_elements(pg_temp.rd('b','select public.app_erp_bootstrap()')->'tables') e where e->>'id'=pg_temp.fx('S')::text),'4');
select pg_temp.expect('automation count hidden from staff',(select e#>>'{counts,automations}' from jsonb_array_elements(pg_temp.rd('b','select public.app_erp_bootstrap()')->'tables') e where e->>'id'=pg_temp.fx('S')::text),null);
select pg_temp.expect('automation count for builders',(select e#>>'{counts,automations}' from jsonb_array_elements(pg_temp.rd('admin','select public.app_erp_bootstrap()')->'tables') e where e->>'id'=pg_temp.fx('S')::text),'0');

-- ---------------------------------------------------------------- work tabs
select pg_temp.login('admin');
select public.app_erp_save_table_work(pg_temp.fx('S'),pg_temp.sub('{"finished":{"field_id":"{stage}","options":["won"]},"reminders":[{"field_id":"{due}","days":3}]}')::jsonb);
select pg_temp.expect('assigned excludes finished',pg_temp.rd('a','select public.app_erp_work()')#>>'{totals,all}','1');
select pg_temp.expect('tab counts',(pg_temp.rd('a','select public.app_erp_work()')->'tabs')::text,'{"created": 2, "assigned": 1}');
select pg_temp.expect('created by me',pg_temp.rd('a','select public.app_erp_work(0,20,null,true)')#>>'{totals,all}','2');
select pg_temp.expect('created rows not new',pg_temp.rd('a','select public.app_erp_work(0,20,null,true)')#>>'{totals,new}','0');
select pg_temp.expect('quick filter overdue',jsonb_array_length(pg_temp.rd('a','select public.app_erp_work(0,20,''overdue'',true)')->'rows')::text,'1');
select pg_temp.expect('quick filter new',jsonb_array_length(pg_temp.rd('a','select public.app_erp_work(0,20,''new'',true)')->'rows')::text,'0');
select pg_temp.expect('bad filter',pg_temp.rd('a','select public.app_erp_work(0,20,''late'')')->>'error','22023 erp: invalid input');
select pg_temp.expect('old two-argument call',jsonb_array_length(pg_temp.rd('a','select public.app_erp_work(0,20)')->'rows')::text,'1');

-- ---------------------------------------------------------------- automations
select pg_temp.expect('runs: builders only',pg_temp.rd('a','select public.app_erp_automation_runs(gen_random_uuid())')->>'error','42501 erp: forbidden');
select pg_temp.expect('runs: unknown rule',pg_temp.rd('admin','select public.app_erp_automation_runs(gen_random_uuid())')->>'error','P0002 erp: not found');

rollback;
