-- FR-103 (2026-12-14): HR cancels an approved leave of anyone they may edit, on any date; only the paid
-- part returns to the balance; logged in request_corrections (action cancel) and audit_log.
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

-- app_hr_cancel_request as p_actor; the new correction id as text, or 'ERROR <sqlstate> <message>'.
create function pg_temp.hrcancel(p_actor text,p_req text,p_reason text default 'came to work',
  p_sig text default null,p_auth boolean default true) returns text language sql as $$
  select pg_temp.as_scalar(p_actor,format('select public.app_hr_cancel_request(%L,%L,%L,%L)::text',
    pg_temp.fx(p_req),p_reason,coalesce(p_sig,pg_temp.sig()),p_auth));
$$;
-- A past (or any) approved request inserted directly, with its consumption ledger row when paid > 0.
create function pg_temp.ins(p_key text,p_emp text,p_type text,p_start date,p_end date,p_minutes int,p_unpaid int,
  p_status text default 'approved',p_unit text default 'day',p_st time default null,p_et time default null,
  p_kind text default 'leave') returns void language plpgsql as $$
declare v_seq int:=(select coalesce(max(serial_seq),999900)+1 from public.leave_requests where serial_year=1406);
begin
  insert into tc_fx values(p_key,gen_random_uuid());
  insert into public.leave_requests(id,company_id,employee_id,leave_type_id,kind,unit,start_date,end_date,start_time,end_time,
    status,requested_minutes,unpaid_minutes,serial_year,serial_seq,errand_location)
  values(pg_temp.fx(p_key),pg_temp.fx('company'),pg_temp.fx(p_emp),
    case when p_kind='leave' then pg_temp.fx(p_type) end,p_kind::public.request_kind,p_unit::public.leave_unit,
    p_start,p_end,p_st,p_et,p_status::public.leave_status,p_minutes,p_unpaid,1406,v_seq,
    case when p_kind='errand' then 'Fixture site' end);
  if p_kind='leave' and p_minutes-p_unpaid>0 and p_type<>'unpaid' then
    insert into public.leave_ledger(employee_id,leave_type_id,request_id,entry_type,delta_minutes,balance_after_minutes,note)
    values(pg_temp.fx(p_emp),pg_temp.fx(p_type),pg_temp.fx(p_key),'consumption',-(p_minutes-p_unpaid),
      public.current_leave_balance(pg_temp.fx(p_emp),pg_temp.fx(p_type))-(p_minutes-p_unpaid),'fixture consumption');
  end if;
end; $$;
create function pg_temp.status_of(p_req text) returns text language sql as $$
  select status::text from public.leave_requests where id=pg_temp.fx(p_req);
$$;

do $$
declare v_company uuid:=gen_random_uuid(); v_dept uuid:=gen_random_uuid(); v_other uuid:=gen_random_uuid();
  v_odept uuid:=gen_random_uuid(); v_id uuid; v_role uuid; who record;
