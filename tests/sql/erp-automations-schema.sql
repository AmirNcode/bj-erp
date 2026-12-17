-- ERP automations (FR-105) Task 3a: rules, their checks (§5.2, A17, A18), the builder functions and the guards (§5.5).
-- Run ONLY in a disposable database clone (every migration up to 20261215120002 applied), as supabase_admin.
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
-- runs p_sql as p_key; the jsonb result, or {"error": "<sqlstate> <message>", "detail": <detail json or null>}
create function pg_temp.rd(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare d text; v_out jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute p_sql into v_out;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v_out:=jsonb_build_object('error',sqlstate||' '||sqlerrm,'detail',case when d like '{%' then d::jsonb end);
  end;
  execute 'reset role'; return v_out;
end; $$;
create function pg_temp.why(p_d jsonb) returns text language sql as $$
  select case when p_d ? 'error' then coalesce(p_d->'detail'->>'reason',p_d->>'error') else 'ok' end;
$$;
create function pg_temp.sub(p text) returns text language plpgsql as $$
declare r record;
begin
  for r in select k,id from sl_fx loop p:=replace(p,'{'||r.k||'}',r.id::text); end loop;
  return p;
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
-- a link pair made on p_table; the field on the other side is stored as p_key||'_back'
create function pg_temp.lnk(p_key text,p_table text,p_to text) returns void language plpgsql as $$
begin
  perform pg_temp.mkx(p_key,p_table,'link',p_key,jsonb_build_object('target_table_id',pg_temp.fx(p_to)));
  insert into sl_fx select p_key||'_back',(config->>'reverse_field_id')::uuid from public.erp_fields where id=pg_temp.fx(p_key);
end; $$;
-- single-select options with fixed ids: opts('bid:Bid,lost:Lost')
create function pg_temp.opts(p text) returns jsonb language sql as $$
  select jsonb_build_object('options',(select jsonb_agg(jsonb_build_object('id',split_part(x,':',1),'name_fa',split_part(x,':',2),'name_en',split_part(x,':',2)))
    from unnest(string_to_array(p,',')) x));
$$;
-- save a rule as p_user ({key} placeholders); the jsonb result
create function pg_temp.sv(p_user text,p_json text) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select public.app_erp_save_automation(%L::jsonb)',pg_temp.sub(p_json)));
$$;
-- save as admin, keep the id as p_key, expect ok
create function pg_temp.keep(p_key text,p_json text) returns void language plpgsql as $$
declare v jsonb := pg_temp.sv('admin',p_json);
begin
  if v ? 'error' then raise exception 'FAIL keep %: %',p_key,v; end if;
  insert into sl_fx values(p_key,(v->>'id')::uuid);
end; $$;
create function pg_temp.retire(p_user text,p_key text,p_active boolean) returns jsonb language sql as $$
  select pg_temp.rd(p_user,format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_automation(%L,%L::boolean)) x',pg_temp.fx(p_key),p_active));
$$;
-- refused with p_reason
create function pg_temp.try(p_label text,p_json text,p_reason text) returns void language sql as $$
  select pg_temp.expect(p_label,pg_temp.why(pg_temp.sv('admin',p_json)),p_reason);
$$;
-- accepted (then deleted, so it watches nothing and does not count against the limit)
create function pg_temp.good(p_label text,p_json text) returns void language plpgsql as $$
declare v jsonb := pg_temp.sv('admin',p_json);
begin
  perform pg_temp.expect(p_label,pg_temp.why(v),'ok');
  delete from public.erp_automations where id=(v->>'id')::uuid;
end; $$;
-- the detail of a refused save
create function pg_temp.det(p_json text) returns jsonb language sql as $$ select pg_temp.sv('admin',p_json)->'detail'; $$;
-- shorthands for rule texts
create function pg_temp.fl(p_target text,p_src text) returns text language sql as $$
  select '{"field_id":"{'||p_target||'}","from":['||p_src||']}';
$$;
create function pg_temp.sf(p_field text) returns text language sql as $$ select '{"t":"field","field_id":"{'||p_field||'}"}'; $$;
create function pg_temp.sx(p_value text) returns text language sql as $$ select '{"t":"fixed","value":'||p_value||'}'; $$;
-- a create rule S -> T linked by to_src: trigger json, fills (a json array text), extra action keys (leading comma)
create function pg_temp.cr(p_name text,p_trig text,p_fills text,p_extra text default '') returns text language sql as $$
  select '{"table_id":"{S}","kind":"create","name_en":"'||p_name||'","trigger":'||p_trig||',"action":{"target_table_id":"{T}","link_field_id":"{to_src}"'||p_extra||',"fills":'||p_fills||'}}';
$$;
-- a fill rule on S
create function pg_temp.fr(p_name text,p_trig text,p_fills text) returns text language sql as $$
  select '{"table_id":"{S}","kind":"fill","name_en":"'||p_name||'","trigger":'||p_trig||',"action":{"fills":'||p_fills||'}}';
$$;
create function pg_temp.tg(p_field text,p_vals text) returns text language sql as $$
  select '{"field_id":"{'||p_field||'}","values":'||p_vals||'}';
$$;
create function pg_temp.savef(p_json text) returns jsonb language sql as $$
  select pg_temp.rd('admin',format('select public.app_erp_save_field(%L::jsonb)',pg_temp.sub(p_json)));
$$;
create function pg_temp.names_of(p_d jsonb) returns text language sql as $$ select (p_d->'names')::text; $$;

-- ---------------------------------------------------------------- fixture
do $$
declare v_c uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_c2 uuid:=gen_random_uuid(); v_d2 uuid:=gen_random_uuid(); who record;
begin
  insert into public.companies(id,name) values(v_c,'ERP automations fixture'),(v_c2,'ERP automations other company');
  insert into sl_fx values('company',v_c);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(v_d,v_c,'آزمایش','Fixture HQ','office','AU'),(v_d2,v_c2,'دیگر','Other HQ','office','AV');
  for who in select * from (values ('admin','9991503001',1),('u_plain','9991503002',1),('p_act','9991503003',1),('p_off','9991503004',1),('p_other','9991503005',2)) t(k,code,co) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),case when who.co=1 then v_c else v_c2 end,case when who.co=1 then v_d else v_d2 end,
             who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
