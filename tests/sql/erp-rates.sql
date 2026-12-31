-- ERP exchange rates (FR-107 part A): parsing, judging, percent rows, the job's steps, permissions.
-- Run ONLY in a disposable synthetic database, as the image superuser (supabase_admin). No network: replies are
-- made up, and pg_net sends nothing before commit. Starts and rolls back its own transaction.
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
  if p_actual is distinct from p_expected then
    raise exception 'FAIL %: expected %, got %',p_label,p_expected,p_actual; end if;
  raise notice 'PASS %',p_label;
end; $$;
-- {name} becomes a fixture id.
create function pg_temp.sub(p text) returns text language plpgsql as $$
declare r record;
begin
  for r in select k,id from sl_fx loop p:=replace(p,'{'||r.k||'}',r.id::text); end loop;
  return p;
end; $$;
-- A call as a person: its jsonb result, or the error detail, or {"error":"<state> <message>"}.
create function pg_temp.api(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare d text; v jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute 'select to_jsonb('||pg_temp.sub(p_sql)||')' into v;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v:=case when d like '{%' then d::jsonb else jsonb_build_object('error',sqlstate||' '||sqlerrm) end;
  end;
  execute 'reset role'; return v;
end; $$;
create function pg_temp.save(p_key text,p text) returns jsonb language sql as $$
  select pg_temp.api(p_key,format('public.app_erp_save_currency(%L::jsonb)',pg_temp.sub(p))); $$;
create function pg_temp.active(p_key text,p_cur text,p_on boolean) returns jsonb language sql as $$
  select pg_temp.api(p_key,format('public.app_erp_retire_currency(%L,%L)::text',pg_temp.fx(p_cur),p_on)); $$;
create function pg_temp.cur(p_key text) returns public.erp_currencies language sql as $$
  select c from public.erp_currencies c where c.id=pg_temp.fx(p_key); $$;
create function pg_temp.rate(p_key text) returns text language sql as $$
  select trim_scale((pg_temp.cur(p_key)).general_rate)::text; $$;
create function pg_temp.wait(p_key text) returns text language sql as $$
  select private.erp_currency_json(pg_temp.fx(p_key))->>'rate_waiting'; $$;
create function pg_temp.lines(p_key text) returns text language sql as $$
  select count(*)::text from public.erp_changes where entity='currency' and entity_id=pg_temp.fx(p_key); $$;
create function pg_temp.last(p_key text) returns text language sql as $$
  select concat_ws(' ',(old->>'general_rate')||'>'||coalesce(new->>'general_rate','null'),
      case when company_id=pg_temp.fx('company') then 'c1' when company_id=pg_temp.fx('company2') then 'c2' end,
      case when actor is null then 'nobody' when actor=pg_temp.fx('admin') then 'admin' end)
    from public.erp_changes where entity='currency' and entity_id=pg_temp.fx(p_key) order by seq desc limit 1; $$;
create function pg_temp.nob(p numeric) returns text language sql as $$
  select jsonb_build_object('stats',jsonb_build_object('usdt-rls',jsonb_build_object('isClosed',false,'latest',p::text)))::text; $$;
-- p is in Rial; Wallex answers in Toman.
create function pg_temp.wal(p numeric) returns text language sql as $$
  select jsonb_build_object('result',jsonb_build_object('latestTrades',
    jsonb_build_array(jsonb_build_object('symbol','USDTTMN','price',(p/10)::text))))::text; $$;
create function pg_temp.fxr() returns private.erp_fx language sql as $$ select f from private.erp_fx f; $$;

do $$
declare v_c uuid:=gen_random_uuid(); v_c2 uuid:=gen_random_uuid(); v_d uuid:=gen_random_uuid(); v_d2 uuid:=gen_random_uuid();
  v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_c,'Rates fixture'),(v_c2,'Rates fixture 2');
  insert into sl_fx values('company',v_c),('company2',v_c2);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values
    (v_d,v_c,'آزمایش','Fixture HQ','office','EA'),(v_d2,v_c2,'آزمایش۲','Fixture HQ2','office','EB');
  for who in select * from (values ('admin','9990101001',1),('reader','9990101002',1),('nobody','9990101004',1),
    ('admin2','9990101007',2)) t(k,code,co) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password)
      values(pg_temp.fx(who.k),case when who.co=1 then v_c else v_c2 end,case when who.co=1 then v_d else v_d2 end,
        who.code,who.code,'Fixture '||who.k,false);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin'),(pg_temp.fx('admin2'),'admin');
  insert into public.roles(company_id,kind,name) values(v_c,'custom','ErpView') returning id into v_role;
  insert into public.role_permissions values(v_role,'erp','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('reader'),v_role);
  delete from private.erp_fx where id; insert into private.erp_fx(id) values(true);
end $$;

-- ================================================================ reading the exchanges
select pg_temp.expect('nobitex: '||l,private.erp_fx_nobitex(b)::text,w) from (values
  ('open market','{"stats":{"usdt-rls":{"isClosed":false,"latest":"2343800"}}}','2343800'),
  ('rounds to a whole Rial','{"stats":{"usdt-rls":{"latest":"2343800.6"}}}','2343801'),
  ('closed','{"stats":{"usdt-rls":{"isClosed":true,"latest":"2343800"}}}',null),
  ('no market','{"stats":{}}',null),('not a number','{"stats":{"usdt-rls":{"latest":"n/a"}}}',null),
  ('zero','{"stats":{"usdt-rls":{"latest":"0"}}}',null),('negative','{"stats":{"usdt-rls":{"latest":"-5"}}}',null),
  ('NaN','{"stats":{"usdt-rls":{"latest":"NaN"}}}',null),('too large','{"stats":{"usdt-rls":{"latest":"1000000000000000"}}}',null),
  ('HTML','<html>blocked</html>',null),('empty','',null),('nothing',null,null)) t(l,b,w);
select pg_temp.expect('wallex: '||l,private.erp_fx_wallex(b)::text,w) from (values
  ('median in Toman','{"result":{"latestTrades":[{"symbol":"USDTTMN","price":"234170.00"},{"symbol":"USDTTMN","price":"234100.00"},{"symbol":"USDTTMN","price":"260000.00"}]}}','2341700'),
  ('even count: mean of the middle two','{"result":{"latestTrades":[{"symbol":"USDTTMN","price":"234100"},{"symbol":"USDTTMN","price":"234200"}]}}','2341500'),
  ('number, not text','{"result":{"latestTrades":[{"symbol":"USDTTMN","price":234170}]}}','2341700'),
  ('bad trades skipped','{"result":{"latestTrades":[{"symbol":"BTCTMN","price":"9000000000"},{"symbol":"USDTTMN","price":"abc"},{"symbol":"USDTTMN","price":"-1"},{"symbol":"USDTTMN","price":"0"},{"symbol":"USDTTMN"},{"symbol":"USDTTMN","price":"234170"}]}}','2341700'),
  ('no usable trade','{"result":{"latestTrades":[{"symbol":"USDTTMN","price":"abc"}]}}',null),
  ('no trades','{"result":{"latestTrades":[]}}',null),('too large','{"result":{"latestTrades":[{"symbol":"USDTTMN","price":"100000000000000"}]}}',null),
  ('not an array','{"result":{"latestTrades":"x"}}',null),('no result','{}',null),('HTML','<html>',null),('nothing',null,null)) t(l,b,w);

-- ================================================================ judging
select pg_temp.expect('combine: '||l,coalesce(j->>'rial',j->>'reason'),w) from (
  select l,w,private.erp_fx_combine(n,wx,p) j from (values
  ('agree: average',2343800,2340500,2320000,'2342150'),('first reading, agree',2343800,2340500,null,'2342150'),
  ('first reading, one answer',2343800,null,null,'needs_both'),('first reading, disagree',2343800,2600000,null,'disagree'),
  ('Toman read as Rial loses',2343800,234050,2320000,'2343800'),('one down',null,2340500,2320000,'2340500'),
  ('one down, 12 %',null,2600000,2320000,'jump'),('12 % confirmed by both',2600000,2610000,2320000,'2605000'),
  ('34 % confirmed by both',3100000,3110000,2320000,'jump'),('both ten times too small',234380,234050,2320000,'jump'),
  ('no answer',null,null,2320000,'no_source'),('no answer, first',null,null,null,'no_source'),
  ('exactly 2 % apart',1000000,1020000,null,'1010000'),('just over 2 %',1000000,1020001,null,'disagree'),
  ('exactly 10 % alone',1100000,null,1000000,'1100000'),('just over 10 % alone',1100001,null,1000000,'jump'),
  ('exactly 25 % together',1250000,1250000,1000000,'1250000'),('just over 25 %',1250001,1250001,1000000,'jump'),
  ('a tie takes Nobitex',950000,1050000,1000000,'950000'),('half rounds up',1000000,1000001,null,'1000001'),
  ('nearer one still limited',1200000,800000,1000000,'jump')) t(l,n,wx,p,w)) x;

-- ================================================================ percent rows
select pg_temp.expect('percent of '||coalesce(b::text,'nothing')||' at '||p,trim_scale(private.erp_rate_from(b,p))::text,w) from (values
  (1000000,-30,'700000'),(3,25,'3.75'),(80,25,'100'),(1234567,12.5,'1388888'),(100,0.5,'101'),(1,0.005,'1.0001'),(0.001,-50,'0.0005'),(1000000,0,'1000000'),(null,5,null)) t(b,p,w);

insert into sl_fx select 'eur',(pg_temp.save('admin','{"iso_code":"EUR","name_fa":"یورو آزاد","decimals":2,"general_rate":"1000000"}')->>'id')::uuid;
insert into sl_fx select 'nimai',(pg_temp.save('admin','{"iso_code":"EUR","name_fa":"یورو نیمایی","decimals":2,"rate_source":"percent","rate_base_id":"{eur}","rate_percent":"-30","general_rate":"5"}')->>'id')::uuid;
insert into sl_fx select 'eur2',(pg_temp.save('admin2','{"iso_code":"EUR","name_fa":"دیگری","decimals":2,"general_rate":"9"}')->>'id')::uuid;
select pg_temp.expect('new percent row computes its rate',pg_temp.rate('nimai'),'700000');
select pg_temp.expect('wire: source, base, percent',(select concat_ws(' ',j->>'rate_source',(j->>'rate_base_id'=pg_temp.fx('eur')::text)::text,j->>'rate_percent',j->>'rate_waiting') from private.erp_currency_json(pg_temp.fx('nimai')) j),'percent true -30 false');
select pg_temp.save('admin','{"id":"{eur}","general_rate":"1200000"}');
select pg_temp.expect('base change moves the follower',pg_temp.rate('nimai'),'840000');
select pg_temp.expect('one line for the base',pg_temp.lines('eur')||' '||pg_temp.last('eur'),'2 1000000>1200000 c1 admin');
select pg_temp.expect('one line for the follower',pg_temp.lines('nimai')||' '||pg_temp.last('nimai'),'2 700000>840000 c1 admin');
select pg_temp.expect('follower has no typed author',(pg_temp.cur('nimai')).rate_updated_by::text,null);
select pg_temp.save('admin','{"id":"{nimai}","general_rate":"1","name_fa":"نیمایی"}');
select pg_temp.expect('an old tab cannot type over it',pg_temp.rate('nimai')||' '||(pg_temp.cur('nimai')).name_fa,'840000 نیمایی');
select pg_temp.save('admin','{"id":"{eur}","general_rate":null}');
select pg_temp.expect('base without a rate',coalesce(pg_temp.rate('nimai'),'none'),'none');
select pg_temp.save('admin','{"id":"{eur}","general_rate":"1000000"}');

select pg_temp.expect('refused: '||l,pg_temp.save('admin',p)->>'reason',w) from (values
  ('base of another company','{"iso_code":"AED","name_fa":"x","decimals":2,"rate_source":"percent","rate_base_id":"{eur2}","rate_percent":"5"}','rate_base'),
  ('base is a percent row','{"iso_code":"AED","name_fa":"x","decimals":2,"rate_source":"percent","rate_base_id":"{nimai}","rate_percent":"5"}','rate_base'),
  ('base missing','{"iso_code":"AED","name_fa":"x","decimals":2,"rate_source":"percent","rate_percent":"5"}','rate_base'),
  ('base is itself','{"id":"{nimai}","rate_base_id":"{nimai}"}','rate_base'),
  ('followed row to percent','{"id":"{eur}","rate_source":"percent","rate_base_id":"{nimai}","rate_percent":"5"}','rate_base'),
  ('percent missing','{"iso_code":"AED","name_fa":"x","decimals":2,"rate_source":"percent","rate_base_id":"{eur}"}','bad_value'),
  ('percent -100','{"id":"{nimai}","rate_percent":"-100"}','bad_value'),('percent 1000.0001','{"id":"{nimai}","rate_percent":"1000.0001"}','bad_value'),
  ('percent with 5 decimals','{"id":"{nimai}","rate_percent":"1.23456"}','bad_value'),('percent NaN','{"id":"{nimai}","rate_percent":"NaN"}','bad_value'),
  ('percent text','{"id":"{nimai}","rate_percent":"abc"}','bad_value'),('unknown source','{"id":"{nimai}","rate_source":"tgju"}','bad_value'),
  ('Market for EUR','{"iso_code":"EUR","name_fa":"x","decimals":2,"rate_source":"market"}','rate_market_usd'),
  ('rate too small for the follower','{"id":"{eur}","general_rate":"0.00001"}','rate_range')) t(l,p,w);
select pg_temp.expect('range refusal names the follower and saves nothing',
  (pg_temp.save('admin','{"id":"{eur}","general_rate":"0.00001"}')#>>'{names,0}')||' '||pg_temp.rate('eur')||' '||pg_temp.rate('nimai'),'نیمایی 1000000 700000');
select pg_temp.save('admin','{"id":"{nimai}","rate_percent":"1000"}');
select pg_temp.expect('rate too large for the follower',pg_temp.save('admin','{"id":"{eur}","general_rate":"200000000000000"}')->>'reason','rate_range');
select pg_temp.save('admin','{"id":"{nimai}","rate_percent":"-30"}');
insert into sl_fx select 'try',(pg_temp.save('admin','{"iso_code":"TRY","name_fa":"لیر","decimals":2,"general_rate":"30000"}')->>'id')::uuid;
select pg_temp.expect('a followed row cannot become percent',(select j->>'reason'||' '||(j#>>'{names,0}') from pg_temp.save('admin','{"id":"{eur}","rate_source":"percent","rate_base_id":"{try}","rate_percent":"5"}') j),'rate_followed نیمایی');
select pg_temp.expect('a followed row cannot be retired',pg_temp.active('admin','eur',false)->>'reason','rate_followed');

-- retired rows: editable, not recomputed until restored
select pg_temp.active('admin','nimai',false);
select pg_temp.save('admin','{"id":"{eur}","general_rate":"2000000"}');
select pg_temp.expect('retired follower keeps its rate',pg_temp.rate('nimai'),'700000');
select pg_temp.expect('retired row is editable',pg_temp.save('admin','{"id":"{nimai}","rate_percent":"-20"}')->>'general_rate','700000');
select pg_temp.active('admin','eur',false);
select pg_temp.expect('restore needs an active base',pg_temp.active('admin','nimai',true)->>'reason','rate_base');
select pg_temp.expect('a retired base is refused',pg_temp.save('admin','{"id":"{nimai}","rate_percent":"-10"}')->>'reason','rate_base');
select pg_temp.active('admin','eur',true);
select pg_temp.active('admin','nimai',true);
select pg_temp.expect('restore recomputes',pg_temp.rate('nimai')||' '||(pg_temp.cur('nimai')).active,'1600000 true');
select pg_temp.expect('back to Manual clears base and percent',(select concat_ws('|',j->>'rate_source',coalesce(j->>'rate_base_id','-'),coalesce(j->>'rate_percent','-'),j->>'general_rate')
  from pg_temp.save('admin','{"id":"{nimai}","rate_source":"manual","general_rate":"5"}') j),'manual|-|-|5');

-- ================================================================ switching to Market
insert into sl_fx select 'usd',(pg_temp.save('admin','{"iso_code":"USD","name_fa":"دلار آزاد","decimals":2,"general_rate":"2000000"}')->>'id')::uuid;
insert into sl_fx select 'usd2',(pg_temp.save('admin2','{"iso_code":"USD","name_fa":"دلار","decimals":2,"rate_source":"market"}')->>'id')::uuid;
insert into sl_fx select 'aed',(pg_temp.save('admin','{"iso_code":"AED","name_fa":"درهم","decimals":2,"rate_source":"percent","rate_base_id":"{usd}","rate_percent":"-70"}')->>'id')::uuid;
select pg_temp.expect('new Market row waits',pg_temp.wait('usd2')||' '||coalesce(pg_temp.rate('usd2'),'none')||' '||(pg_temp.fxr()).due,'true none true');
update private.erp_fx set rial=2320000, ok_at=now()-interval '37 hours', due=false where id;
create temp table a0 as select rate_updated_by b,rate_updated_at a from public.erp_currencies where id=pg_temp.fx('usd');
select pg_temp.save('admin','{"id":"{usd}","rate_source":"market","general_rate":"7"}');
select pg_temp.expect('the waiting rate keeps its author and time',(select (c.rate_updated_by=b and c.rate_updated_at=a)::text from public.erp_currencies c,a0 where c.id=pg_temp.fx('usd')),'true');
select pg_temp.expect('37 hours old: keeps the rate and waits',pg_temp.wait('usd')||' '||pg_temp.rate('usd')||' '||(pg_temp.fxr()).due,'true 2000000 true');
select pg_temp.save('admin','{"id":"{usd}","rate_source":"manual"}');
update private.erp_fx set ok_at=now()-interval '35 hours', due=false where id;
select pg_temp.save('admin','{"id":"{usd}","rate_source":"market"}');
select pg_temp.expect('35 hours old: applies at once',pg_temp.wait('usd')||' '||pg_temp.rate('usd')||' '||(pg_temp.fxr()).due||' '||pg_temp.rate('aed'),'false 2320000 false 696000');
select pg_temp.expect('Market row keeps source and rate for an old tab',(select concat_ws(' ',j->>'rate_source',j->>'general_rate') from pg_temp.save('admin','{"id":"{usd}","name_fa":"دلار آزاد","general_rate":"1"}') j),'market 2320000');
select pg_temp.expect('percent row keeps everything for an old tab',(select concat_ws(' ',j->>'rate_source',j->>'rate_percent',j->>'general_rate') from pg_temp.save('admin','{"id":"{aed}","name_fa":"درهم","general_rate":"1"}') j),'percent -70 696000');
select pg_temp.expect('Market row must stay USD',pg_temp.save('admin','{"id":"{usd}","iso_code":"EUR"}')->>'reason','rate_market_usd');
select pg_temp.save('admin','{"id":"{aed}","rate_source":"manual"}');
insert into sl_fx select 'usd4',(pg_temp.save('admin','{"iso_code":"USD","name_fa":"دلار ۴","decimals":2,"rate_source":"percent","rate_base_id":"{eur}","rate_percent":"5"}')->>'id')::uuid;
select pg_temp.expect('percent to Market with a reading',(select concat_ws('|',j->>'rate_source',coalesce(j->>'rate_base_id','-'),coalesce(j->>'rate_percent','-'),j->>'general_rate',j->>'rate_waiting') from pg_temp.save('admin','{"id":"{usd4}","rate_source":"market"}') j),'market|-|-|2320000|false');
select pg_temp.save('admin','{"id":"{usd4}","rate_source":"manual"}');
select pg_temp.active('admin','usd4',false);
update private.erp_fx set ok_at=now()-interval '37 hours' where id;
insert into sl_fx select 'usd3',(pg_temp.save('admin','{"iso_code":"USD","name_fa":"دلار ۳","decimals":2,"rate_source":"percent","rate_base_id":"{eur}","rate_percent":"0"}')->>'id')::uuid;
select pg_temp.expect('percent to Market without a reading waits too',pg_temp.save('admin','{"id":"{usd3}","rate_source":"market"}')->>'rate_waiting','true');
select pg_temp.save('admin','{"id":"{usd3}","rate_source":"manual"}');
select pg_temp.active('admin','usd3',false);
select pg_temp.save('admin','{"id":"{aed}","rate_source":"percent","rate_base_id":"{usd}","rate_percent":"-70"}');

-- ================================================================ a finished reading (no pg_net involved)
update private.erp_fx set rial=2320000, ok_at=now()-interval '1 day', due=true where id;
create temp table n0 as select k,pg_temp.lines(k)::int n from (values('usd'),('usd2'),('aed'),('eur')) t(k);
create function pg_temp.new_lines(p_key text) returns int language sql as $$ select pg_temp.lines(p_key)::int-(select n from n0 where k=p_key); $$;
select private.erp_fx_store(pg_temp.nob(2343800),pg_temp.wal(2340500));
select pg_temp.expect('accepted: every company',concat_ws(' ',pg_temp.rate('usd'),pg_temp.rate('usd2'),pg_temp.rate('aed')),'2342150 2342150 702645');
select pg_temp.expect('accepted: stored',(select concat_ws(' ',trim_scale(rial),ok_at=now(),nobitex,wallex,coalesce(reason,'-'),due) from private.erp_fx),'2342150 t 2343800 2340500 - f');
select pg_temp.expect('history: own company, nobody',pg_temp.last('usd')||'; '||pg_temp.last('aed'),'2320000>2342150 c1 nobody; 696000>702645 c1 nobody');
select pg_temp.expect('history: the other company',(select concat_ws(' ',company_id=pg_temp.fx('company2'),actor is null,new->>'general_rate') from public.erp_changes where entity_id=pg_temp.fx('usd2') order by seq desc limit 1),'t t 2342150');
select pg_temp.expect('no longer waiting',pg_temp.wait('usd2'),'false');
select private.erp_fx_store(pg_temp.nob(2343800),pg_temp.wal(2340500));
select pg_temp.expect('same reading: no new line',concat_ws(' ',pg_temp.new_lines('usd'),pg_temp.new_lines('usd2'),pg_temp.new_lines('aed')),'1 1 1');
select private.erp_fx_store(pg_temp.nob(234380),pg_temp.wal(234050));
select pg_temp.expect('ten times too small: nothing moves',concat_ws(' ',(pg_temp.fxr()).reason,pg_temp.rate('usd'),pg_temp.rate('aed'),trim_scale((pg_temp.fxr()).rial)),'jump 2342150 702645 2342150');
select private.erp_fx_store(null,'<html>');
select pg_temp.expect('no answer: reason and empty prices',(select concat_ws(' ',reason,coalesce(nobitex::text,'-'),coalesce(wallex::text,'-'),trim_scale(rial)) from private.erp_fx),'no_source - - 2342150');
update private.erp_fx set ok_at=now()-interval '8 days' where id;
select private.erp_fx_store(pg_temp.nob(4000000),null);
select pg_temp.expect('a previous older than 7 days does not count: one answer',(pg_temp.fxr()).reason,'needs_both');
select private.erp_fx_store(pg_temp.nob(4000000),pg_temp.wal(4000000));
select pg_temp.expect('a previous older than 7 days does not count: both',pg_temp.rate('usd'),'4000000');
select pg_temp.save('admin','{"id":"{usd}","rate_source":"manual","general_rate":"4100000"}');
update private.erp_fx set ok_at=now()-interval '40 hours' where id;
select pg_temp.save('admin','{"id":"{usd}","rate_source":"market"}');
update public.erp_currencies set rate_updated_at=now()-interval '1 day' where id=pg_temp.fx('usd');
create temp table l0 as select pg_temp.lines('usd') n;
select private.erp_fx_store(pg_temp.nob(4100000),pg_temp.wal(4100000));
select pg_temp.expect('equal to the typed rate: no longer waiting, stamped, no line',concat_ws(' ',pg_temp.wait('usd'),pg_temp.rate('usd'),(pg_temp.cur('usd')).rate_updated_at=now(),pg_temp.lines('usd')=(select n from l0)),'false 4100000 t t');
-- a follower that cannot hold the new rate loses it, the others move
insert into sl_fx select 'tiny',(pg_temp.save('admin','{"iso_code":"IRR","name_fa":"ریز","decimals":0,"rate_source":"percent","rate_base_id":"{usd}","rate_percent":"-99.9999"}')->>'id')::uuid;
update public.erp_currencies set general_rate=20 where id=pg_temp.fx('usd'); update private.erp_fx set rial=20, ok_at=now() where id;
select private.erp_fx_store(pg_temp.nob(18),pg_temp.wal(18));
select pg_temp.expect('follower that does not fit',coalesce(pg_temp.rate('tiny'),'none')||' '||pg_temp.rate('aed')||' '||pg_temp.rate('usd'),'none 5.4 18');
select pg_temp.active('admin','tiny',false);

-- ================================================================ the job's steps (made-up replies)
select to_regclass('net._http_response') is not null as has_net \gset
\if :has_net
create function pg_temp.reply(p_id bigint,p_status int,p_body text,p_late boolean default false) returns void language sql as $$
  insert into net._http_response(id,status_code,content,timed_out) values(p_id,p_status,p_body,p_late); $$;
create function pg_temp.flight(p_age interval) returns void language sql as $$
  delete from net._http_response where id in (-1,-2);
  update private.erp_fx set rial=2320000, ok_at=now()-interval '20 hours', nobitex=null, wallex=null, reason=null, tried_at=now()-interval '20 hours',
    due=false, req_nobitex=-1, req_wallex=-2, req_at=now()-p_age where id; $$;
create function pg_temp.queued() returns text language sql as $$
  select count(*)::text from net.http_request_queue where url like '%nobitex%' or url like '%wallex%'; $$;
create function pg_temp.state() returns text language sql as $$
  select concat_ws(' ',case when req_at is null then 'free' else 'flying' end,coalesce(reason,'-'),case when tried_at=now() then 'tried' else 'old' end,due) from private.erp_fx; $$;
delete from net.http_request_queue where true;

select pg_temp.flight('30 seconds'); select pg_temp.reply(-1,200,pg_temp.nob(2343800));
select private.erp_fx_tick();
select pg_temp.expect('one reply: still waiting',pg_temp.state(),'flying - old f');
select pg_temp.reply(-2,200,pg_temp.wal(2340500));
select private.erp_fx_tick();
select pg_temp.expect('both replies: published',pg_temp.state()||' '||pg_temp.rate('usd'),'free - tried f 2342150');
select pg_temp.expect('accepted reading asks for nothing more',pg_temp.queued(),'0');

select pg_temp.flight('2 minutes'); select pg_temp.reply(-1,200,pg_temp.nob(2350000));
select private.erp_fx_tick();
select pg_temp.expect('2 minutes: the missing one counts as no answer',(select concat_ws(' ',pg_temp.state(),nobitex,coalesce(wallex::text,'-')) from private.erp_fx),'free - tried f 2350000 -');

select pg_temp.flight('30 seconds'); select pg_temp.reply(-1,500,pg_temp.nob(2350000)); select pg_temp.reply(-2,200,pg_temp.wal(2350000),true);
select private.erp_fx_tick();
select pg_temp.expect('HTTP 500 and a timeout count as no answer',pg_temp.state(),'free no_source tried f');
select private.erp_fx_tick();
select pg_temp.expect('a failed reading is not repeated at once',pg_temp.queued()||' '||pg_temp.state(),'0 free no_source tried f');

create function pg_temp.boom() returns trigger language plpgsql as $$ begin raise exception 'boom'; end $$;
create function pg_temp.boom_last() returns trigger language plpgsql as $$ begin
  if new.id=(select id from public.erp_currencies where rate_source='market' and active order by id desc limit 1) then raise exception 'boom'; end if;
  return new; end $$;
create trigger zz_boom before update on public.erp_currencies for each row execute function pg_temp.boom_last();
create function pg_temp.everything() returns text language sql as $$
  select concat_ws(' ',(select md5(string_agg(c::text,'|' order by c.id)) from public.erp_currencies c),(select count(*) from public.erp_changes),(select rial::text||ok_at::text from private.erp_fx)); $$;
select pg_temp.flight('30 seconds'); select pg_temp.reply(-1,200,pg_temp.nob(2400000)); select pg_temp.reply(-2,200,pg_temp.wal(2400000));
create temp table e0 as select pg_temp.everything() v;
select private.erp_fx_tick();
select pg_temp.expect('publishing fails on the last row: over',pg_temp.state(),'free error tried f');
select pg_temp.expect('publishing fails on the last row: nothing moved',(pg_temp.everything()=(select v from e0))::text,'true');
select private.erp_fx_tick();
select pg_temp.expect('and is not tried again at once',pg_temp.queued()||' '||pg_temp.state(),'0 free error tried f');
drop trigger zz_boom on public.erp_currencies;

-- sending: 'due', the 21:00 slot, the 30-minute wait
create function pg_temp.idle(p_ok interval,p_tried interval,p_due boolean) returns text language plpgsql as $$
declare v_slot timestamptz := (date_trunc('day', now() at time zone 'utc') + interval '17 hours 30 minutes') at time zone 'utc';
begin
  if v_slot > now() then v_slot := v_slot - interval '1 day'; end if;
  delete from net.http_request_queue where true;
  update private.erp_fx set req_nobitex=null, req_wallex=null, req_at=null, reason=null, due=p_due,
    ok_at = v_slot + p_ok, tried_at = now() - p_tried where id;
  perform private.erp_fx_tick();
  return pg_temp.queued()||' '||pg_temp.state();
end $$;
select pg_temp.expect('no reading since the slot: asks',pg_temp.idle('-1 minute','31 minutes',false),'2 flying - old f');
select pg_temp.expect('request ids are kept',(select (exists(select 1 from net.http_request_queue q where q.id=req_nobitex and q.url like '%nobitex%') and exists(select 1 from net.http_request_queue q where q.id=req_wallex and q.url like '%wallex%'))::text from private.erp_fx),'true');
select pg_temp.expect('tried 29 minutes ago: waits',pg_temp.idle('-1 minute','29 minutes',false),'0 free - old f');
select pg_temp.expect('read at the slot: nothing to do',pg_temp.idle('0','31 minutes',false),'0 free - old f');
select pg_temp.expect('due: asks whatever the time',pg_temp.idle('0','1 minute',true),'2 flying - old f');
create temp table keep as select id from public.erp_currencies where rate_source='market' and active;
update public.erp_currencies set active=false where id in (select id from keep);
select pg_temp.expect('no Market row: asks nothing',pg_temp.idle('-1 minute','31 minutes',true),'0 free - old t');
update public.erp_currencies set active=true where id in (select id from keep);
create trigger zz_boom before insert on net.http_request_queue for each row when (new.url like '%wallex%') execute function pg_temp.boom();
select pg_temp.expect('sending fails: over, nothing queued',pg_temp.idle('-1 minute','31 minutes',true),'0 free error tried f');
select private.erp_fx_tick();
select pg_temp.expect('a failed send waits too',pg_temp.queued()||' '||pg_temp.state(),'0 free error tried f');
drop trigger zz_boom on net.http_request_queue;

-- the button
select pg_temp.idle('0','1 minute',false);
select pg_temp.expect('refresh without the job',pg_temp.api('admin','public.app_erp_fx_refresh()')->>'reason','fx_no_job');
create or replace function private.erp_fx_job() returns boolean language sql stable security definer set search_path to '' as $$ select true $$;
select pg_temp.expect('refresh sends',(select concat_ws(' ',j->>'busy',j->>'market',j->>'job',pg_temp.queued()) from pg_temp.api('admin','public.app_erp_fx_refresh()') j),'true true true 2');
select pg_temp.expect('a second press is refused',(pg_temp.api('admin','public.app_erp_fx_refresh()')->>'reason')||' '||pg_temp.queued(),'fx_busy 2');
update private.erp_fx set req_nobitex=null, req_wallex=null, req_at=null, tried_at=now()-interval '29 seconds' where id;
select pg_temp.expect('29 seconds after an attempt',pg_temp.api('admin','public.app_erp_fx_refresh()')->>'reason','fx_busy');
update private.erp_fx set req_nobitex=null, req_wallex=null, req_at=null, tried_at=now()-interval '31 seconds' where id; delete from net.http_request_queue where true;
select pg_temp.expect('31 seconds after an attempt',(pg_temp.api('admin','public.app_erp_fx_refresh()')->>'busy')||' '||pg_temp.queued(),'true 2');
update private.erp_fx set req_nobitex=null, req_wallex=null, req_at=null, tried_at=null where id; delete from net.http_request_queue where true;
update public.erp_currencies set active=false where id=pg_temp.fx('usd2');
select pg_temp.expect('a company without a Market row',(pg_temp.api('admin2','public.app_erp_fx_refresh()')->>'reason')||' '||pg_temp.queued(),'fx_no_job 0');
update public.erp_currencies set active=true where id=pg_temp.fx('usd2');
select pg_temp.expect('a reader cannot refresh',pg_temp.api('reader','public.app_erp_fx_refresh()')->>'error','42501 erp: forbidden');
\else
do $$ begin raise notice 'SKIP pg_net is not installed here: the job and button checks did not run'; end $$;
\endif

-- ================================================================ who may see what
select pg_temp.expect('status is for builders',pg_temp.api('reader','public.app_erp_fx_status()')->>'error','42501 erp: forbidden');
select pg_temp.expect('status keys',(select string_agg(k,' ' order by k) from jsonb_object_keys(pg_temp.api('admin','public.app_erp_fx_status()')) k),'busy job market nobitex ok_at reason rial tried_at wallex');
select pg_temp.expect('rates: own company only',(select concat_ws(' ',j?pg_temp.fx('usd')::text,j?pg_temp.fx('usd2')::text,(j->>pg_temp.fx('eur')::text)) from pg_temp.api('reader','public.app_erp_rates()') j),'t f 2000000');
select pg_temp.expect('rates: without ERP access',pg_temp.api('nobody','public.app_erp_rates()')->>'error','42501 erp: forbidden');
select pg_temp.expect('a reader cannot change a source',pg_temp.save('reader','{"id":"{usd}","rate_source":"manual"}')->>'error','42501 erp: forbidden');
select pg_temp.expect('no private function is open',(select coalesce(string_agg(p.proname,' '),'none') from pg_proc p where p.pronamespace='private'::regnamespace
  and (p.proname like 'erp\_fx%' or p.proname like 'erp\_rate%' or p.proname='erp_currency_log') and (has_function_privilege('authenticated',p.oid,'execute') or has_function_privilege('anon',p.oid,'execute'))),'none');
select pg_temp.expect('no app function is open to anon',(has_function_privilege('anon','public.app_erp_rates()','execute') or has_function_privilege('anon','public.app_erp_fx_refresh()','execute') or has_function_privilege('anon','public.app_erp_fx_status()','execute'))::text,'false');
select pg_temp.expect('the reading is not readable',has_table_privilege('authenticated','private.erp_fx','select')::text,'false');
rollback;
