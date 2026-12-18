-- FR-105 addition (spec §14): rules on any field (filled / changed / cleared), finished rows on request, skipped rows.
-- Disposable clone only, migrations through 20261217120000. Everything rolls back. Fixture: erp-automations-run.sql.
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
create function pg_temp.rows_linked(rid uuid) returns int language sql as $$
  select count(*)::int from public.erp_links where to_row=rid and field_id=pg_temp.fx('to_src') and deleted_at is null;
$$;
create function pg_temp.line(rid uuid) returns text language sql as $$ select pg_temp.cell(rid,'log'); $$;
create function pg_temp.new_row(k text, cells text) returns void language sql as $$
  select pg_temp.login('admin');
  insert into sl_fx values(k,(pg_temp.ok(pg_temp.create_q('W',gen_random_uuid(),pg_temp.j(cells)))->>'id')::uuid);
$$;
-- a "fill" rule that writes its own name into Log, so each test sees which rule ran
create function pg_temp.log_rule(k text, trig text, vals text) returns void language sql as $$
  select pg_temp.rule(k,format('{"table_id":"{W}","kind":"fill","name_en":"%s","trigger":{"field_id":"{%s}","values":%s},
    "action":{"fills":[{"field_id":"{log}","from":[{"t":"fixed","value":"%s"}]}]}}',k,trig,vals,k));
$$;
create function pg_temp.off(k text) returns void language plpgsql as $$
begin
  perform pg_temp.login('admin');
  perform public.app_erp_retire_automation(pg_temp.fx(k),false);
  -- out of the way of the limit of 20 rules per table, which counts switched-off rules too
  update public.erp_automations set table_id=pg_temp.fx('C') where id=pg_temp.fx(k) and table_id=pg_temp.fx('W');
end; $$;

select pg_temp.login('admin');
select pg_temp.f('t_state','T','single_select','{"options":[{"id":"go","name_en":"Working","name_fa":"در جریان"},{"id":"won","name_en":"Finished","name_fa":"تمام"},{"id":"cancel","name_en":"Cancelled","name_fa":"لغو"}]}');
select public.app_erp_save_table_work(pg_temp.fx('T'),pg_temp.j('{"finished":{"field_id":"{t_state}","options":["won","cancel"]},"reminders":[]}'));
select pg_temp.assert('finished statuses are set',(select work#>'{finished,options}' from public.erp_tables where id=pg_temp.fx('T'))='["won","cancel"]');

-- ---- a table with one field of each kind
select pg_temp.tbl('W','Watched');
select pg_temp.f('log','W','text');
select pg_temp.f('w_text','W','text');
select pg_temp.f('w_num','W','number');
select pg_temp.f('w_date','W','date');
select pg_temp.f('w_person','W','person');
select pg_temp.f('w_people','W','person','{"multiple":true}');
select pg_temp.f('w_tags','W','multi_select','{"options":[{"id":"a","name_en":"A","name_fa":"آ"},{"id":"b","name_en":"B","name_fa":"ب"}]}');
select pg_temp.f('w_def','W','single_select','{"options":[{"id":"x","name_en":"X","name_fa":"ایکس"},{"id":"y","name_en":"Y","name_fa":"وای"}],"default":"x"}');
select pg_temp.f('w_yes','W','checkbox');
select pg_temp.f('w_names','W','names');
select pg_temp.f('w_link','W','link','{"target_table_id":"{C}","multiple":true}');
select pg_temp.f('w_prov','W','province');
select pg_temp.f('w_city','W','city','{"province_field_id":"{w_prov}"}');
select pg_temp.f('w_no','W','auto_number');
insert into sl_fx select 'w_made',id from public.erp_fields where table_id=pg_temp.fx('W') and type='created_at';
select pg_temp.keep('place',public.app_erp_save_city('{"province_code":"AE","name_fa":"شهر الف","name_en":"Test city"}'));

-- ---- what can be saved
do $$
declare k text; h text:='{"table_id":"{W}","kind":"fill","name_en":"Try","trigger":{"field_id":"{%s}","values":%s},"action":{"fills":[{"field_id":"{%s}","from":[%s]}]}}';
  fx text:='{"t":"fixed","value":"z"}';
begin
  foreach k in array array['w_no','w_made'] loop
    perform pg_temp.assert('not watchable: '||k,pg_temp.reason(pg_temp.save_rule_q(format(h,k,'"changed"','log',fx)))='rule_trigger');
  end loop;
  perform pg_temp.assert('yes/no keeps yes / no',pg_temp.reason(pg_temp.save_rule_q(format(h,'w_yes','"changed"','log',fx)))='rule_trigger');
  perform pg_temp.assert('a date has no values',pg_temp.reason(pg_temp.save_rule_q(format(h,'w_date','["a"]','log',fx)))='rule_trigger');
  perform pg_temp.assert('a date is not yes / no',pg_temp.reason(pg_temp.save_rule_q(format(h,'w_date','true','log',fx)))='rule_trigger');
  perform pg_temp.assert('an empty value list',pg_temp.reason(pg_temp.save_rule_q(format(h,'w_def','[]','log',fx)))='rule_trigger');
  perform pg_temp.assert('an unknown moment',pg_temp.reason(pg_temp.save_rule_q(format(h,'w_date','"often"','log',fx)))='bad_value');
  -- A43: today into a watched date, by the rule itself
  perform pg_temp.assert('own field: filled',pg_temp.reason(pg_temp.save_rule_q(format(h,'w_date','"filled"','w_date','{"t":"today"}')))='rule_chain');
  perform pg_temp.assert('own field: changed',pg_temp.reason(pg_temp.save_rule_q(format(h,'w_date','"changed"','w_date','{"t":"today"}')))='rule_chain');
  perform pg_temp.assert('a province fill clears the watched city',pg_temp.reason(pg_temp.save_rule_q(format(h,'w_city','"cleared"','w_prov','{"t":"fixed","value":"AE"}')))='rule_chain');
end $$;
do $$
begin
  perform pg_temp.login('admin');
  perform pg_temp.log_rule('watch text','w_text','"filled"');
  perform pg_temp.assert('another rule may not write it',pg_temp.reason(pg_temp.save_rule_q('{"table_id":"{W}","kind":"fill","name_en":"Try","trigger":{"field_id":"{w_num}","values":"changed"},
    "action":{"fills":[{"field_id":"{w_text}","from":[{"t":"fixed","value":"z"}]}]}}'))='rule_chain');
  perform pg_temp.off('watch text');
  -- the link a create rule sets, seen from either table
  perform pg_temp.assert('a create rule sets the watched link',pg_temp.reason(pg_temp.save_rule_q('{"table_id":"{T}","kind":"fill","name_en":"Try","trigger":{"field_id":"{to_src}","values":"filled"},
    "action":{"fills":[{"field_id":"{inquiry_no}","from":[{"t":"fixed","value":"z"}]}]}}'))='rule_chain');
  perform pg_temp.assert('and its other end',pg_temp.reason(pg_temp.save_rule_q('{"table_id":"{S}","kind":"fill","name_en":"Try","trigger":{"field_id":"{to_src_back}","values":"changed"},
    "action":{"fills":[{"field_id":"{s_title}","from":[{"t":"fixed","value":"z"}]}]}}'))='rule_chain');
  perform pg_temp.assert('"is filled in" on a field with a default can''t create',pg_temp.reason(pg_temp.save_rule_q('{"table_id":"{W}","kind":"create","name_en":"Try","trigger":{"field_id":"{w_def}","values":"filled"},
    "action":{"target_table_id":"{C}","link_field_id":"{w_link_back}","fills":[]}}'))='rule_default');
  perform pg_temp.assert('only update rules keep the finished switch',(select not (action ? 'finished') from public.erp_automations where id=pg_temp.fx('bid_rule')));
end $$;

-- ---- filled / changed / cleared for each kind of field
do $$
declare r record; w uuid; n int:=0;
begin
  for r in select * from (values
      ('w_text','"a"','"b"'),('w_num','1','2'),('w_date','"2027-01-01"','"2027-01-02"'),('w_person','"{follow}"','"{manager}"'),
      ('w_people','["{follow}"]','["{follow}","{manager}"]'),('w_tags','["a"]','["a","b"]'),('w_def','"y"','"x"'),
      ('w_names','[{"id":"11111111-1111-4111-8111-111111111111","text":"one"}]','[{"id":"11111111-1111-4111-8111-111111111111","text":"two"}]'),
      ('w_link','["{customer}"]','["{customer}","{customer2}"]')) v(k,a,b) loop
    n:=n+1;
    perform pg_temp.login('admin');
    if n=1 then insert into sl_fx values('customer2',(public.app_erp_create_row(pg_temp.fx('C'),null,pg_temp.j('{"{c_title}":"Two"}'))->>'id')::uuid); end if;
    perform pg_temp.log_rule('filled'||n,r.k,'"filled"');
    perform pg_temp.new_row('w'||n,'{"{w_title}":"Row","{w_def}":null}');
    w:=pg_temp.fx('w'||n);
    perform pg_temp.assert(r.k||': nothing on an empty new row',pg_temp.line(w) is null);
    perform pg_temp.ok(pg_temp.save_q(w,pg_temp.j('{"{'||r.k||'}":'||r.a||'}')));
    perform pg_temp.assert(r.k||': filled in runs',pg_temp.line(w)='filled'||n,to_jsonb(pg_temp.line(w)));
    perform pg_temp.ok(pg_temp.save_q(w,pg_temp.j('{"{log}":null}')));
    perform pg_temp.ok(pg_temp.save_q(w,pg_temp.j('{"{'||r.k||'}":'||r.b||'}')));
    perform pg_temp.assert(r.k||': another value is not "filled in"',pg_temp.line(w) is null);
    perform pg_temp.off('filled'||n);
    perform pg_temp.login('admin');
    perform pg_temp.log_rule('changed'||n,r.k,'"changed"');
    perform pg_temp.log_rule('cleared'||n,r.k,'"cleared"');
    perform pg_temp.ok(pg_temp.save_q(w,pg_temp.j('{"{'||r.k||'}":'||r.b||',"{w_title}":"Same"}')));
    perform pg_temp.assert(r.k||': the same value sent again is no change',pg_temp.line(w) is null);
    perform pg_temp.ok(pg_temp.save_q(w,pg_temp.j('{"{'||r.k||'}":'||r.a||'}')));
    perform pg_temp.assert(r.k||': changed runs, cleared does not',pg_temp.line(w)='changed'||n,to_jsonb(pg_temp.line(w)));
    perform pg_temp.off('changed'||n);
    perform pg_temp.ok(pg_temp.save_q(w,pg_temp.j('{"{'||r.k||'}":'||case when r.a like '[%' then '[]' else 'null' end||'}')));
    perform pg_temp.assert(r.k||': cleared runs',pg_temp.line(w)='cleared'||n,to_jsonb(pg_temp.line(w)));
    perform pg_temp.off('cleared'||n);
  end loop;
end $$;

-- ---- A39: new rows; A41: links from the other table; A42: cities
do $$
declare w uuid; c uuid;
begin
  perform pg_temp.login('admin');
  perform pg_temp.log_rule('def changed','w_def','"changed"');
  perform pg_temp.new_row('n1','{"{w_title}":"Default"}');
  perform pg_temp.assert('a default value does not run a rule',pg_temp.cell(pg_temp.fx('n1'),'w_def')='x' and pg_temp.line(pg_temp.fx('n1')) is null);
  perform pg_temp.new_row('n2','{"{w_title}":"Typed","{w_def}":"y"}');
  perform pg_temp.assert('a value typed on a new row is a change',pg_temp.line(pg_temp.fx('n2'))='def changed');
  perform pg_temp.off('def changed');
  perform pg_temp.login('admin');
  perform pg_temp.log_rule('link filled','w_link','"filled"');
  perform pg_temp.new_row('n3','{"{w_title}":"Linked","{w_link}":["{customer}"]}');
  perform pg_temp.assert('a link on a new row is filled in',pg_temp.line(pg_temp.fx('n3'))='link filled');
  perform pg_temp.ok(pg_temp.save_q(pg_temp.fx('customer2'),pg_temp.j('{"{w_link_back}":{"added":["{n1}"],"removed":[]}}')));
  perform pg_temp.assert('a link made in the other table does not run it',pg_temp.edge('w_link',pg_temp.fx('n1'),pg_temp.fx('customer2')) and pg_temp.line(pg_temp.fx('n1')) is null);
  perform pg_temp.off('link filled');
  perform pg_temp.login('admin');
  perform pg_temp.new_row('n4','{"{w_title}":"City","{w_prov}":"AE","{w_city}":"{place}"}');
  perform pg_temp.login('admin');
  perform pg_temp.log_rule('city cleared','w_city','"cleared"');
  perform pg_temp.ok(pg_temp.save_q(pg_temp.fx('n4'),pg_temp.j('{"{w_prov}":null}')));
  perform pg_temp.assert('a city cleared by its province',pg_temp.cell(pg_temp.fx('n4'),'w_city') is null and pg_temp.line(pg_temp.fx('n4'))='city cleared');
end $$;

-- ---- A40: create rules; the plan says what started them
do $$
declare s uuid; v jsonb; p jsonb; q text;
begin
  perform pg_temp.off('bid_rule');
  perform pg_temp.login('admin');
  perform pg_temp.rule('by_date','{"table_id":"{S}","kind":"create","name_en":"Deadline to Sales","trigger":{"field_id":"{deadline}","values":"changed"},
    "action":{"target_table_id":"{T}","link_field_id":"{to_src}","fills":[]}}');
  insert into sl_fx values('cr',(public.app_erp_create_row(pg_temp.fx('S'),null,pg_temp.j('{"{s_title}":"Dated"}'))->>'id')::uuid);
  s:=pg_temp.fx('cr');
  q:=pg_temp.save_q(s,pg_temp.j('{"{deadline}":"2027-01-01"}'));
  p:=pg_temp.plan(q,'a date',  'admin');
  perform pg_temp.assert('the plan names the moment',p#>'{creates,0,trigger}' @> '{"on":"changed","value":null}',p);
  perform pg_temp.ok(q,p->>'token');
  perform pg_temp.assert('one sale',pg_temp.rows_linked(s)=1);
  v:=pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{deadline}":"2027-01-02"}')));
  perform pg_temp.assert('a second change creates nothing and asks nothing',pg_temp.rows_linked(s)=1 and not v ? 'created',v);
  perform pg_temp.off('by_date');
  -- names added later: "is filled in" is a state, "changes" is not
  perform pg_temp.login('admin');
  perform pg_temp.rule('by_names','{"table_id":"{S}","kind":"create","name_en":"Named","trigger":{"field_id":"{deadline}","values":"changed"},
    "action":{"target_table_id":"{T}","link_field_id":"{to_src}","names_field_id":"{nm}","fills":[]}}');
  perform pg_temp.ok(pg_temp.save_q(s,jsonb_build_object(pg_temp.fx('nm'),pg_temp.names(1))));
  perform pg_temp.assert('changes: new names alone create nothing',pg_temp.rows_linked(s)=1);
  perform pg_temp.login('admin');
  perform public.app_erp_save_automation(pg_temp.j('{"id":"{by_names}","table_id":"{S}","kind":"create","name_en":"Named","trigger":{"field_id":"{deadline}","values":"filled"}}'));
  v:=pg_temp.confirmed(pg_temp.save_q(s,jsonb_build_object(pg_temp.fx('nm'),
    (select r.cells->pg_temp.fx('nm')::text from public.erp_rows r where r.id=s)||jsonb_build_object('id',gen_random_uuid(),'text','Later'))),'filled: a new name',1);
  perform pg_temp.assert('only the new name',v#>>'{created,0,title}'='Later',v);
  perform pg_temp.off('by_names');
end $$;

-- ---- D23, D24: the owner's case, Bid -> No bid -> Bid
do $$
declare s uuid; a uuid; b uuid; v jsonb; p jsonb; q text; u text:='{"table_id":"{S}","kind":"update","name_en":"%s","trigger":{"field_id":"{st}","values":["%s"]},
    "action":{"target_table_id":"{T}","link_field_id":"{to_src}","fills":[{"field_id":"{t_state}","from":[{"t":"fixed","value":"%s"}]}]%s}}';
begin
  perform pg_temp.login('admin');
  perform public.app_erp_retire_automation(pg_temp.fx('bid_rule'),true);
  insert into sl_fx values('own',(public.app_erp_create_row(pg_temp.fx('S'),null,pg_temp.j('{"{s_title}":"SVG"}')||jsonb_build_object(pg_temp.fx('nm'),pg_temp.names(2)))->>'id')::uuid);
  s:=pg_temp.fx('own');
  v:=pg_temp.confirmed(pg_temp.save_q(s,pg_temp.j('{"{st}":"bid"}')),'bid',2);
  a:=(v#>>'{created,0,id}')::uuid; b:=(v#>>'{created,1,id}')::uuid;
  perform pg_temp.login('admin');
  perform pg_temp.rule('leave',format(u,'Leaving Bid','no','cancel',''));
  perform pg_temp.rule('back',format(u,'Back to Bid','bid','go',''));
  q:=pg_temp.save_q(s,pg_temp.j('{"{st}":"no"}')); p:=pg_temp.plan(q,'no bid'); v:=pg_temp.ok(q,p->>'token');
  perform pg_temp.assert('cancelled, nothing skipped',pg_temp.cell(a,'t_state')='cancel' and pg_temp.cell(b,'t_state')='cancel' and not v ? 'skipped',v);
  v:=pg_temp.ok(pg_temp.save_q(s,pg_temp.j('{"{st}":"bid"}')));
  perform pg_temp.assert('off: finished rows stay and are named',pg_temp.cell(a,'t_state')='cancel'
    -- both sales share created_at, so link order ties on random ids: compare as a set
    and (select jsonb_agg(x order by x) from jsonb_array_elements(v#>'{skipped,0,names}') x)='["Sale 1","Sale 2"]' and v#>>'{skipped,0,target,name_en}'='Sales' and not v ? 'updated',v);
  perform pg_temp.login('admin');
  perform public.app_erp_save_automation(pg_temp.j(format(replace(u,'{"table_id"','{"id":"{back}","table_id"'),'Back to Bid','bid','go',',"finished":true')));
  perform pg_temp.assert('the switch is stored',(select action->'finished'='true' from public.erp_automations where id=pg_temp.fx('back')));
  q:=pg_temp.save_q(s,pg_temp.j('{"{st}":"no"}')); v:=pg_temp.ok(q);
  perform pg_temp.assert('already cancelled: no question, nothing skipped',not v ? 'skipped',v);
  q:=pg_temp.save_q(s,pg_temp.j('{"{st}":"bid"}')); p:=pg_temp.plan(q,'bid again'); v:=pg_temp.ok(q,p->>'token');
  perform pg_temp.assert('on: both sales work again',pg_temp.cell(a,'t_state')='go' and pg_temp.cell(b,'t_state')='go' and jsonb_array_length(v->'updated')=2 and not v ? 'skipped',v);
  perform pg_temp.assert('switch refuses other values',pg_temp.reason(pg_temp.save_rule_q(format(u,'Try','open','go',',"finished":"yes"')))='bad_value');
end $$;
rollback;
