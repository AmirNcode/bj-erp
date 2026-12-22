# Faster signed-in reads: access rules evaluated once, approval queue read once

**Status:** deployed 2026-12-22 (PR #58, `79c7eb0`), owner-tested on `:3501` (D6 measured: JWT cost 0.1 ms, so its two Compose
switches were removed again) · **Tier:** Large
(RLS on every HR table → one tier up from Medium) · **Plan:** `docs/plans/2026-12-21-db-read-speed.md`
**Requirement:** NFR-6 (performance). No FR changes, no visible change for anyone.

## 1. Problem (measured 2026-12-21, read-only)

Umami, p75 over 12-19..21 (n 464 hard loads): TTFB 1.92 s, FCP 2.56 s, LCP 3.29 s. Targets
1.0 / 1.8 / 2.5. `/home` is ~70 % of loads; light signed-in pages (`/print/request/[id]`,
`/manage/approvals`) get their first byte in 0.36–0.6 s p50, Home in 1.3–1.7 s.

Live app `perf` log (12-18 → 12-21, 32.5k lines), ms p50/p75/p95:

| Label | p50 | p75 | p95 |
|---|---|---|---|
| `app-layout` (every page) | 372 | 613 | 1184 |
| `app-layout.capabilities` (4 parallel reads) | 288 | 523 | 1075 |
| one-row reads (`app-layout.profile`, `font-step`) | ~115 | ~355 | ~615 |
| `home-page-data` | 513 | 1136 | 2767 |
| `home.approvals` | 819 | 1415 | 2446 |
| `home.pulse` | 581 | 1155 | 2605 |

Live `pg_stat_statements` (cumulative since 2026-10-01):

| Statement | Calls | Mean ms | Total |
|---|---|---|---|
| `app_approval_queue('pending')` | 43,924 | 282 | 3.4 h |
| `profiles where active` + exact count | 9,208 | 656 | 1.7 h |
| `profiles` ⨝ `employee_personal_info` | 4,264 | 1,300 | 1.5 h |
| `app_approval_history_v2` | 6,012 | 805 | 1.3 h |
| `team_leave_calendar` | 16,909 | 194 | 0.9 h |
| `profiles` by company + active | 2,911 | 699 | 0.6 h |
| `profiles where manager_id = me` count (`caps.reports`) | 33,314 | 24 | — |
| `private.view_as_pre_request()` | 701,606 | 0.4 | — |

Anonymous one-row read from inside the app container: 7–10 ms via `gateway:8080`, 3–4 ms direct.

## 1b. Prototype on the live restore (2026-12-21, scratch `x_rlsperf`, rolled back)

Medians of 3, ms, one statement at a time (`scripts/rls-perf/baseline.sql` callers):

| Statement | admin | HR | manager | employee |
|---|---|---|---|---|
| `leave_requests` count, before → after D4 | 261 → 0.3 | 286 → 0.3 | 281 → 281 | 302 → 300 |
| `leave_ledger` count, before → after D2 + D9 | 276 → 0.3 | 308 → 0.3 | 273 → 114 | 338 → 145 |
| `team_leave_calendar` count, before → after D10 | 176 → 0.7 | 66 → 0.5 | 65 → 0.5 | 177 → 45 |
| `profiles where active` count, before → after D2 | 25 → 0.2 | 30 → 0.2 | 27 → 11 | 31 → 12 |
| own rows (`where employee_id = me`) | < 1 both | < 1 both | < 1 both | < 1 both |