end $$;
insert into sl_fx select 'M1',(pg_temp.rd('admin',$q$select public.app_erp_save_module('{"name_fa":"AU M1","name_en":"AU M1 EN"}')$q$)->>'id')::uuid;
insert into sl_fx select 'M2',(pg_temp.rd('admin',$q$select public.app_erp_save_module('{"name_fa":"AU M2","name_en":"AU M2 EN"}')$q$)->>'id')::uuid;
insert into sl_fx select 'M3',(pg_temp.rd('admin',$q$select public.app_erp_save_module('{"name_fa":"AU M3","name_en":"AU M3 EN"}')$q$)->>'id')::uuid;
select pg_temp.tbl('S','M1','Inquiries','Inquiries EN');
select pg_temp.tbl('T','M1','Sales','Sales EN');
select pg_temp.tbl('C','M1','Customers','Customers EN');
select pg_temp.tbl('Q','M2','Orders','Orders EN');
select pg_temp.tbl('Z','M2','Zeds','Zeds EN');
select pg_temp.tbl('T9','M1','Gone','Gone EN');
select pg_temp.tbl('T10','M3','Gone module','Gone module EN');
insert into sl_fx select 'f_tname',primary_field_id from public.erp_tables where id=pg_temp.fx('T');
-- source table S
select pg_temp.mkx('st','S','single_select','Status',pg_temp.opts('bid:Bid,lost:Lost,new:New,old:Old'));
select pg_temp.mkx('st2','S','single_select','Status two',pg_temp.opts('a:A,b:B'));
select pg_temp.mkx('st3','S','single_select','Status three',pg_temp.opts('p:P,q:Q'));
select pg_temp.mkx('st4','S','single_select','Status four',pg_temp.opts('p:P,q:Q')||'{"default":"p"}');
select pg_temp.mkx('ck','S','checkbox','Check','{}');
select pg_temp.mkx('ck2','S','checkbox','Check two','{}');
select pg_temp.mkx('ck3','S','checkbox','Check three','{"default":true}');
select pg_temp.mkx('nm','S','names','Names','{}');
select pg_temp.mkx('txt','S','text','Note','{}');
select pg_temp.mkx('lng','S','long_text','Long','{}');
select pg_temp.mkx('num','S','number','Number','{}');
select pg_temp.mkx('cur','S','currency','Currency','{}');
select pg_temp.mkx('cur2','S','currency','Currency two','{}');
select pg_temp.mkx('amt','S','money','Amount',jsonb_build_object('currency_field_id',pg_temp.fx('cur')));
select pg_temp.mkx('pers','S','person','Person','{}');
select pg_temp.mkx('pm','S','person','People','{"multiple":true}');
select pg_temp.mkx('prov','S','province','Province','{}');
select pg_temp.mkx('city','S','city','City',jsonb_build_object('province_field_id',pg_temp.fx('prov')));
select pg_temp.mkx('autono','S','auto_number','No','{}');
select pg_temp.lnk('s_cust','S','C');
select pg_temp.mkx('s_cust_m','S','link','Customers many',jsonb_build_object('target_table_id',pg_temp.fx('C'),'multiple',true));
-- target table T
select pg_temp.mkx('t_txt','T','text','T text','{}');
select pg_temp.mkx('t_num','T','number','T number','{}');
select pg_temp.mkx('t_cur','T','currency','T currency','{}');
select pg_temp.mkx('t_amt','T','money','T amount',jsonb_build_object('currency_field_id',pg_temp.fx('t_cur')));
select pg_temp.mkx('t_pers','T','person','T person','{}');
select pg_temp.mkx('t_pm','T','person','T people','{"multiple":true}');
select pg_temp.mkx('t_prov','T','province','T province','{}');
select pg_temp.mkx('t_city','T','city','T city',jsonb_build_object('province_field_id',pg_temp.fx('t_prov')));
select pg_temp.mkx('t_date','T','date','T date','{}');
select pg_temp.mkx('t_chk','T','checkbox','T check','{}');
select pg_temp.mkx('t_sel','T','single_select','T select',pg_temp.opts('x:X,y:Y'));
select pg_temp.mkx('t_st','T','single_select','T status',pg_temp.opts('won:Won,other:Other'));
select pg_temp.mkx('t_lng','T','long_text','T long','{}');
select pg_temp.mkx('t_auto','T','auto_number','T no','{}');
select pg_temp.mkx('t_nm','T','names','T names','{}');
select pg_temp.mkx('t_old','T','text','T old','{}');
select pg_temp.lnk('to_src','T','S');
select pg_temp.lnk('to_src2','T','S');
select pg_temp.lnk('t_cust','T','C');
select pg_temp.lnk('t_cust2','T','C');
select pg_temp.mkx('t_cust_m','T','link','Customers many',jsonb_build_object('target_table_id',pg_temp.fx('C'),'multiple',true));
select pg_temp.lnk('to_q','T','Q');
-- Q / Z
select pg_temp.mkx('q_st','Q','single_select','Q status',pg_temp.opts('go:Go,stop:Stop'));
select pg_temp.mkx('z_st','Z','single_select','Z status',pg_temp.opts('z1:One'));
select pg_temp.mkx('z_txt','Z','text','Z text','{}');
-- the reverse of to_src2 allows one row only; the reverse of t_cust2 (on C) too
select pg_temp.expect('fixture: to_src2 back single',pg_temp.why(pg_temp.savef('{"id":"{to_src2_back}","table_id":"{S}","config":{"multiple":false}}')),'ok');
select pg_temp.expect('fixture: t_cust2 back single',pg_temp.why(pg_temp.savef('{"id":"{t_cust2_back}","table_id":"{C}","config":{"multiple":false}}')),'ok');
-- retire an option and a field, a table and a module
select pg_temp.expect('fixture: option old retired',pg_temp.why(pg_temp.savef('{"id":"{st}","table_id":"{S}","config":'||pg_temp.opts('bid:Bid,lost:Lost,new:New')::text||'}')),'ok');
select pg_temp.expect('fixture: t_old retired',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_field(%L,false)) x',pg_temp.fx('t_old')))),'ok');
select pg_temp.expect('fixture: T9 retired',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_table(%L,true)) x',pg_temp.fx('T9')))),'ok');
select pg_temp.expect('fixture: M3 retired',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_module(%L,true)) x',pg_temp.fx('M3')))),'ok');

-- ---------------------------------------------------------------- a sound rule
select pg_temp.keep('R1',pg_temp.cr('Bid creates sales',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sf('txt'))||']'));
select pg_temp.expect('R1 shape',(select (jsonb_build_object('v',v->>'version','a',v->>'active','w',v->'warnings','p',v->'people','ask',v->>'ask','kind',v->>'kind'))::text
  from (select pg_temp.rd('admin',format('select public.app_erp_automations(%L)',pg_temp.fx('S')))->0 as v) x),
  '{"a": "true", "p": {}, "v": "1", "w": [], "ask": "true", "kind": "create"}');
select pg_temp.expect('R1: primary name fill added',(select jsonb_array_length(v->'action'->'fills')::text||(v->'action'->'fills'->1->'from'->0->>'t')
  from (select pg_temp.rd('admin',format('select public.app_erp_automations(%L)',pg_temp.fx('S')))->0 as v) x),'2name');
select pg_temp.expect('R1: primary fill targets the name field',(select (v->'action'->'fills'->1->>'field_id')=pg_temp.fx('f_tname')::text
  from (select pg_temp.rd('admin',format('select public.app_erp_automations(%L)',pg_temp.fx('S')))->0 as v) x)::text,'true');
