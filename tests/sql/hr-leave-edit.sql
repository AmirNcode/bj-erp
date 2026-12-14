-- FR-103 (2026-12-14): an HR edit of an approved leave may record the uncovered part as unpaid time;
-- the edit preview shows the split before saving. Own edits keep their refusals.
-- Run ONLY in a disposable synthetic test database, as the image superuser (supabase_admin).
-- Starts and rolls back its own transaction; fails on the first incorrect assertion.
\set ON_ERROR_STOP on
begin;
drop index public.user_roles_one_admin;
create temp table tc_fx(k text primary key,id uuid not null);
grant select on tc_fx to authenticated;
create function pg_temp.fx(p_key text) returns uuid language sql as $$
  select id from tc_fx where k=p_key;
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
create function pg_temp.sig() returns text language sql immutable as $$
  select 'data:image/png;base64,iVBORw0KGgo'||repeat('A',89);
$$;
create function pg_temp.err(p_result text) returns text language sql as $$
  select case when left(p_result,6)='ERROR ' then split_part(p_result,' ',2) else 'ok' end;
$$;
create function pg_temp.msg(p_state text,p_text text) returns text language sql immutable as $$
  select 'ERROR '||p_state||' '||p_text;
$$;
create function pg_temp.approve(p_actor text,p_req text,p_step text) returns text language sql as $$
  select pg_temp.err(pg_temp.as_scalar(p_actor,format(
    'select public.approve_leave_request_v2(%L,%L,%L,true,false,null)::text',
    pg_temp.fx(p_req),pg_temp.fx(p_step),pg_temp.sig())));
$$;
create function pg_temp.fin(p_key text) returns void language plpgsql as $$
begin
  perform pg_temp.approve('mgr',p_key,'mgr_step');
  perform pg_temp.approve('hr',p_key,'hr_step');
  if (select status from public.leave_requests where id=pg_temp.fx(p_key))<>'approved' then
    raise exception 'fixture: % not approved',p_key; end if;
end; $$;
create function pg_temp.mk(p_key text,p_emp text,p_type text,p_start date,p_end date) returns void
language plpgsql as $$
begin
  insert into tc_fx values(p_key,pg_temp.as_scalar(p_emp,format(
    'select public.submit_leave_request_v2(%L,%L,%L,''full'',%L,true)',
    pg_temp.fx(p_type),p_start,p_end,pg_temp.sig()))::uuid);
  perform pg_temp.fin(p_key);
end; $$;
create function pg_temp.mkh(p_key text,p_emp text,p_type text,p_date date,p_from text,p_to text,p_approve boolean default true) returns void
language plpgsql as $$
begin
  insert into tc_fx values(p_key,pg_temp.as_scalar(p_emp,format(
    'select public.submit_hourly_leave_request_v2(%L,%L,%L,%L,%L,true)',
    pg_temp.fx(p_type),p_date,p_from,p_to,pg_temp.sig()))::uuid);
  if p_approve then perform pg_temp.fin(p_key); end if;
end; $$;
create function pg_temp.setbal(p_emp text,p_type text,p_minutes int) returns void language plpgsql as $$
declare v_cur int:=public.current_leave_balance(pg_temp.fx(p_emp),pg_temp.fx(p_type));
begin
  insert into public.leave_ledger(employee_id,leave_type_id,entry_type,delta_minutes,balance_after_minutes,note)
    values(pg_temp.fx(p_emp),pg_temp.fx(p_type),'adjustment',p_minutes-v_cur,p_minutes,'fixture balance');
end; $$;
-- app_edit_request as p_actor (every shape argument as text; NULL = SQL null).
create function pg_temp.edit(p_actor text,p_req text,p_unit text,p_start text,p_end text,p_part text,
  p_st text,p_et text,p_reason text default 'r') returns text
language sql as $$
  select pg_temp.as_scalar(p_actor,format(
    'select public.app_edit_request(%L,%L,%L,%L,%L,%L,%L,null,%L,%L,true)::text',
    pg_temp.fx(p_req),p_unit,p_start,p_end,p_part,p_st,p_et,p_reason,pg_temp.sig()));
$$;
-- app_request_edit_preview as p_actor; the jsonb as text, or 'ERROR <sqlstate> <message>'.
create function pg_temp.preview(p_actor text,p_req text,p_unit text,p_start text,p_end text,p_part text,
  p_st text,p_et text) returns text