Concurrency (same HR `leave_ledger` count, 2-CPU Docker VM): alone 333 ms; 10 at once 1.5–1.7 s
each; 20 at once 3.0–3.5 s each. The reads are CPU-bound, so on the 1-vCPU Liara VM, where a Home
load sends ~20 reads at once, every CPU millisecond per query is multiplied. That explains why
live `pg_stat_statements` means (§1) are 10–20× the single-statement times here, and why cutting
per-row work is the lever. Manager / employee unfiltered counts stay slow after D4 (the per-row
`can_read_approval_request` still runs for other people's rows); the app's own reads filter by
`employee_id` and are already fast.

## 2. Causes

**C1 — caller-only checks run per row.** 44 `authenticated` policies (Appendix A) call `private.is_active`,
`is_admin`, `has_perm`, `reads_people`, `reads_balances` with only the caller's id (and literals),
e.g. `private.is_active(( SELECT auth.uid() AS uid))`. Only `auth.uid()` is an InitPlan; the
function call is not. These are `SECURITY DEFINER` SQL functions, which Postgres never inlines, so
each one runs once **per candidate row**. `reads_people` → `has_perm` → `is_active` + `perm_level`
(reads `user_roles`, `role_permissions`, `permission_allows`) = ~5 sub-queries per row.

**C2 — row checks redo caller work.** `profiles_select` also calls `same_team(me, id)` and
`is_direct_manager_of(me, id)` per row. Each re-runs `is_active(me)` (and `is_test_account(me)`)
and re-reads the caller's own `profiles` row, although the target row's columns
(`company_id`, `department_id`, `manager_id`) are already at hand.

**C3 — `leave_requests` reads go through the heaviest check for everyone.** `leave_requests_select`,
`leave_request_approvals_select`, `approval_request_policy_select`
call `app_can_read_approval_request(id)` → `private.can_read_approval_request(me, id)` per row,
which re-reads the request, joins the caller's profile, and may loop over `approval_steps`
(`can_approve_step`) — even for HR, whose answer is decided by one caller-level permission.

**C4 — the approval queue is read twice per page and in full for a count.** `(app)/layout.tsx`
calls `getPendingApprovals()` for the nav badge (only `.length` is used); Home, Calendar and
Manage › Approvals call it again on the same request. `app_approval_queue` also calls
`is_admin(auth.uid())` / `has_perm(auth.uid(), …)` per pending row.

**C5 — ~100 ms per signed-in call outside Postgres (not yet explained).** `caps.reports` costs
24 ms in Postgres but 153 ms p50 in the app; `caps.rpc` 34 ms vs 134 ms. Anonymous calls don't
show it. Candidates: PostgREST JWT validation per request (cache off by default), Node-side work
per call, PostgREST pool waits. Needs measuring before any fix (§4, M0).

## 3. Decisions

| # | Decision |
|---|---|
| D1 | **Visibility must not change for anyone.** Every rewrite is proven by a before/after row-set comparison for every active user on a live-data restore (§5), not only by the SQL tests. |
| D2 | **C1 fix = wrap, don't rewrite.** Every caller-only call in a policy becomes `( SELECT private.f(( SELECT auth.uid() AS uid) [, literals]) )`. Same function, same arguments, now an InitPlan run once per statement. Applies to the 45 policies listed in Appendix A (fixed list: the 44 of C1 plus `home_dismissed_requests_own_read`, which only has a bare `auth.uid()`), including INSERT/UPDATE/DELETE ones (same pattern, cheap win, one rule to remember). |
| D3 | **C2 fix = inline the two row helpers in `profiles_select` only** (`user_roles` rows lack the target columns; there D2 applies). Use the target row's own columns plus caller-level InitPlans for the caller's company / department / test flag. Exact logical equivalent of `same_team` / `is_direct_manager_of` (written out in §4, M1b). The helper functions stay as they are (other callers use them). |
| D4 | **C3 fix = caller-level fast path in front of the per-row check,** only where the row carries the columns. `leave_requests_select`: `( ( SELECT private.is_active(me) ) AND employee_id = me AND company_id = ( SELECT private.caller_company_id(me) ) ) OR ( ( SELECT private.has_perm(me,'leave_requests','read') ) AND company_id = ( SELECT private.caller_company_id(me) ) ) OR public.app_can_read_approval_request(id)`. `approval_request_policy_select` (has `company_id`, no `employee_id`): the HR arm only, relying on the invariant `approval_request_policy.company_id` = its request's `company_id` (its only insert copies `r.company_id`; the equivalence gate checks it on live data). `can_read_approval_request` already grants exactly these cases (`has_perm` already includes `is_active(me)`), so the result is identical; the fast arms answer first. `leave_request_approvals_select` carries only `request_id`: unchanged in this round (`replacement_signoffs_select` does not call the check; it is in Appendix A). |
| D5 | **C4 fix:** in the app, one `getPendingApprovals` result per server request, shared by the layout badge and the page (React `cache`, in a module without `'use server'`). In `app_approval_queue` hoist the caller-level `is_admin` / `has_perm` into scalar `( SELECT … )` InitPlans (migration, same output). A separate count-only RPC is **not** added now; revisit if the queue stays slow after D2–D4. |
| D6 | **C5: measure first.** Turn on `PGRST_SERVER_TIMING_ENABLED` on the `:3501` stack (and, with the owner's OK, on Liara: it is reloadable and adds only a timing header). If the `jwt` phase is more than a few ms, set `PGRST_JWT_CACHE_MAX_LIFETIME=3600` (validation result cached until the token's own `exp`; no change to who may do what). Anything else found goes to a follow-up, not this change. |
| D7 | **No function signature changes, no new permission keys, no new tables;** only two new `private` read helpers (M1b). Migrations: one for policies (D2–D4), one for `app_approval_queue` (D5). Both forward-only and compatible with the running old app (policies and a same-signature function body only). |
| D9 | **InitPlan arms first.** Where a policy's OR list mixes caller-level arms with per-row helpers, the wrapped caller-level arm goes **first** (e.g. `leave_ledger_select`: `( SELECT reads_balances(me) ) OR employee_id = me OR is_direct_manager_of(…) OR …`). Postgres keeps OR order, so admin / HR stop paying the per-row helpers. Same truth value. |
| D10 | **`team_leave_calendar` view in scope** (migration A): `create or replace view` with the same columns and joins; in both UNION arms `private.is_active(auth.uid())` and `private.reads_calendar(auth.uid())` become `( SELECT … )` InitPlans, the `reads_calendar` arm moves first (D9), bare `auth.uid()` → `( SELECT auth.uid() AS uid)`. The view's grants and options must survive (`create or replace` keeps them; check `reloptions`). |
| D8 | **Out of scope:** Home layout shift from `GreySignatureCard` (separate Small fix); `app_approval_history_v2` body (benefits from D2–D4 via its inner reads; rewrite only if §5 numbers still show it on top); Sales / ERP (function-only, no RLS reads). |

## 4. Design

### M0 — measurement switch (compose, no app change)
`deploy/docker-compose.yml` › `rest`: `PGRST_SERVER_TIMING_ENABLED: ${PGRST_SERVER_TIMING_ENABLED:-false}`
and `PGRST_JWT_CACHE_MAX_LIFETIME: ${PGRST_JWT_CACHE_MAX_LIFETIME:-0}`. Defaults keep today's
behaviour; `deploy/.env` on a stack turns them on. `lib/perf/timing.ts` is not changed: the
header is read by hand with curl / a script during measurement.

### M1 — migration `…_rls_initplan_v2.sql` (policies)
- **M1a (D2):** `alter policy … using (…) [with check (…)]` for each policy in Appendix A (not drop + create: keeps `COMMENT ON POLICY` and leaves no moment without a policy), predicate
  copied from `supabase/schema.sql` with only the caller-only calls wrapped. Four of them use bare
  `auth.uid()` (marked in Appendix A): there every bare `auth.uid()` also becomes
  `( SELECT auth.uid() AS uid)`. A header comment lists
  the 44 by table. Policy names, commands, roles unchanged.
- **M1b (D3)** — `profiles_select` becomes (`me` = `( SELECT auth.uid() AS uid)`):
  ```sql
  id = me
  or ( ( SELECT private.is_active(me) )
       and ( ( SELECT private.reads_people(me) )
             or ( department_id is not null
                  and company_id    = ( SELECT private.caller_company_id(me) )
                  and department_id = ( SELECT private.caller_department_id(me) )
                  and not ( SELECT private.is_test_account(me) ) )
             or ( manager_id = me
                  and company_id = ( SELECT private.caller_company_id(me) ) ) ) )
  ```
  The caller's own company / department must come from `SECURITY DEFINER` helpers: a plain
  sub-select on `profiles` inside a `profiles` policy re-enters the policy (infinite recursion).
  New `private.caller_company_id(uid)` / `private.caller_department_id(uid)` (SQL, STABLE,
  SECURITY DEFINER, `search_path ''`, one-row read by primary key). **`grant execute … to
  authenticated`**, like `is_active` / `has_perm`: Postgres checks EXECUTE on a policy's function
  calls as the querying role, so without the grant every profile read fails. If a helper of that shape already exists
  (none found 2026-12-21), reuse it after checking its
  body returns exactly `profiles.company_id` with no `active` filter (the existing
  `private.caller_company()` filters `active` and reads `auth.uid()` itself, so it is not reused). `user_roles_select` gets
  the same treatment for its `is_direct_manager_of(me, user_id)` arm: it needs the target's
  `manager_id` / `company_id`, which live on `profiles`, so that arm keeps the function and only
  the caller-only calls are wrapped (D2). Equivalence argument for `profiles_select`:
  `same_team(me,id)` = `is_active(me) ∧ ¬test(me) ∧ me.dept ≠ null ∧ row.company = me.company ∧
  row.dept = me.dept`; `is_direct_manager_of(me,id)` = `is_active(me) ∧ row.company = me.company ∧
  row.manager_id = me`. `is_active(me)` is already required by the outer AND.
- **M1c (D4)** — `leave_requests_select` and `approval_request_policy_select` get the fast arms of
  D4 in front of the existing call; `leave_request_approvals_select` is not touched.

### M2 — migration `…_approval_queue_caller_ctx.sql`
`create or replace function public.app_approval_queue(p_status …)` — same signature, same
`STABLE SECURITY DEFINER`, same output; the caller-level `is_admin(auth.uid())` /
`has_perm(auth.uid(),'leave_requests','read')` become scalar sub-selects `( SELECT … )` (InitPlans).
Either scalar sub-selects or `with me as materialized (…)`; never a plain CTE, which Postgres
inlines so the calls go back to per row. Expected gain is small (`is_admin` only runs on the
caller's own rows; the cost is in `can_read_approval_request`); keep it because it is cheap. `can_read_approval_request(me.id, r.id)` stays per row.

### M3 — app: one approval queue per request
New `lib/leave/pendingApprovalsCache.ts` (no `'use server'`): an inner `cache((includeReview:
boolean) => getPendingApprovals(includeReview))` behind a wrapper that defaults the argument to
`false` (React `cache` keys on the arguments passed, so `f()` and `f(false)` would not share).
Manage › Approvals for `canReview` holders still reads twice (layout `false`, page `true`); accepted. `(app)/layout.tsx`,
`home/page.tsx`, `calendar/page.tsx`, `manage/approvals/page.tsx` call the cached one. The badge
still streams (not awaited). Server actions that must re-read after a write keep calling
`getPendingApprovals` directly.

## 5. Proof and acceptance

1. **Equivalence (gate, before any commit of M1/M2):** on a scratch DB restored from the newest
   `~/Backups/bj-erp/daily-*.dump`, one script per migration: for every active profile (and one
   deactivated, one `test-` account, the admin), set `request.jwt.claims` and record
   `select id` (or the primary key) from each of the 44 policies' tables and the
   `team_leave_calendar` view, plus `app_approval_queue('pending')` output, **before**; apply the
   migration in the same transaction; record **after**; any difference fails; roll back. Same
   for write policies: per user, the `USING` and `WITH CHECK` predicate texts evaluated row by row
   as `supabase_admin` with the user's claims set (predicate equality, independent of other
   tables' RLS), before = after. Execute grants on the helpers are checked separately by a new
   `tests/sql/rls-initplan.sql` (every caller-only call wrapped, helper grants, comments kept).
2. **SQL tests:** all `tests/sql/*` that pass on the same restore without the migrations still
   pass with them (eleven fail on live data before any migration — compare, CLAUDE.md).
3. **Speed (scratch DB, `scripts/rls-perf/baseline.sql`, single statement):** for admin and HR,
   `leave_requests`, `leave_ledger`, `team_leave_calendar` and `profiles where active` counts
   < 5 ms each (from 65–310 ms, §1b); for manager / employee, `leave_ledger` and
   `team_leave_calendar` counts at least 50 % lower than before; `app_approval_queue('pending')`
   not slower than before.
4. **Live, after deploy (owner OK for each step):** `pg_stat_statements_reset()` right after the
   deploy, then after 2 working days: top-10 means re-read; `perf` log p50 of `app-layout` and
   `home-page-data` at least 30 % lower than §1; Umami `/home` p75 TTFB ≤ 1.6 s.
5. **Unit / lint / build / `npm run test:deploy`** green; `schema.sql` patched by diffing schema
   dumps (CLAUDE.md: anon/ACL drift).

## 6. Risks

- **A wrong inline in M1b leaks or hides people.** Mitigated by §5.1 over every real user; M1b
  can ship separately from M1a if review prefers.
- **InitPlan vs per-row in write policies:** a statement that changes the caller's own roles or
  `active` while a policy reads them. STABLE functions already see the statement's start snapshot,
  so the answer is the same; §5.1 write-policy check covers it.
- **View as:** `auth.uid()` is swapped by the pre-request hook before the statement, so InitPlans
  see the viewed person (same as today). The scratch DB has no hook, so the plan adds one manual
  check on `:3501`: the admin views a manager and sees the same Home / Employees as that manager.
- **JWT cache (D6):** only validation is cached, bounded by the token's `exp`; GoTrue session
  revocation already doesn't affect an unexpired access token today.

## Appendix A — policies rewritten by D2 (from `schema.sql`, 2026-12-21)

44 `authenticated` policies with a caller-only `private.*` call not yet wrapped. `bare` = also
uses bare `auth.uid()`. `profiles_select` also gets D3; `leave_requests_select` and
`approval_request_policy_select` get D4 (no caller-only call today, so not in this list).

| Table | Policies |
|---|---|
| absence_watchers | `absence_watchers_select`, `_insert`, `_update`, `_delete` |
| approval_delegations | `approval_delegations_select` (bare) |
| approval_executive_settings | `approval_executive_settings_select` (bare) |
| approval_steps | `approval_steps_select`, `_insert_config`, `_update_config`, `_delete_config` |
| audit_log | `audit_log_select_admin` |
| companies | `companies_select_authenticated` |
| departments | `departments_select_authenticated`, `_insert_editor`, `_update_editor`, `_delete_admin` |
| employee_leave_policies | `employee_leave_policies_select` |
| employee_personal_info | `employee_personal_info_select`, `_update` |
| holidays | `holidays_select`, `_insert_editor`, `_update_editor`, `_delete_editor` |
| jalali_months | `jalali_months_select` |
| leave_allocations | `leave_allocations_select` |
| leave_ledger | `leave_ledger_select` |
| leave_request_replacement_signoffs | `replacement_signoffs_select` (bare) |
| leave_types | `leave_types_select`, `_insert_admin`, `_update_admin`, `_delete_admin` |
| leave_unpaid_conversions | `leave_unpaid_conversions_select` |
| profiles | `profiles_select`, `profiles_update` |
| roles | `roles_select` |
| separation_units | `separation_units_select` |
| sms_outbox | `sms_outbox_select_admin` |
| special_leave_grants | `special_leave_grants_select` |
| user_roles | `user_roles_select` |
| user_signatures | `user_signatures_owner` (command ALL, `using` + `with check`) |
| work_settings | `work_settings_select`, `_insert_editor`, `_update_editor`, `_delete_admin` |

Plus a 45th, `home_dismissed_requests_own_read` (bare `auth.uid()` only → `( SELECT auth.uid() AS uid)`).
