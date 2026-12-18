-- FR-105 addition (spec §13): keep up to date, update linked rows, empty rules, person list, number field, restore.
-- Disposable clone only, migrations through 20261216120001. Everything rolls back. The fixture down to "end fixture"
-- is the one of erp-automations-run.sql.
\set ON_ERROR_STOP on
begin;
drop index public.user_roles_one_admin;
create temp table sl_fx(k text primary key,id uuid not null);
grant select on sl_fx to authenticated;
create function pg_temp.fx(k1 text) returns uuid language sql as $$ select id from sl_fx where k=k1; $$;
create function pg_temp.login(k text) returns void language sql as $$
  select set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.fx(k),'role','authenticated')::text,true);
$$;
create function pg_temp.assert(label text, ok boolean, info jsonb default null) returns void language plpgsql as $$
begin
  if ok is not true then raise exception 'FAIL %: %',label,info; end if;
  raise notice 'PASS %',label;
end; $$;
-- Expand only fixture keys in braces. Store UUIDs in the requests before switching roles.
create function pg_temp.j(s text) returns jsonb language plpgsql as $$
declare r record;
begin
  for r in select * from sl_fx loop s:=replace(s,'{'||r.k||'}',r.id::text); end loop;
  return s::jsonb;
end; $$;
create function pg_temp.keep(k text, obj jsonb) returns void language sql as $$
  insert into sl_fx values(k,(obj->>'id')::uuid);
$$;
create function pg_temp.tbl(k text,n text) returns void language plpgsql as $$
begin
  perform pg_temp.keep(k, public.app_erp_save_table(jsonb_build_object('module_id',pg_temp.fx('M'),'name_en',n)));
  insert into sl_fx select lower(k)||'_title',primary_field_id from public.erp_tables where id=pg_temp.fx(k);
end; $$;
create function pg_temp.f(k text,t text,ty text,c text default '{}') returns void language plpgsql as $$
begin
  perform pg_temp.keep(k, public.app_erp_save_field(jsonb_build_object(
    'table_id',pg_temp.fx(t),'type',ty,'name_en',k,'config',pg_temp.j(c))));
  if ty='link' then
    insert into sl_fx select k||'_back',(config->>'reverse_field_id')::uuid from public.erp_fields where id=pg_temp.fx(k);
  end if;
end; $$;
create function pg_temp.rule(k text,s text) returns void language sql as $$
  select pg_temp.keep(k,public.app_erp_save_automation(pg_temp.j(s)));
$$;
do $$
declare co uuid:=gen_random_uuid(); dept uuid:=gen_random_uuid(); rid uuid; who record;
begin
  insert into public.companies(id,name) values(co,'ERP runtime fixture');
  insert into sl_fx values('company',co);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(dept,co,'آزمایش','Fixture HQ','office','AR');
  for who in select * from (values ('admin','9991503101'),('editor','9991503102'),('manager','9991503103'),
                                   ('follow','9991503104'),('inactive','9991503105')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),co,dept,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  insert into public.roles(company_id,kind,name) values(co,'custom','Inquiry editor') returning id into rid;
  insert into sl_fx values('edit_role',rid);
  insert into public.role_permissions values(rid,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('editor'),rid);
end $$;
select pg_temp.login('admin');
select pg_temp.keep('M',public.app_erp_save_module('{"name_en":"ERP runtime"}'));
select pg_temp.tbl('S','Inquiries');
select pg_temp.tbl('T','Sales');
select pg_temp.tbl('C','Customers');
select public.app_erp_set_access(pg_temp.fx('S'),pg_temp.j('[{"role_id":"{edit_role}","level":"edit"}]'));
select pg_temp.f('st','S','single_select','{"options":[{"id":"bid","name_en":"Bid","name_fa":"شرکت"},{"id":"no","name_en":"No bid","name_fa":"انصراف"},{"id":"open","name_en":"Open","name_fa":"باز"}]}');
select pg_temp.f('nm','S','names');
select pg_temp.f('s_no','S','auto_number');
select pg_temp.f('s_cust','S','link','{"target_table_id":"{C}"}');
select pg_temp.f('deadline','S','date');
select pg_temp.f('sales_admin','S','person');
select pg_temp.f('decided_by','S','person');
select pg_temp.f('decided','S','date');
select pg_temp.f('t_no','T','auto_number');
select pg_temp.f('to_src','T','link','{"target_table_id":"{S}"}');
select pg_temp.f('t_cust','T','link','{"target_table_id":"{C}"}');
select pg_temp.f('inquiry_no','T','text');
select pg_temp.f('due','T','date');
select pg_temp.f('decision','T','date');
select pg_temp.f('charge','T','person','{"assign":true}');
select pg_temp.f('follow_up','T','person','{"assign":true}');
select pg_temp.f('stage','T','single_select','{"options":[{"id":"new","name_en":"New","name_fa":"جدید"},{"id":"offer","name_en":"Technical offer","name_fa":"فنی"}],"default":"new"}');
select pg_temp.keep('customer',public.app_erp_create_row(pg_temp.fx('C'),null,pg_temp.j('{"{c_title}":"Pars"}')));
-- Create configured before Fill. It must still copy the decision date set by Fill.
select pg_temp.rule('bid_rule','{
  "table_id":"{S}","kind":"create","name_en":"Bid to Sales","trigger":{"field_id":"{st}","values":["bid"]},
  "action":{"target_table_id":"{T}","link_field_id":"{to_src}","names_field_id":"{nm}","fills":[
    {"field_id":"{inquiry_no}","from":[{"t":"field","field_id":"{s_no}"}]},
    {"field_id":"{t_cust}","from":[{"t":"field","field_id":"{s_cust}"}]},
    {"field_id":"{due}","from":[{"t":"field","field_id":"{deadline}"}]},
    {"field_id":"{charge}","from":[{"t":"fixed","value":"{manager}"}]},
    {"field_id":"{follow_up}","from":[{"t":"field","field_id":"{sales_admin}"}]},
    {"field_id":"{decision}","from":[{"t":"field","field_id":"{decided}"}]}
  ]}}');