language sql as $$
  select pg_temp.as_scalar(p_actor,format(
    'select public.app_request_edit_preview(%L,%L,%L,%L,%L,%L,%L)::text',
    pg_temp.fx(p_req),p_unit,p_start,p_end,p_part,p_st,p_et));
$$;
create function pg_temp.row_of(p_req text) returns text language sql as $$
  select unit||'/'||start_date||'/'||end_date||'/'||day_part||'/'||coalesce(start_time::text,'-')||'/'
         ||coalesce(end_time::text,'-')||'/'||requested_minutes||'/'||unpaid_minutes||'/'||coalesce(per_diem_rials::text,'null')
    from public.leave_requests where id=pg_temp.fx(p_req);
$$;
create function pg_temp.ledger(p_req text) returns text language sql as $$
  select coalesce(string_agg(entry_type||':'||delta_minutes,',' order by seq),'none')
    from public.leave_ledger where request_id=pg_temp.fx(p_req);
$$;
create function pg_temp.bal(p_emp text,p_type text) returns text language sql as $$
  select public.current_leave_balance(pg_temp.fx(p_emp),pg_temp.fx(p_type))::text;
$$;

do $$
declare v_company uuid:=gen_random_uuid(); v_dept uuid:=gen_random_uuid(); v_id uuid; v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_company,'HR leave edit synthetic fixture');
  insert into tc_fx values('company',v_company);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code)
    values(v_dept,v_company,'آزمایش','Fixture HQ','office','HE');
  for who in select * from (values
    ('admin','admin','9990103001'),('mgr','manager','9990103002'),('hr','hr','9990103003'),
    ('hrnb','employee','9990103004'),('hrbal','employee','9990103005'),('own','employee','9990103006'),
    ('e1','employee','9990103007'),('e2','employee','9990103008'),('e3','employee','9990103009'),
    ('e4','employee','9990103010'),('e5','employee','9990103011'),('e6','employee','9990103012'),
    ('borrower','employee','9990103013')) t(k,role,code) loop
    insert into tc_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@hrleave-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password)
      values(pg_temp.fx(who.k),v_company,v_dept,who.code,who.code,'Fixture '||who.k,false);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),who.role::public.app_role);
    if who.role<>'employee' then insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee'); end if;
  end loop;
  -- A test account that would otherwise hold the type keys.
  insert into tc_fx values('tst',gen_random_uuid());
  insert into auth.users(id,email) values(pg_temp.fx('tst'),'9990103014@hrleave-fixture.invalid');
  insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password)
    values(pg_temp.fx('tst'),v_company,v_dept,'9990103014','9990103014','Fixture tst',false);
  insert into public.user_roles(user_id,role) values(pg_temp.fx('tst'),'test-emp');
  -- Custom roles: four type keys (no balances); plus leave_balances read; plus "own"; the borrow grant.
  insert into public.roles(company_id,kind,name) values(v_company,'custom','EdNoBal') returning id into v_role;
  insert into public.role_permissions select v_role,x,'edit' from unnest(array['edit_leave_daily','edit_leave_hourly','edit_errand_daily','edit_errand_hourly']) x;
  insert into public.role_permissions values(v_role,'leave_requests','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('hrnb'),v_role),(pg_temp.fx('tst'),v_role);
  insert into public.roles(company_id,kind,name) values(v_company,'custom','EdBal') returning id into v_role;
  insert into public.role_permissions select v_role,x,'edit' from unnest(array['edit_leave_daily','edit_leave_hourly','edit_errand_daily','edit_errand_hourly']) x;
  insert into public.role_permissions values(v_role,'leave_requests','read'),(v_role,'leave_balances','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('hrbal'),v_role);
  insert into public.roles(company_id,kind,name) values(v_company,'custom','EdOwn') returning id into v_role;
  insert into public.role_permissions select v_role,x,'edit' from unnest(array['edit_leave_daily','edit_leave_hourly','edit_errand_daily','edit_errand_hourly','edit_requests_own']) x;
  insert into public.role_permissions values(v_role,'leave_requests','read');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('own'),v_role);
  insert into public.roles(company_id,kind,name) values(v_company,'custom','Borrow') returning id into v_role;
  insert into public.role_permissions values(v_role,'annual_leave_borrow','edit');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('borrower'),v_role);

  perform pg_temp.login('admin');
  update public.profiles set manager_id=pg_temp.fx('mgr')
    where id in (select id from tc_fx where k not in ('company','mgr','mgr_step','hr_step') and k !~ '^(annual|sick)$');
  insert into public.work_settings(company_id,weekend_days,work_start,work_end,approval_order_enforced)
    values(v_company,'{}','07:00','15:00',false);
  insert into public.approval_steps(company_id,role,step_order,applies_to)
    values(v_company,'manager',1,'{leave,errand}') returning id into v_id;
  insert into tc_fx values('mgr_step',v_id);
  insert into public.approval_steps(company_id,role,step_order,applies_to)
    values(v_company,'hr',2,'{leave,errand}') returning id into v_id;
  insert into tc_fx values('hr_step',v_id);
  -- annual: strict (overdraft for the borrower); sick: split.
  insert into public.leave_types(company_id,name_fa,name_en,affects_balance,is_paid,manager_overdraft,allow_hourly)
    values(v_company,'سالانه','Fixture annual',true,true,true,true) returning id into v_id;
  insert into tc_fx values('annual',v_id);
  insert into public.leave_types(company_id,name_fa,name_en,affects_balance,is_paid,manager_overdraft,allow_hourly)
    values(v_company,'استعلاجی','Fixture sick',true,true,false,false) returning id into v_id;
  insert into tc_fx values('sick',v_id);