begin
  insert into public.companies(id,name) values(v_company,'HR leave cancel synthetic fixture');
  insert into public.companies(id,name) values(v_other,'HR leave cancel other company');
  insert into tc_fx values('company',v_company),('other',v_other);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code)
    values(v_dept,v_company,'آزمایش','Fixture HQ','office','HC'),(v_odept,v_other,'آزمایش','Other HQ','office','HO');
  for who in select * from (values
    ('admin','admin','9990103101'),('mgr','manager','9990103102'),('hr','hr','9990103103'),
    ('hrdaily','employee','9990103104'),('hrown','employee','9990103105'),
    ('e1','employee','9990103106'),('e2','employee','9990103107'),('e3','employee','9990103108'),
    ('e4','employee','9990103109'),('e5','employee','9990103110'),('e6','employee','9990103111'),
    ('e7','employee','9990103112')) t(k,role,code) loop
    insert into tc_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@hrcancel-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password)
      values(pg_temp.fx(who.k),v_company,v_dept,who.code,who.code,'Fixture '||who.k,false);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),who.role::public.app_role);
    if who.role<>'employee' then insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee'); end if;
  end loop;
  -- A holder of the four keys in the other company; a test account in this company with the keys.
  insert into tc_fx values('xhr',gen_random_uuid());
  insert into auth.users(id,email) values(pg_temp.fx('xhr'),'9990103199@hrcancel-fixture.invalid');
  insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password)
    values(pg_temp.fx('xhr'),v_other,v_odept,'9990103199','9990103199','Fixture xhr',false);
  insert into public.user_roles(user_id,role) values(pg_temp.fx('xhr'),'employee');
  insert into tc_fx values('tst',gen_random_uuid());
  insert into auth.users(id,email) values(pg_temp.fx('tst'),'9990103198@hrcancel-fixture.invalid');
  insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password)
    values(pg_temp.fx('tst'),v_company,v_dept,'9990103198','9990103198','Fixture tst',false);
  insert into public.user_roles(user_id,role) values(pg_temp.fx('tst'),'test-emp');
  insert into public.roles(company_id,kind,name) values(v_other,'custom','CancelOther') returning id into v_role;
  insert into public.role_permissions select v_role,x,'edit' from unnest(array['edit_leave_daily','edit_leave_hourly','edit_errand_daily','edit_errand_hourly']) x;
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('xhr'),v_role);
  insert into public.roles(company_id,kind,name) values(v_company,'custom','CancelDaily') returning id into v_role;
  insert into public.role_permissions values(v_role,'edit_leave_daily','edit');
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('hrdaily'),v_role);
  insert into public.roles(company_id,kind,name) values(v_company,'custom','CancelOwn') returning id into v_role;
  insert into public.role_permissions select v_role,x,'edit' from unnest(array['edit_leave_daily','edit_leave_hourly','edit_errand_daily','edit_errand_hourly','edit_requests_own']) x;
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('hrown'),v_role);
  insert into public.roles(company_id,kind,name) values(v_company,'custom','CancelTest') returning id into v_role;
  insert into public.role_permissions select v_role,x,'edit' from unnest(array['edit_leave_daily','edit_leave_hourly','edit_errand_daily','edit_errand_hourly']) x;
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('tst'),v_role);

  perform pg_temp.login('admin');
  update public.profiles set manager_id=pg_temp.fx('mgr')
    where id in (select id from tc_fx where k not in ('company','other','mgr','xhr','mgr_step','hr_step') and k !~ '^(annual|unpaid)$');
  insert into public.work_settings(company_id,weekend_days,work_start,work_end,approval_order_enforced)
    values(v_company,'{}','07:00','15:00',false);
  insert into public.approval_steps(company_id,role,step_order,applies_to)
    values(v_company,'manager',1,'{leave,errand}') returning id into v_id;
  insert into tc_fx values('mgr_step',v_id);
  insert into public.approval_steps(company_id,role,step_order,applies_to)
    values(v_company,'hr',2,'{leave,errand}') returning id into v_id;
  insert into tc_fx values('hr_step',v_id);
  insert into public.leave_types(company_id,name_fa,name_en,affects_balance,is_paid,manager_overdraft,allow_hourly)
    values(v_company,'سالانه','Fixture annual',true,true,true,true) returning id into v_id;
  insert into tc_fx values('annual',v_id);
  insert into public.leave_types(company_id,name_fa,name_en,affects_balance,is_paid,allow_hourly)
    values(v_company,'بدون حقوق','Fixture unpaid',false,false,true) returning id into v_id;
  insert into tc_fx values('unpaid',v_id);
end; $$;

-- ============================================================ 1. a past daily leave
select pg_temp.setbal('e1','annual',960);
select pg_temp.ins('r1','e1','annual','2026-01-10','2026-01-11',960,0);
select pg_temp.expect('r1 fixture: balance 0',pg_temp.bal('e1','annual'),'0');
create temp table tc_res(k text primary key,v text);
insert into tc_res select 'r1',pg_temp.hrcancel('hr','r1');
select pg_temp.assert('r1 returns the correction id',(select v::uuid is not null from tc_res where k='r1'));
select pg_temp.expect('r1 status and decider',
  (select status||'/'||(decided_by=pg_temp.fx('hr'))::text from public.leave_requests where id=pg_temp.fx('r1')),'cancelled/true');
select pg_temp.expect('r1 dates and minutes are unchanged',pg_temp.row_of('r1'),'day/2026-01-10/2026-01-11/full/-/-/960/0/null');
select pg_temp.expect('r1 ledger: the paid part returns',pg_temp.ledger('r1')||'/'||pg_temp.bal('e1','annual'),'consumption:-960,reversal:960/960');
select pg_temp.expect('r1 ledger note',
  (select note from public.leave_ledger where request_id=pg_temp.fx('r1') and entry_type='reversal'),'request cancelled by HR');
