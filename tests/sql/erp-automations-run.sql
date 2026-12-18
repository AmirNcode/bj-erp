-- FR-105 Task 3b: run automations inside saves. Disposable clone only, migrations through 20261215120003.
-- Everything rolls back. The companion concurrency test reuses the fixture in a separate clone.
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
-- end race fixture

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
-- A sale with Stage = New by default must not start a chain.
select pg_temp.f('chained','T','checkbox');
select pg_temp.rule('default_rule','{
  "table_id":"{T}","kind":"fill","name_en":"Potential chain","trigger":{"field_id":"{stage}","values":["new"]},
  "action":{"fills":[{"field_id":"{chained}","from":[{"t":"fixed","value":true}]}]}}');
select pg_temp.keep('inq',public.app_erp_create_row(pg_temp.fx('S'),null,
  pg_temp.j('{"{s_title}":"Pars inquiry","{s_cust}":["{customer}"],"{sales_admin}":"{follow}","{deadline}":"2027-02-05"}')
  ||jsonb_build_object(pg_temp.fx('nm'),pg_temp.names(3))));
do $$
declare
  s uuid:=pg_temp.fx('inq'); q text:=pg_temp.save_q(s,pg_temp.j('{"{st}":"bid"}'));
  p jsonb; p2 jsonb; v jsonb; sale uuid; entry jsonb; num bigint; r public.erp_rows;
begin
  select auto_no into num from public.erp_rows where id=s;
  p:=pg_temp.plan(q,'grid','editor');
  perform pg_temp.assert('plan identifies inquiry and names',p->'creates' @> jsonb_build_array(jsonb_build_object(
    'source',jsonb_build_object('auto_no',num,'table','{"name_en":"Inquiries"}'::jsonb,'title','Pars inquiry'),
    'why','reached','rule','{"name_en":"Bid to Sales"}'::jsonb,'target','{"name_en":"Sales"}'::jsonb,
    'trigger','{"field":{"name_en":"st"},"value":{"name_en":"Bid"}}'::jsonb,'names','["Sale 1","Sale 2","Sale 3"]'::jsonb)),p);
  p2:=pg_temp.plan(q,'wrong token','editor','wrong');
  perform pg_temp.assert('same proposal has stable token',p2=p);
  -- A different field was edited in the meantime. Original request can merge but the plan has changed.
  perform pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{deadline}":"2027-03-01"}')));
  p2:=pg_temp.plan(q,'stale token','editor',p->>'token');
  perform pg_temp.assert('changed copy invalidates token',p2->>'token'<>p->>'token');
  perform pg_temp.assert('editor cannot open sales',pg_temp.call(format('select public.app_erp_table(%L)',pg_temp.fx('T')),null,'editor')->>'error'='42501 erp: forbidden');
  v:=pg_temp.ok(q,p2->>'token','editor');
  select * into r from public.erp_rows where id=s;
  perform pg_temp.assert('full current result including computed links and new version',v-'created'=private.erp_row_out(r),v);
  perform pg_temp.assert('trigger and both fills saved',r.cells @> pg_temp.j('{"{st}":"bid","{decided_by}":"{editor}"}')
    and pg_temp.cell(s,'decided')=pg_temp.today());
  perform pg_temp.assert('three sales',jsonb_array_length(v->'created')=3 and pg_temp.runs(s)=3,v);
  for entry in select * from jsonb_array_elements(v->'created') loop
    sale:=(entry->>'id')::uuid;
    select * into r from public.erp_rows where id=sale;
    perform pg_temp.assert('created sale metadata',entry @> jsonb_build_object('title',pg_temp.cell(sale,'t_title'),
      'p',pg_temp.cell(sale,'t_title'),'table_id',pg_temp.fx('T'),'auto_no',r.auto_no),entry);
    perform pg_temp.assert('both people, current deadline, fill date, inquiry number, default without chaining',
      r.cells @> pg_temp.j('{"{charge}":"{manager}","{follow_up}":"{follow}","{due}":"2027-03-01","{stage}":"new"}')
      and pg_temp.cell(sale,'decision')=pg_temp.today() and pg_temp.cell(sale,'inquiry_no')=num::text
      and pg_temp.cell(sale,'chained') is null,r.cells);
    perform pg_temp.assert('linked back and to customer',pg_temp.edge('to_src',sale,s) and pg_temp.edge('t_cust',sale,pg_temp.fx('customer')));
    perform pg_temp.assert('caller recorded, no extra rights',r.created_by=pg_temp.fx('editor') and r.automation_id=pg_temp.fx('bid_rule')
      and not private.erp_row_mine(sale,r.created_by) and private.erp_row_json(r) @> '{"by_rule":true}');
  end loop;
  perform pg_temp.assert('retry with and without token identical',pg_temp.ok(q,p2->>'token','editor')=v and pg_temp.ok(q,null,'editor')=v);
  perform pg_temp.assert('retry created no duplicates',pg_temp.runs(s)=3 and (select count(*) from public.erp_rows where table_id=pg_temp.fx('T'))=3);
  insert into sl_fx values('sale',sale);
