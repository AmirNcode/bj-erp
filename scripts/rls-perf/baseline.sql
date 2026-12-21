-- RLS read-speed baseline: median of 3 runs per (caller kind, statement), in ms.
-- Run: scripts/local-stack.sh psql x_rlsperf < scripts/rls-perf/baseline.sql
-- Only for scratch DBs x_rlsperf*. Changes nothing (begin … rollback). Output: labels + ms only.
begin;

create function pg_temp.time_as(p_uid uuid, p_sql text) returns numeric
language plpgsql as $f$
declare j jsonb; t numeric;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  execute 'explain (analyze, format json) ' || p_sql into j;
  execute 'reset role';
  t := (j->0->>'Execution Time')::numeric;
  return t;
end $f$;

create function pg_temp.median3(p_uid uuid, p_sql text) returns numeric
language plpgsql as $f$
declare a numeric[] := '{}'; i int;
begin
  for i in 1..3 loop
    a := a || pg_temp.time_as(p_uid, p_sql);
  end loop;
  return (select x from unnest(a) x order by x offset 1 limit 1);
end $f$;

create temp table callers(label text, uid uuid);

insert into callers
select 'admin', ur.user_id
from public.user_roles ur join public.roles r on r.id = ur.role_id
join public.profiles p on p.id = ur.user_id
where r.system_key = 'admin' and p.active
order by ur.user_id limit 1;

insert into callers
select 'hr', p.id from public.profiles p
where p.active and private.reads_people(p.id) and not private.is_admin(p.id)
order by p.id limit 1;

insert into callers
select 'manager', m.manager_id from (
  select manager_id, count(*) c from public.profiles
  where active and manager_id is not null group by manager_id order by c desc, manager_id limit 1) m;

insert into callers
select 'employee', p.id from public.profiles p
where p.active and not private.reads_people(p.id) and not private.is_test_account(p.id)
  and not exists (select 1 from public.profiles r where r.manager_id = p.id)
order by p.id limit 1;

select label from callers order by label;

select c.label, s.name as statement,
       round(pg_temp.median3(c.uid, replace(s.q, '<me>', c.uid::text)), 2) as ms
from callers c
cross join (values
  (1, 'profiles active count',      'select count(*) from public.profiles where active'),
  (2, 'profiles by manager_id',     'select id from public.profiles where manager_id = ''<me>'''),
  (3, 'app_approval_queue pending', 'select public.app_approval_queue(''pending'')'),
  (4, 'leave_requests count',       'select count(*) from public.leave_requests'),
  (5, 'team_leave_calendar count',  'select count(*) from public.team_leave_calendar'),
  (6, 'leave_ledger count',         'select count(*) from public.leave_ledger')
) as s(ord, name, q)
order by c.label, s.ord;

rollback;
