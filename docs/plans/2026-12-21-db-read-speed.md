# Faster signed-in reads — build plan

> **Status:** draft 2026-12-21, reviewed by `plan-reviewer`, waits for the owner. **Tier:** Large (RLS on every HR table).
> **Spec:** `docs/specs/2026-12-21-db-read-speed-design.md` (§2 Causes, §3 Decisions). Where this plan
> and the spec differ, the task text here is the reviewed version (deviations listed under each task).
> **Branch / worktree:** the lead creates `perf/db-read-speed` in `../bj-db-read-speed` before Task 1
> (`cp -Rc ../bj/node_modules node_modules`, `cp ../bj/.env.local .env.local`).
> **Builders:** Tasks 1 → 2 → 3 → 4 by `task-implementer`s strictly in order (each uses the scratch
> DB the previous one left). Tasks 5 and 6 touch no SQL and may run beside 1–4. Steps marked **L**
> are lead / owner only (live server or owner decisions).

## Amendments after the prototype (lead, 2026-12-21) — read before Task 3

Spec §1b, D9, D10 are new. They change Task 3:
1. **Before writing migration A**, add two negative self-tests to the equivalence tool and run
   them with `EQ_SAMPLE=20`: (a) a write policy changed wrongly (e.g. `holidays_update_editor`
   without its `has_perm` arm) must FAIL on `policy holidays.holidays_update_editor:using`;
   (b) `app_approval_queue` changed to return `'[]'` must FAIL on the queue object. Commit the
   tool change only.
2. **D9 arm order** applies to every policy in the Task 3 list that has an OR list mixing a
   caller-level call with per-row helpers: the wrapped caller-level arm goes first. Known:
   `leave_ledger_select`, `leave_allocations_select`, `employee_leave_policies_select`,
   `user_roles_select`, `profiles_select` (already first in step 4: `reads_people` before the row
   arms). Check the rest one by one.
3. **D10:** migration A also does `create or replace view public.team_leave_calendar` as spec
   D10. Prototype text (works, rolled back): build it from the `CREATE VIEW` block in
   `supabase/schema.sql`, replacing in both arms `private.is_active(auth.uid())` →
   `( SELECT private.is_active(( SELECT auth.uid() AS uid)) )` and the OR list so
   `( SELECT private.reads_calendar(( SELECT auth.uid() AS uid)) )` comes first, every remaining
   bare `auth.uid()` → `( SELECT auth.uid() AS uid)`. The equivalence tool already snapshots this view.
4. Use the numbers in spec §1b as the expected result; rerun `baseline.sql` after the migration
   and report before / after per caller.
5. `x_rlsperf` disk: check `select pg_size_pretty(pg_database_size('x_rlsperf'))` and the
   container's free space before any template copy; drop copies as soon as they are used.

## Global Constraints

- Migrations go in `supabase/migrations/` only; never edit one after any DB applied it.
- **Never apply a new migration or test file to db `postgres` of the `:3501` stack
  (`bj-approvals-finance-db-1`) or to the main local DB while building.** All SQL work happens in
  scratch DBs `x_rlsperf*` in container `bj-approvals-finance-db-1` (Task 1 creates `x_rlsperf`
  from the newest live backup; later copies are made with `create database … template x_rlsperf`,
  never by a second restore).
- **psql runs inside the container** (`scripts/local-stack.sh psql <db>` = `docker exec -i … psql
  -U supabase_admin -v ON_ERROR_STOP=1`; no host port). It cannot see host paths, so `-f` / `\i`
  of repo files do not work: feed files on stdin, e.g.
  `scripts/local-stack.sh psql x_rlsperf < file.sql`, or `{ cat a.sql; cat b.sql; } | scripts/local-stack.sh psql x_rlsperf`.
- **Disk:** the Docker VM has ~3 GB free. Before creating any copy, `docker exec
  bj-approvals-finance-db-1 df -h /`; under 2 GB free → `scripts/local-stack.sh prune` first. At most
  one copy besides `x_rlsperf` exists at any time. Never run two Docker builds at once.
- **Live data:** the scratch DBs hold the real roster. Script output, commit messages and reports
  carry table names, labels and counts only: no names, no uuids, no personnel numbers.
- Policies: copy each predicate from the current `supabase/schema.sql` text and change only what the
  task says. Change them with `alter policy <name> on <table> using (…) [with check (…)]` (INSERT policies take `with check (…)` only), which
  keeps the name, command, roles and any `COMMENT ON POLICY` (`leave_requests_select` has one).
- `supabase/schema.sql` is patched once, in Task 4, by diffing schema dumps before / after the
  migrations (CLAUDE.md: anon/ACL drift, CHECK re-parenthesizing). Tasks 1–3 never edit it.
- SQL test assertions: one statement per step (CLAUDE.md).

## Review Focus

- Visibility must not change for anyone (spec D1): the Task 2 tool must report **0 differences**
  for migration A alone and for A + B, over every profile on the live restore.