end $$;

-- A14: once assigned, it is "mine" solely via the assignment.
select pg_temp.login('admin');
select public.app_erp_set_access(pg_temp.fx('T'),pg_temp.j('[{"role_id":"{edit_role}","level":"form"}]'));
select pg_temp.assert('automation sales excluded from my rows',
  pg_temp.ok(format('select public.app_erp_my_rows(%L)',pg_temp.fx('T')),null,'editor')->>'total'='0');
do $$
declare sale uuid:=pg_temp.fx('sale'); v jsonb;
begin
  perform pg_temp.ok(pg_temp.save_q(sale,pg_temp.j('{"{follow_up}":"{editor}"}')));
  perform pg_temp.assert('mine when assigned',private.erp_row_mine(sale,pg_temp.fx('editor')));
  v:=pg_temp.ok(format('select public.app_erp_my_rows(%L)',pg_temp.fx('T')),null,'editor');
  perform pg_temp.assert('assigned, not created',v @> pg_temp.j('{"total":1,"rows":[{"id":"{sale}","assigned":true,"created":false}]}'),v);
end $$;
select pg_temp.login('admin');
select public.app_erp_set_access(pg_temp.fx('T'),'[]');

-- A4–A7, A15 and A19.
do $$
declare
  s uuid:=pg_temp.fx('inq'); sale uuid:=pg_temp.fx('sale'); bid jsonb:=pg_temp.j('{"{st}":"bid"}');
  leave_bid jsonb:=pg_temp.j('{"{st}":"open"}'); nm text:=pg_temp.fx('nm')::text;
  ls jsonb:=pg_temp.cell(s,'nm')::jsonb; q text; v jsonb; p jsonb; id uuid; i int; a public.erp_automations;