end; $$;

-- ============================================================ 1. strict, 60 minutes left
select pg_temp.setbal('e1','annual',180);
select pg_temp.mkh('c1','e1','annual','2027-03-01','09:00','11:00');
select pg_temp.expect('c1 fixture: balance 60',pg_temp.bal('e1','annual'),'60');
select pg_temp.expect('c1 preview',
  ((pg_temp.preview('hrbal','c1','day','2027-03-01','2027-03-01','full',null,null))::jsonb
    = '{"minutes":480,"paid":180,"unpaid":300,"paid_before":120,"unpaid_before":0,"rule":"strict","balance":60,"available":60}'::jsonb)::text,
  'true');
select pg_temp.expect('c1 HR saves the edit',
  pg_temp.err(pg_temp.edit('hrbal','c1','day','2027-03-01','2027-03-01','full',null,null)),'ok');
select pg_temp.expect('c1 row: 480 minutes, 300 unpaid',pg_temp.row_of('c1'),'day/2027-03-01/2027-03-01/full/-/-/480/300/null');
select pg_temp.expect('c1 ledger takes the 60 left',pg_temp.ledger('c1'),'consumption:-120,consumption:-60');
select pg_temp.expect('c1 balance 0',pg_temp.bal('e1','annual'),'0');
select pg_temp.expect('c1 history row records the unpaid part',
  (select unpaid_before||'/'||unpaid_after||'/'||action from public.request_corrections where request_id=pg_temp.fx('c1')),'0/300/edit');

-- ============================================================ 2. strict: pending requests are reserved
select pg_temp.setbal('e2','annual',150);
select pg_temp.mkh('c2','e2','annual','2027-03-02','09:00','11:00');
select pg_temp.mkh('c2p','e2','annual','2027-03-03','09:00','09:30',false);
select pg_temp.expect('c2 fixture: balance 30, one pending',
  pg_temp.bal('e2','annual')||'/'||private.pending_leave_minutes(pg_temp.fx('e2'),pg_temp.fx('annual')),'30/30');
select pg_temp.expect('c2 preview: nothing available',
  (pg_temp.preview('hrbal','c2','day','2027-03-02','2027-03-02','full',null,null))::jsonb->>'paid','120');
select pg_temp.expect('c2 HR edit to a full day',
  pg_temp.err(pg_temp.edit('hrbal','c2','day','2027-03-02','2027-03-02','full',null,null)),'ok');
select pg_temp.expect('c2 paid 120, unpaid 360, no new ledger row, balance 30',
  pg_temp.row_of('c2')||'/'||pg_temp.ledger('c2')||'/'||pg_temp.bal('e2','annual'),
  'day/2027-03-02/2027-03-02/full/-/-/480/360/null/consumption:-120/30');