select pg_temp.expect('r1 correction row',
  (select action||'/'||minutes_before||'/'||minutes_after||'/'||unpaid_before||'/'||unpaid_after||'/'
          ||(old_start_date=new_start_date and old_end_date=new_end_date and old_unit=new_unit)::text||'/'
          ||(id::text=(select v from tc_res where k='r1'))::text
     from public.request_corrections where request_id=pg_temp.fx('r1')),'cancel/960/0/0/0/true/true');
select pg_temp.expect('r1 one audit row, no signature',
  (select count(*)::text||'/'||bool_and(entity_id=pg_temp.fx('r1'))::text||'/'||bool_and(after::text not like '%data:image%')::text
     from public.audit_log where action='leave.hr_cancel' and entity_id=pg_temp.fx('r1')),'1/true/true');

-- ============================================================ 2. an hourly leave dated today
select pg_temp.setbal('e2','annual',240);
select pg_temp.ins('r2','e2','annual',current_date,current_date,120,0,'approved','hour','09:00','11:00');
select pg_temp.expect('r2 cancelled',pg_temp.err(pg_temp.hrcancel('hr','r2')),'ok');
select pg_temp.expect('r2 reversal +120',pg_temp.ledger('r2')||'/'||pg_temp.bal('e2','annual'),'consumption:-120,reversal:120/240');

-- ============================================================ 3. a request with an unpaid part
select pg_temp.setbal('e3','annual',480);
select pg_temp.ins('r3','e3','annual','2026-02-01','2026-02-02',960,480);
select pg_temp.expect('r3 cancelled',pg_temp.err(pg_temp.hrcancel('hr','r3')),'ok');
select pg_temp.expect('r3 only the paid 480 returns',pg_temp.ledger('r3')||'/'||pg_temp.bal('e3','annual'),'consumption:-480,reversal:480/480');
select pg_temp.expect('r3 correction records the dropped unpaid part',
  (select unpaid_before||'/'||unpaid_after from public.request_corrections where request_id=pg_temp.fx('r3')),'480/0');

-- ============================================================ 4. an unpaid-type request
select pg_temp.ins('r4','e4','unpaid','2026-03-01','2026-03-01',480,480);
select pg_temp.expect('r4 cancelled',pg_temp.err(pg_temp.hrcancel('hr','r4')),'ok');
select pg_temp.expect('r4 no ledger row',pg_temp.ledger('r4'),'none');

-- ============================================================ 5. refusals (each leaves the request approved)
select pg_temp.setbal('hrown','annual',960);
select pg_temp.ins('own','hrown','annual','2026-04-01','2026-04-01',480,0);
select pg_temp.expect('own request',pg_temp.hrcancel('hrown','own'),pg_temp.msg('22023','you cannot cancel your own approved leave here'));
select pg_temp.ins('pend','e5','annual','2026-04-05','2026-04-05',480,0,'pending');
select pg_temp.expect('pending request',pg_temp.hrcancel('hr','pend'),pg_temp.msg('22023','only an approved request can be cancelled here'));
select pg_temp.ins('err','e5','annual','2026-04-06','2026-04-06',480,0,'approved','day',null,null,'errand');
select pg_temp.expect('errand',pg_temp.hrcancel('hr','err'),pg_temp.msg('22023','only an approved request can be cancelled here'));
select pg_temp.expect('already cancelled',pg_temp.hrcancel('hr','r4'),pg_temp.msg('22023','only an approved request can be cancelled here'));
select pg_temp.setbal('e5','annual',960);
select pg_temp.ins('hr5','e5','annual',current_date,current_date,120,0,'approved','hour','09:00','11:00');
select pg_temp.expect('daily-only key on an hourly leave',pg_temp.hrcancel('hrdaily','hr5'),pg_temp.msg('42501','not allowed to cancel this request'));
select pg_temp.expect('other company',pg_temp.hrcancel('xhr','hr5'),pg_temp.msg('42501','not allowed to cancel this request'));
select pg_temp.expect('no keys',pg_temp.hrcancel('e1','hr5'),pg_temp.msg('42501','not allowed to cancel this request'));
select pg_temp.expect('a test account',pg_temp.hrcancel('tst','hr5'),pg_temp.msg('42501','not allowed to cancel this request'));
select pg_temp.expect('blank reason',pg_temp.hrcancel('hr','hr5','  '),pg_temp.msg('22023','a reason is required'));
select pg_temp.expect('no signature consent',pg_temp.hrcancel('hr','hr5','x',null,false),pg_temp.msg('22023','signature is required'));
select pg_temp.expect('bad signature',pg_temp.hrcancel('hr','hr5','x','data:text/plain;base64,AAAA'),pg_temp.msg('22023','signature is required'));
do $$ begin
  perform set_config('request.jwt.claims','',true);
  begin perform public.app_hr_cancel_request(pg_temp.fx('hr5'),'x',pg_temp.sig(),true);
    raise exception 'FAIL a caller with no login cancelled';
  exception when insufficient_privilege then raise notice 'PASS no login is refused'; end;