begin
  perform pg_temp.ok(pg_temp.save_q(sale,pg_temp.j('{"{to_src}":[]}')));
  perform pg_temp.ok(pg_temp.save_q(s,leave_bid));
  perform pg_temp.ok(pg_temp.save_q(s,bid));
  perform pg_temp.assert('return after unlink never duplicates',pg_temp.runs(s)=3 and not pg_temp.edge('to_src',sale,s));
  select * into a from public.erp_automations a1 where a1.id=pg_temp.fx('bid_rule');
  perform public.app_erp_retire_automation(a.id,false);
  ls:=ls||jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'text','While off'));
  perform pg_temp.ok(pg_temp.save_q(s,jsonb_build_object(nm,ls)));
  perform public.app_erp_retire_automation(a.id,true);
  perform pg_temp.assert('turning on leaves old names alone',pg_temp.runs(s)=3);
  ls:=ls||jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'text','While on'));
  q:=pg_temp.save_q(s,jsonb_build_object(nm,ls));
  p:=pg_temp.plan(q,'new name at Bid');
  perform pg_temp.assert('only the added name',p#>'{creates,0,names}'='["While on"]' and p#>>'{creates,0,why}'='names',p);
  perform pg_temp.ok(q,p->>'token');
  perform pg_temp.assert('exactly one more',pg_temp.runs(s)=4);
  perform pg_temp.ok(pg_temp.save_q(s,leave_bid));
  v:=pg_temp.confirmed(pg_temp.save_q(s,bid),'next reach',1);
  perform pg_temp.assert('catches deferred name',v#>>'{created,0,title}'='While off',v);
  perform public.app_erp_retire_automation(a.id,false);
  perform pg_temp.keep('replacement',public.app_erp_save_automation(jsonb_build_object(
    'table_id',a.table_id,'kind',a.kind,'name_en','Replacement','trigger',a.trigger,'action',a.action)));
  perform pg_temp.ok(pg_temp.save_q(s,leave_bid));
  perform pg_temp.ok(pg_temp.save_q(s,bid));
  perform pg_temp.assert('replacement remembers names',pg_temp.runs(s)=5);
  for i in 1..2 loop
    id:=gen_random_uuid();
    q:=pg_temp.create_q('S',id,bid||case when i=1 then pg_temp.j('{"{s_title}":"Named inquiry"}') else '{}'::jsonb end);
    v:=pg_temp.confirmed(q,'new grid row at Bid',1);
    perform pg_temp.assert('unnamed sale uses title or number',v#>>'{created,0,title}'=
      case when i=1 then 'Named inquiry' else '#'||(v->>'auto_no') end,v);
  end loop;
  v:=pg_temp.confirmed(pg_temp.save_q(id,jsonb_build_object(nm,pg_temp.names(2))),'two names after unnamed sale',2);
  perform pg_temp.assert('unnamed sale kept',pg_temp.runs(id)=3);
  foreach i in array array[1,20] loop
    id:=gen_random_uuid(); ls:=pg_temp.names(i);
    v:=pg_temp.confirmed(pg_temp.create_q('S',id,bid||jsonb_build_object(nm,ls)),'name batch',i);
    perform pg_temp.assert('all remembered',pg_temp.runs(id)=i);
    if i=1 then
      q:=pg_temp.save_q(id,jsonb_build_object(nm,'[]'::jsonb));
      perform pg_temp.assert('live sale locks name',pg_temp.call(q)#>>'{detail,reason}'='name_used');
      perform public.app_erp_delete_rows(array[(v#>>'{created,0,id}')::uuid]);
      perform pg_temp.ok(pg_temp.save_q(id,leave_bid));
      perform pg_temp.ok(pg_temp.save_q(id,bid));
      perform pg_temp.assert('deleted sale not recreated',pg_temp.runs(id)=1);
      perform pg_temp.ok(pg_temp.save_q(id,jsonb_build_object(nm,'[]'::jsonb)));
      perform pg_temp.assert('name removable, empty list at Bid creates nothing',pg_temp.cell(id,'nm') is null and pg_temp.runs(id)=1);
    end if;
  end loop;
end $$;

-- Two no-list rules on the same table remember runs per rule. A19 with neither title nor number.
select pg_temp.tbl('K','Tasks');
select pg_temp.f('gate','D','checkbox');
select pg_temp.f('to_delivery','K','link','{"target_table_id":"{D}"}');
select pg_temp.rule('open_task','{"table_id":"{D}","kind":"create","name_en":"Open task","trigger":{"field_id":"{gate}","values":true},
  "action":{"target_table_id":"{K}","link_field_id":"{to_delivery}","fills":[]}}');
select pg_temp.rule('close_task','{"table_id":"{D}","kind":"create","name_en":"Close task","ask":false,"trigger":{"field_id":"{gate}","values":false},
  "action":{"target_table_id":"{K}","link_field_id":"{to_delivery}","fills":[]}}');
do $$
declare rid uuid:=gen_random_uuid(); yes jsonb:=pg_temp.j('{"{gate}":true}'); no jsonb:=pg_temp.j('{"{gate}":false}'); v jsonb;
begin
  v:=pg_temp.call(pg_temp.create_q('D',rid,yes));
  perform pg_temp.assert('row_needs_name unwrapped, no field',v#>>'{detail,reason}'='row_needs_name'
    and not (v->'detail'?'field_id') and not exists(select from public.erp_rows r where r.id=rid),v);
  v:=pg_temp.ok(pg_temp.create_q('D',rid,no||pg_temp.j('{"{d_title}":"Delivery"}')));
  perform pg_temp.assert('new row never reaches false',pg_temp.runs(rid)=0);
  perform pg_temp.confirmed(pg_temp.save_q(rid,yes),'true trigger',1);
  v:=pg_temp.ok(pg_temp.save_q(rid,no));
  perform pg_temp.assert('false trigger with ask off',jsonb_array_length(v->'created')=1,v);
  perform pg_temp.ok(pg_temp.save_q(rid,yes));
  perform pg_temp.ok(pg_temp.save_q(rid,no));
  perform pg_temp.assert('one task per stage',pg_temp.runs(rid)=2 and
    (select count(distinct automation_id) from public.erp_automation_runs where source_row=rid)=2);
end $$;

-- Form paths, required fields and attribution. The parent is deliberately not watched.
select pg_temp.f('deliveries','D','link','{"target_table_id":"{S}","multiple":true}');
select pg_temp.keep('new_inq',public.app_erp_save_form(pg_temp.j('{
  "table_id":"{S}","name_en":"Add inquiry","kind":"create","items":[
    {"t":"field","field_id":"{s_title}","required":true},{"t":"field","field_id":"{st}","required":false}]}')));
select pg_temp.keep('edit_inq',public.app_erp_save_form(pg_temp.j('{
  "table_id":"{S}","name_en":"Edit inquiry","kind":"update","items":[{"t":"field","field_id":"{st}","required":false}]}')));
select pg_temp.keep('new_parent',public.app_erp_save_form(pg_temp.j('{
  "table_id":"{D}","name_en":"Add parent","kind":"create","items":[
    {"t":"field","field_id":"{deliveries}","required":true,"new_form":"{new_inq}"}]}')));
select pg_temp.keep('new_sale',public.app_erp_save_form(pg_temp.j('{
  "table_id":"{T}","name_en":"Add sale","kind":"create","items":[{"t":"field","field_id":"{stage}","required":false}]}')));
do $$
declare
  bid jsonb:=pg_temp.j('{"{st}":"bid"}'); rid uuid:=gen_random_uuid(); v jsonb; child uuid; children jsonb:='[]';
  ids jsonb:='[]'; q text; p jsonb; hist jsonb; nm text; first_sale uuid;
begin
  v:=pg_temp.ok(pg_temp.submit_q('new_sale',rid,pg_temp.j('{"{stage}":"new"}')));
  perform pg_temp.assert('sent default does not fire a fill',pg_temp.cell(rid,'stage')='new' and pg_temp.cell(rid,'chained') is null);
  rid:=gen_random_uuid();
  v:=pg_temp.call(pg_temp.submit_q('new_inq',rid,bid));
  perform pg_temp.assert('required checks precede any plan',v#>>'{detail,reason}'='required',v);
  v:=pg_temp.confirmed(pg_temp.submit_q('new_inq',rid,bid||pg_temp.j('{"{s_title}":"Via form"}')),'create form',1);
  first_sale:=(v#>>'{created,0,id}')::uuid;
  hist:=public.app_erp_row_history(rid);
  perform pg_temp.assert('form and automation history separated',
    hist @> pg_temp.j('[{"op":"create","form":{"id":"{new_inq}"}}]') and exists(
      select from jsonb_array_elements(hist) e where e @> pg_temp.j('{"field_id":"{decided}","automation":{"id":"{decision_rule}","name_en":"Decision","active":true}}')
      and not (e?'form')),hist);
  hist:=public.app_erp_row_history(first_sale);
  perform pg_temp.assert('sale created via rule, not via form',hist @> pg_temp.j('[{"op":"create","automation":{"id":"{replacement}"}}]')
    and not exists(select from jsonb_array_elements(hist) e where e?'form'),hist);
  perform pg_temp.assert('settings cleared',coalesce(current_setting('erp.automation_id',true),'')='' and coalesce(current_setting('erp.form_id',true),'')='');
  perform pg_temp.ok(pg_temp.save_q(rid,pg_temp.j('{"{decided}":"2000-01-01"}')));
  v:=pg_temp.ok(pg_temp.submit_q('edit_inq',rid,pg_temp.j('{"{st}":"no"}')),null,'editor');
  perform pg_temp.assert('Bid to No bid refreshes fill alone',v->'cells' @> pg_temp.j('{"{decided_by}":"{editor}"}')
    and v->'cells'->>pg_temp.fx('decided')::text=pg_temp.today() and pg_temp.runs(rid)=1,v);
  hist:=public.app_erp_row_history(rid);
  perform pg_temp.assert('history keeps replaced date with automation',hist @> pg_temp.j('[{"field_id":"{decided}","old":"2000-01-01","automation":{"id":"{decision_rule}"}}]'),hist);
  rid:=gen_random_uuid();
  perform pg_temp.ok(pg_temp.create_q('S',rid,pg_temp.j('{"{s_title}":"Existing"}')));
  perform pg_temp.confirmed(pg_temp.submit_q('edit_inq',rid,bid),'update form',1);
  for i in 1..2 loop
    child:=gen_random_uuid();
    nm:='Child '||i;
    ids:=ids||to_jsonb(child);
    children:=children||jsonb_build_object('id',child,'form',pg_temp.fx('new_inq'),'field',pg_temp.fx('deliveries'),
      'form_version',(select version from public.erp_forms where id=pg_temp.fx('new_inq')),
      'cells',bid||jsonb_build_object(pg_temp.fx('s_title'),nm));
    q:=pg_temp.submit_q('new_parent',gen_random_uuid(),jsonb_build_object(pg_temp.fx('deliveries'),ids),children);
    p:=pg_temp.plan(q,'sub-form x'||i);
    perform pg_temp.assert('one proposal grouped by source',jsonb_array_length(p->'creates')=i and
      p->'creates' @> jsonb_build_array(jsonb_build_object('source',jsonb_build_object('title',nm))),p);
  end loop;
  v:=pg_temp.ok(q,p->>'token');
  perform pg_temp.assert('both child results plus both sales',jsonb_array_length(v->'new_rows')=2 and jsonb_array_length(v->'created')=2
    and pg_temp.runs((ids->>0)::uuid)=1 and pg_temp.runs((ids->>1)::uuid)=1,v);
  perform pg_temp.assert('form replay returns combined result',pg_temp.ok(q)=v);
end $$;

-- A21. Reverse link to the sale and merged sources.
select pg_temp.tbl('O','Offers');
select pg_temp.f('sale_offers','T','link','{"target_table_id":"{O}","multiple":true}');
select pg_temp.f('working','T','person','{"multiple":true}');
select pg_temp.f('revision','O','number');
select pg_temp.f('reference','O','text');
select pg_temp.f('engineers','O','person','{"multiple":true,"assign":true}');
select pg_temp.rule('offer_rule','{
  "table_id":"{T}","kind":"create","name_en":"Technical offer","trigger":{"field_id":"{stage}","values":["offer"]},
  "action":{"target_table_id":"{O}","link_field_id":"{sale_offers_back}","fills":[
    {"field_id":"{revision}","from":[{"t":"fixed","value":0}]},
    {"field_id":"{reference}","from":[{"t":"field","field_id":"{inquiry_no}"}]},
    {"field_id":"{engineers}","from":[{"t":"field","field_id":"{working}"},{"t":"fixed","value":["{manager}"]},{"t":"actor"}]}
  ]}}');
do $$
declare sale uuid:=pg_temp.fx('sale'); offer uuid; v jsonb; members jsonb;
begin
  v:=pg_temp.confirmed(pg_temp.save_q(sale,pg_temp.j('{"{stage}":"offer","{working}":["{follow}","{manager}"]}')),'technical offer',1);
  offer:=(v#>>'{created,0,id}')::uuid;
  members:=pg_temp.cell(offer,'engineers')::jsonb;
  perform pg_temp.assert('inherits inquiry number and revision zero',pg_temp.cell(offer,'reference')=pg_temp.cell(sale,'inquiry_no') and pg_temp.cell(offer,'revision')='0');
  perform pg_temp.assert('reverse link back',pg_temp.edge('sale_offers',sale,offer));
  perform pg_temp.assert('actor, fixed and copied people merged once',members @> pg_temp.j('["{follow}","{manager}","{admin}"]') and jsonb_array_length(members)=3,members);
end $$;

-- Mixed copies. Both languages are used to map options. Match by normalized
-- label even when the source and destination assign different option ids.
select pg_temp.keep('eur',public.app_erp_save_currency('{"iso_code":"EUR","name_fa":"یورو آزاد","decimals":2,"general_rate":600000}'));
select pg_temp.keep('place',public.app_erp_save_city('{"province_code":"AE","name_fa":"شهر الف","name_en":"Test city"}'));
select pg_temp.f('phase','D','single_select','{"options":[{"id":"a","name_fa":"الف"},{"id":"b","name_fa":"ب"}]}');
select pg_temp.f('sizes','D','multi_select','{"options":[
  {"id":"one","name_fa":"کوچک","name_en":"Little"},{"id":"two","name_fa":"بزرگ","name_en":"Large"}]}');
select pg_temp.f('colour','D','single_select','{"options":[{"id":"blue","name_fa":"آبی","name_en":"Blue"},{"id":"red","name_fa":"قرمز","name_en":"Red"}]}');
select pg_temp.f('k_sizes','K','multi_select','{"options":[
  {"id":"grey","name_fa":"کوچک","name_en":"Small"},{"id":"gray","name_fa":"زیاد","name_en":"large"}]}');
select pg_temp.f('k_colour','K','single_select','{"options":[{"id":"azure","name_fa":"آبی","name_en":"Azure"}],"default":"azure"}');
select pg_temp.f('k_active','K','checkbox','{"default":true}');
select pg_temp.f('k_literal','K','checkbox','{"default":true}');
select pg_temp.f('watcher','K','person');
select pg_temp.f('c_d','C','link','{"target_table_id":"{D}","multiple":true}');
select pg_temp.f('c_k','C','link','{"target_table_id":"{K}","multiple":true}');
select pg_temp.f('d_cur','D','currency');
select pg_temp.f('k_cur','K','currency');
select pg_temp.f('d_amount','D','money','{"currency_field_id":"{d_cur}"}');
select pg_temp.f('k_amount','K','money','{"currency_field_id":"{k_cur}"}');
select pg_temp.f('d_prov','D','province');
select pg_temp.f('k_prov','K','province');
select pg_temp.f('d_city','D','city','{"province_field_id":"{d_prov}"}');
select pg_temp.f('k_city','K','city','{"province_field_id":"{k_prov}"}');
do $$
declare ty text; fills jsonb:=pg_temp.j('[
  {"field_id":"{k_sizes}","from":[{"t":"field","field_id":"{sizes}"}]},
  {"field_id":"{k_colour}","from":[{"t":"field","field_id":"{colour}"}]},
  {"field_id":"{k_active}","from":[{"t":"field","field_id":"{gate}"}]},
  {"field_id":"{k_literal}","from":[{"t":"fixed","value":false}]},
  {"field_id":"{watcher}","from":[{"t":"fixed","value":"{inactive}"}]},
  {"field_id":"{c_k_back}","from":[{"t":"field","field_id":"{c_d_back}"}]},
  {"field_id":"{k_cur}","from":[{"t":"field","field_id":"{d_cur}"}]},
  {"field_id":"{k_amount}","from":[{"t":"field","field_id":"{d_amount}"}]},
  {"field_id":"{k_prov}","from":[{"t":"field","field_id":"{d_prov}"}]},
  {"field_id":"{k_city}","from":[{"t":"field","field_id":"{d_city}"}]}
]');
begin
  foreach ty in array array['text','long_text','phone','email','url','number','percent','duration','rating'] loop
    perform pg_temp.f('d_'||ty,'D',ty);
    perform pg_temp.f('k_'||ty,'K',case when ty in ('phone','email','url','long_text') then 'text'
                                      when ty='text' then 'long_text' else ty end);
    fills:=fills||jsonb_build_object('field_id',pg_temp.fx('k_'||ty),
      'from',jsonb_build_array(jsonb_build_object('t','field','field_id',pg_temp.fx('d_'||ty))));
  end loop;
  perform pg_temp.keep('typed',public.app_erp_save_automation(pg_temp.j('{
    "table_id":"{D}","kind":"create","name_en":"Transfer","trigger":{"field_id":"{phase}","values":["a","b"]}}')
    || jsonb_build_object('action',pg_temp.j('{"target_table_id":"{K}","link_field_id":"{to_delivery}"}')||jsonb_build_object('fills',fills))));
end $$;
update public.profiles set active=false where id=pg_temp.fx('inactive');
do $$
declare rid uuid:=gen_random_uuid(); dst uuid; q text; p jsonb; v jsonb; ty text; got jsonb; initial jsonb; ver int;
begin
  q:=pg_temp.create_q('D',rid,pg_temp.j('{
    "{d_title}":"Typed copies","{phase}":"a","{sizes}":["one","two"],"{colour}":"blue",
    "{d_cur}":{"c":"{eur}","r":22},"{d_amount}":123.45,"{d_prov}":"AE","{d_city}":"{place}",
    "{c_d_back}":{"added":["{customer}"],"removed":[]},
    "{d_text}":"ABC","{d_long_text}":"XYZ","{d_email}":"a@b.com","{d_url}":"https://example.org/path","{d_phone}":"09123456789",
    "{d_number}":239,"{d_percent}":10.25,"{d_duration}":135,"{d_rating}":4
  }'));
  p:=pg_temp.plan(q,'typed transfer');
  perform pg_temp.assert('inactive person noted',p#>'{creates,0,notes}' @>
    '[{"k":"inactive_person","field":{"name_en":"watcher"},"value":"Fixture inactive"}]',p);
  v:=pg_temp.ok(q,p->>'token');
  dst:=(v#>>'{created,0,id}')::uuid;
  select cells into got from public.erp_rows where id=dst;
  perform pg_temp.assert('mapped lists, money and place',got @> pg_temp.j('{
    "{k_sizes}":["grey","gray"],"{k_colour}":"azure","{k_cur}":{"c":"{eur}","r":22},"{k_amount}":123.45,"{k_prov}":"AE","{k_city}":"{place}"}'),got);
  perform pg_temp.assert('inactive person skipped and false beats defaults',not (got ?| array[
    pg_temp.fx('watcher')::text,pg_temp.fx('k_active')::text,pg_temp.fx('k_literal')::text]),got);
  perform pg_temp.assert('reverse-side copy linked',pg_temp.edge('c_k',pg_temp.fx('customer'),dst));
  foreach ty in array array['text','long_text','phone','email','url','number','percent','duration','rating'] loop
    perform pg_temp.assert('copy '||ty,pg_temp.cell(rid,'d_'||ty)=pg_temp.cell(dst,'k_'||ty),got);
  end loop;
  perform pg_temp.ok(pg_temp.save_q(rid,pg_temp.j('{"{phase}":"b"}')));
  perform pg_temp.assert('moving between chosen values creates nothing',pg_temp.runs(rid)=1);
  select version into ver from public.erp_rows where id=rid;
  v:=public.app_erp_use_today_rate(rid,pg_temp.fx('d_cur'),ver);
  perform pg_temp.assert('old positional save still sets current rate',v->'cells' @> pg_temp.j('{"{d_cur}":{"c":"{eur}","r":600000}}'),v);
  q:=pg_temp.create_q('D',null,pg_temp.j('{"{d_title}":"No match","{phase}":"b","{colour}":"red"}'));
  p:=pg_temp.plan(q,'unmatched list, server-generated id');
  perform pg_temp.assert('unmatched option named',p#>'{creates,0,notes}' @>
    '[{"k":"no_option","field":{"name_en":"k_colour"},"value":"قرمز"}]',p);
  v:=pg_temp.ok(q,p->>'token');
  perform pg_temp.assert('unmatched option remains empty despite default',pg_temp.cell((v#>>'{created,0,id}')::uuid,'k_colour') is null,v);
  v:=pg_temp.confirmed(pg_temp.create_q('D',gen_random_uuid(),pg_temp.j('{"{d_title}":"No colour","{phase}":"b"}')),'empty source',1);
  perform pg_temp.assert('absent source beats default',pg_temp.cell((v#>>'{created,0,id}')::uuid,'k_colour') is null,v);
  -- Valid in a long_text source, too long for the destination. Refuse after confirmation.
  q:=pg_temp.create_q('D',gen_random_uuid(),pg_temp.j('{"{d_title}":"Refused","{phase}":"a"}')||
    jsonb_build_object(pg_temp.fx('d_long_text'),repeat('x',10001)));
  p:=pg_temp.plan(q,'runtime failure');
  initial:=pg_temp.state();
  v:=pg_temp.call(q,p->>'token');
  perform pg_temp.assert('automation failure names rule, cause and field',v @> pg_temp.j('{
    "error":"22023 erp: invalid input","detail":{"reason":"automation","names":["Transfer"],
    "cause":{"reason":"too_long","field_id":"{k_long_text}"},"cause_field":{"name_en":"k_long_text"}}}'),v);
  perform pg_temp.assert('failure rolls everything back',initial=pg_temp.state());
end $$;
do $$
declare fn text;
begin
  foreach fn in array array['app_erp_create_row','app_erp_save_row','app_erp_submit_form'] loop
    perform pg_temp.assert(fn||' one overload and right grants',(select count(*)=1 and
      bool_and(has_function_privilege('authenticated',oid,'execute') and not has_function_privilege('anon',oid,'execute'))
      from pg_proc where proname=fn and pronamespace='public'::regnamespace));
  end loop;
end $$;
-- A link already taken in a table the editor cannot view. The editor should get
-- the reason without the hidden row's name. An earlier sale in this save must roll back too.
select pg_temp.f('exclusive','T','link','{"target_table_id":"{S}"}');
select pg_temp.keep('exclusive_saved',public.app_erp_save_field(pg_temp.j('{
  "id":"{exclusive_back}","table_id":"{S}","config":{"multiple":false}}')));
select pg_temp.rule('conflict_rule','{
  "table_id":"{S}","kind":"create","name_en":"Exclusive","ask":false,"position":19,
  "trigger":{"field_id":"{st}","values":["bid"]},
  "action":{"target_table_id":"{T}","link_field_id":"{exclusive}","fills":[]}}');
select pg_temp.keep('clash',public.app_erp_create_row(pg_temp.fx('S'),null,pg_temp.j('{"{s_title}":"Clash source"}')));
select pg_temp.keep('taken',public.app_erp_create_row(pg_temp.fx('T'),null,pg_temp.j('{"{t_title}":"Private sale","{exclusive}":["{clash}"]}')));
do $$
declare
  q text:=pg_temp.save_q(pg_temp.fx('clash'),pg_temp.j('{"{st}":"bid"}'));
  initial jsonb:=pg_temp.state(); p jsonb; v jsonb;
begin
  p:=pg_temp.plan(q,'mixed confirmation','editor');
  perform pg_temp.assert('also previews rules that skip confirmation',jsonb_array_length(p->'creates')=2,p);
  v:=pg_temp.call(q,p->>'token','editor');
  perform pg_temp.assert('hidden row name omitted on conflict',v @> '{"detail":{"reason":"automation","names":["Exclusive"],"cause":{"reason":"link_single"}}}'
    and not (v#>'{detail,cause}' ?| array['names','conflicts']) and v::text not like '%Private sale%',v);
  p:=pg_temp.plan(q,'same conflict as builder');
  v:=pg_temp.call(q,p->>'token');
  perform pg_temp.assert('builder sees conflicting title',v#>'{detail,cause,names}' @> '["Private sale"]',v);
  perform pg_temp.assert('late failure rolls back earlier rules too',pg_temp.state()=initial);
end $$;
set local transaction_read_only=on;
select pg_temp.assert('read only save refused',left(pg_temp.call(pg_temp.save_q(pg_temp.fx('inq'),pg_temp.j('{"{st}":"open"}')))->>'error',5)='25006');
rollback;