-- ============================================================ 3. overdraft (borrow grant)
select pg_temp.setbal('borrower','annual',180);
select pg_temp.mkh('c3','borrower','annual','2027-03-04','09:00','11:00');
select pg_temp.expect('c3 fixture: balance 60',pg_temp.bal('borrower','annual'),'60');
select pg_temp.expect('c3 preview: overdraft, paid in full',
  ((pg_temp.preview('hrbal','c3','day','2027-03-04','2027-03-04','full',null,null))::jsonb
    = '{"minutes":480,"paid":480,"unpaid":0,"paid_before":120,"unpaid_before":0,"rule":"overdraft","balance":60}'::jsonb)::text,
  'true');
select pg_temp.expect('c3 HR edit to a full day',
  pg_temp.err(pg_temp.edit('hrbal','c3','day','2027-03-04','2027-03-04','full',null,null)),'ok');
select pg_temp.expect('c3 paid 480, unpaid 0, balance negative',
  pg_temp.row_of('c3')||'/'||pg_temp.ledger('c3')||'/'||pg_temp.bal('borrower','annual'),
  'day/2027-03-04/2027-03-04/full/-/-/480/0/null/consumption:-120,consumption:-360/-300');

-- ============================================================ 4. split
select pg_temp.setbal('e3','sick',960);
select pg_temp.mk('c4','e3','sick','2027-03-05','2027-03-05');
select pg_temp.expect('c4 fixture: balance 480',pg_temp.bal('e3','sick'),'480');
select pg_temp.expect('c4 HR grows to three days',
  pg_temp.err(pg_temp.edit('hrbal','c4','day','2027-03-05','2027-03-07','full',null,null)),'ok');
select pg_temp.expect('c4 1440 requested, 480 unpaid, balance 0',pg_temp.row_of('c4')||'/'||pg_temp.bal('e3','sick'),
  'day/2027-03-05/2027-03-07/full/-/-/1440/480/null/0');
select pg_temp.expect('c4 HR shortens to two days: unpaid goes first, no ledger row',
  pg_temp.err(pg_temp.edit('hrbal','c4','day','2027-03-05','2027-03-06','full',null,null)),'ok');
select pg_temp.expect('c4 960 requested, 0 unpaid',pg_temp.row_of('c4')||'/'||pg_temp.ledger('c4')||'/'||pg_temp.bal('e3','sick'),
  'day/2027-03-05/2027-03-06/full/-/-/960/0/null/consumption:-480,consumption:-480/0');
select pg_temp.expect('c4 HR shortens to one day: a day returns',
  pg_temp.err(pg_temp.edit('hrbal','c4','day','2027-03-05','2027-03-05','full',null,null)),'ok');
select pg_temp.expect('c4 480 requested, 480 back',pg_temp.row_of('c4')||'/'||pg_temp.ledger('c4')||'/'||pg_temp.bal('e3','sick'),
  'day/2027-03-05/2027-03-05/full/-/-/480/0/null/consumption:-480,consumption:-480,reversal:480/480');

-- ============================================================ 5. preview privacy
select pg_temp.setbal('e5','annual',180);
select pg_temp.mkh('c5','e5','annual','2027-03-08','09:00','11:00');
select pg_temp.expect('c5 without leave_balances read: no balance key',
  pg_temp.as_scalar('hrnb',format('select ((%s)::jsonb ? ''balance'')::text',
    format('public.app_request_edit_preview(%L,''day'',''2027-03-08'',''2027-03-08'',''full'',null,null)',pg_temp.fx('c5')))),'false');
select pg_temp.expect('c5 without leave_balances read: no available key',
  pg_temp.as_scalar('hrnb',format('select ((%s)::jsonb ? ''available'')::text',
    format('public.app_request_edit_preview(%L,''day'',''2027-03-08'',''2027-03-08'',''full'',null,null)',pg_temp.fx('c5')))),'false');
select pg_temp.expect('c5 without leave_balances read: the split is there',
  pg_temp.as_scalar('hrnb',format('select ((%s)::jsonb->>''paid'')||''/''||((%s)::jsonb->>''unpaid'')',
    format('public.app_request_edit_preview(%L,''day'',''2027-03-08'',''2027-03-08'',''full'',null,null)',pg_temp.fx('c5')),
    format('public.app_request_edit_preview(%L,''day'',''2027-03-08'',''2027-03-08'',''full'',null,null)',pg_temp.fx('c5')))),
  '180/300');

-- ============================================================ 6. own edit, split: still refused
select pg_temp.setbal('own','sick',960);
select pg_temp.mk('c6','own','sick','2027-03-09','2027-03-09');
select pg_temp.expect('c6 own edit cannot make leave unpaid',
  pg_temp.edit('own','c6','day','2027-03-09','2027-03-11','full',null,null),pg_temp.msg('22023','an edit cannot make leave unpaid'));