select pg_temp.rule('decision_rule','{
  "table_id":"{S}","kind":"fill","name_en":"Decision","trigger":{"field_id":"{st}","values":["bid","no"]},
  "action":{"fills":[{"field_id":"{decided}","from":[{"t":"today"}]},{"field_id":"{decided_by}","from":[{"t":"actor"}]}]}}');
select pg_temp.tbl('D','Deliveries');
select pg_temp.f('d_cust','D','link','{"target_table_id":"{C}"}');

-- Execute real writes as authenticated. Roll back failed statements, including any earlier fills.
create function pg_temp.call(q text, token text default null, who text default 'admin') returns jsonb language plpgsql as $$
declare d text; v jsonb;
begin
  perform pg_temp.login(who);
  set local role authenticated;
  begin
    execute q into v using token;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v:=jsonb_build_object('error',sqlstate||' '||sqlerrm,'detail',case when d like '{%' then d::jsonb end);
  end;
  reset role;
  return v;
end; $$;
create function pg_temp.ok(q text, token text default null, who text default 'admin') returns jsonb language plpgsql as $$
declare v jsonb:=pg_temp.call(q,token,who);
begin
  if v is null or v ? 'error' then raise exception 'FAIL save: %',v; end if;
  return v;
end; $$;
create function pg_temp.create_q(t text, id uuid, cells jsonb) returns text language sql as $$
  select format('select public.app_erp_create_row(%L,%L,%L,%L,$1)',pg_temp.fx(t),id,cells,gen_random_uuid());
$$;
create function pg_temp.save_q(row_id uuid, patch jsonb) returns text language sql as $$
  select format('select public.app_erp_save_row(%L,%s,%s,%L,%L,$1)',r.id,r.version,t.schema_version,patch,gen_random_uuid())
    from public.erp_rows r join public.erp_tables t on t.id=r.table_id where r.id=row_id;
$$;
create function pg_temp.submit_q(f text, rid uuid, cells jsonb, children jsonb default null) returns text language sql as $$
  select format('select public.app_erp_submit_form(%L,%s,%s,%L,%L,%L,%L,%L,$1)',
    fm.id,fm.version,t.schema_version,$3,rid,r.version,gen_random_uuid(),children)
    from public.erp_forms fm join public.erp_tables t on t.id=fm.table_id left join public.erp_rows r on r.id=rid
   where fm.id=pg_temp.fx(f);
$$;
create function pg_temp.state() returns jsonb language sql as $$
  select jsonb_build_object(
    'rows',(select jsonb_agg(r order by id) from public.erp_rows r where company_id=pg_temp.fx('company')),
    'links',(select jsonb_agg(l order by id) from public.erp_links l where company_id=pg_temp.fx('company')),
    'sequences',(select jsonb_object_agg(id,auto_seq) from public.erp_tables where company_id=pg_temp.fx('company')),
    'changes',(select count(*) from public.erp_changes where company_id=pg_temp.fx('company')),
    'ops',(select count(*) from public.erp_ops where company_id=pg_temp.fx('company')),
    'runs',(select count(*) from public.erp_automation_runs where company_id=pg_temp.fx('company')));