end $$;
select pg_temp.expect('the refused requests stayed approved',
  pg_temp.status_of('own')||'/'||pg_temp.status_of('pend')||'/'||pg_temp.status_of('err')||'/'||pg_temp.status_of('hr5'),
  'approved/pending/approved/approved');
select pg_temp.expect('nothing was logged for them',
  (select count(*)::text from public.request_corrections where request_id in (pg_temp.fx('own'),pg_temp.fx('pend'),pg_temp.fx('err'),pg_temp.fx('hr5'))),'0');

-- ============================================================ 6. D5: a conversion on or after the start date
select pg_temp.setbal('e6','annual',960);
select pg_temp.ins('d5a','e6','annual','2026-06-10','2026-06-10',480,0);
create function pg_temp.conv(p_emp text,p_at timestamptz) returns void language plpgsql as $$
declare v uuid;
begin
  insert into public.leave_ledger(employee_id,leave_type_id,entry_type,delta_minutes,balance_after_minutes,note)
    values(pg_temp.fx(p_emp),pg_temp.fx('annual'),'adjustment',0,public.current_leave_balance(pg_temp.fx(p_emp),pg_temp.fx('annual')),'fixture conversion')
    returning id into v;
  insert into public.leave_unpaid_conversions(company_id,employee_id,leave_type_id,minutes,ledger_id,converted_at)
    values(pg_temp.fx('company'),pg_temp.fx(p_emp),pg_temp.fx('annual'),1,v,p_at);
end; $$;
select pg_temp.conv('e6','2026-06-10 12:00+03:30');
select pg_temp.expect('d5 a conversion on the start date blocks the cancel',
  pg_temp.hrcancel('hr','d5a'),pg_temp.msg('22023','leave was already converted to unpaid'));
select pg_temp.expect('d5 the request stayed approved',pg_temp.status_of('d5a')||'/'||pg_temp.ledger('d5a'),'approved/consumption:-480');
select pg_temp.setbal('e7','annual',960);
select pg_temp.ins('d5b','e7','annual','2026-06-10','2026-06-10',480,0);
select pg_temp.conv('e7','2026-06-09 12:00+03:30');
select pg_temp.expect('d5 a conversion the day before the start does not block',pg_temp.err(pg_temp.hrcancel('hr','d5b')),'ok');

-- ============================================================ 7. readers, on a future leave filed the normal way
select pg_temp.setbal('e2','annual',960);
select pg_temp.mk('f1','e2','annual','2027-05-10','2027-05-10');
select pg_temp.expect('f1 any date is cancellable',pg_temp.err(pg_temp.hrcancel('hr','f1')),'ok');
select pg_temp.expect('f1 the requester reads the cancel row',
  pg_temp.as_scalar('e2',format('select count(*)||''/''||min(action)||''/''||min(unpaid_before)||''/''||min(unpaid_after) from public.request_trip_corrections(%L)',pg_temp.fx('f1'))),
  '1/cancel/0/0');
select pg_temp.expect('f1 the print data carries the action',
  pg_temp.as_scalar('hr',format('select public.app_request_print(%L)#>>''{corrections,0,action}''',pg_temp.fx('f1'))),'cancel');
select pg_temp.expect('f1 the history rows carry unpaid_minutes',
  pg_temp.as_scalar('admin','select jsonb_path_exists(public.app_approval_history_v2(),''$.rows[*].unpaid_minutes'')::text'),'true');

-- ============================================================ 8. grants
select pg_temp.assert('anon cannot cancel',
  not has_function_privilege('anon','public.app_hr_cancel_request(uuid,text,text,boolean)','execute'));
select pg_temp.assert('authenticated can',
  has_function_privilege('authenticated','public.app_hr_cancel_request(uuid,text,text,boolean)','execute'));

rollback;