select pg_temp.expect('c6 own preview returns the error and raises nothing',
  (pg_temp.preview('own','c6','day','2027-03-09','2027-03-11','full',null,null))::jsonb->>'error','an edit cannot make leave unpaid');
select pg_temp.expect('c6 own preview has no paid key',
  pg_temp.as_scalar('own',format('select ((public.app_request_edit_preview(%L,''day'',''2027-03-09'',''2027-03-11'',''full'',null,null))::jsonb ? ''paid'')::text',pg_temp.fx('c6'))),'false');

-- ============================================================ 7. own edit, strict: still refused
select pg_temp.setbal('own','annual',480);
select pg_temp.mk('c7','own','annual','2027-03-12','2027-03-12');
select pg_temp.expect('c7 fixture: balance 0',pg_temp.bal('own','annual'),'0');
select pg_temp.expect('c7 own edit past the balance is refused',
  pg_temp.edit('own','c7','day','2027-03-12','2027-03-13','full',null,null),pg_temp.msg('22023','request exceeds available balance'));
select pg_temp.expect('c7 request unchanged',pg_temp.row_of('c7')||'/'||pg_temp.ledger('c7'),
  'day/2027-03-12/2027-03-12/full/-/-/480/0/null/consumption:-480');

-- ============================================================ 8. the preview writes nothing and has the same gate
select pg_temp.setbal('e4','annual',600);
select pg_temp.setbal('e6','annual',600);
select pg_temp.mkh('c8','e4','annual','2027-03-14','09:00','10:00');
create temp table tc_cnt as
  select (select count(*) from public.request_corrections) corr,(select count(*) from public.leave_ledger) led;
select pg_temp.expect('c8 preview ok',
  pg_temp.err(pg_temp.preview('hrbal','c8','day','2027-03-14','2027-03-15','full',null,null)),'ok');
select pg_temp.assert('c8 the preview wrote no correction and no ledger row',
  (select corr=(select count(*) from public.request_corrections) and led=(select count(*) from public.leave_ledger) from tc_cnt));
select pg_temp.expect('c8 no keys: refused',
  pg_temp.preview('e4','c8','day','2027-03-14','2027-03-15','full',null,null),pg_temp.msg('42501','not allowed to edit this request'));
select pg_temp.expect('c8 a test account is refused even with the keys',
  pg_temp.preview('tst','c8','day','2027-03-14','2027-03-15','full',null,null),pg_temp.msg('42501','not allowed to edit this request'));
select pg_temp.mkh('c8p','e6','annual','2027-03-16','09:00','10:00',false);
select pg_temp.expect('c8 pending request refused',
  pg_temp.preview('hrbal','c8p','day','2027-03-16','2027-03-16','full',null,null),pg_temp.msg('22023','only an approved request can be edited'));
select pg_temp.expect('c8 end time not after start time',
  pg_temp.preview('hrbal','c8','hour','2027-03-14','2027-03-14','full','10:00','09:00'),pg_temp.msg('22023','end time must be after start time'));
select pg_temp.expect('c8 end before start',
  pg_temp.preview('hrbal','c8','day','2027-03-15','2027-03-14','full',null,null),pg_temp.msg('22023','start date must not be after end date'));

-- ============================================================ 9. payroll still counts it
select pg_temp.expect('c9 payroll lists the unpaid part of c1',
  pg_temp.as_scalar('admin',format('select source||''/''||unpaid_minutes from public.app_payroll_unpaid(%L,%L) where employee_id=%L',
    '2027-01-01','2027-12-31',pg_temp.fx('e1'))),'unpaid_part/300');

-- ============================================================ 10. grants
select pg_temp.assert('anon cannot run the preview',
  not has_function_privilege('anon','public.app_request_edit_preview(uuid,public.leave_unit,date,date,public.day_part,time,time)','execute'));
select pg_temp.assert('authenticated can',
  has_function_privilege('authenticated','public.app_request_edit_preview(uuid,public.leave_unit,date,date,public.day_part,time,time)','execute'));
select pg_temp.assert('the helper is private',
  not has_function_privilege('authenticated','private.edit_balance_split(uuid,integer,boolean)','execute'));

rollback;