- Every helper used inside a policy must be executable by `authenticated` (policy expressions run
  with the caller's privileges): new helpers get `grant execute … to authenticated`.
- The two `profiles_select` arms written out in Task 3 must be exact logical copies of
  `private.same_team` / `private.is_direct_manager_of` (bodies at `schema.sql` lines ~10418 / ~6860).
- Task 5: React `cache` keys on the argument list as passed; `f()` and `f(false)` are different
  entries unless the wrapper normalises them.

---

## Task 1 — scratch DB on live data + measurement baseline

Files: create `scripts/rls-perf/baseline.sql`. No other repo change.

1. Newest dump: `dump=$(ls -t ~/Backups/bj-erp/daily-*.dump | head -1)`.
2. Disk check (Global Constraints), then create and restore:
   ```bash
   scripts/local-stack.sh psql postgres -c 'create database x_rlsperf'
   docker exec -i bj-approvals-finance-db-1 pg_restore -U supabase_admin --no-owner -d x_rlsperf < "$dump" \
     > "$TMPDIR/rlsperf-restore.log" 2>&1
   grep -c '^pg_restore: error' "$TMPDIR/rlsperf-restore.log"
   scripts/local-stack.sh psql x_rlsperf -tAc "select to_regclass('public.profiles') is not null, (select count(*) > 0 from public.profiles), (select count(*) > 0 from public.leave_requests)"
   ```
   Expect a few errors, all about `cron` / `graphql` (read them in the log; the object name may sit
   on the line after `pg_restore: error`), and `t|t|t`. Anything else: stop and report.
   Then switch SMS off before anything else (the dump holds live SMS settings and a real key):
   `scripts/local-stack.sh psql x_rlsperf -c "update private.sms_settings set mode = 'off', api_key = null"`.
   No PostgREST or GoTrue runs on this DB, so `sync-view-as-hook.sql` is not needed.
3. New `scripts/rls-perf/baseline.sql` (run as `scripts/local-stack.sh psql <db> < scripts/rls-perf/baseline.sql`;
   it must work on any `x_rlsperf*` DB and change nothing: `begin; … rollback;`):
   - `pg_temp.time_as(p_uid uuid, p_sql text) returns numeric` (plpgsql): `set_config('request.jwt.claims',
     json_build_object('sub', p_uid, 'role', 'authenticated')::text, true)`; `execute 'set local role authenticated'`;
     `execute 'explain (analyze, format json) ' || p_sql into j`; `execute 'reset role'`; return
     `(j->0->>'Execution Time')::numeric`. Same pattern as `pg_temp.val_as` in `tests/sql/fr55-roles-permissions.sql`.
   - Four callers picked by query among active profiles: `admin` (holds role `admin` in `user_roles`);
     `hr` (`private.reads_people(id) and not private.is_admin(id)`, first by id); `manager` (the
     `manager_id` with the most active direct reports); `employee` (active, not `reads_people`, no
     direct reports, not `private.is_test_account`). Keep them in a temp table `(label, uid)`.
   - For each caller run each statement 3 times and print the median, one line per pair:
     `label | statement | ms`. Statements (`<me>` = the caller's uid as a literal):
     `select count(*) from public.profiles where active` ·
     `select id from public.profiles where manager_id = '<me>'` ·
     `select public.app_approval_queue('pending')` ·
     `select count(*) from public.leave_requests` ·
     `select count(*) from public.team_leave_calendar` ·
     `select count(*) from public.leave_ledger`.
   - Output only labels and milliseconds (no uuids, no names).
4. Run it on `x_rlsperf`; save the output to `.bj-deploy/rls-perf/baseline.txt` in the main checkout
   (`mkdir -p`; untracked). Leave `x_rlsperf` in place for Tasks 2–4.
5. Commit `scripts/rls-perf/baseline.sql` with the 24 numbers in the commit body.

**Done when:** 4 callers × 6 statements printed; `x_rlsperf` exists with SMS off.

## Task 2 — visibility equivalence tool (the gate for Tasks 3–4)

Files: create `scripts/rls-perf/equivalence.sh` (executable) and `scripts/rls-perf/snapshot.sql`.
Prerequisite: `x_rlsperf` from Task 1 (if missing, redo Task 1 steps 1–2).

Usage: `scripts/rls-perf/equivalence.sh <db> <migration.sql>...`. The script refuses any `<db>` not
named `x_*` (its `alter policy` statements hold table locks for the whole run; on db `postgres` that
would stall the running `:3501` app). It pipes one stream into
`scripts/local-stack.sh psql <db>` (resolve `local-stack.sh` relative to the script's own dir):
```
begin;
<contents of snapshot.sql>              -- defines pg_temp functions + temp table seen
select pg_temp.snap('before');
<contents of each migration file, in order>
select pg_temp.snap('after');
select … report …;                       -- step 5
rollback;
```
Migration files must not contain `begin` / `commit` (the new ones in Tasks 3–4 don't). psql runs
with `ON_ERROR_STOP`, so a migration error aborts the whole run (no commit possible).

`snapshot.sql`:
1. `create temp table seen(phase text, uid uuid, obj text, n bigint, h text)`.
2. Callers = every `public.profiles.id` (active and inactive, test accounts included) plus one
   random uuid with no profile.
3. `pg_temp.snap(p_phase text)`, for each caller:
   - **Reads as the caller** (claims set + `set local role authenticated`, exactly like
     `pg_temp.val_as` in `tests/sql/fr55-roles-permissions.sql`): for every table in
     `select distinct schemaname, tablename from pg_policies where schemaname = 'public' and 'authenticated' = any(roles) and cmd in ('SELECT','ALL')`,
     compute `select count(*), md5(coalesce(string_agg(<pk>, E'\n' order by <pk>), '')) from public.<t>`
     where `<pk>` = the table's primary-key columns cast to text and joined with `'|'` (from
     `pg_index where indisprimary`; never whole rows: `leave_requests.signature_data` and
     `user_signatures` hold PNG data URLs and would blow up memory on the 2 GB VM; a table without a
     primary key → stop and report). For the view `public.team_leave_calendar` (no key; its UNION
     branches reuse ids) hash the whole row text `to_jsonb(team_leave_calendar.*)::text` (no image columns);
     and for `public.app_approval_queue('pending')` hash its elements sorted
     (`from jsonb_array_elements(q) e … order by e::text`; tie order in the array is not part of the contract).
     Each read sits in its own `begin … exception when others` block that records
     `n = -1, h = sqlstate`, so one error never aborts the run. `reset role` before inserting into `seen`
     (`authenticated` cannot write the temp table).
   - **Write predicates as `supabase_admin`** (no role switch, claims still set, so `auth.uid()` is the
     caller): for every `pg_policies` row in `public` with `'authenticated' = any(roles)` and
     `cmd in ('INSERT','UPDATE','DELETE','ALL')`, evaluate `qual` and `with_check` (each that is not
     null) over the table's existing rows:
     `execute format('select count(*), md5(…<pk>…) from public.%1$I where %2$s', tablename, qual)`
     (same primary-key hash; no table alias: some predicates qualify columns with the table name) and record
     `obj = policyname || ':using'` / `':check'`. Read the predicate text from `pg_policies` **in the
     same phase**, so `after` evaluates the new text. Same exception block.
4. Run time: likely an hour or more for the full roster (every caller × every table; the `before`
   phase pays the per-row functions, `leave_requests` the heaviest). Run it with `run_in_background`
   and print progress every 50 callers via `raise notice` (counts only). An env switch
   `EQ_SAMPLE=<n>` limits callers to the first `n` by id plus the admin, one inactive profile, one
   test account and the no-profile uuid; use it for the self-tests only. The script passes it as `-v eq_sample=<n>` (0 = all) and the stream sets `select set_config('rlsperf.sample', :'eq_sample', false);` before the functions run (psql variables are not expanded inside `$$` bodies; read it there with `current_setting`). **The gates in Tasks 3–4
   run without it (full roster).**
5. Report (stdout): for each `obj` the number of callers whose `(n, h)` differ between phases, only
   rows with a non-zero count; then every error cell as `obj | sqlstate | phase | callers` (count of
   callers, no ids); then one final line. `EQUIVALENCE PASS` requires zero differing objects **and**
   zero error cells (an error in both phases compares equal, so it would hide an untested object);
   otherwise `EQUIVALENCE FAIL (<k> objects differ, <e> error cells)`.
   Also print, for each policy whose `qual` / `with_check` text changed, `policyname` only (the full
   before / after texts go to `.bj-deploy/rls-perf/policy-text-<timestamp>.txt` via the script, for review).
6. Self-test the tool (test-first for this task):
   (both with `EQ_SAMPLE=20`)
   - an empty migration file (`: > $TMPDIR/empty.sql`) → `EQUIVALENCE PASS`;
   - a throwaway migration in the scratchpad (never committed):
     `alter policy profiles_select on public.profiles using ((id = (select auth.uid())) or (private.is_active((select auth.uid())) and (private.is_direct_manager_of((select auth.uid()), id) or private.reads_people((select auth.uid())))));`
     (the `same_team` arm dropped) → `EQUIVALENCE FAIL` with `profiles` listed.
7. Commit the two script files; the commit body carries the two self-test summary lines and the run time.

**Done when:** both self-tests behave as above.

## Task 3 — migration A: policies (spec D2–D4, M1)

Files: create `supabase/migrations/20261221120000_rls_initplan_v2.sql` and `tests/sql/rls-initplan.sql`.
Prerequisites: `x_rlsperf` (Task 1), `scripts/rls-perf/equivalence.sh` (Task 2). No `begin`/`commit` in the migration.

Notation below: `ME` = `( select auth.uid() )`. In the migration write it out in full.

1. **Test first:** `tests/sql/rls-initplan.sql` (no fixtures, so it runs on live data too;
   copy the header, `\set ON_ERROR_STOP on`, `begin; … rollback;` and the notice-style
   `pg_temp.expect(name, got, want)` from `tests/sql/fr55-roles-permissions.sql`). Assertions:
   - `caller-only policy calls are InitPlans`: over `pg_policies` with `schemaname = 'public'` and
     `'authenticated' = any(roles)`, the total `regexp_count(coalesce(qual,'')||' '||coalesce(with_check,''), A)`
     equals the total for `W`, where
     `A = private\.\w+\((\( SELECT auth\.uid\(\) AS uid\)|auth\.uid\(\))(, '[^']*'::text)*\)` (a call whose
     arguments are only the caller and text literals) and `W` = the same pattern preceded by
     `\( SELECT ` (the wrapped form). At step 8, print one migrated `qual` from `pg_policies` on the
     copy and adjust `W` to the form Postgres actually prints (`regexp_count` exists on Postgres 15).
     Note: no policy today contains the wrapped `( SELECT private.…(caller) … )` form,
     so before the migration `W` counts 0 and `A` counts > 0.
   - `helpers granted to authenticated`: `has_function_privilege('authenticated', 'private.caller_company_id(uuid)', 'execute')`
     and the same for `caller_department_id` → `true true`; for `anon` → `false false`.
   - `leave_requests_select keeps its comment`: `obj_description` of the policy (`pg_policy` oid,
     `'pg_policy'`) is not null → `true`.
   Run it on `x_rlsperf` (no migration) and see the first assertion FAIL:
   `scripts/local-stack.sh sqltest x_rlsperf tests/sql/rls-initplan.sql`.
2. **Helpers (spec M1b):**
   ```sql
   create function private.caller_company_id(uid uuid) returns uuid
     language sql stable security definer set search_path = ''
   as $$ select company_id from public.profiles where id = uid; $$;
   create function private.caller_department_id(uid uuid) returns uuid
     language sql stable security definer set search_path = ''
   as $$ select department_id from public.profiles where id = uid; $$;
   revoke all on function private.caller_company_id(uuid) from public, anon;
   grant execute on function private.caller_company_id(uuid) to authenticated;
   revoke all on function private.caller_department_id(uuid) from public, anon;
   grant execute on function private.caller_department_id(uuid) to authenticated;
   ```
   plus a `comment on function` each ("RLS helper: the profile's company / department, no `active`
   filter; SECURITY DEFINER so a `profiles` policy can read it without recursing"). The grant to
   `authenticated` is required: without it every `profiles` read fails with `permission denied for
   function`. (Spec M1b says "no grant to anon / authenticated"; that is wrong, see the open questions.)
   Do not reuse `private.caller_company()`: it filters `active` and reads `auth.uid()` itself.
3. **D2 — wrap the caller-only calls in these 44 policies** (`alter policy … using (…) [with check (…)]`;
   give both clauses when the policy has both). A caller-only call = a `private.*` call whose
   arguments are only `( SELECT auth.uid() AS uid)` / `auth.uid()` and text literals. It becomes
   `( select private.f(…same arguments…) )`. Calls that take a row column stay per row:
   `is_direct_manager_of(…, employee_id|user_id)`, `is_department_manager_of(…)`, `can_act_on(…, employee_id)`,
   `can_read_separation(…)`, `app_can_read_approval_request(…)`. Already-wrapped
   `( SELECT private.caller_company() …)` and `( SELECT p.company_id FROM public.profiles p …)` sub-selects stay as they are.
   - absence_watchers: `_delete`, `_insert`, `_select`, `_update`
   - approval_delegations: `approval_delegations_select` (bare `auth.uid()`)
   - approval_executive_settings: `approval_executive_settings_select` (bare `auth.uid()`)
   - approval_steps: `_delete_config`, `_insert_config`, `_select`, `_update_config`
   - audit_log: `audit_log_select_admin` · companies: `companies_select_authenticated`
   - departments: `departments_delete_admin`, `_insert_editor`, `_select_authenticated`, `_update_editor`
   - employee_leave_policies: `employee_leave_policies_select`
   - employee_personal_info: `employee_personal_info_select`, `employee_personal_info_update`
   - holidays: `holidays_delete_editor`, `_insert_editor`, `holidays_select`, `_update_editor`
   - jalali_months: `jalali_months_select` · leave_allocations: `leave_allocations_select`
   - leave_ledger: `leave_ledger_select`
   - leave_types: `leave_types_delete_admin`, `_insert_admin`, `leave_types_select`, `_update_admin`
   - leave_unpaid_conversions: `leave_unpaid_conversions_select`
   - profiles: `profiles_update` (and `profiles_select`, written in full in step 4)
   - leave_request_replacement_signoffs: `replacement_signoffs_select` (bare `auth.uid()`; only its
     `is_active` call is wrapped, no D4 fast path)
   - roles: `roles_select` · separation_units: `separation_units_select` · sms_outbox: `sms_outbox_select_admin`
   - special_leave_grants: `special_leave_grants_select` · user_roles: `user_roles_select`
     (its `is_direct_manager_of(…, user_id)` arm stays per row)
   - user_signatures: `user_signatures_owner` (command ALL)
   - work_settings: `work_settings_delete_admin`, `_insert_editor`, `work_settings_select`, `_update_editor`
   - plus (45th, no `private` call): `home_dismissed_requests_own_read` — `employee_id = auth.uid()`
     → `employee_id = ( select auth.uid() )`

   Worked example (`approval_steps_select`), before → after:
   `USING (private.is_active(( SELECT auth.uid() AS uid)))` →
   `alter policy approval_steps_select on public.approval_steps using (( select private.is_active(( select auth.uid() )) ));`
   The three bare-`auth.uid()` policies, after:
   ```sql
   alter policy approval_delegations_select on public.approval_delegations using (
     ( select private.is_active(auth.uid()) )
     and exists (select 1 from public.profiles me where me.id = auth.uid() and me.company_id = approval_delegations.company_id)
     and (principal_id = auth.uid() or delegate_id = auth.uid() or ( select private.is_admin(auth.uid()) )));
   alter policy approval_executive_settings_select on public.approval_executive_settings using (
     ( select private.is_active(auth.uid()) )
     and exists (select 1 from public.profiles p where p.id = auth.uid() and p.company_id = approval_executive_settings.company_id));
   alter policy replacement_signoffs_select on public.leave_request_replacement_signoffs using (
     (replacement_id = auth.uid() and ( select private.is_active(auth.uid()) ))
     or public.app_can_read_approval_request(request_id));
   ```
4. **D3 — `profiles_select`** (inline of `same_team` / `is_direct_manager_of` on the row's own columns):
   ```sql
   alter policy profiles_select on public.profiles using (
     id = ME
     or ( ( select private.is_active(ME) )
          and ( ( select private.reads_people(ME) )
                or ( department_id is not null
                     and company_id    = ( select private.caller_company_id(ME) )
                     and department_id = ( select private.caller_department_id(ME) )
                     and not ( select private.is_test_account(ME) ) )
                or ( manager_id = ME
                     and company_id = ( select private.caller_company_id(ME) ) ) ) ) );
   ```
   The caller's company / department must come from the helpers: a plain sub-select on `profiles`
   inside a `profiles` policy recurses. `private.same_team` / `is_direct_manager_of` stay unchanged
   (other callers use them).
5. **D4 — fast arms in front of the per-row check:**
   ```sql
   alter policy leave_requests_select on public.leave_requests using (
     ( ( select private.is_active(ME) ) and employee_id = ME
       and company_id = ( select private.caller_company_id(ME) ) )
     or ( ( select private.has_perm(ME, 'leave_requests', 'read') )
          and company_id = ( select private.caller_company_id(ME) ) )
     or public.app_can_read_approval_request(id));
   alter policy approval_request_policy_select on public.approval_request_policy using (
     ( ( select private.has_perm(ME, 'leave_requests', 'read') )
       and company_id = ( select private.caller_company_id(ME) ) )
     or public.app_can_read_approval_request(request_id));
   ```
   The own arm carries the company check because `private.can_read_approval_request` joins the
   caller's profile on `company_id = r.company_id` for every case (the spec's D4 text omits it).
   `leave_request_approvals_select` is not changed (nothing caller-only to wrap).
6. Header comment: purpose, spec path, "predicates identical apart from InitPlan wrapping and the
   documented rewrites of profiles_select, leave_requests_select, approval_request_policy_select",
   and the 46 policy names by table (the 44 of step 3, which include `profiles_select`, plus `leave_requests_select` and `approval_request_policy_select`).
7. **Equivalence gate:** `scripts/rls-perf/equivalence.sh x_rlsperf supabase/migrations/20261221120000_rls_initplan_v2.sql`
   (background) → must print `EQUIVALENCE PASS`. Any difference: fix the migration, rerun; never
   commit on FAIL.
8. **Copy with A applied:** disk check; no session may be connected to `x_rlsperf` (wait for any equivalence run to finish), then
   `scripts/local-stack.sh psql postgres -c 'create database x_rlsperf_a template x_rlsperf'` and
   `scripts/local-stack.sh psql x_rlsperf_a -1 -f - < supabase/migrations/20261221120000_rls_initplan_v2.sql`.
   Then `scripts/local-stack.sh sqltest x_rlsperf_a tests/sql/rls-initplan.sql` → all PASS.
9. Baseline on the copy: `scripts/local-stack.sh psql x_rlsperf_a < scripts/rls-perf/baseline.sql` →
   save as `.bj-deploy/rls-perf/after-a.txt`. Expected (spec §5.3): `profiles where active` < 60 ms
   for every caller. If not met, report the numbers; do not tune further in this task.
10. **SQL tests with / without:** run every file one at a time (sqltest stops at the first failing
    file), on both DBs, and compare whole result lines:
    ```bash
    for db in x_rlsperf x_rlsperf_a; do
      for f in tests/sql/*.sql; do scripts/local-stack.sh sqltest "$db" "$f" 2>&1 | head -1; done \
        > ".bj-deploy/rls-perf/sqltests-$db.txt"
    done
    diff .bj-deploy/rls-perf/sqltests-x_rlsperf.txt .bj-deploy/rls-perf/sqltests-x_rlsperf_a.txt
    ```
    The only allowed difference is `rls-initplan.sql` (FAIL without, ok with). The eleven files that
    fail on live data (TASKS) fail identically on both. Keep both result files for Task 4.
11. `scripts/local-stack.sh drop rlsperf_a`. Keep `x_rlsperf`.
12. Commit the migration and `tests/sql/rls-initplan.sql`; body: the equivalence summary line,
    the `after-a` numbers, "SQL test lists match".

**Done when:** `EQUIVALENCE PASS`, `rls-initplan.sql` passes on A, test lists match, committed.

## Task 4 — migration B: approval queue caller context (spec D5, M2) + `schema.sql`

Files: create `supabase/migrations/20261221120001_approval_queue_caller_ctx.sql`; patch `supabase/schema.sql`.
Prerequisites: Tasks 1–3 committed, `x_rlsperf` (pristine, no migration) exists.

1. Current body (`schema.sql`, `public.app_approval_queue`), for reference:
   ```sql
   select coalesce(jsonb_agg(public.app_request_approval_context(r.id) order by r.created_at),'[]')
     from public.leave_requests r where r.status=p_status and private.can_read_approval_request(auth.uid(),r.id)
       and (r.employee_id<>auth.uid() or private.is_admin(auth.uid()) or private.has_perm(auth.uid(),'leave_requests','read'));
   ```
   If the current `schema.sql` text differs from this, stop and report.
2. Migration B (no `begin`/`commit`; `create or replace` keeps the grants):
   ```sql
   create or replace function public.app_approval_queue(p_status public.leave_status default 'pending')
   returns jsonb language sql stable security definer set search_path = '' as $$
     with me as materialized (
       select auth.uid() as id,
              private.is_admin(auth.uid()) as admin,
              private.has_perm(auth.uid(), 'leave_requests', 'read') as hr
     )
     select coalesce(jsonb_agg(public.app_request_approval_context(r.id) order by r.created_at), '[]')
       from me, public.leave_requests r
      where r.status = p_status
        and private.can_read_approval_request(me.id, r.id)
        and (r.employee_id <> me.id or me.admin or me.hr);
   $$;
   ```
   `materialized` is required: a CTE referenced once is inlined on Postgres 15 and its STABLE calls
   would land back in the per-row filter.
3. **Equivalence gate (A + B together):**
   `scripts/rls-perf/equivalence.sh x_rlsperf supabase/migrations/20261221120000_rls_initplan_v2.sql supabase/migrations/20261221120001_approval_queue_caller_ctx.sql`
   → `EQUIVALENCE PASS`.
4. **Copy + schema dumps:** disk check; `create database x_rlsperf_ab template x_rlsperf`; dump before:
   ```bash
   docker exec bj-approvals-finance-db-1 pg_dump -U supabase_admin -d x_rlsperf_ab --schema-only --no-owner --schema=public --schema=private > "$TMPDIR/before.sql"
   ```
   apply A then B (`scripts/local-stack.sh psql x_rlsperf_ab -1 -f - < <file>` each; psql accepts `-1` only with `-c` / `-f`), dump after the same
   way, `diff -u before.sql after.sql > ab.patch`, `patch supabase/schema.sql < ab.patch`. Expected
   hunks only: the two new functions with their grants / comments, the changed policies, the
   `app_approval_queue` body. Drop any hunk that is ACL drift or a CHECK re-parenthesising; if a hunk
   does not apply, edit `schema.sql` by hand to match the after-dump text for that object.
   Then `git diff --stat supabase/schema.sql` and read the diff once.
5. Plan check: as the approver with the most pending rows
   (`select p.id from public.profiles p where p.active order by (select count(*) from public.leave_requests r
   where r.status = 'pending' and r.employee_id <> p.id and private.can_read_approval_request(p.id, r.id)) desc limit 1`,
   run as `supabase_admin`), `explain (analyze)` of `select public.app_approval_queue('pending')` on `x_rlsperf_ab` →
   record ms; target < 120 ms (spec §5.3; report, don't tune). Also
   `scripts/local-stack.sh psql x_rlsperf_ab < scripts/rls-perf/baseline.sql` → `.bj-deploy/rls-perf/after-ab.txt`.
6. Tests on `x_rlsperf_ab`, one file at a time: `tests/sql/rls-initplan.sql`, `approval-history.sql`,
   `approval-delegation.sql`, `sign-once.sql`; each result line must equal the `x_rlsperf_a` line
   from Task 3's `.bj-deploy/rls-perf/sqltests-x_rlsperf_a.txt` (`approval-delegation` fails on live
   data on both).
7. `npm run test:unit` (several unit tests read `schema.sql`, e.g. `permissions-catalog`, `travel-fields`) → green.
8. `scripts/local-stack.sh drop rlsperf_ab` and `scripts/local-stack.sh drop rlsperf`.
9. Commit migration B + `supabase/schema.sql`; body: equivalence line, queue ms, test lines match.

**Done when:** `EQUIVALENCE PASS` for A + B, `schema.sql` patched, tests match, both scratch DBs dropped, committed.

## Task 5 — app: one approval queue per request (spec D5, M3)

Files: create `lib/leave/pendingApprovalsCache.ts`, `tests/unit/pending-approvals-cache.test.ts`;
edit `app/[locale]/(app)/layout.tsx`, `app/[locale]/(app)/home/page.tsx`,
`app/[locale]/(app)/calendar/page.tsx`, `app/[locale]/(app)/manage/approvals/page.tsx`.

1. **Test first** `tests/unit/pending-approvals-cache.test.ts`:
   - `vi.mock('react', async (orig) => ({ ...(await orig<typeof import('react')>()), cache: memo }))`
     where `memo` models React's per-argument-list cache: `(f) => { const m = new Map(); return (...a) => { const k = JSON.stringify(a); if (!m.has(k)) m.set(k, f(...a)); return m.get(k); }; }`
     (so `()` and `(false)` are different keys, as in React). `vi.mock` is hoisted: define `memo` inside the
     factory (or via `vi.hoisted`), not at module top level. Pattern: `tests/unit/font-step-server.test.tsx` line 17.
   - `vi.mock('@/lib/actions/leave/approvals', () => ({ getPendingApprovals: vi.fn(async () => ({ ok: true, requests: [] })) }))`.
   - Cases: `getPendingApprovalsCached()` then `getPendingApprovalsCached(false)` → `getPendingApprovals`
     called once, with `false`; then `getPendingApprovalsCached(true)` → called a second time, with `true`.
   - Run `npm run test:unit -- tests/unit/pending-approvals-cache.test.ts` → fails (module missing).
2. `lib/leave/pendingApprovalsCache.ts` (no `'use server'`):
   ```ts
   import { cache } from 'react';
   import { getPendingApprovals } from '@/lib/actions/leave/approvals';

   /** One approval-queue read per server request, shared by the layout badge and the page (spec D5). */
   const cached = cache((includeReview: boolean) => getPendingApprovals(includeReview));
   export function getPendingApprovalsCached(includeReview = false) {
     return cached(includeReview);
   }
   ```
   The wrapper normalises the argument so `()` and `(false)` share one entry.
3. Switch the four read sites (import from `@/lib/leave/pendingApprovalsCache`, drop the old import
   where it becomes unused): `(app)/layout.tsx` line ~98 (`getPendingApprovals()` in the badge;
   still not awaited), `home/page.tsx` line ~130 (keep `timed('home.approvals', () => getPendingApprovalsCached())`),
   `calendar/page.tsx` line ~57, `manage/approvals/page.tsx` line ~43 (`getPendingApprovalsCached(canReview)`;
   a `canReview` holder still reads twice, by design). Leave `lib/actions/leave/approvals.ts:318`
   (inside a server action) on the uncached function.
4. `npm run test:unit -- tests/unit/pending-approvals-cache.test.ts tests/unit/approval-queue-order.test.ts`,
   `npx tsc --noEmit`, `npm run lint -- lib/leave/pendingApprovalsCache.ts 'app/[locale]/(app)/layout.tsx' 'app/[locale]/(app)/home/page.tsx' 'app/[locale]/(app)/calendar/page.tsx' 'app/[locale]/(app)/manage/approvals/page.tsx' tests/unit/pending-approvals-cache.test.ts`.

**Done when:** those pass, commit.

## Task 6 — PostgREST timing switches (spec D6, M0)

Files: edit `deploy/docker-compose.yml`, `tests/deploy/liara-config.test.sh`, `docs/DEPLOY-LIARA.md`.

1. **Test first:** in `tests/deploy/liara-config.test.sh`, inside the node block after the
   `GOTRUE_RATE_LIMIT_TOKEN_REFRESH` assert, add
   `assert.equal(c.services.rest.environment.PGRST_SERVER_TIMING_ENABLED, 'false');` and
   `assert.equal(c.services.rest.environment.PGRST_JWT_CACHE_MAX_LIFETIME, '0');`.
   Run `bash tests/deploy/liara-config.test.sh` (needs Docker) → fails.
2. `deploy/docker-compose.yml` › service `rest` › `environment`, after `PGRST_APP_SETTINGS_JWT_EXP`:
   ```yaml
         PGRST_SERVER_TIMING_ENABLED: ${PGRST_SERVER_TIMING_ENABLED:-false}
         PGRST_JWT_CACHE_MAX_LIFETIME: ${PGRST_JWT_CACHE_MAX_LIFETIME:-0}
   ```
   Both settings exist in PostgREST 12.2.3 (`postgrest --example` in the `rest` image lists
   `server-timing-enabled = false` and `jwt-cache-max-lifetime = 0`). `deploy/docker-compose.liara.yml`
   has no PGRST variables; nothing to mirror there.
3. `docs/DEPLOY-LIARA.md` › "Page timing": two lines — `PGRST_SERVER_TIMING_ENABLED=true` in the
   VM's `deploy/.env` adds a `Server-Timing` header (jwt / parse / plan / transaction / response
   phases) for measuring; default off; recreate `rest` after changing it. `PGRST_JWT_CACHE_MAX_LIFETIME=3600`
   caches JWT validation until each token's own `exp`; default 0 (off); turn on only after the
   `:3501` measurement shows the `jwt` phase costs more than a few ms.
4. `bash tests/deploy/liara-config.test.sh` → ok; then `npm run test:deploy` (Docker; not while a
   restore or build runs). No `.env` committed.

**Done when:** deploy tests green, commit.

## Task 7 — L: measure on `:3501`, then release

1. **L** `scripts/local-stack.sh use ../bj-db-read-speed`, then `scripts/local-stack.sh deploy rls-perf`
   (pre-dump, applies A + B to the `:3501` DB; going back to `main` afterwards needs that pre-dump
   restored). Set `PGRST_SERVER_TIMING_ENABLED=true` in `.bj-deploy/approvals-finance/.env` and
   recreate `rest` (a second `deploy`, or `docker compose … up -d rest` with the stack's env file).
2. **L** Signed-in timings: a token from `http://127.0.0.1:3501/auth/v1/token?grant_type=password`.
   Test-account passwords do not work on this live-data restore (CLAUDE.md): the owner signs in, or
   use a throwaway GoTrue user (role/aud `authenticated`, CLAUDE.md) given an employee role and a
   manager. Then 20× `curl -s -D - -o /dev/null` of `/rest/v1/profiles?select=id&manager_id=eq.<me>`
   with `Authorization: Bearer …` → `Server-Timing` phases. If `jwt` > 5 ms p50, retry with
   `PGRST_JWT_CACHE_MAX_LIFETIME=3600` and record both. Compare `transaction` with the app-side
   `caps.reports` time in `docker logs … | grep ' perf '` to size C5. Delete the throwaway user after.
3. **L** Owner tests `:3501` (Home, Calendar, Approvals, Employees, a manager and an HR login).
4. **L** `/wrap-up`: docs (CHANGELOG, TASKS, MEMORY: "caller-only RLS calls must be wrapped in
   `( SELECT … )`; helpers used in policies need `grant execute … to authenticated`" + CLAUDE.md
   one-liner; `docs/PERMISSIONS.md` one line on the InitPlan rule and the two new helpers),
   `npm run build` in the worktree, PR, `pr-reviewer`, merge on the owner's word.
5. **L** After the Liara deploy, with the owner's OK: `select extensions.pg_stat_statements_reset()`
   (read-only otherwise); after 2 working days re-read top statements, the `perf` log and Umami
   (spec §5.4). `home.approvals` will read near 0 once the layout shares the queue: judge by
   `app-layout` and `home-page-data`. If the JWT cache helped on `:3501`, propose turning it on in Liara's env.

## Not in this plan
- Home CLS from `GreySignatureCard` (separate Small fix, can ship first).
- `app_approval_history_v2`, `team_leave_calendar` rewrites (only if §5.4 still shows them).
- `leave_request_approvals_select` / `replacement_signoffs_select` fast paths (need the request's
  company on the row or a helper; revisit with numbers).

## Open questions for the lead — resolved 2026-12-21 (lead)
1. Spec M1b grants → spec fixed: `grant execute … to authenticated`.
2. Spec D4 own arm → spec fixed: caller-company check added.
3. `approval_request_policy_select` HR arm → accepted as an invariant (spec D4 says so); the Task 2
   gate checks it on live data. If the gate shows a difference, drop the D4 arm for this table.
4. `alter policy` instead of drop + create → accepted; spec M1a updated.
5. Spec M2 / M3 updated to match Tasks 4–5 (materialized or scalar sub-selects; `cache` wrapper).
6. Policy list: spec Appendix A now matches Task 3 (44 + `home_dismissed_requests_own_read`).