$$;
create function pg_temp.plan(q text, label text, who text default 'admin', token text default null) returns jsonb language plpgsql as $$
declare initial jsonb:=pg_temp.state(); v jsonb:=pg_temp.call(q,token,who);
begin
  perform pg_temp.assert(label||' asks',v->>'error'='PT409 erp: confirm' and length(v#>>'{detail,token}')>0,v);
  perform pg_temp.assert(label||' leaves nothing',initial=pg_temp.state());
  return v->'detail';
end; $$;
create function pg_temp.confirmed(q text, label text, n int, who text default 'admin') returns jsonb language plpgsql as $$
declare plan jsonb:=pg_temp.plan(q,label,who); v jsonb:=pg_temp.ok(q,plan->>'token',who);
begin
  perform pg_temp.assert(label||' creates '||n,jsonb_array_length(v->'created')=n,v);
  perform pg_temp.assert(label||' retry without token returns same result',pg_temp.ok(q,null,who)=v);
  return v;
end; $$;
create function pg_temp.names(n int) returns jsonb language sql as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',gen_random_uuid(),'text','Sale '||i) order by i),'[]')
    from generate_series(1,n) i;
$$;
create function pg_temp.cell(rid uuid,k text) returns text language sql as $$
  select r.cells->>pg_temp.fx(k)::text from public.erp_rows r where r.id=rid;
$$;
create function pg_temp.edge(k text,src uuid,dst uuid) returns boolean language sql as $$
  select exists(select from public.erp_links where field_id=pg_temp.fx(k) and from_row=src and to_row=dst and deleted_at is null);
$$;
create function pg_temp.runs(rid uuid) returns int language sql as $$
  select count(*)::int from public.erp_automation_runs where source_row=rid;
$$;
create function pg_temp.today() returns text language sql as $$ select (now() at time zone 'Asia/Tehran')::date::text; $$;
-- end fixture
create function pg_temp.reason(q text, who text default 'admin') returns text language sql as $$
  select coalesce(v#>>'{detail,reason}', v->>'error', 'ok') from (select pg_temp.call(q,null,who) as v) x;
$$;
create function pg_temp.save_rule_q(s text) returns text language sql as $$
  select format('select public.app_erp_save_automation(%L)', pg_temp.j(s));
$$;
create function pg_temp.auto_lines(rid uuid, k text) returns int language sql as $$
  select count(*)::int from public.erp_changes where row_id=rid and field_id=pg_temp.fx(k) and automation_id is not null;
$$;

-- ---- more fields: money + currency, province + city, several people, a checkbox the sale sets itself
select pg_temp.keep('eur',public.app_erp_save_currency('{"iso_code":"EUR","name_fa":"یورو آزاد","decimals":2,"general_rate":600000}'));
select pg_temp.keep('usd',public.app_erp_save_currency('{"iso_code":"USD","name_fa":"دلار آزاد","decimals":2,"general_rate":500000}'));
select pg_temp.keep('place',public.app_erp_save_city('{"province_code":"AE","name_fa":"شهر الف","name_en":"Test city"}'));
select pg_temp.f('s_cur','S','currency');
select pg_temp.f('s_amount','S','money','{"currency_field_id":"{s_cur}"}');
select pg_temp.f('t_cur','T','currency');
select pg_temp.f('t_amount','T','money','{"currency_field_id":"{t_cur}"}');
select pg_temp.f('s_prov','S','province');
select pg_temp.f('s_city','S','city','{"province_field_id":"{s_prov}"}');
select pg_temp.f('t_prov','T','province');
select pg_temp.f('t_city','T','city','{"province_field_id":"{t_prov}"}');
select pg_temp.f('t_state','T','single_select','{"options":[{"id":"go","name_en":"Going","name_fa":"در جریان"},{"id":"won","name_en":"Won","name_fa":"برنده"},{"id":"cancel","name_en":"Cancelled","name_fa":"لغو"}]}');

-- ---- A26, A27 and D21c: what can be saved
do $$
declare head text:='{"table_id":"{S}","kind":"create","name_en":"Try","trigger":{"field_id":"{st}","values":["bid"]},"action":{"target_table_id":"{T}","link_field_id":"{to_src}","fills":[';
        u text:='{"table_id":"{S}","kind":"update","name_en":"Try","trigger":{"field_id":"{st}","values":["no"]},"action":{"target_table_id":"{T}","link_field_id":"{to_src}","fills":[';
begin
  perform pg_temp.assert('keep: fixed value refused',pg_temp.reason(pg_temp.save_rule_q(head||'{"field_id":"{charge}","keep":true,"from":[{"t":"fixed","value":"{manager}"}]}]}}'))='rule_keep');
  perform pg_temp.assert('keep: today refused',pg_temp.reason(pg_temp.save_rule_q(head||'{"field_id":"{due}","keep":true,"from":[{"t":"today"}]}]}}'))='rule_keep');
  perform pg_temp.assert('keep: amount without its currency',pg_temp.reason(pg_temp.save_rule_q(head||
    '{"field_id":"{t_amount}","keep":true,"from":[{"t":"field","field_id":"{s_amount}"}]},{"field_id":"{t_cur}","from":[{"t":"field","field_id":"{s_cur}"}]}]}}'))='rule_keep');
  perform pg_temp.assert('keep: currency without its amount',pg_temp.reason(pg_temp.save_rule_q(head||
    '{"field_id":"{t_amount}","from":[{"t":"field","field_id":"{s_amount}"}]},{"field_id":"{t_cur}","keep":true,"from":[{"t":"field","field_id":"{s_cur}"}]}]}}'))='rule_keep');
  perform pg_temp.assert('keep: not a boolean',pg_temp.reason(pg_temp.save_rule_q(head||'{"field_id":"{due}","keep":"yes","from":[{"t":"field","field_id":"{deadline}"}]}]}}'))='bad_value');
  perform pg_temp.assert('keep in a fill rule refused',pg_temp.reason(pg_temp.save_rule_q(
    '{"table_id":"{S}","kind":"fill","name_en":"Try","trigger":{"field_id":"{st}","values":["no"]},"action":{"fills":[{"field_id":"{decided_by}","keep":true,"from":[{"t":"field","field_id":"{sales_admin}"}]}]}}'))='rule_keep');
  perform pg_temp.assert('empty fill rule refused',pg_temp.reason(pg_temp.save_rule_q(
    '{"table_id":"{S}","kind":"fill","name_en":"Try","trigger":{"field_id":"{st}","values":["no"]},"action":{"fills":[]}}'))='rule_empty');
  perform pg_temp.assert('empty update rule refused',pg_temp.reason(pg_temp.save_rule_q(u||']}}'))='rule_empty');
  perform pg_temp.assert('update: no created name',pg_temp.reason(pg_temp.save_rule_q(u||'{"field_id":"{inquiry_no}","from":[{"t":"name"}]}]}}'))='rule_fill');
  perform pg_temp.assert('update: not its own link',pg_temp.reason(pg_temp.save_rule_q(u||'{"field_id":"{to_src}","from":[{"t":"fixed","value":null}]}]}}'))='rule_link');
  perform pg_temp.assert('update: needs a link',pg_temp.reason(pg_temp.save_rule_q(replace(u,'"link_field_id":"{to_src}",','')||'{"field_id":"{t_state}","from":[{"t":"fixed","value":"cancel"}]}]}}'))='rule_link');
  perform pg_temp.assert('not for editors',pg_temp.reason(pg_temp.save_rule_q(u||'{"field_id":"{t_state}","from":[{"t":"fixed","value":"cancel"}]}]}}'),'editor')='42501 erp: forbidden');
end $$;

-- ---- a sale made BEFORE keep was switched on (the owner's Pars 1 / Pars 3)
select pg_temp.login('admin');
select pg_temp.keep('early',public.app_erp_create_row(pg_temp.fx('S'),null,pg_temp.j('{"{s_title}":"Pars 3"}')));
do $$
declare v jsonb;
begin
  v:=pg_temp.confirmed(pg_temp.save_q(pg_temp.fx('early'),pg_temp.j('{"{st}":"bid"}')),'early sale',1);
  insert into sl_fx values('early_sale',(v#>>'{created,0,id}')::uuid);
  perform pg_temp.ok(pg_temp.save_q(pg_temp.fx('early'),pg_temp.j('{"{deadline}":"2027-01-01"}')));
  perform pg_temp.assert('switch off: nothing follows',pg_temp.cell(pg_temp.fx('early_sale'),'due') is null);
end $$;

select pg_temp.login('admin');
select pg_temp.assert('keep is stored only where set',(select jsonb_path_query_array(v->'action'->'fills','$[*] ? (@.keep == true).field_id')
    @> pg_temp.j('["{t_title}","{due}"]') and not v->'action'->'fills' @> pg_temp.j('[{"field_id":"{inquiry_no}","keep":true}]') from
  (select public.app_erp_save_automation(pg_temp.j('{"id":"{bid_rule}","table_id":"{S}","kind":"create","name_en":"Bid to Sales",
  "trigger":{"field_id":"{st}","values":["bid"]},"action":{"target_table_id":"{T}","link_field_id":"{to_src}","names_field_id":"{nm}","fills":[
    {"field_id":"{t_title}","keep":true,"from":[{"t":"name"}]},
    {"field_id":"{inquiry_no}","keep":false,"from":[{"t":"field","field_id":"{s_no}"}]},
    {"field_id":"{t_cust}","keep":true,"from":[{"t":"field","field_id":"{s_cust}"}]},
    {"field_id":"{due}","keep":true,"from":[{"t":"field","field_id":"{deadline}"}]},
    {"field_id":"{charge}","from":[{"t":"fixed","value":"{manager}"}]},
    {"field_id":"{follow_up}","keep":true,"from":[{"t":"field","field_id":"{sales_admin}"}]},
    {"field_id":"{decision}","keep":true,"from":[{"t":"field","field_id":"{decided}"}]},
    {"field_id":"{t_cur}","keep":true,"from":[{"t":"field","field_id":"{s_cur}"}]},
    {"field_id":"{t_amount}","keep":true,"from":[{"t":"field","field_id":"{s_amount}"}]},
    {"field_id":"{t_prov}","keep":true,"from":[{"t":"field","field_id":"{s_prov}"}]},
    {"field_id":"{t_city}","keep":true,"from":[{"t":"field","field_id":"{s_city}"}]}
  ]}}')) as v) x));

-- A23, A24, A28. Only changes to the membership of the source link should follow.
savepoint kept_links;
select pg_temp.f('alternate','S','link','{"target_table_id":"{C}"}');
select pg_temp.rule('populate','{"table_id":"{S}","kind":"fill","name_en":"Copy alternate",
  "trigger":{"field_id":"{st}","values":["open"]},
  "action":{"fills":[{"field_id":"{s_cust}","from":[{"t":"field","field_id":"{alternate}"}]}]}}');
do $$
declare s uuid:=pg_temp.fx('early'); t uuid:=pg_temp.fx('early_sale');
begin
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{alternate}":["{customer}"],"{st}":"open"}')));
  perform pg_temp.assert('fill writes the link',pg_temp.edge('s_cust',s,pg_temp.fx('customer')));
  perform pg_temp.assert('kept link follows a fill',pg_temp.edge('t_cust',t,pg_temp.fx('customer')));
  -- Change the reverse side so the copy is stale without any hand edit on the target (A25).
  perform pg_temp.ok(pg_temp.save_q(pg_temp.fx('customer'),pg_temp.j('{"{s_cust_back}":{"added":[],"removed":["{early}"]}}')));
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_cust}":[]}')));
  perform pg_temp.assert('sending an unchanged link never catches up a stale copy',
    not pg_temp.edge('s_cust',s,pg_temp.fx('customer')) and pg_temp.edge('t_cust',t,pg_temp.fx('customer')));
end $$;
rollback to kept_links;

-- A43. A create rule also writes a new text primary that has no explicit fill.
savepoint implicit_name;
select pg_temp.f('future','T','text');
select pg_temp.rule('watch','{"table_id":"{T}","kind":"fill","name_en":"When named",
  "trigger":{"field_id":"{future}","values":"filled"},
  "action":{"fills":[{"field_id":"{decision}","from":[{"t":"today"}]}]}}');
select pg_temp.assert('primary change cannot introduce a chain',
  pg_temp.reason(format('select public.app_erp_set_primary(%L,%L)',pg_temp.fx('T'),pg_temp.fx('future')))='rule_chain');
rollback to implicit_name;
select pg_temp.f('future','T','text');
select public.app_erp_set_primary(pg_temp.fx('T'),pg_temp.fx('future'));
select pg_temp.assert('a new rule cannot watch the implicit name',
  pg_temp.reason(pg_temp.save_rule_q('{"table_id":"{T}","kind":"fill","name_en":"When named",
  "trigger":{"field_id":"{future}","values":"changed"},
  "action":{"fills":[{"field_id":"{decision}","from":[{"t":"today"}]}]}}'))='rule_chain');
rollback to implicit_name;

-- A32. A linked update applies to existing records only, including in a mixed form submission.
savepoint same_form;
select pg_temp.f('go','D','checkbox');
select pg_temp.f('items','D','link','{"target_table_id":"{S}","multiple":true}');
select pg_temp.keep('child',public.app_erp_save_form(pg_temp.j('{
  "table_id":"{S}","name_en":"Add inquiry","kind":"create","items":[{"t":"field","field_id":"{s_title}","required":true}]}')));
select pg_temp.keep('parent',public.app_erp_save_form(pg_temp.j('{
  "table_id":"{D}","name_en":"Add parent","kind":"create","items":[{"t":"field","field_id":"{go}"},
    {"t":"field","field_id":"{items}","required":true,"new_form":"{child}"}]}')));
select pg_temp.rule('change','{"table_id":"{D}","kind":"update","name_en":"Rename linked",
  "trigger":{"field_id":"{go}","values":true},"action":{"target_table_id":"{S}","link_field_id":"{items_back}",
    "fills":[{"field_id":"{s_title}","from":[{"t":"fixed","value":"Changed"}]}]}}');
do $$
declare fresh uuid:=gen_random_uuid(); existing uuid:=gen_random_uuid(); q text; plan jsonb;
begin
  perform pg_temp.ok(pg_temp.create_q('S',existing,pg_temp.j('{"{s_title}":"Existing"}')));
  q:=pg_temp.submit_q('parent',gen_random_uuid(),jsonb_build_object(pg_temp.fx('items'),jsonb_build_array(existing,fresh),pg_temp.fx('go'),true),
    jsonb_build_array(jsonb_build_object('id',fresh,'form',pg_temp.fx('child'),'field',pg_temp.fx('items'),
      'form_version',(select version from public.erp_forms where id=pg_temp.fx('child')),
      'cells',pg_temp.j('{"{s_title}":"Manual"}'))));
  plan:=pg_temp.plan(q,'mixed children');
  perform pg_temp.ok(q,plan->>'token');
  perform pg_temp.assert('existing link updated',pg_temp.cell(existing,'s_title')='Changed');
  perform pg_temp.assert('new child retains the submitted value',pg_temp.cell(fresh,'s_title')='Manual');
end $$;
rollback to same_form;

do $$
declare s uuid:=pg_temp.fx('early'); t uuid:=pg_temp.fx('early_sale'); v jsonb; r public.erp_rows; n int; st0 jsonb;
begin
  perform pg_temp.assert('A24: switching on changes nothing',pg_temp.cell(t,'due') is null);
  -- an editor without access to Sales renames and assigns: no question, the sale follows
  v:=pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_title}":"Pars 3 - technical","{sales_admin}":"{follow}"}')),null,'editor');
  perform pg_temp.assert('no created or updated in the answer',not v ?| array['created','updated'],v);
  perform pg_temp.assert('D16: name and person follow',pg_temp.cell(t,'t_title')='Pars 3 - technical' and pg_temp.cell(t,'follow_up')=pg_temp.fx('follow')::text);
  perform pg_temp.assert('A24: an untouched field is not caught up',pg_temp.cell(t,'due') is null);
  perform pg_temp.assert('assignment follows',exists(select from public.erp_assignments where row_id=t and user_id=pg_temp.fx('follow')));
  perform pg_temp.assert('history names the automation and the person',pg_temp.auto_lines(t,'follow_up')=1 and exists(select from public.erp_changes
    where row_id=t and field_id=pg_temp.fx('follow_up') and actor=pg_temp.fx('editor') and automation_id=pg_temp.fx('bid_rule')));
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{deadline}":"2027-05-05","{s_cust}":["{customer}"]}')));
  perform pg_temp.assert('date and link follow',pg_temp.cell(t,'due')='2027-05-05' and pg_temp.edge('t_cust',t,pg_temp.fx('customer')));
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_cust}":[]}')));
  perform pg_temp.assert('a removed link is removed',not pg_temp.edge('t_cust',t,pg_temp.fx('customer')));
  -- A25: deleting a linked row is not a hand change; A23: a value that can't be carried over leaves the old one
  perform pg_temp.login('admin');
  insert into sl_fx values('dup',(public.app_erp_create_row(pg_temp.fx('C'),null,pg_temp.j('{"{c_title}":"Duplicate"}'))->>'id')::uuid);
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_cust}":["{dup}"]}')));
  perform pg_temp.assert('duplicate copied',pg_temp.edge('t_cust',t,pg_temp.fx('dup')));
  perform pg_temp.login('admin');
  perform public.app_erp_delete_rows(array[pg_temp.fx('dup')]);
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_cust}":["{customer}"]}')));
  perform pg_temp.assert('still follows after the linked row was deleted',pg_temp.edge('t_cust',t,pg_temp.fx('customer')));
  -- A23: any status, and after a fill rule
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{decided}":"2000-01-01"}')));
  perform pg_temp.assert('kept field changed by hand on the source',pg_temp.cell(t,'decision')='2000-01-01');
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{st}":"no"}')));
  perform pg_temp.assert('a value written by a fill rule follows',pg_temp.cell(t,'decision')=pg_temp.today());
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{deadline}":"2027-06-06"}')));
  perform pg_temp.assert('follows after leaving Bid',pg_temp.cell(t,'due')='2027-06-06');
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{deadline}":null}')));
  perform pg_temp.assert('a cleared value is cleared',pg_temp.cell(t,'due') is null);
  -- a save that touches no kept field leaves the sale alone
  select version into n from public.erp_rows where id=t;
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{decided_by}":"{manager}"}')));
  perform pg_temp.assert('unrelated edit leaves the sale alone',(select version from public.erp_rows where id=t)=n);
  -- D16: by hand
  perform pg_temp.ok(pg_temp.save_q(t,pg_temp.j('{"{due}":"2028-01-01"}')));
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{deadline}":"2027-07-07","{s_title}":"Pars 3 b"}')));
  perform pg_temp.assert('hand value stays, the others go on',pg_temp.cell(t,'due')='2028-01-01' and pg_temp.cell(t,'t_title')='Pars 3 b');
  -- A26: one hand change stops the pair
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_cur}":{"c":"{eur}","r":10},"{s_amount}":50}')));
  perform pg_temp.assert('amount and currency follow',pg_temp.cell(t,'t_amount')='50' and pg_temp.cell(t,'t_cur')::jsonb->>'c'=pg_temp.fx('eur')::text);
  perform pg_temp.ok(pg_temp.save_q(t,pg_temp.j('{"{t_amount}":60}')));
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_cur}":{"c":"{usd}","r":10}}')));
  perform pg_temp.assert('currency stays with a hand-typed amount',pg_temp.cell(t,'t_amount')='60' and pg_temp.cell(t,'t_cur')::jsonb->>'c'=pg_temp.fx('eur')::text);
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_prov}":"AE","{s_city}":"{place}"}')));
  perform pg_temp.assert('province and city follow',pg_temp.cell(t,'t_prov')='AE' and pg_temp.cell(t,'t_city')=pg_temp.fx('place')::text);
  -- deleted sales are skipped, nothing fails
  perform pg_temp.login('admin');
  perform public.app_erp_delete_rows(array[t]);
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_title}":"Pars 3 c"}')));
  perform pg_temp.assert('a deleted sale is left alone',pg_temp.cell(t,'t_title')='Pars 3 b');
end $$;

-- ---- names from a list never follow; the builder's one / several people switch is not a hand change
select pg_temp.login('admin');
select pg_temp.keep('two',public.app_erp_create_row(pg_temp.fx('S'),null,pg_temp.j('{"{s_title}":"Two","{sales_admin}":"{follow}"}')||jsonb_build_object(pg_temp.fx('nm'),pg_temp.names(2))));
do $$
declare s uuid:=pg_temp.fx('two'); v jsonb; a uuid; b uuid; q text; p jsonb;
begin
  v:=pg_temp.confirmed(pg_temp.save_q(s,pg_temp.j('{"{st}":"bid"}')),'two sales',2);
  a:=(v#>>'{created,0,id}')::uuid; b:=(v#>>'{created,1,id}')::uuid;
  insert into sl_fx values('sale_a',a),('sale_b',b);
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_title}":"Two renamed","{deadline}":"2027-02-02"}')));
  perform pg_temp.assert('list names stay, dates follow on every sale',pg_temp.cell(a,'t_title')='Sale 1' and pg_temp.cell(b,'t_title')='Sale 2'
    and pg_temp.cell(a,'due')='2027-02-02' and pg_temp.cell(b,'due')='2027-02-02');
  perform pg_temp.login('admin');
  perform public.app_erp_save_field(pg_temp.j('{"id":"{follow_up}","table_id":"{T}","config":{"assign":true,"multiple":true}}'));
  perform pg_temp.assert('cells rewritten without an automation',pg_temp.cell(a,'follow_up')=pg_temp.j('["{follow}"]')::text);
  perform pg_temp.assert('the switch leaves a line that looks like a hand change',exists(select from public.erp_changes
    where row_id=a and field_id=pg_temp.fx('follow_up') and op='update' and automation_id is null));
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{sales_admin}":"{manager}"}')));
  perform pg_temp.assert('A25: still follows after the switch',pg_temp.cell(a,'follow_up')=pg_temp.j('["{manager}"]')::text);
end $$;

-- ---- A25: a type change made while the rule is off is not a hand change either
select pg_temp.login('admin');
select pg_temp.f('s_kind','S','single_select','{"options":[{"id":"x","name_en":"Pump","name_fa":"پمپ"},{"id":"y","name_en":"Valve","name_fa":"شیر"}]}');
select pg_temp.f('t_kind','T','single_select','{"options":[{"id":"x","name_en":"Pump","name_fa":"پمپ"},{"id":"y","name_en":"Valve","name_fa":"شیر"}]}');
select pg_temp.rule('kind_rule','{"table_id":"{S}","kind":"create","name_en":"Kinds","ask":false,"trigger":{"field_id":"{gate2}","values":true},
  "action":{"target_table_id":"{T}","link_field_id":"{to_src}","fills":[{"field_id":"{t_kind}","keep":true,"from":[{"t":"field","field_id":"{s_kind}"}]}]}}')
  from (select pg_temp.f('gate2','S','checkbox')) x;
do $$
declare s uuid:=gen_random_uuid(); t uuid; v jsonb;
begin
  v:=pg_temp.ok(pg_temp.create_q('S',s,pg_temp.j('{"{s_title}":"Typed","{gate2}":true,"{s_kind}":"x"}')));
  t:=(v#>>'{created,0,id}')::uuid;
  perform pg_temp.login('admin');
  perform public.app_erp_retire_automation(pg_temp.fx('kind_rule'),false);
  perform public.app_erp_change_type(f.id,'multi_select',f.config,false) from public.erp_fields f where f.id in (pg_temp.fx('s_kind'),pg_temp.fx('t_kind'));
  perform public.app_erp_retire_automation(pg_temp.fx('kind_rule'),true);
  perform pg_temp.assert('the type change leaves a line',exists(select from public.erp_changes
    where row_id=t and field_id=pg_temp.fx('t_kind') and op='update' and automation_id is null));
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{s_kind}":["x","y"]}')));
  perform pg_temp.assert('still follows after the type change',pg_temp.cell(t,'t_kind')::jsonb='["x","y"]'::jsonb,to_jsonb(pg_temp.cell(t,'t_kind')));
end $$;

-- ---- update linked rows (D17)
select pg_temp.login('admin');
select public.app_erp_save_table_work(pg_temp.fx('T'),pg_temp.j('{"finished":{"field_id":"{t_state}","options":["won","cancel"]},"reminders":[],"number":"{inquiry_no}"}'));
select pg_temp.rule('leave_rule','{"table_id":"{S}","kind":"update","name_en":"Leaving Bid","trigger":{"field_id":"{st}","values":["no","open"]},
  "action":{"target_table_id":"{T}","link_field_id":"{to_src}","fills":[{"field_id":"{t_state}","from":[{"t":"fixed","value":"cancel"}]}]}}');
select pg_temp.keep('hand',public.app_erp_create_row(pg_temp.fx('T'),null,pg_temp.j('{"{t_title}":"By hand","{to_src}":["{two}"]}')));
do $$
declare s uuid:=pg_temp.fx('two'); a uuid:=pg_temp.fx('sale_a'); b uuid:=pg_temp.fx('sale_b'); h uuid:=pg_temp.fx('hand'); q text; p jsonb; v jsonb; st0 jsonb;
begin
  perform pg_temp.ok(pg_temp.save_q(b,pg_temp.j('{"{t_state}":"won"}')));
  q:=pg_temp.save_q(s,pg_temp.j('{"{st}":"no"}'));
  p:=pg_temp.plan(q,'leaving Bid','editor');
  perform pg_temp.assert('plan: update of the unfinished linked rows',jsonb_array_length(p->'creates')=1 and p#>>'{creates,0,op}'='update'
    and p#>'{creates,0,names}' @> '["Sale 1","By hand"]' and jsonb_array_length(p#>'{creates,0,names}')=2,p);
  perform pg_temp.assert('A29: the finished one is named as left alone',p#>'{creates,0,notes}'='[{"k":"finished","value":"Sale 2"}]'::jsonb,p);
  -- the sale changes while the question is open
  perform pg_temp.ok(pg_temp.save_q(h,pg_temp.j('{"{t_state}":"cancel"}')));
  v:=pg_temp.call(q,p->>'token','editor');
  perform pg_temp.assert('a changed plan asks again',v->>'error'='PT409 erp: confirm' and v#>'{detail,creates,0,names}'='["Sale 1"]'::jsonb,v);
  v:=pg_temp.ok(q,v#>>'{detail,token}','editor');
  perform pg_temp.assert('updated rows in the answer',jsonb_array_length(v->'updated')=1 and v#>>'{updated,0,id}'=a::text and not v?'created',v);
  perform pg_temp.assert('a repeated request gives the same answer',pg_temp.ok(q,null,'editor')=v);
  perform pg_temp.assert('only the unfinished sale changed',pg_temp.cell(a,'t_state')='cancel' and pg_temp.cell(b,'t_state')='won');
  perform pg_temp.assert('logged with the automation',exists(select from public.erp_changes where row_id=a and field_id=pg_temp.fx('t_state') and automation_id=pg_temp.fx('leave_rule')));
  perform pg_temp.assert('nothing deleted',(select count(*)=3 from public.erp_rows where id in (a,b,h) and deleted_at is null));
  -- A30 and no needless question
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{st}":"open"}')));
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{st}":"bid"}')));
  perform pg_temp.assert('returning to Bid leaves the Stage and makes nothing',pg_temp.cell(a,'t_state')='cancel' and pg_temp.runs(s)=2);
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{st}":"open"}')));
  perform pg_temp.ok(pg_temp.save_q(a,pg_temp.j('{"{t_state}":"go"}')));
  perform pg_temp.plan(pg_temp.save_q(s,pg_temp.j('{"{st}":"no"}')),'Open to No bid runs again');
  -- unlinked rows are not touched
  perform pg_temp.ok(pg_temp.save_q(a,pg_temp.j('{"{to_src}":[]}')));
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{st}":"no"}')));
  perform pg_temp.assert('an unlinked sale is left alone',pg_temp.cell(a,'t_state')='go');
  -- kept copies: rows this rule created and still linked (A22)
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{deadline}":"2027-03-03"}')));
  perform pg_temp.assert('linked and created by the rule: follows',pg_temp.cell(b,'due')='2027-03-03');
  perform pg_temp.assert('unlinked, or made by hand: does not follow',pg_temp.cell(a,'due')='2027-02-02' and pg_temp.cell(h,'due') is null);
  perform pg_temp.assert('an update rule always asks',pg_temp.ok(pg_temp.save_rule_q('{"id":"{leave_rule}","table_id":"{S}","kind":"update","name_en":"Leaving Bid","ask":false,
    "trigger":{"field_id":"{st}","values":["no","open"]},"action":{"target_table_id":"{T}","link_field_id":"{to_src}","fills":[{"field_id":"{t_state}","from":[{"t":"fixed","value":"cancel"}]}]}}'))->'ask'='true'::jsonb);
end $$;

-- ---- update + create + keep in one save, one question
select pg_temp.login('admin');
select pg_temp.rule('mark_rule','{"table_id":"{S}","kind":"update","name_en":"Mark going","trigger":{"field_id":"{st}","values":["bid"]},
  "action":{"target_table_id":"{T}","link_field_id":"{to_src}","fills":[{"field_id":"{t_state}","from":[{"t":"fixed","value":"go"}]}]}}');
select pg_temp.keep('mix',public.app_erp_create_row(pg_temp.fx('S'),null,pg_temp.j('{"{s_title}":"Mix"}')));
select pg_temp.keep('mix_hand',public.app_erp_create_row(pg_temp.fx('T'),null,pg_temp.j('{"{t_title}":"Mix hand","{to_src}":["{mix}"]}')));
do $$
declare s uuid:=pg_temp.fx('mix'); q text; p jsonb; v jsonb;
begin
  q:=pg_temp.save_q(s,pg_temp.j('{"{st}":"bid","{s_title}":"Mixed"}'));
  p:=pg_temp.plan(q,'both kinds');
  perform pg_temp.assert('updates listed before creations',p#>>'{creates,0,op}'='update' and p#>>'{creates,1,op}'='create' and p#>'{creates,1,names}'='["Mixed"]'::jsonb,p);
  v:=pg_temp.ok(q,p->>'token');
  perform pg_temp.assert('A32: the new row is not updated by the same save',pg_temp.cell((v#>>'{created,0,id}')::uuid,'t_state') is null
    and pg_temp.cell(pg_temp.fx('mix_hand'),'t_state')='go' and jsonb_array_length(v->'updated')=1,v);
end $$;

-- ---- A33: update rules count as writers (A17), and their fields are protected
do $$
declare stamp text:='{"table_id":"{T}","kind":"fill","name_en":"Going stamps","trigger":{"field_id":"{t_state}","values":["go"]},"action":{"fills":[{"field_id":"{decision}","from":[{"t":"today"}]}]}}';
begin
  perform pg_temp.assert('a rule watching what an active update rule writes',pg_temp.reason(pg_temp.save_rule_q(stamp))='rule_chain');
  perform pg_temp.login('admin');
  perform pg_temp.rule('won_stamps',replace(replace(stamp,'"go"','"won"'),'Going','Won'));
  perform pg_temp.assert('an update rule writing what a rule watches',pg_temp.reason(pg_temp.save_rule_q(
    '{"table_id":"{S}","kind":"update","name_en":"Wins","trigger":{"field_id":"{st}","values":["bid"]},"action":{"target_table_id":"{T}","link_field_id":"{to_src}","fills":[{"field_id":"{t_state}","from":[{"t":"fixed","value":"won"}]}]}}'))='rule_chain');
  perform pg_temp.login('admin');
  perform public.app_erp_retire_automation(pg_temp.fx('won_stamps'),false);
  perform pg_temp.f('only_update','T','checkbox');
  perform pg_temp.rule('flag_rule','{"table_id":"{S}","kind":"update","name_en":"Flag","trigger":{"field_id":"{gate2}","values":false},
    "action":{"target_table_id":"{T}","link_field_id":"{to_src}","fills":[{"field_id":"{only_update}","from":[{"t":"fixed","value":true}]}]}}');
  perform pg_temp.assert('a field only an update rule fills',pg_temp.reason(format('select public.app_erp_retire_field(%L,false)::text::jsonb',pg_temp.fx('only_update')))='in_use');
  perform pg_temp.assert('the link of an update rule',pg_temp.reason(format('select public.app_erp_retire_field(%L,false)::text::jsonb',pg_temp.fx('to_src')))='in_use');
end $$;

-- ---- number in "Assigned to me" (D19)
do $$
declare v jsonb; t uuid:=pg_temp.fx('sale_a');
begin
  perform pg_temp.login('admin');
  perform public.app_erp_set_access(pg_temp.fx('T'),pg_temp.j('[{"role_id":"{edit_role}","level":"form"}]'));
  perform pg_temp.ok(pg_temp.save_q(t,pg_temp.j('{"{charge}":"{editor}"}')));
  v:=pg_temp.ok('select public.app_erp_work()',null,'editor');
  perform pg_temp.assert('the chosen field gives the number',v @> jsonb_build_object('rows',jsonb_build_array(jsonb_build_object('id',t,'no',pg_temp.cell(t,'inquiry_no')))),v);
  perform pg_temp.login('admin');
  perform public.app_erp_save_table_work(pg_temp.fx('T'),'{"finished":null,"reminders":[]}');
  v:=pg_temp.ok('select public.app_erp_work()',null,'editor');
  perform pg_temp.assert('without a choice: the auto-number',v @> jsonb_build_object('rows',jsonb_build_array(jsonb_build_object('id',t,'no',(select auto_no::text from public.erp_rows where id=t)))),v);
  perform pg_temp.assert('a date is not a number field',pg_temp.reason(format('select public.app_erp_save_table_work(%L,%L)::text::jsonb',pg_temp.fx('T'),pg_temp.j('{"finished":null,"reminders":[],"number":"{due}"}')))='bad_work');
  perform pg_temp.assert('a field of another table',pg_temp.reason(format('select public.app_erp_save_table_work(%L,%L)::text::jsonb',pg_temp.fx('T'),pg_temp.j('{"finished":null,"reminders":[],"number":"{s_no}"}')))='bad_work');
  perform pg_temp.login('admin');
  perform pg_temp.f('plain_no','T','text');
  perform public.app_erp_save_table_work(pg_temp.fx('T'),pg_temp.j('{"finished":null,"reminders":[],"number":"{plain_no}"}'));
  perform pg_temp.assert('the number field is protected',pg_temp.reason(format('select public.app_erp_retire_field(%L,false)::text::jsonb',pg_temp.fx('plain_no')))='in_use');
end $$;

-- ---- person list (D18): editor has Form on Sales; manager, follow have no ERP role
do $$
declare v jsonb; q text:=format('select public.app_erp_people('''',50,%L)',pg_temp.fx('T'));
begin
  v:=pg_temp.ok(q,null,'editor');
  perform pg_temp.assert('only people with access and the admin',(select array_agg(x->>'id' order by x->>'id') from jsonb_array_elements(v) x)
    = (select array_agg(i::text order by i::text) from unnest(array[pg_temp.fx('admin'),pg_temp.fx('editor')]) i),v);
  perform pg_temp.assert('without a table: everyone',jsonb_array_length(pg_temp.ok('select public.app_erp_people()',null,'editor'))=5);
  perform pg_temp.assert('search still works',jsonb_array_length(pg_temp.ok(format('select public.app_erp_people(''editor'',50,%L)',pg_temp.fx('T')),null,'editor'))=1);
  perform pg_temp.assert('no access, no list',pg_temp.reason(format('select public.app_erp_people('''',50,%L)',pg_temp.fx('C')),'editor')='42501 erp: forbidden');
  perform pg_temp.login('admin');
  update public.profiles set active=false where id=pg_temp.fx('editor');
  perform pg_temp.assert('inactive people are not offered',jsonb_array_length(pg_temp.ok(q))=1);
  perform pg_temp.login('admin');
  update public.profiles set active=true where id=pg_temp.fx('editor');
  perform pg_temp.assert('one overload, right grants',(select count(*)=1 and bool_and(has_function_privilege('authenticated',oid,'execute')
    and not has_function_privilege('anon',oid,'execute')) from pg_proc where proname='app_erp_people' and pronamespace='public'::regnamespace));
end $$;

-- ---- restore (D21a): retire source, then target, restore only the source
do $$
declare s uuid; v jsonb;
begin
  perform pg_temp.login('admin');
  perform pg_temp.assert('an update rule protects its target',pg_temp.reason(format('select public.app_erp_retire_table(%L,true)::text::jsonb',pg_temp.fx('T')))='in_use');
  perform pg_temp.login('admin');
  perform public.app_erp_retire_table(pg_temp.fx('S'),true);
  perform public.app_erp_retire_table(pg_temp.fx('T'),true);
  perform public.app_erp_retire_table(pg_temp.fx('S'),false);
  perform pg_temp.assert('rules into the retired table are off, the others on',(select bool_and(a.active=(a.kind='fill')) and count(*)=6 from public.erp_automations a where a.table_id=pg_temp.fx('S')));
  perform pg_temp.assert('turning off is logged',exists(select from public.erp_changes where entity='automation' and entity_id=pg_temp.fx('bid_rule') and op='retire'));
  perform pg_temp.ok(pg_temp.save_q(pg_temp.fx('mix'),pg_temp.j('{"{st}":"open","{s_title}":"Works"}')));
  perform pg_temp.assert('saves work again',pg_temp.cell(pg_temp.fx('mix'),'s_title')='Works');
  perform pg_temp.login('admin');
  perform public.app_erp_retire_table(pg_temp.fx('T'),false);
  perform public.app_erp_retire_automation(pg_temp.fx('bid_rule'),true);
  perform public.app_erp_retire_module(pg_temp.fx('M'),true);
  perform public.app_erp_retire_module(pg_temp.fx('M'),false);
  perform pg_temp.assert('a module restored with its target keeps its rules on',(select active from public.erp_automations where id=pg_temp.fx('bid_rule')));
end $$;
rollback;