select pg_temp.try('name_taken','{"table_id":"{S}","kind":"fill","name_en":"bid creates SALES","trigger":'||pg_temp.tg('st','["lost"]')||',"action":{"fills":[]}}','name_taken');
select pg_temp.expect('save again without change: version stays',pg_temp.sv('admin','{"id":"{R1}","table_id":"{S}","name_en":"Bid creates sales"}')->>'version','1');
select pg_temp.expect('content change: version + 1',pg_temp.sv('admin','{"id":"{R1}","table_id":"{S}","ask":false}')->>'version','2');
select pg_temp.expect('ask back on',pg_temp.sv('admin','{"id":"{R1}","table_id":"{S}","ask":true}')->>'version','3');
select pg_temp.expect('position only: version stays',pg_temp.sv('admin','{"id":"{R1}","table_id":"{S}","position":5}')->>'version','3');
select pg_temp.expect('log: create + updates',(select count(*)::text from public.erp_changes where entity='automation' and entity_id=pg_temp.fx('R1')),'4');
select pg_temp.expect('idempotent client_op',(select (pg_temp.sv('admin','{"table_id":"{S}","kind":"fill","name_en":"Once","client_op":"00000000-0000-4000-8000-0000000000a1","trigger":'||pg_temp.tg('lng','["x"]')||',"action":{"fills":[]}}')->>'error') is not null)::text,'true');
select pg_temp.keep('Once','{"table_id":"{S}","kind":"fill","name_en":"Once","client_op":"00000000-0000-4000-8000-0000000000a2","trigger":'||pg_temp.tg('st','["lost"]')||',"action":{"fills":['||pg_temp.fl('txt',pg_temp.sx('"seen"'))||']}}');
select pg_temp.expect('same client_op returns the stored answer',pg_temp.sv('admin','{"table_id":"{S}","kind":"fill","name_en":"Other name","client_op":"00000000-0000-4000-8000-0000000000a2","trigger":'||pg_temp.tg('st','["lost"]')||',"action":{"fills":[]}}')->>'id',pg_temp.fx('Once')::text);
select pg_temp.expect('Once off',pg_temp.why(pg_temp.retire('admin','Once',false)),'ok');
select pg_temp.expect('retire log',(select count(*)::text from public.erp_changes where entity='automation' and entity_id=pg_temp.fx('Once') and op='retire'),'1');

-- ---------------------------------------------------------------- rule_trigger
select pg_temp.try('trigger: not a list or checkbox',pg_temp.cr('x',pg_temp.tg('txt','["bid"]'),'[]'),'rule_trigger');
select pg_temp.try('trigger: field of another table',pg_temp.cr('x',pg_temp.tg('t_st','["won"]'),'[]'),'rule_trigger');
select pg_temp.try('trigger: retired option',pg_temp.cr('x',pg_temp.tg('st','["old"]'),'[]'),'rule_trigger');
select pg_temp.try('trigger: unknown option',pg_temp.cr('x',pg_temp.tg('st','["nope"]'),'[]'),'rule_trigger');
select pg_temp.try('trigger: no option',pg_temp.cr('x',pg_temp.tg('st','[]'),'[]'),'rule_trigger');
select pg_temp.try('trigger: checkbox with a list',pg_temp.cr('x',pg_temp.tg('ck','["bid"]'),'[]'),'rule_trigger');
select pg_temp.try('trigger: list with a boolean',pg_temp.cr('x',pg_temp.tg('st','true'),'[]'),'rule_trigger');
select pg_temp.expect('trigger: field_id in the detail',pg_temp.det(pg_temp.cr('x',pg_temp.tg('txt','["bid"]'),'[]'))->>'field_id',pg_temp.fx('txt')::text);
select pg_temp.good('trigger: checkbox true',pg_temp.cr('x',pg_temp.tg('ck','true'),'[]'));
select pg_temp.good('trigger: checkbox false',pg_temp.cr('x',pg_temp.tg('ck','false'),'[]'));
select pg_temp.good('trigger: two options',pg_temp.cr('x',pg_temp.tg('st','["bid","lost"]'),'[]'));
select pg_temp.try('names field: not a name list',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]',',"names_field_id":"{txt}"'),'rule_trigger');
select pg_temp.try('names field: of another table',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]',',"names_field_id":"{t_nm}"'),'rule_trigger');
select pg_temp.good('names field: ok',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]',',"names_field_id":"{nm}"'));

