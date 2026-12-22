-- RLS read speed (spec 2026-12-21-db-read-speed-design.md D2-D4): caller-level checks in
-- policies are InitPlans, the two RLS helpers are granted to authenticated.
--
-- No fixtures, one transaction, rolled back: safe on live data. Local stack:
--   scripts/local-stack.sh sqltest x_<db> tests/sql/rls-initplan.sql
-- Every line prints PASS or FAIL.
\set ON_ERROR_STOP on
\o /dev/null
begin;

create function pg_temp.expect(p_name text, p_got text, p_want text) returns void
language plpgsql as $f$
begin
  raise notice '% %: got %, want %',
    case when p_got = p_want then 'PASS' else 'FAIL' end, p_name, p_got, p_want;
end $f$;

-- A caller-only call: private.f(<caller>[, 'text literal'...]); W = the same call inside `( SELECT `.
-- pg_policies prints the caller as `( SELECT auth.uid() AS uid)` (or `uid()` when auth is on the search path).
create temp table pol as
select coalesce(qual, '') || ' ' || coalesce(with_check, '') as t
from pg_policies
where schemaname = 'public' and 'authenticated' = any(roles);

select pg_temp.expect('caller-only policy calls are InitPlans: unwrapped calls',
  (select sum(regexp_count(t, 'private\.\w+\((\( SELECT (auth\.)?uid\(\) AS uid\)|(auth\.)?uid\(\))(, ''[^'']*''::text)*\)'))::text from pol),
  (select sum(regexp_count(t, '\( SELECT private\.\w+\((\( SELECT (auth\.)?uid\(\) AS uid\)|(auth\.)?uid\(\))(, ''[^'']*''::text)*\)'))::text from pol));

select pg_temp.expect('caller_company_id granted to authenticated',
  has_function_privilege('authenticated', 'private.caller_company_id(uuid)', 'execute')::text, 'true');
select pg_temp.expect('caller_department_id granted to authenticated',
  has_function_privilege('authenticated', 'private.caller_department_id(uuid)', 'execute')::text, 'true');
select pg_temp.expect('caller_company_id not for anon',
  has_function_privilege('anon', 'private.caller_company_id(uuid)', 'execute')::text, 'false');
select pg_temp.expect('caller_department_id not for anon',
  has_function_privilege('anon', 'private.caller_department_id(uuid)', 'execute')::text, 'false');

select pg_temp.expect('leave_requests_select keeps its comment',
  (obj_description((select oid from pg_policy where polname = 'leave_requests_select'), 'pg_policy') is not null)::text, 'true');

rollback;