-- ---------------------------------------------------------------- rule_link, rule_link_single
select pg_temp.try('link: none',replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]'),',"link_field_id":"{to_src}"',''),'rule_link');
select pg_temp.try('link: not a link field',replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]'),'{to_src}','{t_txt}'),'rule_link');
select pg_temp.try('link: points to another table',replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]'),'{to_src}','{t_cust}'),'rule_link');
select pg_temp.try('link: the source-side end is not on the target',replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]'),'{to_src}','{to_src_back}'),'rule_link');
select pg_temp.try('link: filled by the rule',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('to_src',pg_temp.sf('s_cust'))||']'),'rule_link');
select pg_temp.try('target table retired',replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]'),'"{T}"','"{T9}"'),'rule_link');
select pg_temp.try('target module retired',replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]'),'"{T}"','"{T10}"'),'rule_link');
select pg_temp.try('target table missing',replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]'),'"{T}"','"{S}"'),'rule_link');
select pg_temp.expect('link: field_id in the detail',pg_temp.det(replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]'),'{to_src}','{t_cust}'))->>'field_id',pg_temp.fx('t_cust')::text);
select pg_temp.try('name list: source-side link allows one row',replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]',',"names_field_id":"{nm}"'),'{to_src}','{to_src2}'),'rule_link_single');
select pg_temp.expect('rule_link_single field is the source-side end',pg_temp.det(replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]',',"names_field_id":"{nm}"'),'{to_src}','{to_src2}'))->>'field_id',pg_temp.fx('to_src2_back')::text);
select pg_temp.good('no name list: single link end is fine',replace(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[]'),'{to_src}','{to_src2}'));

-- ---------------------------------------------------------------- rule_fill
select pg_temp.try('fill: not writable (auto number)',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_auto',pg_temp.sf('txt'))||']'),'rule_fill');
select pg_temp.try('fill: not writable (name list)',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_nm',pg_temp.sf('nm'))||']'),'rule_fill');
select pg_temp.try('fill: retired target',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_old',pg_temp.sf('txt'))||']'),'rule_fill');
select pg_temp.try('fill: field of another table',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('txt',pg_temp.sf('txt'))||']'),'rule_fill');
select pg_temp.try('fill: twice',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sf('txt'))||','||pg_temp.fl('t_txt',pg_temp.sf('lng'))||']'),'rule_fill');
select pg_temp.try('fill: no source',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[{"field_id":"{t_txt}","from":[]}]'),'rule_fill');
select pg_temp.try('fill: two sources into one field',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[{"field_id":"{t_txt}","from":['||pg_temp.sf('txt')||','||pg_temp.sf('lng')||']}]'),'rule_fill');
select pg_temp.try('fill: number into text',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sf('num'))||']'),'rule_fill');
select pg_temp.try('fill: text into number',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_num',pg_temp.sf('txt'))||']'),'rule_fill');
select pg_temp.try('fill: source of another table',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sf('t_txt'))||']'),'rule_fill');
select pg_temp.try('fill: copy from a name list',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sf('nm'))||']'),'rule_fill');
select pg_temp.expect('fill: field_id in the detail',pg_temp.det(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_num',pg_temp.sf('txt'))||']'))->>'field_id',pg_temp.fx('t_num')::text);
select pg_temp.good('fill: auto number and long text into text',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sf('autono'))||','||pg_temp.fl('t_lng',pg_temp.sf('lng'))||']'));
select pg_temp.good('fill: number, checkbox, date, selects need same type',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_num',pg_temp.sf('num'))||','||pg_temp.fl('t_chk',pg_temp.sf('ck2'))||']'));
select pg_temp.try('fill: one list into another list type mismatch',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sf('st2'))||']'),'rule_fill');
select pg_temp.good('fill: list into list (same type, matched by name later)',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_sel',pg_temp.sf('st2'))||']'));
-- fixed values
select pg_temp.good('fixed: list option',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_sel',pg_temp.sx('"x"'))||']'));
select pg_temp.try('fixed: unknown option',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_sel',pg_temp.sx('"nope"'))||']'),'rule_fill');
select pg_temp.try('fixed: empty text',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sx('""'))||']'),'rule_fill');
select pg_temp.try('fixed: blank text',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sx('"   "'))||']'),'rule_fill');
select pg_temp.try('fixed: null',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sx('null'))||']'),'rule_fill');
select pg_temp.try('fixed: not a number',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_num',pg_temp.sx('"abc"'))||']'),'rule_fill');
select pg_temp.good('fixed: revision 0',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_num',pg_temp.sx('0'))||']'));
select pg_temp.good('fixed: yes/no false',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_chk',pg_temp.sx('false'))||']'));
select pg_temp.good('fixed: yes/no true',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_chk',pg_temp.sx('true'))||']'));
select pg_temp.try('fixed: link',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_cust',pg_temp.sx('"{p_act}"'))||']'),'rule_fill');
select pg_temp.good('fixed: person',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_pers',pg_temp.sx('"{p_act}"'))||']'));
select pg_temp.try('fixed: person of another company',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_pers',pg_temp.sx('"{p_other}"'))||']'),'rule_fill');
select pg_temp.try('fixed: not a person',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_pers',pg_temp.sx('"nobody"'))||']'),'rule_fill');
select pg_temp.try('fixed: two people into a single person field',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_pers',pg_temp.sx('["{p_act}","{p_off}"]'))||']'),'rule_fill');
select pg_temp.good('fixed: two people into a multiple field',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_pm',pg_temp.sx('["{p_act}","{p_off}"]'))||']'));
-- sources of the other kinds
select pg_temp.good('actor into a person field',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_pers','{"t":"actor"}')||']'));
select pg_temp.try('actor into text',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt','{"t":"actor"}')||']'),'rule_fill');
select pg_temp.good('today into a date field',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_date','{"t":"today"}')||']'));
select pg_temp.try('today into text',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt','{"t":"today"}')||']'),'rule_fill');
select pg_temp.good('name into a text field of a create rule',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt','{"t":"name"}')||']'));
select pg_temp.try('name into a number',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_num','{"t":"name"}')||']'),'rule_fill');
select pg_temp.try('name in a fill rule',pg_temp.fr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('txt','{"t":"name"}')||']'),'rule_fill');
select pg_temp.try('unknown source kind',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[{"field_id":"{t_txt}","from":[{"t":"magic"}]}]'),'bad_value');
-- people: several sources only into a multiple person field; a copied many never into a single one
select pg_temp.good('several sources into a multiple person field',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[{"field_id":"{t_pm}","from":['||pg_temp.sf('pers')||','||pg_temp.sf('pm')||','||pg_temp.sx('"{p_act}"')||']}]'));
select pg_temp.try('several sources into a single person field',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'[{"field_id":"{t_pers}","from":['||pg_temp.sf('pers')||','||pg_temp.sx('"{p_act}"')||']}]'),'rule_fill');
select pg_temp.try('multiple person into a single field',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_pers',pg_temp.sf('pm'))||']'),'rule_fill');
select pg_temp.good('single person into a multiple field',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_pm',pg_temp.sf('pers'))||']'));
-- links
select pg_temp.good('copied link, same table',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_cust',pg_temp.sf('s_cust'))||']'));
select pg_temp.try('copied link into a field of another type',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sf('s_cust'))||']'),'rule_fill');
select pg_temp.try('copied link, other table',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('to_q',pg_temp.sf('s_cust'))||']'),'rule_fill');
select pg_temp.try('a link of several rows into a single link',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_cust',pg_temp.sf('s_cust_m'))||']'),'rule_fill');
select pg_temp.good('a link of several rows into a link of several',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_cust_m',pg_temp.sf('s_cust_m'))||']'));
select pg_temp.good('a single link into a link of several',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_cust_m',pg_temp.sf('s_cust'))||']'));
select pg_temp.good('copied link whose other end allows one row, no name list',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_cust2',pg_temp.sf('s_cust'))||']'));
select pg_temp.try('copied link whose other end allows one row, with a name list',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_cust2',pg_temp.sf('s_cust'))||']',',"names_field_id":"{nm}"'),'rule_fill');
select pg_temp.good('copied link whose other end allows several, with a name list',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_cust',pg_temp.sf('s_cust'))||']',',"names_field_id":"{nm}"'));
-- places
select pg_temp.try('city without its province',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_city',pg_temp.sf('city'))||']'),'rule_fill');
select pg_temp.good('city with its province',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_city',pg_temp.sf('city'))||','||pg_temp.fl('t_prov',pg_temp.sf('prov'))||']'));
-- money
select pg_temp.try('money without its currency',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_amt',pg_temp.sf('amt'))||']'),'rule_money');
select pg_temp.try('money with the wrong currency source',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_amt',pg_temp.sf('amt'))||','||pg_temp.fl('t_cur',pg_temp.sf('cur2'))||']'),'rule_money');
select pg_temp.expect('rule_money field_id',pg_temp.det(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_amt',pg_temp.sf('amt'))||']'))->>'field_id',pg_temp.fx('t_amt')::text);
select pg_temp.good('money with its currency',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_amt',pg_temp.sf('amt'))||','||pg_temp.fl('t_cur',pg_temp.sf('cur'))||']'));

-- ---------------------------------------------------------------- A17: rules do not set each other off
-- R1 (and Once, off) watch st = bid.  Writer into a watched field:
select pg_temp.try('A17: fixed trigger value into a watched field',pg_temp.fr('x',pg_temp.tg('ck','true'),'['||pg_temp.fl('st',pg_temp.sx('"bid"'))||']'),'rule_chain');
select pg_temp.expect('A17: names = the watching rule',pg_temp.names_of(pg_temp.det(pg_temp.fr('x',pg_temp.tg('ck','true'),'['||pg_temp.fl('st',pg_temp.sx('"bid"'))||']'))),'["Inquiries › Bid creates sales"]');
select pg_temp.expect('A17: field_id = the watched field',pg_temp.det(pg_temp.fr('x',pg_temp.tg('ck','true'),'['||pg_temp.fl('st',pg_temp.sx('"bid"'))||']'))->>'field_id',pg_temp.fx('st')::text);
select pg_temp.good('A17: a fixed value that triggers nothing',pg_temp.fr('x',pg_temp.tg('ck','true'),'['||pg_temp.fl('st',pg_temp.sx('"lost"'))||']'));
select pg_temp.try('A17: a copy into a watched field',pg_temp.fr('x',pg_temp.tg('ck','true'),'['||pg_temp.fl('st',pg_temp.sf('st2'))||']'),'rule_chain');
-- an other-table writer: a create rule S -> T writing into a field a rule on T watches
select pg_temp.keep('Rt',
  '{"table_id":"{T}","kind":"fill","name_en":"Won stamps","trigger":'||pg_temp.tg('t_st','["won"]')||',"action":{"fills":['||pg_temp.fl('t_txt',pg_temp.sx('"won"'))||']}}');
select pg_temp.try('A17: create rule writes a trigger value of a rule on the target table',
  pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_st',pg_temp.sx('"won"'))||']'),'rule_chain');
select pg_temp.expect('A17: names = Won stamps',pg_temp.names_of(pg_temp.det(pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_st',pg_temp.sx('"won"'))||']'))),'["Sales › Won stamps"]');
select pg_temp.good('A17: create rule writes another value',pg_temp.cr('x',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_st',pg_temp.sx('"other"'))||']'));
-- the rule itself (self)
select pg_temp.try('A17: self, fixed true into its own checkbox',pg_temp.fr('x',pg_temp.tg('ck','true'),'['||pg_temp.fl('ck',pg_temp.sx('true'))||']'),'rule_chain');
select pg_temp.good('A17: self, fixed false is harmless',pg_temp.fr('x',pg_temp.tg('ck','true'),'['||pg_temp.fl('ck',pg_temp.sx('false'))||']'));
select pg_temp.try('A17: self, a copy into its own trigger field',pg_temp.fr('x',pg_temp.tg('ck','true'),'['||pg_temp.fl('ck',pg_temp.sf('ck2'))||']'),'rule_chain');
-- the watcher side: writer saved first, then the rule that watches the field it writes
select pg_temp.keep('W1',pg_temp.fr('Writer one',pg_temp.tg('ck','true'),'['||pg_temp.fl('st2',pg_temp.sx('"a"'))||']'));
select pg_temp.try('A17: watcher of a field an active rule writes (its value)',pg_temp.fr('x',pg_temp.tg('st2','["a"]'),'['||pg_temp.fl('txt',pg_temp.sx('"x"'))||']'),'rule_chain');
select pg_temp.expect('A17: names = Writer one',pg_temp.names_of(pg_temp.det(pg_temp.fr('x',pg_temp.tg('st2','["a"]'),'['||pg_temp.fl('txt',pg_temp.sx('"x"'))||']'))),'["Inquiries › Writer one"]');
select pg_temp.good('A17: watcher of another value',pg_temp.fr('x',pg_temp.tg('st2','["b"]'),'['||pg_temp.fl('txt',pg_temp.sx('"x"'))||']'));
select pg_temp.keep('W2',pg_temp.fr('Copier',pg_temp.tg('ck2','true'),'['||pg_temp.fl('st3',pg_temp.sf('st2'))||']'));
select pg_temp.try('A17: watcher of a field an active rule copies into',pg_temp.fr('x',pg_temp.tg('st3','["p"]'),'['||pg_temp.fl('txt',pg_temp.sx('"x"'))||']'),'rule_chain');
select pg_temp.expect('W2 off',pg_temp.why(pg_temp.retire('admin','W2',false)),'ok');
select pg_temp.good('A17: a rule that is off watches nothing',pg_temp.fr('x',pg_temp.tg('st3','["p"]'),'['||pg_temp.fl('txt',pg_temp.sx('"x"'))||']'));
-- inactive rules are saved without A17 / A18; turning on checks
select pg_temp.expect('inactive rule edited to a chain: saved',pg_temp.why(pg_temp.sv('admin','{"id":"{W2}","table_id":"{S}","action":{"fills":['||pg_temp.fl('st','{"t":"fixed","value":"bid"}')||']}}')),'ok');
select pg_temp.expect('turning it on runs the check',pg_temp.why(pg_temp.retire('admin','W2',true)),'rule_chain');
select pg_temp.expect('still off after the refusal',(select active::text from public.erp_automations where id=pg_temp.fx('W2')),'false');
select pg_temp.expect('W1 off',pg_temp.why(pg_temp.retire('admin','W1',false)),'ok');
select pg_temp.expect('Rt off',pg_temp.why(pg_temp.retire('admin','Rt',false)),'ok');

-- ---------------------------------------------------------------- A18: defaults
select pg_temp.try('A18: checkbox default true is a trigger value',pg_temp.cr('x',pg_temp.tg('ck3','true'),'[]'),'rule_default');
select pg_temp.good('A18: checkbox default true, trigger false',pg_temp.cr('x',pg_temp.tg('ck3','false'),'[]'));
select pg_temp.try('A18: list default is a trigger value',pg_temp.cr('x',pg_temp.tg('st4','["p","q"]'),'[]'),'rule_default');
select pg_temp.expect('A18: field_id',pg_temp.det(pg_temp.cr('x',pg_temp.tg('st4','["p"]'),'[]'))->>'field_id',pg_temp.fx('st4')::text);
select pg_temp.good('A18: list default is not a trigger value',pg_temp.cr('x',pg_temp.tg('st4','["q"]'),'[]'));
select pg_temp.good('A18: a fill rule may trigger on the default',pg_temp.fr('x',pg_temp.tg('st4','["p"]'),'['||pg_temp.fl('txt',pg_temp.sx('"x"'))||']'));
-- the field side: a default set after the rule
select pg_temp.keep('Rck',pg_temp.cr('Check creates',pg_temp.tg('ck2','true'),'[]'));
select pg_temp.expect('A18 field side: default true refused',pg_temp.why(pg_temp.savef('{"id":"{ck2}","table_id":"{S}","config":{"default":true}}')),'rule_default');
select pg_temp.expect('A18 field side: no default is fine',pg_temp.why(pg_temp.savef('{"id":"{ck2}","table_id":"{S}","config":{}}')),'ok');
select pg_temp.keep('Rs3',pg_temp.cr('Three creates',pg_temp.tg('st3','["p"]'),'[]'));
select pg_temp.expect('A18 field side: default = trigger option refused',pg_temp.why(pg_temp.savef('{"id":"{st3}","table_id":"{S}","config":'||(pg_temp.opts('p:P,q:Q')||'{"default":"p"}')::text||'}')),'rule_default');
select pg_temp.expect('A18 field side: another default',pg_temp.why(pg_temp.savef('{"id":"{st3}","table_id":"{S}","config":'||(pg_temp.opts('p:P,q:Q')||'{"default":"q"}')::text||'}')),'ok');
select pg_temp.expect('Rck off',pg_temp.why(pg_temp.retire('admin','Rck',false)),'ok');
select pg_temp.expect('A18 field side: a rule that is off blocks nothing',pg_temp.why(pg_temp.savef('{"id":"{ck2}","table_id":"{S}","config":{"default":true}}')),'ok');
select pg_temp.expect('A18: turning the rule back on is refused',pg_temp.why(pg_temp.retire('admin','Rck',true)),'rule_default');
select pg_temp.expect('Rs3 off',pg_temp.why(pg_temp.retire('admin','Rs3',false)),'ok');
select pg_temp.expect('ck2 default off again',pg_temp.why(pg_temp.savef('{"id":"{ck2}","table_id":"{S}","config":{}}')),'ok');

-- ---------------------------------------------------------------- in_use guards
select pg_temp.keep('R2',pg_temp.cr('Bid names',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_txt',pg_temp.sf('lng'))||']',',"names_field_id":"{nm}"'));
select pg_temp.expect('in_use: retire a list option a rule watches',pg_temp.why(pg_temp.savef('{"id":"{st}","table_id":"{S}","config":'||pg_temp.opts('lost:Lost,new:New')::text||'}')),'in_use');
select pg_temp.expect('in_use: names the rules',(pg_temp.savef('{"id":"{st}","table_id":"{S}","config":'||pg_temp.opts('lost:Lost,new:New')::text||'}')->'detail'->'names')::text,
  '["Inquiries › Bid creates sales", "Inquiries › Bid names"]');
select pg_temp.expect('in_use: another option is fine',pg_temp.why(pg_temp.savef('{"id":"{st}","table_id":"{S}","config":'||pg_temp.opts('bid:Bid,lost:Lost,new:New')::text||'}')),'ok');
select pg_temp.expect('in_use: switching "several" off on the source-side link end',pg_temp.why(pg_temp.savef('{"id":"{to_src_back}","table_id":"{S}","config":{"multiple":false}}')),'in_use');
select pg_temp.expect('in_use: names R2 only',(pg_temp.savef('{"id":"{to_src_back}","table_id":"{S}","config":{"multiple":false}}')->'detail'->'names')::text,'["Inquiries › Bid names"]');
select pg_temp.expect('in_use: retire a copied source field',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_field(%L,false)) x',pg_temp.fx('lng')))),'in_use');
select pg_temp.expect('in_use: retire a fill target',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_field(%L,false)) x',pg_temp.fx('t_txt')))),'in_use');
select pg_temp.expect('in_use: retire the trigger field',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_field(%L,false)) x',pg_temp.fx('st')))),'in_use');
select pg_temp.expect('in_use: retire the name list',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_field(%L,false)) x',pg_temp.fx('nm')))),'in_use');
select pg_temp.expect('in_use: retire the link',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_field(%L,false)) x',pg_temp.fx('to_src')))),'in_use');
select pg_temp.expect('in_use: retire the link from the other end',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_field(%L,false)) x',pg_temp.fx('to_src_back')))),'in_use');
select pg_temp.expect('in_use: change the type of a source field',pg_temp.why(pg_temp.rd('admin',format('select public.app_erp_change_type(%L,''long_text'',null,false)',pg_temp.fx('lng')))),'in_use');
select pg_temp.expect('in_use: retire a copied source field names the rule',(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_field(%L,false)) x',pg_temp.fx('lng')))->'detail'->'names')::text,'["Inquiries › Bid names"]');
select pg_temp.expect('in_use: change type names the rule',(pg_temp.rd('admin',format('select public.app_erp_change_type(%L,''long_text'',null,false)',pg_temp.fx('lng')))->'detail'->'names')::text,'["Inquiries › Bid names"]');
-- the other end of a copied link (on the third table) is guarded too
select pg_temp.keep('Rn',pg_temp.cr('Copy customer',pg_temp.tg('st','["bid"]'),'['||pg_temp.fl('t_cust',pg_temp.sf('s_cust'))||']',',"names_field_id":"{nm}"'));
select pg_temp.expect('in_use: the far end of a copied link goes single',pg_temp.why(pg_temp.savef('{"id":"{t_cust_back}","table_id":"{C}","config":{"multiple":false}}')),'in_use');
select pg_temp.expect('in_use: names Rn',(pg_temp.savef('{"id":"{t_cust_back}","table_id":"{C}","config":{"multiple":false}}')->'detail'->'names')::text,'["Inquiries › Copy customer"]');
select pg_temp.expect('Rn off',pg_temp.why(pg_temp.retire('admin','Rn',false)),'ok');
select pg_temp.expect('rule off: the far end may go single',pg_temp.why(pg_temp.savef('{"id":"{t_cust_back}","table_id":"{C}","config":{"multiple":false}}')),'ok');
select pg_temp.expect('rule off: the far end back to several',pg_temp.why(pg_temp.savef('{"id":"{t_cust_back}","table_id":"{C}","config":{"multiple":true}}')),'ok');
-- a changed currency field under a copied amount
select pg_temp.keep('Rm',pg_temp.cr('Money copy',pg_temp.tg('ck','true'),'['||pg_temp.fl('t_amt',pg_temp.sf('amt'))||','||pg_temp.fl('t_cur',pg_temp.sf('cur'))||']'));
select pg_temp.expect('in_use: another currency field under a copied amount',pg_temp.why(pg_temp.savef('{"id":"{amt}","table_id":"{S}","config":{"currency_field_id":"{cur2}"}}')),'in_use');
select pg_temp.expect('in_use: names Rm',(pg_temp.savef('{"id":"{amt}","table_id":"{S}","config":{"currency_field_id":"{cur2}"}}')->'detail'->'names')::text,'["Inquiries › Money copy"]');
select pg_temp.expect('Rm off',pg_temp.why(pg_temp.retire('admin','Rm',false)),'ok');
select pg_temp.expect('rule off: the currency field may change',pg_temp.why(pg_temp.savef('{"id":"{amt}","table_id":"{S}","config":{"currency_field_id":"{cur2}"}}')),'ok');
select pg_temp.expect('currency field back',pg_temp.why(pg_temp.savef('{"id":"{amt}","table_id":"{S}","config":{"currency_field_id":"{cur}"}}')),'ok');
-- tables and modules
select pg_temp.expect('in_use: retire the target table',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_table(%L,true)) x',pg_temp.fx('T')))),'in_use');
select pg_temp.expect('in_use: retiring the target table names the rules',(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_table(%L,true)) x',pg_temp.fx('T')))->'detail'->'names')::text,
  '["Inquiries › Bid creates sales", "Inquiries › Bid names"]');
select pg_temp.expect('retiring the source table is fine (rules go dormant)',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_table(%L,true)) x',pg_temp.fx('S')))),'ok');
select pg_temp.expect('restore S',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_table(%L,false)) x',pg_temp.fx('S')))),'ok');
select pg_temp.keep('Rq','{"table_id":"{Q}","kind":"create","name_en":"Go creates","trigger":'||pg_temp.tg('q_st','["go"]')||',"action":{"target_table_id":"{T}","link_field_id":"{to_q}","fills":['||pg_temp.fl('t_txt',pg_temp.sx('"from q"'))||']}}');
select pg_temp.expect('in_use: retire a module whose table is the target of a live table''s rule',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_module(%L,true)) x',pg_temp.fx('M1')))),'in_use');
select pg_temp.expect('in_use: module names only the rule from the live module',(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_module(%L,true)) x',pg_temp.fx('M1')))->'detail'->'names')::text,'["Orders › Go creates"]');
select pg_temp.expect('rules off',pg_temp.why(pg_temp.retire('admin','R1',false)),'ok');
select pg_temp.expect('R2 off',pg_temp.why(pg_temp.retire('admin','R2',false)),'ok');
select pg_temp.expect('rules off: a retired option may go',pg_temp.why(pg_temp.savef('{"id":"{st}","table_id":"{S}","config":'||pg_temp.opts('lost:Lost,new:New')::text||'}')),'ok');
select pg_temp.expect('rules off: the option comes back',pg_temp.why(pg_temp.savef('{"id":"{st}","table_id":"{S}","config":'||pg_temp.opts('bid:Bid,lost:Lost,new:New')::text||'}')),'ok');
select pg_temp.expect('rules off: several off on the link end',pg_temp.why(pg_temp.savef('{"id":"{to_src_back}","table_id":"{S}","config":{"multiple":false}}')),'ok');
select pg_temp.expect('rules off: several back on',pg_temp.why(pg_temp.savef('{"id":"{to_src_back}","table_id":"{S}","config":{"multiple":true}}')),'ok');
select pg_temp.expect('rules off: a source field may be retired',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_field(%L,false)) x',pg_temp.fx('lng')))),'ok');
select pg_temp.expect('rules off: and restored',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_field(%L,true)) x',pg_temp.fx('lng')))),'ok');
select pg_temp.expect('retire the target table: only Rq left',(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_table(%L,true)) x',pg_temp.fx('T')))->'detail'->'names')::text,'["Orders › Go creates"]');
select pg_temp.expect('Rq off',pg_temp.why(pg_temp.retire('admin','Rq',false)),'ok');
select pg_temp.expect('retire the target table once the rules are off',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_table(%L,true)) x',pg_temp.fx('T')))),'ok');
select pg_temp.expect('a rule onto a retired table cannot be turned on',pg_temp.why(pg_temp.retire('admin','R1',true)),'rule_link');
select pg_temp.expect('restore T',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_table(%L,false)) x',pg_temp.fx('T')))),'ok');
select pg_temp.expect('R1 on again',pg_temp.why(pg_temp.retire('admin','R1',true)),'ok');
select pg_temp.expect('R1 off again',pg_temp.why(pg_temp.retire('admin','R1',false)),'ok');
select pg_temp.expect('retire the module of the targets once nothing live uses it',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_module(%L,true)) x',pg_temp.fx('M1')))),'ok');
select pg_temp.expect('restore M1',pg_temp.why(pg_temp.rd('admin',format('select jsonb_build_object(''ok'',true) from (select public.app_erp_retire_module(%L,false)) x',pg_temp.fx('M1')))),'ok');
-- a rule that already fails (its trigger option was retired behind its back) blocks no edit of its fields
select pg_temp.keep('Rf',pg_temp.cr('Failing later',pg_temp.tg('st','["lost"]'),'['||pg_temp.fl('t_txt',pg_temp.sf('lng'))||']'));
update public.erp_automations set trigger=jsonb_set(trigger,'{values}','["old"]') where id=pg_temp.fx('Rf');
select pg_temp.expect('a rule that already fails blocks no field edit',pg_temp.why(pg_temp.savef('{"id":"{st}","table_id":"{S}","config":'||pg_temp.opts('bid:Bid,lost:Lost,new:New,extra:Extra')::text||'}')),'ok');
select pg_temp.expect('Rf off',pg_temp.why(pg_temp.retire('admin','Rf',false)),'ok');

-- ---------------------------------------------------------------- people and warnings
select pg_temp.keep('Rpe',pg_temp.cr('People fill',pg_temp.tg('st','["new"]'),
  '['||pg_temp.fl('t_pers',pg_temp.sx('"{p_act}"'))||','||pg_temp.fl('t_pm',pg_temp.sx('["{p_act}","{p_off}"]'))||']'));
select pg_temp.expect('people: both persons, nothing inactive yet',(select (v->'people' = jsonb_build_object(
    pg_temp.fx('p_act')::text,jsonb_build_object('id',pg_temp.fx('p_act'),'full_name','Fixture p_act','active',true),
    pg_temp.fx('p_off')::text,jsonb_build_object('id',pg_temp.fx('p_off'),'full_name','Fixture p_off','active',true)))::text
  from (select e as v from jsonb_array_elements(pg_temp.rd('admin',format('select public.app_erp_automations(%L)',pg_temp.fx('S')))) e
         where e->>'id'=pg_temp.fx('Rpe')::text) z),'true');
select pg_temp.login('admin');
update public.profiles set active=false where id=pg_temp.fx('p_off');
select pg_temp.expect('people: inactive person still listed, flagged',(select (v->'people'->(pg_temp.fx('p_off')::text) = jsonb_build_object(
    'id',pg_temp.fx('p_off'),'full_name','Fixture p_off','active',false))::text
  from (select e as v from jsonb_array_elements(pg_temp.rd('admin',format('select public.app_erp_automations(%L)',pg_temp.fx('S')))) e
         where e->>'id'=pg_temp.fx('Rpe')::text) z),'true');
select pg_temp.expect('warning for the inactive person',(select (v->'warnings')::text
  from (select e as v from jsonb_array_elements(pg_temp.rd('admin',format('select public.app_erp_automations(%L)',pg_temp.fx('S')))) e
         where e->>'id'=pg_temp.fx('Rpe')::text) z),'[{"k": "inactive_person", "names": ["Fixture p_off"]}]');
select pg_temp.expect('the warning does not block an unrelated field edit',pg_temp.why(pg_temp.savef('{"id":"{st2}","table_id":"{S}","name_en":"Status two b"}')),'ok');
select pg_temp.expect('nor a config edit of a field the rule uses',pg_temp.why(pg_temp.savef('{"id":"{st}","table_id":"{S}","config":'||pg_temp.opts('bid:Bid,lost:Lost,new:New,extra:Extra,more:More')::text||'}')),'ok');
select pg_temp.expect('the rule saves again with the inactive person',pg_temp.why(pg_temp.sv('admin','{"id":"{Rpe}","table_id":"{S}","name_en":"People fill again"}')),'ok');
select pg_temp.expect('save_automation answer carries people',(pg_temp.sv('admin','{"id":"{Rpe}","table_id":"{S}","ask":false}')->'people'->(pg_temp.fx('p_act')::text)->>'active'),'true');
select pg_temp.expect('Rpe off',pg_temp.why(pg_temp.retire('admin','Rpe',false)),'ok');

-- ---------------------------------------------------------------- limits, lists, errors
select pg_temp.expect('list: unknown table',left(pg_temp.rd('admin',format('select public.app_erp_automations(%L)',gen_random_uuid()))->>'error',5),'P0002');
select pg_temp.expect('position change',pg_temp.sv('admin','{"id":"{R2}","table_id":"{S}","position":0}')->>'position','0');
select pg_temp.expect('list: ordered by position',(select string_agg(e->>'name_en',',' order by ord)
  from jsonb_array_elements(pg_temp.rd('admin',format('select public.app_erp_automations(%L)',pg_temp.fx('S')))) with ordinality t(e,ord)
  where e->>'name_en' in ('Bid creates sales','Bid names')),'Bid names,Bid creates sales');
do $$ begin
  for i in 1..20 loop
    perform pg_temp.keep('zr'||i,'{"table_id":"{Z}","kind":"fill","name_en":"Zed '||i||'","trigger":'||pg_temp.tg('z_st','["z1"]')||',"action":{"fills":['||pg_temp.fl('z_txt',pg_temp.sx('"a"'))||']}}');
  end loop;
end $$;
select pg_temp.try('too many rules on a table','{"table_id":"{Z}","kind":"fill","name_en":"Zed 21","trigger":'||pg_temp.tg('z_st','["z1"]')||',"action":{"fills":[]}}','too_many_rules');
select pg_temp.try('missing name','{"table_id":"{S}","kind":"fill","trigger":'||pg_temp.tg('st','["lost"]')||',"action":{"fills":[]}}','name_required');
select pg_temp.try('name too long','{"table_id":"{S}","kind":"fill","name_en":"'||repeat('n',81)||'","trigger":'||pg_temp.tg('st','["lost"]')||',"action":{"fills":[]}}','too_long');
select pg_temp.try('bad kind','{"table_id":"{S}","kind":"magic","name_en":"x","trigger":'||pg_temp.tg('st','["lost"]')||',"action":{"fills":[]}}','bad_value');
select pg_temp.try('trigger is not an object','{"table_id":"{S}","kind":"fill","name_en":"x","trigger":5,"action":{"fills":[]}}','bad_value');
select pg_temp.try('retired source table','{"table_id":"{T9}","kind":"fill","name_en":"x","trigger":'||pg_temp.tg('st','["lost"]')||',"action":{"fills":[]}}','retired');
select pg_temp.expect('the history of a rule is logged by entity',(select count(*)>0 from public.erp_changes where entity='automation' and table_id=pg_temp.fx('S'))::text,'true');

-- ---------------------------------------------------------------- foreign keys, columns, grants
do $$ begin
  begin
    insert into public.erp_automation_runs(company_id,automation_id,source_row,target_table_id,created_row)
      values(pg_temp.fx('company'),gen_random_uuid(),gen_random_uuid(),pg_temp.fx('T'),gen_random_uuid());
    raise exception 'FAIL fk: run with an unknown rule was accepted';
  exception when foreign_key_violation then raise notice 'PASS runs: automation foreign key';
  end;
end $$;
select pg_temp.expect('erp_rows.automation_id',(select data_type from information_schema.columns where table_name='erp_rows' and column_name='automation_id'),'uuid');
select pg_temp.expect('erp_changes.automation_id',(select data_type from information_schema.columns where table_name='erp_changes' and column_name='automation_id'),'uuid');
select pg_temp.expect('erp_automations no grant',has_table_privilege('authenticated','public.erp_automations','select')::text,'false');
select pg_temp.expect('erp_automations no grant (anon)',has_table_privilege('anon','public.erp_automations','select')::text,'false');
select pg_temp.expect('check not callable',has_function_privilege('authenticated','private.erp_automation_check(uuid,boolean)','execute')::text,'false');
select pg_temp.expect('problem not callable',has_function_privilege('authenticated','private.erp_automation_problem(uuid,boolean)','execute')::text,'false');
select pg_temp.expect('save callable',has_function_privilege('authenticated','public.app_erp_save_automation(jsonb)','execute')::text,'true');
select pg_temp.expect('save not for anon',has_function_privilege('anon','public.app_erp_save_automation(jsonb)','execute')::text,'false');
select pg_temp.expect('retire not for anon',has_function_privilege('anon','public.app_erp_retire_automation(uuid,boolean)','execute')::text,'false');
select pg_temp.expect('list not for anon',has_function_privilege('anon','public.app_erp_automations(uuid)','execute')::text,'false');
select pg_temp.expect('RLS on',(select relrowsecurity::text from pg_class where oid='public.erp_automations'::regclass),'true');

-- ---------------------------------------------------------------- not a builder
select pg_temp.expect('non-builder: save refused',left(pg_temp.sv('u_plain',pg_temp.cr('x',pg_temp.tg('st','["lost"]'),'[]'))->>'error',5),'42501');
select pg_temp.expect('non-builder: retire refused',left(pg_temp.retire('u_plain','R1',true)->>'error',5),'42501');
select pg_temp.expect('non-builder: list refused',left(pg_temp.rd('u_plain',format('select public.app_erp_automations(%L)',pg_temp.fx('S')))->>'error',5),'42501');

-- ---------------------------------------------------------------- view as (read-only transaction) last
set local transaction_read_only = on;
select pg_temp.expect('view_as: list reads',jsonb_typeof(pg_temp.rd('admin',format('select public.app_erp_automations(%L)',pg_temp.fx('S')))),'array');
select pg_temp.expect('view_as: save refused',left(pg_temp.sv('admin',pg_temp.cr('ro',pg_temp.tg('st','["lost"]'),'[]'))->>'error',5),'25006');
select pg_temp.expect('view_as: retire refused',left(pg_temp.retire('admin','R1',true)->>'error',5),'25006');
rollback;
