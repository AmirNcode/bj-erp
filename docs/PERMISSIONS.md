# PERMISSIONS & VISIBILITY

Source of truth for access control. Enforced by **Postgres Row-Level Security (RLS)** — the UI
only mirrors it. Every table holding employee data has policies.

**Unreleased local branch (2026-10-19):** delegation amendments below describe
`codex/approval-delegation` (single migration `20261018011333`, applied only to the isolated synthetic
test database). They do not claim production release.

## Roles

| Role | Meaning |
|---|---|
| **admin** | The owner. Full read/write across the company. Override on any decision. |
| **manager** | Leads a team. Reads company-wide time-off; edits/approves **direct reports** only. |
| **employee** | Standard worker. Self-service + own-team visibility. |
| **security** | Security department staff. **Read-only** visibility into **everyone's** calendar. Since FR-75 (2026-11-02) the approved-absences tile/board is per person (absence watchers), not part of the role. Since FR-76 (2026-11-03) **Security without Employee** (a subcontractor) sends no requests and earns no leave: no Request tab, no My Recent Requests / My Balances on Home, and the database refuses (trigger `leave_requests_requester_has_time_off`, `private.is_security_only`; also the final approval of a request filed before Employee was removed, and errand extensions) and posts 0-minute accruals (no backfill if Employee is added later). The app reads the roles live for this (`getCachedTimeOff`), not from the token claim. Security + Employee keeps both. **Never an approver**: since 2026-10-12 a `security` approval step can only exist inactive. |
| **finance** | Finance (امور مالی). Signs the last step of a clearance form and reads every clearance form, including the leaver's remaining leave. Since FR-62 (2026-10-12) also reads every fully approved request with its per diem, through `finance_approved_requests()` only; since 2026-10-20 (owner review of FR-70) also pending requests, through `finance_requests()`; since 2026-11-02 work errands only (hourly and daily), never leave. *(FR-54; added 2026-10-07.)* |
| **hr** | HR staff (منابع انسانی). Reads company-wide. Adds employees to any department, but only ever as plain employees. Co-signs every request alongside the manager, and owns the reports screen. *(FR-35; added 2026-08-18.)* Since FR-51 (2026-10-07) also edits employees (not admins, not themselves), toggles the `manager` role, and creates/renames departments. Since FR-53 reads everyone's personal information and corrects it (not an admin's), with CSV export/import. |
| **test-emp** (FR-95) | Fixed built-in test role for outside reviewers (no permission rows; Settings › Roles cannot edit it). `private.is_test_account(uid)` = holds any role whose `app_role` starts with `test-`, and it wins over every other role: `get_org_chart()` returns only the caller's active-manager chain, self and direct reports; `private.same_team` is false (calendar view, `profiles_select`); `get_my_team_directory()` returns only their manager; `get_replacement_candidates()` returns nobody to them and never offers them; `leave_requests_requester_has_time_off` / `errand_extension_requester_has_time_off` refuse every insert (`test accounts cannot send requests`); `private.replacement_not_test_account` (triggers on `leave_requests` and `leave_request_replacement_signoffs`) refuses a test account as replacement on any write path. The app reads roles live (`getCachedTestAccount`): request pages show a notice and disable Submit, the org chart disables "Top of the organization". |
| **Custom roles** (FR-55) | Created by the admin in Settings › Roles: an English name and a level per catalog item (Allowed / Read only / Not allowed). Assignable like any role; see *Configurable roles (FR-55)* below. Not approval-step roles (`approval_steps.role` stays on the `app_role` enum). |

**Exactly one admin** (FR-55 D1): the partial unique index `user_roles_one_admin` allows one
`user_roles` row with `role = 'admin'`. No role-assignment path adds or removes it (not
`app_set_user_role_ids`, `app_set_user_roles`, `app_create_employee` or bulk import); only
`app_transfer_admin` moves it, on the admin's own password. `security`, `hr` and `finance` are
editable presets (FR-55 D9); `admin`, `manager` and `employee` are fixed. Since FR-55 the grants
in the rows above are the presets' *default* permissions, not hard-coded roles.

A user may hold multiple roles (`user_roles` table). Highest applicable permission wins. An
inactive profile retains only read access to its own profile shell so the login flow can explain
the disabled state; it has no business-data access and cannot use employee-facing RPCs.

## Usage statistics (Umami, 2026-12-10)

Outside RLS on purpose: bj sends page views, session replays and heatmaps to the owner's
self-hosted Umami (`stats.datafort.ca`). Replays hold **page text as each person saw it** (mask
level "moderate", owner + CEO decision 2026-12-10), so anyone signed in to Umami sees screens of
data they might not see in bj. Umami access: the owner (admin) and the CEO only. Typed input is
masked; generated passwords are `rr-block`ed; sessions carry the personnel number, never the name;
View as sends nothing. Code: `lib/stats/tracker.ts`; plan `docs/plans/2026-12-10-umami-analytics.md`.

## Password recovery

Active non-admin users can recover through their registered SMS mobile. HR can correct the number through existing personal-information permissions. The administrator can enable **Reset employee passwords** (`reset_employee_password`) on a custom role such as HR Head. It authorizes individual resets for other active, same-company non-admin employees, including HR. No preset receives the permission. Bulk reset and manual sign-out stay admin-only.

## Visibility matrix (time-off)

| Viewer | Whose time-off can they SEE | Whom can they EDIT / APPROVE |
|---|---|---|
| Employee | Own + **own team** | Self (limited profile fields) |
| Manager | **Everyone** (company-wide, read) | **Direct reports** (edit profile + approve leave) |
| Security | **Everyone** (read-only) | — |
| HR | **Everyone** (company-wide, read) | Creates employees (any department, `employee` role only); co-signs requests as a required approval step |
| Admin | Everyone | Everyone (+ override approvals) |
| Named approver / valid approval delegate (unreleased) | Authorized request and necessary approval-context names only | Their exact eligible steps; no personnel-edit or broad company-read grant |

Since FR-55 the Security and HR rows are the presets' defaults: company-wide read is the
`people`, `leave_balances`, `calendar` and `leave_requests` read items, and an admin can give any
of them to a custom role. Manager keeps its hard-wired company-wide read.

## SQL helpers

```sql
is_active(uid uuid) returns bool              -- active profile exists
has_role(uid uuid, r app_role) returns bool   -- active AND EXISTS in user_roles
is_admin(uid)        := has_role(uid,'admin')
is_manager_of(uid, target) := has_role(uid,'manager')
                              AND same-company target.manager_id = uid
same_team(uid, target)     := (SELECT department_id FROM profiles WHERE id=uid)
                              = (SELECT department_id FROM profiles WHERE id=target)
can_read_all(uid)    := is_admin(uid) OR has_role(uid,'manager')
                        OR has_role(uid,'security') OR has_role(uid,'hr')
                        -- FR-55: no policy calls it any more; kept for the deploy window
perm_level(uid, key)     -- 0 none | 1 read | 2 edit: max over all the user's roles, active or not;
                         -- the admin gets the highest level the key allows
has_perm(uid, key, level default 'edit')
                         -- is_active(uid) AND perm_level(uid, key) >= level; an unknown level is false
reads_people(uid)        := has_role(uid,'manager') OR has_perm(uid,'people','read')
reads_balances(uid)      := has_role(uid,'manager') OR has_perm(uid,'leave_balances','read')
reads_calendar(uid)      := has_role(uid,'manager') OR has_perm(uid,'calendar','read')
can_act_on(caller, target) -- D4 subset rule: same company, not the caller, target holds no admin
                         -- row, no catalog level above the caller's, plus the manager / department-
                         -- manager / hr-or-approver / hr-finance-or-clearance-signer clauses
role_within(role_id, uid) -- D5: may uid give or remove this role? (see below)
caller_company()         -- company of the active caller; scopes config writes and role RPCs
has_permission(uid, key) -- LEGACY ALIAS, kept for the deploy window (old app, old call sites):
                         -- every key answers from the catalog; any other key is false
                         --   employees.edit      = people edit
                         --   departments.edit    = departments edit
                         --   accruals.run        = leave_accrual edit
                         --   roles.manager       = role_manager edit
                         --   personal_info.view  = personal_info read
                         --   personal_info.edit  = personal_info edit
                         --   personal_info.edit_own = personal_info_own edit
                         --   special_leave.grant = special_leave edit
                         --   separations.manage  = clearance edit
                         --   separations.view    = clearance read
                         --   settings.edit       = work_settings edit AND holidays edit
                         --   absences.view       = absences read
                         --   finance.view        = finance read
```
**New grants go through `has_perm` plus `can_act_on` (FR-55)**, never a role literal. Remove the
legacy keys and the old `app_set_user_roles(uuid, app_role[])` after the FR-55 release is live
(`docs/TASKS.md`). The paragraphs below describe the pre-FR-55 helper (`can_read_all`); the
per-table sections state what each policy checks today.
Widening `can_read_all` is the **entire** grant that gives `hr` company-wide read (migration
`20260818130002`). Every read path HR needs — `profiles`, `user_roles`, `leave_ledger`,
`leave_allocations`, `employee_leave_policies`, and the `team_leave_calendar` view — already routes
through it, so no policy was created or edited. `has_role` requires an **active** profile, so a
deactivated HR account loses all of it immediately; that migration asserts this rather than assuming
it. `leave_requests`' full base-row SELECT names its roles explicitly rather than using this helper,
and `hr` was added to it separately by `20260818140001` (FR-38) — so the two can be reasoned about,
and revoked, independently.
Helpers are `SECURITY DEFINER` functions (with `SET search_path = ''`) to avoid recursive RLS on
`profiles`/`user_roles`. They live in a **`private` schema** that PostgREST does **not** expose, so
they are not callable via `/rest/v1/rpc/*` by `anon`/`authenticated` (closes an info-disclosure
surface); `EXECUTE` is granted to `authenticated` only. Policies reference them as `private.<fn>`.

**Caller-only checks run once per query (2026-12-21, `20261221120000`).** In a policy, a call that
depends only on the caller is written `( SELECT private.has_perm(( SELECT auth.uid()), …) )`, and in an
`OR` list it comes before the per-row helpers. Postgres then evaluates it once instead of once per row.
`private.caller_company_id(uid)` and `private.caller_department_id(uid)` give a profile's company and
department for the same use. They do not check `active`: pair them with `is_active` or `has_perm`. A helper used in a policy needs `grant execute … to authenticated`,
or every read of that table fails. After changing a policy, prove that nobody sees more or less with
`scripts/rls-perf/equivalence.sh` on a scratch `x_*` database.

## Policy intent per table

### `profiles`
- **SELECT**: self · active caller + (`same_team` · `reads_people`: `manager` or `people` read,
  FR-55). The self-only inactive row is deliberate: it lets the app detect the disabled account and
  clear its Auth session.
- **UPDATE** (row level, FR-55): `is_admin` (all fields) · `people` edit (editor subset, FR-51) ·
  `is_manager_of(target)` (managed subset) · self (own limited subset: language preference,
  password handled by Auth, contact fields).
  **Column scope is enforced in the DB** by the `profiles_enforce_update_scope` BEFORE-UPDATE
  trigger (migration 0007, rewritten by `20261007130001`) — RLS is row-level only, so without the
  trigger a manager could PATCH any column of a report via the anon key. Branches, first match wins:
  admin → anything; self → `language_pref`/`font_step` (own text size 0..4)/compatibility-only `calendar_pref`
  (database-constrained to `jalali`), plus `full_name`/`first_name`/`last_name` only for a `people`
  edit holder (FR-83: nobody else renames themselves); editor on a same-company target that holds
  **no** `admin` role row (even a deactivated admin) → `full_name`/`first_name`/`last_name`/
  `hire_date`/`department_id`/`manager_id`/`job_title`/`active`; never `font_step`; manager-of-row → `full_name`/`hire_date`. `employee_code`/`personnel_no`/
  `company_id` are admin-only. **FR-55:** the editor branch is `people` edit **and**
  `can_act_on(caller, target)` (D4: same company, no admin row, nothing above the caller's levels,
  plus the relationship and identity clauses). The `passwords` branch FR-55 added is gone since
  `20261013200007`: delegated resets now use the separate recovery permission above. (Before FR-51 the trigger never compared `job_title` or
  `personnel_no`, so a self or manager update could change them.) `must_change_password` (FR-50) is
  set by authorized reset routines. In addition, `app_set_initial_password` / `app_change_my_password` clear the
  caller's own flag; they mark the transaction with `bj.password_flag_write`, a setting PostgREST
  clients cannot set. Deactivating the last active admin is
  rejected by a database trigger, and `manager_id = id` is prohibited by a table constraint.
- **INSERT**: no direct client path. Admin/manager creation must use `app_create_employee`, keeping
  Auth, profile, roles, allocations, and audit in one transaction.

### `user_roles`
- **SELECT**: self · `reads_people` (FR-55).
- **INSERT/UPDATE/DELETE**: no direct client path. Roles are replaced atomically through
  `app_set_user_role_ids(user, role_ids uuid[])` (FR-55; the old `app_set_user_roles(user,
  app_role[])` delegates to it for the deploy window), which audits the change. See *Privileged
  admin RPCs*. A BEFORE trigger (`user_roles_sync`) fills `role` (the enum, NULL for custom roles)
  from `roles.system_key` and refuses a role of another company.
- **Teammate role labels** are surfaced read-only through the `get_my_team_directory()` SECURITY
  DEFINER fn (scoped to the caller's manager + same-department active colleagues) so the Home
  **My Team** card can show role/title context without granting employees broad `user_roles` read
  access. Granted to `authenticated`, revoked from `anon`.

### `departments`, `work_settings`, `holidays`, `leave_types`
- **SELECT**: any active authenticated company member.
- **WRITE** (FR-55): `departments` INSERT/UPDATE need `departments` edit in the caller's company
  (`departments_insert_editor` / `departments_update_editor`; DELETE stays
  `departments_delete_admin`). `holidays` INSERT/UPDATE/DELETE need `holidays` edit and
  `work_settings` INSERT/UPDATE need `work_settings` edit, both on the caller's own company
  (`*_editor` policies); `work_settings` DELETE is admin in the caller's company
  (`work_settings_delete_admin`). `work_settings_enforce_scope` keeps `hours_per_day` admin-only and
  lets only `approval_steps` edit (or the admin) change `approval_order_enforced`, the latter
  through `app_set_approval_order_enforced`. `leave_types` stay admin-only. The pre-FR-55 text
  follows: `is_admin` only — except `departments` INSERT/UPDATE, which admit
  `has_permission(departments.edit)` since FR-51. The
  `departments_enforce_update_scope` trigger lets a non-admin change only `name_fa`, `name_en` and
  `manager_id`; `code` (the bulk-import key), `kind` and `company_id` stay admin-only. **FR-55 D7:**
  a non-admin may never set themselves as a department's manager (insert or update). Since
  `20261007130002`: a non-admin may **not** change the manager of the department they belong to
  (that person signs the department-manager step on the caller's own requests, and hr can grant the
  manager role); a department manager must be a same-company profile (checked on insert and update,
  admins included); both editor policies require `company_id` = the caller's company. The FR-24 admin editor (`/settings`, admin-only since 2026-10-05) writes `work_settings` /
  `holidays` **directly** through these policies — no SECURITY DEFINER RPC needed (config tables,
  unlike transactional `leave_*`, are admin-writable by design). Same for departments: the
  admin-only *Add Department* page (`/manage/departments/new`, `createDepartment`) INSERTs
  through `departments_insert_admin`. Managers reach `/manage/*` but are redirected away from the
  department page — departments are company-wide config, not team data.
- **Bulk holiday upload (FR-40, 2026-08-18) adds no policy and no `SECURITY DEFINER` function.**
  `bulkUpsertHolidays` is one PostgREST upsert on `(company_id, holiday_date)`, written through the
  existing `holidays_insert_admin` / `holidays_update_admin` policies — an upsert needs both, and an
  admin has both. The `isAdmin` check in the action is a fast localized refusal, not the boundary.
- **Weekend frequency (FR-41, 2026-08-18) adds no policy either.** `work_settings` keeps its
  admin-only write policy; the two new columns sit behind it. `private.is_company_weekend` is a
  `SECURITY DEFINER` helper in the `private` schema — not exposed by PostgREST, `EXECUTE` granted to
  `authenticated` only, exactly like the other helpers above. It reads `work_settings`, which every
  active member may already read.

- **`departments_update_editor`** (was `departments_update_admin` until FR-51) backs
  `setDepartmentManager` (FR-47) and `renameDepartment` (FR-51): an admin or hr picks each
  department's manager and renames it on Manage › Departments. Code editing stays deactivated — the
  `updateDepartmentCode` action is still intentionally unreferenced and is not dead code.
- **Bulk import v2 (FR-45)** creates departments and sets their managers inside
  `app_bulk_create_employees` (SECURITY DEFINER). That branch is **admin-only** in SQL: an `hr`
  caller may still bulk-onboard plain employees but is refused if the file would create a
  department or assign a department manager — department config stays admin-only.
- **Department membership** is read by the `getDepartmentMembers` server action (admin or hr since
  FR-51) behind the Manage › Departments panel. It uses the existing `can_read_all` SELECT paths on `profiles`
  and `user_roles`; **no new policy and no new SECURITY DEFINER function** were added for it.

### `leave_allocations`
- **SELECT**: own · `is_manager_of` · `reads_balances` (`manager` or `leave_balances` read, FR-55).
- **WRITE**: since FR-55, `leave_balances` edit **and** a target check (admin skips it), through
  `allocate_leave`. The check was `can_act_on`; since 2026-11-11 it is `private.can_manage_leave_of`
  (same company, not self, not the admin, **no D4**: a balance gives no access, so a person holding
  access HR lacks, e.g. Procurement, no longer locks their leave); before it, `is_admin` **or `hr`** since 2026-08-19 (FR-43). HR
  administers leave, so the opening balance and the accrual policy belong to it as well as to admin.
  The same gate covers `set_employee_leave_policy` and `set_leave_balance`;
  `accrue_employee_leave` needs `is_manager_of` or `leave_balances` read (so the balances HR reads
  do not lag the policy HR just set).
- **Nobody but an admin may do any of it to their OWN record.** Same asymmetry as FR-36's
  self-approval rule and for the same reason. Enforced inside each function
  (`p_employee_id = auth.uid()` raises `42501`), not in the UI.
- Untouched by FR-43: role assignment, and the profile fields. `updateEmployee` still requires admin
  or manager, so the Edit Employee screen skips the profile write entirely for an HR caller rather
  than failing the whole save on it.

### `leave_requests`
- **SELECT (full base row)**: own · direct `is_manager_of` · `leave_requests` read (FR-55; held by
  the admin implicitly and by the hr and security presets — HR since 2026-08-18, FR-38, a deliberate
  FR-25 widening: HR signs and files the paper form today), with active-account enforcement. Same-team employees read the explicit-column `team_leave_calendar` view instead;
  they never receive private reason, location, decision-note, or signature columns. The unreleased
  branch routes request and approval-row SELECT through `app_can_read_approval_request`, additionally
  admitting applicable natural named/department/role approvers and live delegates for this request.
  This does not broaden `profiles`/ledger permissions or `private.is_manager_of`.
- **INSERT / UPDATE**: no direct client policies. Daily/hourly leave and daily/hourly errand
  submission, approval, rejection, and cancellation run through guarded SECURITY DEFINER
  functions. A requester may
  cancel their own pending request, or their own approved request before it starts. Since FR-36
  (2026-08-18) deciding it is a **chain**: every active `approval_steps` row for that request's kind
  must be satisfied before the status flips and the ledger moves — see `leave_request_approvals`
  below. Unreleased automatic CEO evidence and explicitly mapped HR exemptions are described below.
  Rejection by any one required approver is immediate and unilateral.
- **DELETE**: none (cancel via status; preserve history). `cancel_leave_request` admits the owner,
  the admin, or (FR-55) `leave_requests` edit in the caller's company, never on the admin's
  request. **FR-103:** `app_hr_cancel_request` cancels an *approved leave* of someone else on any
  date for the admin or a holder of the FR-91 edit key of its unit (`private.can_edit_request`, so the
  admin's requests included, as for edits); never own requests, errands or `test-*` callers; reason +
  signature required.
- **Signatures (FR-32 + FR-14)**: all four submission wrappers require the requester's PNG plus
  explicit authorization, and manual/delegated approval requires a PNG and authorization from the
  actual actor. Automatic CEO steps have no human signer or PNG; HR exemptions are not signatures.
  Each manual consent timestamp is generated by the database in the same
  transaction as its request/decision. Rejection stays unsigned. Stored signature data inherits the
  request-scoped authorization above, is fetched only on demand through `get_leave_request_signatures`, is never present in
  `team_leave_calendar`, and has no client mutation/deletion path. The approver PNG is deliberately
  omitted from audit JSON; the audit row records only authorization and its timestamp.

### Replacement sign-off (FR-88, unreleased)
- `leave_request_replacement_signoffs` SELECT: the named replacement (active) or anyone who may read the
  request (`app_can_read_approval_request`). No client writes; `app_replacement_sign` /
  `app_replacement_decline` (the named replacement only) and `app_change_replacement` (the requester,
  only after a decline) are SECURITY DEFINER, take `approval_lock(company)` then the employee lock.
- The replacement gets **no** `leave_requests` base row (FR-25: the reason stays private), no
  signatures RPC and no ledger: `my_replacement_requests()` returns explicit columns, and
  `team_leave_calendar` shows them the request like a teammate's.
- Neither answer touches approval: no gate on `leave_request_approvals`, decline does not change status.

### HR reports (FR-37)
`/manage/reports` adds **no policy and no SECURITY DEFINER function**. Every report is a plain
SELECT over `profiles`, `leave_ledger`, `leave_types`, `leave_requests` and
`leave_request_approvals`, so the rows a caller sees are exactly the rows their existing RLS allows
— company-wide for a caller holding the reads they need. **FR-55:** `reports` read gates the action
and page and depends (D6) on `people`, `leave_balances` and `leave_requests` read, which is what makes
the rows company-wide. The permission check in the action is a fast localized refusal, not the
boundary: an employee who reached it would still read only their own rows. The Home pulse band is
identity-scoped (admin/hr company-wide); a custom Reports-only role sees a team pulse.

### Permission keys added 2026-10-12 (FR-56/59/62)
`private.has_permission` gained `settings.edit` (admin, hr), `absences.view` (admin, security),
`finance.view` (admin, finance), and `personal_info.edit_own` (admin; FR-63). **FR-55 made them
catalog items** (legacy keys remain aliases): `absences` (read; hr, security presets), `finance`
(read; hr, finance presets), `work_settings` + `holidays` (both edit for hr; `settings.edit` needs
both) and `personal_info_own` (edit; no preset, the per-role switch "may edit own personal
information").
- `work_settings` / `holidays` INSERT/UPDATE (and `holidays` DELETE): `work_settings` / `holidays`
  edit on the caller's own company (`*_editor` policies; `work_settings` DELETE stays admin).
  `work_settings_enforce_scope` refuses a non-admin change to `hours_per_day`, and to
  `approval_order_enforced` without `approval_steps` edit.
- `public.finance_approved_requests(from, to)`: SECURITY DEFINER, requires an active caller with
  `finance` read (alias `finance.view`); caller's company; approved rows only; no signatures, no
  reason. Kept unchanged for the previous app during a release; the app now calls:
- `public.finance_requests(from, to)` (migration `20261020120007`): SECURITY DEFINER, active caller with
  `finance` read (`private.has_perm`); caller's company; approved and **pending** rows, plus settled
  cancelled travel trips. A pending row carries only `waiting_step`, the label of the first open step
  (`manager`, `departmentManager`, `hr`, …): no approver or signer names, no signatures, no reason.
- **FR-75 (2026-11-02, migration `20261102150000`) removed the `absences` item.** Who sees approved
  absences is the per-person list `absence_watchers`, edited on Manage › Approval steps with
  `approval_steps` edit (read: `approval_steps` read, or one's own row). Each row switches on request
  types (daily leave, hourly leave, daily work trip, hourly work errand) and views (Home tile, full
  Absences page). Rows come from `public.watched_absences(from, to)` (SECURITY DEFINER): approved
  requests of the caller's types only, who and when, no reason or location; the admin gets every type
  without a row, a caller with no row gets none. A watcher without the full page gets only today
  (Tehran) through 30 days ahead, whatever range they ask (the Home tile's window). So a watcher needs
  no `leave_requests` or `people` read. The legacy alias `absences.view` = admin, or has a watcher row. The migration pre-filled every
  active non-admin holder of `absences` read (all four types, Home tile). Someone with `approval_steps`
  edit may add **themselves** (owner, 2026-11-03: intended; the policies do not exclude one's own row).

### `special_leave_grants` (FR-65)
- **SELECT**: own rows, or `special_leave` edit (admin, hr preset) in the caller's company. No client
  writes.
- `app_grant_special_leave(employee, kind)` / `app_revoke_special_leave(grant)`: SECURITY DEFINER,
  guarded by `private.special_leave_target`: `special_leave` edit, same company (`P0002` otherwise),
  and for a non-admin: not on oneself, not on an admin (`can_manage_leave_of`; the FR-55 D4
  `can_act_on` check was dropped 2026-11-11, owner decision). The admin may
  grant to themself. Marriage: one standing grant (partial unique index), only while marital status
  is `single`.
- FR-66: hr sets `approval_order_enforced`; in FR-55 terms whoever holds `approval_steps` edit does,
  through `app_set_approval_order_enforced`. Only `hours_per_day` stays admin-only.

### `request_approval_progress(id)` (FR-64)
SECURITY DEFINER; answers only when the caller may read the request (own · direct manager ·
`leave_requests` read, as `leave_requests_select`), else `request not found`. Returns step order,
role, expected person, decision, signer name and time — no signatures, no notes.
The unreleased app uses `app_request_approval_context` / `app_request_approval_progress` for exact
step IDs and scoped names, delegated/automatic/exempt evidence and configuration warnings.
Queue/context responses contain no PNGs; `get_leave_request_signatures` authorizes each on-demand
or print read through the same request scope. A named approver does not need broad personnel read.

### `approval_steps` (FR-36)
- **SELECT**: any active authenticated company member. Deliberately open: the requester is shown
  which steps their request is waiting on, so this is progress information, not privileged config.
- **INSERT/UPDATE/DELETE**: `approval_steps` edit **on the caller's own company** since FR-55
  (`approval_steps_*_config`; the admin holds it implicitly, the hr preset has it). Before that
  `is_admin` **OR `has_role(hr)`** since 2026-08-18 (FR-42), through the
  Manage → Approval steps page (`/manage/approval-steps`). Like
  `work_settings` and `holidays`, this is company configuration and needs no SECURITY DEFINER
  wrapper. **This widens exactly one table**: (Written for FR-42: since FR-59/FR-55 HR also edits work settings and holidays, and
  roles and leave types remain admin-only.) The order-enforcement switch belongs to `approval_steps`
  edit via `app_set_approval_order_enforced` (FR-55), not to `work_settings`.
- **Who may fill a NAMED step (FR-42)**: only the person in `approver_id`, and only while their
  account is active, as natural authority. FR-58 supersedes the original no-override rule: explicit
  admin override covers named steps too. The unreleased branch additionally admits the named
  principal's valid one-hop delegate for that exact step. Without such authority or an override,
  deactivation blocks the step until configuration is corrected.
- **Department-manager step (FR-47)**: `manager_scope = 'department'` on a `manager` step. It is
  filled by the requester's department manager (`departments.manager_id`, active) and applies only
  when that person is neither the requester nor the requester's direct manager — otherwise it is
  not required for that request. An admin may fill it like any role step; nobody signs their own
  request. No read policy changes: managers already read company-wide (`can_read_all`).
- `public.search_approver_candidates(text)` (SECURITY DEFINER, `approval_steps` edit-guarded since
  FR-55, granted to `authenticated`, revoked from `anon`) backs the person picker. It **widens
  nothing** — `approval_steps` depends on `people` read; it exists so the picker receives four
  fields instead of whole profile rows.

### `leave_request_approvals` (FR-36)
- **SELECT**: mirrors `leave_requests_select` exactly — own · direct `is_manager_of` ·
  `leave_requests` read, plus the unreleased request-scoped approver/delegate paths above. Whoever
  may read a request may see its decision evidence. The scoped helper avoids recursive policies.
- **INSERT/UPDATE/DELETE**: **no client policy at all**, exactly like `leave_ledger`. Every row is
  written inside guarded decision RPCs (`approve_leave_request_v2` / `reject_leave_request_v2` in
  the unreleased branch). A client that could insert here
  could forge an approval signature.
- **FR-58 (2026-10-12) supersedes the admin clauses below and FR-42's "no admin override":** an
  admin fills no step as such. `approve_leave_request(..., p_override, p_per_diem_rials)` lets an
  admin sign EVERY outstanding step at once (named ones included) — automatically when they have no
  step of their own. `reject_leave_request` lets an admin reject any pending request. The
  `approval_steps_role_allowed` CHECK admits `security`/`admin` only on an inactive row.
- **FR-68 (2026-10-19) own per diem:** `submit_errand_request_v2` / `submit_daily_errand_request_v2`
  take an optional `p_per_diem_rials`. `private.set_requester_per_diem` (no client execute) accepts it
  only on an errand whose `approval_request_policy.hr_head_id` is the requester, i.e. the designated
  HR head at submission; others get `42501`. No later edit path exists.
- **Who may fill which step**: an admin may fill any outstanding step; the `manager` step needs
  `is_manager_of` (holding the manager role is not enough); any other step needs that role. A
  non-admin can never manually sign a step on their **own** request, including through a delegate
  grant. The separately attested CEO automatic policy is the unreleased exception; it creates no
  human signature. When
  `work_settings.approval_order_enforced` is true, a step is refused while any lower-ordered active
  step is unapproved. Automatic CEO completion alone may bypass earlier pending HR review; HR and
  all other required steps remain necessary. Live SQL context supplies per-step approve/reject
  entitlement to the UI; rejection remains possible independently of earlier unfinished steps.

### Approval delegation and CEO automation (unreleased, 2026-10-18)

- **Permission and page access:** `approval_delegate` is action-only: `edit` = **Yes**, no row =
  **No**, with exactly these two choices under Approval chain. No non-admin role receives it by
  default; fixed Manager remains unchanged, so admin assigns a supplementary custom role. At
  `/settings/roles`, admin manages others' saved appointments/executive mappings; permission holders
  manage only their own delegate. Role create/edit/delete routes stay admin-only. CEO health-card
  access on this page still requires passing its admin-or-delegation-permission guard.
- **Principal/candidate eligibility:** principal needs the permission and natural approval duties.
  A candidate must be active, same company, not the principal, and independently qualify as a
  manager/approver. Receiving a delegation alone never qualifies someone for onward delegation.
  A CEO delegate must already report directly to the explicitly designated CEO. Authorizing CEO
  automation additionally requires that CEO naturally owns applicable, non-exempt steps for the
  chosen delegate for both leave and errand. No role name implies CEO/HR-head identity.
- **Authority scope:** saved grants confer only the principal's applicable approval
  steps. The principal keeps authority; no personnel edits, role grants, extra profile reads,
  multi-hop delegation or delegated self-signing follow. `private.is_manager_of` and FR-55 D4/D5
  remain unchanged. Eligible cross-department candidates join the leave Replacement picker, but
  **a Replacement confers no approval authority (FR-90, 2026-11-10)**: only saved delegates do, and the
  original approver keeps authority while away. No Replacement leaves `replacement_id` null.
  Errands add no replacement field. The preview's `temporary*` keys are always empty.
- **CEO/HR policy:** saved CEO automatic authority needs explicit attestation;
  the requester's own responsibility consent is separate. When the effective, attested CEO delegate
  submits their own request (with consent and PNG), the exact CEO step(s) are approved automatically
  at submission, even before earlier HR review; other steps still apply. Every other request needing
  the CEO is signed by the CEO or the CEO's delegate. Only the explicitly designated HR head receives
  the snapshot exemption from mapped HR-review IDs, so an HR-head delegate's request can be approved
  at submission; other CEO delegates still need HR. Changing the designated CEO clears the outgoing
  CEO's `ceo_authorized` grants. Authority is evaluated at submission only; no timers exist.
- **Locks:** company approval lock precedes employee leave lock; caller/company authority is
  rechecked after waits and decisions/submission evidence use the actual post-wait clock.
- **Read/write surfaces:** executive settings are same-company active-member readable; grants are
  same-company principal/delegate/admin readable; request-policy rows require scoped request read.
  All three tables reject direct client writes. Mutations use live caller/company checks in guarded
  RPCs; private helpers are not browser-executable. Base-row `leave_requests` / `leave_request_approvals`
  reads add approval authority only while the request is pending, or for a request on which the caller
  recorded a decision (no decided history for delegates or role-step holders who did not sign).
- **Evidence:** exact-step manual/delegated decisions retain actual signer and authority attribution.
  Automatic decisions retain immutable authority, delegate, consent, submission and actual processing
  evidence with null human signer/PNG. HR exemption never fabricates a signature. Closed history
  survives later chain changes; pending changed HR meaning and ambiguous legacy role-only decisions
  are exposed for explicit review. Full contract: `docs/plans/approval-delegation-rpc-contract.md`.

**Deferred credential/session risk:** the owner explicitly deferred hardening. Account creators may
retain issued credentials. Password resets now revoke the target’s sessions. Such access can
impersonate a principal/delegate despite valid SQL authority checks. This remains disclosed residual
risk, not a new activation gate. Single-person resets follow the Password recovery rules above.

### Request edits and quick add (FR-91 replacing FR-84, FR-85, unreleased)

- **`app_edit_request` / `app_correct_trip`:** gate `private.can_edit_request(caller, request, new_unit)`:
  active, same company, and the admin, or the edit key of the request's current type **and** of the
  target type (`edit_leave_daily|edit_leave_hourly|edit_errand_daily|edit_errand_hourly`; a daily/hourly
  switch needs both) and, on the caller's own request, `edit_requests_own`. Delegates no longer inherit it
  (the FR-84 `can_correct_trip` and its HR-holder delegate rule are gone); a delegate edits only through
  their own role. Only approved requests. No `can_act_on`: an editor edits every other employee, the admin included
  (owner decision 2026-11-10; `cancel_leave_request` still excludes the admin's requests). Needs a signature; the bytes stay out of
  `audit_log`. `app_correct_trip` is a wrapper kept for the old app under the same gate;
  `app_my_request_edit_types()` returns the caller's five keys for the Edit button.
  **FR-103:** an edit by someone other than the requester may record unpaid time (no balance refusal).
  `app_request_edit_preview` (same gate, read-only) returns the paid / unpaid split and balances only to
  the admin or `leave_balances` readers — the split alone would reveal a balance.
- **`request_corrections`:** no client access. `request_trip_corrections(id)` follows
  `can_read_approval_request`.
- **`app_add_leave_balance`:** the gates of `set_leave_balance`: admin or `leave_balances` edit, never own
  balance unless admin, `can_manage_leave_of` for non-admins (was `can_act_on` until 2026-11-11). The reason lands in `leave_ledger.note`, which the employee
  can read through RLS.

### Annual leave balances and borrowing

The action permission `annual_leave_borrow` permits unlimited borrowing of annual leave by the role holder. It requires an explicit grant even for an administrator. No role receives it automatically. Final approval checks the requester’s current permission and reserves other pending requests.

All new RPCs are `security definer`, `search_path ''`, revoked from `public`/`anon`, scoped to the caller's company.

| RPC | Gate |
|---|---|
| `app_my_leave_availability(type)` | any signed-in user, own balance, own pending and rule only |
| `app_negative_balances()` | admin or `leave_balances` edit; active people below zero; **never lists the admin** (the admin files no leave; an admin negative needs `set_leave_balance`); non-admin callers see only people they `can_manage_leave_of`, never themselves |
| `app_convert_negatives(ids[])`, `app_convert_negative(id, minutes, note)` | admin or `leave_balances` edit; each target also needs `can_manage_leave_of` (your own entry is skipped in bulk and refused singly, unless you are the admin). They take `approval_lock(company)` before the employee locks, and `convert_negative_impl` refuses a target of another company, **the admin caller included** |
| `app_employee_leave_totals(ids[])` | admin or **`people` read** (owner's decision 2026-11-12, wider than `leave_balances` read: whoever opens the Employees page sees balance, used and unpaid totals of that company; nothing else is returned) |
| `app_pending_leave_counts(employee)` | admin or `leave_balances` read |
| `app_payroll_unpaid(from, to)` | admin or `reports` read (HR has it) |

- **`leave_unpaid_conversions`**: RLS select only, same company and (own row, admin, `leave_balances` read or
  `reports` read). No insert/update/delete grant; rows come from the two convert functions.
- **Approval context balance keys** (`balance_minutes`, `pending_other_minutes`, `balance_rule` in
  `request_data_get_approval_context`, inherited by `app_approval_queue`): returned only when the call is **not
  a print** and (the request is **pending**, or the caller is the requester or the admin, or holds
  `leave_balances` read). Otherwise null, so finance print readers and anyone reading a closed request never
  receive a colleague's balance.
- Editing a Manager's request past the balance (FR-91 gates unchanged) and approving it need no new permission.

### View as (FR-86, unreleased)
- Admin only and read-only. There is **no catalog item**: HR and custom roles cannot hold it. Every
  `app_view_as_*` RPC refuses a non-admin, and the hook checks `is_admin` (live `user_roles`) on every request.
- `private.view_as_sessions`: RLS on, no policies, no grants; no client path. A view swaps `sub` in
  `request.jwt.claims` to the person and sets `transaction_read_only`, so every RLS policy and RPC answers as
  that person and every write fails (25006). The admin's own JWT is the only credential; the person never
  authenticates and is not notified.
- The audit log is the record: `view_as.start` and `view_as.end` (`audit_log` SELECT stays `is_admin`). A view
  that times out has no end row. Viewing HR or finance shows the admin what that person sees, including
  signatures and costs.

### `leave_ledger`
- **SELECT**: own · `is_manager_of` · `reads_balances` (FR-55).
- **INSERT**: **server-side only** (SECURITY DEFINER fns — `allocation`, paid-portion `consumption`
  on approval, paid-portion `reversal` on approved-future cancel, and `adjustment` when an admin sets
  an absolute balance via `set_leave_balance`). No direct client writes — clients must not fabricate
  balances.
- **Monthly accrual for everyone** (`accrue_all_leave`, the Departments page button) requires
  `leave_accrual` edit (FR-55; admin, hr preset; before it `accruals.run`, FR-51). It posts only
  months each policy has already earned.

### `audit_log`
- **SELECT**: `is_admin`.
- **INSERT/UPDATE/DELETE**: no direct client path. Owner-run change triggers record direct
  profile/config-table changes, and privileged RPCs append their own audit event inside the same
  transaction. This prevents clients from inventing events and keeps audit failure from being
  silently ignored.

### `employee_personal_info` (FR-53)
- **SELECT**: own row, or `personal_info` read on a row of the caller's company. Managers, security
  and peers see nothing.
- **UPDATE** (FR-63, 2026-10-12; FR-55): own row only with `personal_info_own` edit (the per-role
  switch; no preset, the admin implicitly — the explicit exception to D3); someone else's row with
  `personal_info` edit in the caller's company **and** `can_act_on` (admin skips it; never an admin
  row, nothing above the caller's levels).
  Everyone still READS their own row (Profile › Personal information, read-only).
- **Own mobile (FR-96):** `public.app_set_my_mobile(text)` — SECURITY DEFINER, any active caller, the
  caller's own row and the `mobile` column only (creates the row if missing); no `personal_info_own`
  needed. Audited by the same field-names-only trigger.
- **INSERT / DELETE**: no client grant. The profile trigger inserts; the FK cascade deletes.
- A before-update trigger pins `employee_id` / `company_id`; an after-update trigger audits field
  names only.
- `public.app_export_personal_info()` — SECURITY DEFINER, `personal_info` read, caller's company,
  writes `personal_info.export` (row count) to `audit_log` before returning.
- `public.app_import_personal_info(jsonb)` — SECURITY DEFINER, `personal_info` edit; rows matched by
  personnel number in the caller's company; unknown number, duplicate, unknown field, a non-admin
  caller's row for a target that fails `can_act_on` (which includes any admin), or the caller's own
  row without `personal_info_own` fails the whole call; one transaction; `personal_info.import`
  audit row.

### `user_signatures` (FR-52)
- **ALL**: owner only (`user_id = auth.uid()`, active). No other policy: admin, hr and managers
  cannot read or write anyone's saved signature.

### Clearance form (FR-54)
- Catalog item `clearance` (FR-55): edit = file, edit, edit rows, cancel, default rows
  (`separations.manage`; admin, hr preset), and the leaver must pass `can_act_on`; read = every form
  of the company (`separations.view`; admin, hr, finance preset).
- **SELECT** on `separations` / `separation_signoffs`: `private.can_read_separation(uid, id)` —
  active, same company, and `clearance` read, or the leaver, or a signer named on a row.
  `separation_units`: any active user of the company. **No INSERT/UPDATE/DELETE grants.**
- RPCs (SECURITY DEFINER, `authenticated` only): `app_create_separation` (manage; not yourself;
  `can_act_on`, so never an admin; not the last active admin; one live form), `app_update_separation` /
  `app_cancel_separation` (manage; until the account is switched off), `app_set_separation_signoffs`
  (manage; in progress; signed rows only move), `app_sign_separation_row` (the row's signer; HR row:
  any hr or admin; never the leaver), `app_sign_separation_finance` (`finance` role; never the
  leaver; after every row), `app_save_separation_units` (manage; HR row rename only),
  `app_separation_warnings` (manage), `app_separation_balances` / `app_get_separation` /
  `app_list_separations` (whoever may read the form).
- The apply job's GUC bypass in `enforce_profile_update_scope` admits only `active` true→false.

### Bulk import modes (FR-49)
- `public.app_bulk_import_employees(...)` — SECURITY DEFINER, granted to `authenticated`. `add`
  mode: admin or `people_create` (clamped to plain employees, no department config, as v2). `update` /
  `replace`: **admin only** (D2), enforced in SQL. Never deactivates an admin or the caller; only the
  `manager` role follows the file (admin/hr/security untouched); deletes a department only when no
  profile, active or not, is in it. Every deactivation, reassignment, deletion and update is
  audited. The server action `importEmployees` is admin-only.

### Org chart (FR-44)
- `public.get_org_chart()` — SECURITY DEFINER, granted to `authenticated`, revoked from `anon`,
  scoped to the caller's company. Returns active profiles only: id, full name, job title,
  department (id, fa, en), manager id (NULL when the manager is inactive), whether the person
  manages a department, and personnel number (owner request 2026-10-21, migration
  `20261021120002`). Every role may call it (owner decision D8). **It widens names, personnel
  numbers, titles, departments and reporting lines to every employee — nothing else**: no roles,
  hire date, balances or leave data. Same pattern as `get_my_team_directory()`.

## Configurable roles (FR-55)

Design record: `docs/specs/2026-10-07-configurable-roles-design.md`. Tables: `roles`,
`role_permissions` (`docs/DATA_MODEL.md`). The admin edits roles in Settings › Roles; the editor
shows the levels each item's shape permits (Allowed = `edit`, Read only = `read`, Not allowed =
no row). Unreleased `approval_delegate` uses only Yes/No as described above.

### Catalog (19 released items; 20 on the unreleased delegation branch)

Since FR-75 (2026-11-02) the catalog has 20 items: `absences` was removed (see *Permission keys added 2026-10-12*).

Shape: `R/E` both levels, `E` action only, `R` read only. Single source: SQL
`private.permission_keys` / `permission_allows` / `permission_deps` and `lib/permissions/catalog.ts`
(a unit test compares them with `supabase/schema.sql`).

| Section | Key | Shape | Needs (read) |
|---|---|---|---|
| Employees | `people` | R/E | — |
| | `people_create` | E | `people` |
| | `role_manager` | E | `people`, `leave_balances`, `calendar` |
| | `role_assign` | E | `people` |
| | `personal_info` | R/E | `people` |
| | `personal_info_own` | E | — |
| | `clearance` | R/E | `people` at edit |
| Departments | `departments` | R/E | `people` |
| Leave | `leave_balances` | R/E | `people` |
| | `leave_accrual` | E | `departments` |
| | `special_leave` | E | `people`, `leave_balances` |
| | `leave_requests` | R/E | `people` |
| | `calendar` | R | — |
| | `reports` | R | `people`, `leave_balances`, `leave_requests` |
| Finance | `finance` | R | — |
| Procurement | `travel_booking` | E (Yes/No) | — |
| Edit requests (FR-91, unreleased) | `edit_leave_daily` | E | `leave_requests` |
| | `edit_leave_hourly` | E | `leave_requests` |
| | `edit_errand_daily` | E | `leave_requests` |
| | `edit_errand_hourly` | E | `leave_requests` |
| | `edit_requests_own` | E | `leave_requests` |
| Approval chain | `approval_steps` | R/E | `people` |
| | `approval_delegate` (unreleased) | E, Yes/No | — |
| Settings | `work_settings` | R/E | — |
| | `holidays` | R/E | — |

### Presets (seeded per company)

| Preset | Holds |
|---|---|
| **HR** | `people`, `people_create`, `role_manager`, `personal_info`, `clearance`, `departments`, `leave_balances`, `leave_accrual`, `special_leave`, `approval_steps`, `work_settings`, `holidays` at edit; `leave_requests`, `calendar`, `reports`, `finance` at read; the four `edit_leave_*` / `edit_errand_*` keys at edit (FR-91) |
| **Security** | `people`, `leave_balances`, `leave_requests`, `calendar` at read |
| **Finance** | `clearance`, `finance` at read |
| **Procurement** (FR-70) | `travel_booking` at edit |

`personal_info_own`, `role_assign`, unreleased `approval_delegate` and `edit_requests_own` are on no preset. The released
catalog has 19 items; delegation adds the twentieth and FR-91 five more (25). `passwords` was
removed by `20261013200007` (the retired key grants no access). `admin`, `manager` and
`employee` carry no permission rows (admin holds every item implicitly; manager has the hard-wired
company-wide read through `reads_*`). Presets keep their name and cannot be deleted; permissions are
editable. HR holds `work_settings`, `holidays`, `special_leave` and `finance` read under
owner ruling (a), 2026-10-13, so the HR preset covers Security and Finance and D4 lets it act on
their holders (`absences` read until FR-75 removed the item).

### Rules (D1–D7)

- **D1 — one admin.** Index `user_roles_one_admin`; only `app_transfer_admin(target, personnel_no,
  password)` moves it (caller's password re-entered, target active, same company, not the caller).
  The migration refuses to run if more than one admin row exists. There is no recovery path for a
  locked-out admin (owner accepted).
- **D2 — locked, admin-only, never in the matrix:** create/edit/delete roles; grant or transfer
  admin; approval override (filling any step, signing one's own request); bulk import in Update and
  Replace modes; the audit log; developer tools (`app_cleanup_e2e_users`); `hours_per_day`;
  `personnel_no` / `employee_code` / `company_id`; deleting `work_settings`. The role editor shows
  them in a read-only "Admin only" card. The approval-order switch
  (`work_settings.approval_order_enforced`) is **not** locked: it follows `approval_steps` edit
  through `app_set_approval_order_enforced`.
- **D3 — never on yourself.** No delegated permission acts on the holder's own record. The explicit
  exception is `personal_info_own` (own personal information); the importer's own CSV row also
  needs it (`app_import_personal_info`, main's FR-63). Unreleased `approval_delegate` is a separate
  self-service action for one's own appointment, not permission to edit one's personnel record.
- **D4 — subset rule, `can_act_on(caller, target)`.** True only when: same company; target is not
  the caller; the target holds no `admin` row (even deactivated); for every catalog key the target's
  level is at most the caller's (computed from all the target's roles, active or not); a target
  holding `manager` needs the caller to hold `role_manager` edit (one exception to the level
  check: the target's self-only `personal_info_own` is covered by the caller's `personal_info` edit,
  so HR keeps self-service holders, while a role without personal-info edit does not); a target who manages a department
  needs `departments` edit; a target who holds `hr` or is a named approver of an active step needs
  `approval_steps` edit; a target who holds `hr` or `finance`, is a clearance unit signer, or signs a
  row of an `in_progress` / `awaiting_finance` clearance form needs `clearance` edit. The
  relationship and identity clauses stop impersonation: resetting someone's password would let you
  sign in as them and fill their steps. Manager is not an identity clause (managers sign through
  `manager_id` / `departments.manager_id`, set through `people` / `departments` edit, which D4 and D7
  guard); `security` is not one either (it cannot be an approval-step role since `20261012120003`).
  Admin callers skip it. Guards every write on a person; reads are exempt.
- **D5 — assignment, `role_within(role_id, uid)`.** `admin`: never. `manager`: `role_manager` edit.
  `employee`: `role_assign` edit (new hires receive Employee automatically). Since the owner decision
  on 2026-10-15, only admin may assign/remove roles with any valid `edit` permission, or the HR and
  Finance identity presets. Manager remains the explicit `role_manager` exception. HR holders can
  assign/remove only Employee and Manager, even if another role grants `role_assign`. Other non-admins
  with `role_assign` may assign read-only roles within their own access. Existing HR duties and D4
  record-editing rules are unchanged. These checks also cover initial roles and the legacy RPC.
- **Sensitive-access confirmation.** All write-capable permission rows show an icon and text warning.
  Saving a role with any `edit` permission requires confirmation listing the sensitive permissions,
  including edits to existing roles and presets. Read-only selections do not trigger confirmation.
  Only admin can create/edit roles; the confirmation informs that decision, not an authorization gate.
- **D6 — dependencies.** Items whose screens read through RLS need other items at read (table
  above); `app_save_role` rejects a set that breaks them and the editor raises them, saying so.
- **D7 — no self-appointment as a department manager** (non-admin, insert or update). Open owner
  questions (`docs/TASKS.md`): the analogues for `people` edit, `approval_steps` edit, `clearance`
  edit and `people_create`.

### Which gate does what

| Object | Gate |
|---|---|
| Employees / Departments / Request archive / Approval steps / Reports pages | `people` read (managers without it: org chart, 2026-11-02) · `departments` read · `leave_requests` read · `approval_steps` read · `reports` read |
| Finance page | `finance` read (a Manage item for callers who already have the Manage group, else a bottom tab) |
| Procurement page (FR-70) | `travel_booking` edit (same tab/Manage rule as Finance) |
| Settings | admin, or `work_settings` read, or `holidays` read; unreleased delegate holders also reach their own Roles-tab panel, while role authoring stays admin-only |
| `app_list_roles()` | any active member (the employee forms render the role boxes) |
| `app_role_holders`, `app_save_role`, `app_delete_role`, `app_transfer_admin` | admin only |
| `app_my_permissions()` | the caller; fallback when the `app_perms` JWT claim is missing |

The `app_perms` claim (`{key: level}`, empty for an inactive user) is added by
`custom_access_token_hook` next to `app_roles`; a change reaches the app on the next token refresh
(at most an hour), RLS enforces it at once.

Known gaps (`docs/TASKS.md`): the SELECT policies on `holidays`, `work_settings` and `approval_steps`
are company-blind (fine with one company per deploy); the legacy `has_permission` keys and the old
`app_set_user_roles` signature stay until the FR-55 release is live.

## Notes

- The "managers see everyone, edit only reports" rule = **broad read, narrow write**. Read uses
  `reads_people` (FR-55; `manager` or `people` read); write uses `is_manager_of`.
- `same_team` gives employees their team calendar without exposing other teams.
- Validate every policy on **self-hosted Supabase** before production cutover (NFR-4).

## Privileged admin RPCs (runtime user creation)

**HR employee creation (2026-08-18, FR-35 D4).** `app_create_employee` gained a third
authorization path and `app_bulk_create_employees` a second: an `hr` caller may choose any
department and any manager, but the role list is **overwritten in-database** to `{employee}` — in the
bulk path every CSV row's `role` column is clamped the same way. An HR account therefore cannot
create a manager, another HR, a security user, or an admin; granting authority remains admin-only.
The `hr` branch is checked **before** the manager branch so a user holding both gets the wider scope.
Audit rows record the path as `hr` / `bulk_hr`. **FR-55:** the branch is now `people_create` edit
(any role holding it, not only `hr`); `app_create_employee` refuses `admin` on every branch and gains
an optional `p_role_ids uuid[]` that decides extra roles through `app_set_user_role_ids` (D5), so a
non-admin still cannot create someone more privileged than themselves.

`public.app_create_employee(...)`, `public.app_set_employee_password(...)`, and
`public.app_bulk_set_employee_passwords(jsonb)` are `SECURITY DEFINER`
functions (search_path locked) that write to `auth.users` / `auth.identities` — work the
`authenticated` role cannot do directly. They **self-guard** in-DB and are granted to
`authenticated`, revoked from `anon`. Since migration `20260713120001`, `app_create_employee`
has two authorization paths: **admin** (free choice of department/manager/roles, as before) and
**manager** (every privileged input is overwritten in-DB: department forced to the caller's own,
`manager_id` forced to the caller, roles forced to `{employee}`; default leave quotas are applied
in the same transaction via `private.allocate_leave_impl`). Anyone else gets `42501`. Assigning
admin/manager/security roles therefore stays admin-only. `app_bulk_create_employees(jsonb)`
(CSV import, admin-only, all-or-nothing single transaction) reuses the same
`private.create_employee_impl`.
**FR-55 review decision (2026-10-14, `20261013200006`/`200007`):** both password RPCs, and
`app_password_reset_eligible(uuid[])` (which ids the caller may bulk-reset; the Employees list uses
it for its checkboxes), accept the **admin only**, through the single rule
`private.can_reset_password(caller, target)`. A delegated reset let one person sign in as an equal
peer and act on their own record through them (D3), so the `passwords` item was withdrawn rather
than patched. **Not closed:** impersonation through credentials a non-admin issues when creating an
employee (the creator picks the initial password and can complete the first-login change), and a
reset does not end the target's existing sessions; deferred (TASKS, FR-55 follow-ups). Bulk password reset accepts 1–100 unique non-caller employees, validates the complete payload
before updating anyone, enforces the bcrypt-safe 8–72 ASCII-character range, and succeeds or rolls
back as one transaction.
This is the chosen alternative to shipping a `service_role` secret into the app server — it keeps
user creation in-database and **identical on self-hosted Supabase** (portability, NFR-4).
`public.app_change_my_password(p_current, p_new)` (FR-7) follows the same pattern but **self-guards by
`auth.uid()`** — any signed-in user changes *their own* password: it verifies the current password via
`crypt` before updating `auth.users`, and is audited (`change_own_password`).

**First-login password (FR-50).** New profiles start with `must_change_password = true`;
`app_set_employee_password` and `app_bulk_set_employee_passwords` set it again (an admin resetting
their own password is not flagged). The `(app)` and `(print)` layouts send a flagged account to
`/set-password`. There `app_set_initial_password(p_new)` (authenticated only) requires the flag,
refuses the issued password (`crypt` comparison), sets the new one, clears the flag and audits
`set_initial_password`. `app_change_my_password` also refuses new = current (`20261007120001`), so
neither RPC clears the flag without a real change. The flag is a UI gate, not an RLS boundary: a flagged session's data access
is unchanged, and RLS stays the authority.

`public.set_leave_balance(p_employee_id, p_leave_type_id, p_target)` (admin, or since FR-55
`leave_balances` edit plus `can_manage_leave_of`, `can_act_on` before 2026-11-11; `42501` otherwise) sets an employee's **current** balance for a leave
type to an absolute value by writing an `adjustment` ledger row (audited `set_leave_balance`); additive
grants still go through `allocate_leave`. Granted to `authenticated`, revoked from `anon`. Used by the
admin employee create/edit forms.

`public.app_set_user_roles(p_user_id, p_roles)` (2026-07-02 hardening) **atomically replaces** a
user's roles in one transaction (the app previously did delete-then-insert as two client
statements — a failed insert lost all roles). **FR-55 superseded it with**
`public.app_set_user_role_ids(p_user_id, p_role_ids uuid[])`, which the `setRoles` server action
now calls; the old signature remains for the deploy window, touches built-in rows only, keeps custom
rows and delegates to the new one. Rules of the new RPC: the admin row never changes, for anyone
(D1; `42501`); the admin may set any other role; anyone else needs `role_assign` or `role_manager`,
`can_act_on` on the target (D3, D4), and per added or removed role `role_within` (D5), plus
`approval_steps` and `clearance` edit to give or remove `hr` and `clearance` edit for `finance`.
The caller's and target's profile rows are locked in id order, as in `app_transfer_admin`. Audited
(`set_roles`). Granted to `authenticated`, revoked from `anon`.

The Supabase security advisor flags these as exposed `SECURITY DEFINER` functions (lint 0029).
**Accepted by design** — the in-function admin check is the intended gate. Note on the advisor's
`auth_leaked_password_protection` item: it only affects GoTrue's own password endpoints, which this
app does not use (passwords are set via the in-DB RPCs above), so enabling it adds nothing here;
password strength is enforced by `lib/auth/passwordPolicy.ts` + in-DB 8–72-character checks.

## Concurrency & write-path validation (2026-07-02 hardening)

Every function that reads-then-writes `leave_ledger` (`allocate_leave`, `approve_leave_request`,
`cancel_leave_request` reversal, `set_leave_balance`) first takes
`pg_advisory_xact_lock(hashtextextended('leave:'||employee_id, 0))`, serializing all leave writes
per employee so concurrent writers cannot write stale `balance_after` values. On top of that:
`submit_leave_request` rejects ranges > 366 days and ranges overlapping the caller's own
pending/approved requests; `approve_leave_request` re-reads the request under the lock and rejects
overlap with an already-approved request. Annual leave consumes the full charge on approval.
Borrowing requires an explicit role grant. A shortfall for any other employee leaves the request
pending. Sick leave consumes the available paid minutes and records the remainder in
`leave_requests.unpaid_minutes`. All RLS policies use
`(select auth.uid())` (advisor lint 0003, initplan).

## FR-25 — leave `reason` is private (ENFORCED in Phase 3)

*FR-55: wherever this section names "security", "admin" or "hr" as readers of the base row, read
`leave_requests` read (admin implicitly, the hr and security presets by default);
`team_leave_calendar` is scoped `own | same_team | reads_calendar` (`manager` or `calendar` read).*

A leave request's free-text `reason` may contain medical/personal info, so **teammates must not see
it.** Enforced: `leave_requests` SELECT is restricted to own / `is_manager_of` / `security` / `admin`
(the broad `same_team` read was dropped), and the team calendar reads a reason-less
`team_leave_calendar` SECURITY DEFINER view (scoped `own | same_team | can_read_all`, pending +
approved) that never selects `reason`. Verified on the live DB: a same-team peer reads the view, not
the base row, and no UI exposes another person's reason.

**Extended to work errands (2026-07-30/2026-08-05, FR-30/FR-33).** An hourly or daily errand's
`errand_location` (محل ماموریت) and
its description — which reuses `reason` — get the same treatment: the view's explicit column list
omits both, so teammates see that a colleague is out on an errand and nothing more. The requester,
their manager, security and admin read the base row and see everything. Unreleased scoped natural
approvers/delegates also receive the authorized request context needed for their exact steps.

The view now `LEFT JOIN`s `leave_types`. That is load-bearing, not cosmetic: an errand has a NULL
`leave_type_id`, and the previous inner join would have silently dropped every errand from the
calendar rather than failing visibly.

**Extended to signatures (2026-08-05, FR-32).** `signature_data` and
`signature_consent_at` remain base-row-only. Request lists and authorized calendar/approval surfaces
carry at most the consent timestamp; the unreleased signature viewer uses the separate scoped
`get_leave_request_signatures` RPC. Teammates cannot infer the signature
metadata from `team_leave_calendar` or fetch the image by guessing a request ID.

**Extended to HR (2026-08-18, FR-38).** `hr` reads the full base row — reason, errand location,
decision note and both signature images — so it can review and print the paper-equivalent form.
`team_leave_calendar` was **not** touched, so teammates are unaffected and every other role's
visibility was unchanged by that release. The later unreleased natural-approver/delegate paths are
described above. HR's widening was made
because the client's own BJ-F 50210 / 50208 / 50207 forms already carry an
امور اداری و منابع انسانی signature box, i.e. HR physically holds the completed form today.

**Extended to signed approval (2026-08-05, FR-14).** `approver_signature_data` and
`approver_signature_consent_at` follow that identical visibility model. The old unsigned
`approve_leave_request(uuid)` endpoint is dropped; manual approval and admin override require
actual signature evidence. The unreleased app calls the guarded `_v2` exact-step RPC; automatic
CEO decisions happen only inside submission (private path, immutable authority evidence), not
through an unsigned browser approval endpoint.

## Travel booking (FR-70, 2026-10-20, unreleased)

- `travel_bookings` and `errand_extensions`: RLS enabled, **no policies**, all client privileges revoked.
- **Tick / untick / cancel a travel trip / decide extensions** — `private.is_travel_hr(uid, request)`:
  active, same company, not the requester, and admin, an `hr` role holder, or the current effective
  approval delegate of an active `hr` holder (`private.acts_as_travel_hr`, migration 06). Cancelling goes through
  `cancel_leave_request`, which admits this branch only when the request has a `travel_bookings` row
  (HR still cannot cancel other requests: the hr preset holds `leave_requests` at read).
- **Book / settle / read traveller details** — `private.is_procurement(uid, request)`: active, same
  company, not the requester, and admin or `travel_booking` edit. **Deliberately no
  `private.can_act_on`**: procurement must book for the CEO, the Head of HR or the admin. No
  self-booking: own trips are excluded from the list and refused by every booking RPC.
- Traveller details (only `travel_traveller_fields()`) are returned only while the booking is open
  (`to_book`, `extension`, `cancel_undo`, or `done` before the trip ends).
- **Request an extension** — the requester's direct manager (`profiles.manager_id`) or the admin; on
  their **own** trip a holder of the built-in Manager role (`private.has_role(uid, 'manager')`,
  migration `20261020120008`; HR decides, `is_travel_hr` excludes the traveller), or the Head of HR
  (`private.request_has_hr_exemption(request)`, migration `…10`). A manager's direct reports never
  extend the manager's trip.
- **The Head of HR's own trip** (HR step exempt at submission, FR-68) skips HR at every stage
  (owner, 2026-10-20): they tick «نیاز به رزرو سفر» themselves (`app_set_travel_booking`, from the
  daily errand form right after submission), and their own extension is applied at once on the exempt
  path (no HR signature, per diem unchanged). This is accepted self-approval, like their own requests,
  which they also sign as the CEO's delegate. Migration `…09` had refused it; `…10` replaces that.
  The self path also needs the caller to be the Head of HR **today** (`private.is_current_hr_head`,
  `approval_executive_settings.hr_head_id`, migration `…11`): once someone else is named, a former Head
  of HR cannot tick their old trips, and their own extension (with the Manager role) waits for HR. Extension history: `request_errand_extensions(id)` behind
  `private.can_read_approval_request`.
- The traveller reads only transport and note of their own booked trips (`my_travel_bookings()`).
  FR-73: `my_travel_itineraries()` adds the itinerary (same rows: own, approved, `first_done_at` set; no costs);
  `my_travel_pending()` returns only the ids of their own approved trips still to book. Procurement writes the
  itinerary through `app_save_travel_booking_v2` (same `private.is_procurement` guard and state rules as v1) and
  reads it in `app_travel_booking`. All three revoked from `anon`.

## Sign once and Home removals (FR-71 / FR-72, 2026-10-21, unreleased)

- `approve_leave_request_steps(id, step_ids[], signature, authorized, per_diem)`: no entitlement of its
  own; calls `private.decide_approval_request` once per step in step order inside one transaction, so
  each step is re-checked (natural or delegated authority, order rule, already signed) and one refused
  step saves nothing. Every id must be a step of the request's company. Per diem only with the
  request's per diem step (`private.request_per_diem_step`: its first HR step, 2026-11-11).
- `app_request_approval_progress` adds `is_mine` per open step: the caller's own or delegated authority,
  ignoring the order rule (the app groups steps with it; the RPC above still enforces the order).
- `home_dismissed_requests`: RLS, own rows readable (`employee_id = auth.uid()`), no write privileges.
  `app_dismiss_home_request(id)`: active caller, own request only (else P0002), status `rejected` only.

### Admin panel and SMS (FR-77 / FR-78, 2026-11-03, unreleased)

The single admin only — not a catalog item, not delegable. Each function starts with
`private.require_admin()` (42501 otherwise): `app_admin_overview(from, to)`, `app_admin_system()`,
`app_audit_log(…)`, `app_sms_settings()` (never returns `api_key`), `app_set_sms_settings(…)`,
`app_sms_test(mobile)`, `app_sms_check_credit()`, `app_sms_log(…)`, `app_enqueue_password_sms(employee,
password)`. `private.sms_settings` is unreachable from PostgREST; `sms_outbox` has one RLS policy (admin
SELECT, own company) and no write policy. `app_health()` is open to anon (returns only true). UI guard:
`/admin` layout → `requireAdminPage(locale, '/home')`.

**v2 (FR-79 / FR-80, 2026-11-04):** admin only, `private.require_admin()` first:
`app_admin_sign_ins(limit)`, `app_revoke_sessions(user)` (refuses the caller, 22023, and people of
another company, P0002), `app_revoke_all_sessions()` (everyone in the company but the caller), and
`app_audit_log(…, p_target)`. Execute is granted to `authenticated` only (not anon). Sign-outs also run
from `app_set_employee_password` / `app_bulk_set_employee_passwords` (whoever may reset) and from the
`profiles` trigger when `active` goes false, through `private.revoke_sessions` (never the caller; one
`sessions.revoke` audit row). `private.record_offsite_copies` and `private.assert_password_ok` are not
callable by the app (private schema, `revoke all from public`); the first is run by
`deploy/liara/pull-backups-to-mac.sh` as the superuser inside the db container.

### Profile photos (FR-82, 2026-11-04, unreleased)

Not a catalog item; reuses `people` edit. `private.profile_photos` is unreachable from PostgREST.
- **Read** (`app_profile_photo`, `app_profile_photo_versions`): any active caller, rows of their own
  company only ("photo goes with name": the org chart already lists every name company-wide).
- **Write** (`app_set_profile_photo`, `app_remove_profile_photo`): self unless `locked` (42501 `photo
  is locked by HR`; a self call cannot change `locked`), or `private.photo_can_manage(caller, target)`
  = active, same company, not self, and admin or (`people` edit and target is not the admin). Not
  `can_act_on`: a photo carries no identity power, so HR may set the photo of an approver or a
  department manager too.
- **Lock** (`app_set_profile_photo_lock`): `photo_can_manage` only.
- Execute granted to `authenticated` only. Served by `app/api/photo/[id]` with the caller's session
  (404 for no row / other company / signed out).

### User feedback (FR-106, 2026-12-28, unreleased)

Not a catalog item. The tables are unreachable from PostgREST.
- **Send** (`app_submit_feedback`): any active signed-in person, as themselves, including `test-*` accounts; refused during View as.
- **Read, save, clear** (`app_admin_feedback*`): the admin only, own company. A sender cannot read back even their own.
  Images come through `app/api/feedback/[id]/[n]` with the caller's session: 404 for anyone else, 401 signed out, never cached.
- **Home server** (`private.feedback_export` / `feedback_ack`): no app role can run them. The SSH user `bjfeedback` can start
  only `feedback-export.sh export` and `… ack` through a root-owned gate and an exact sudo rule. The export has the
  personnel number, no name.

### Admin-only identity RPCs (2026-11-02)

`app_create_employee(…, p_login_code)`: only the admin may pass a login code. `app_admin_set_personnel_no(uuid, text)`: admin only, same company; the login code follows the number. `app_approval_history(int, int)`: decided requests the caller approved or rejected a step of (`leave_request_approvals.approver_id`); the admin sees every decided request of the company.


## FR-87: unified Approvals and Finance form reads (2026-11-08, not deployed)

`leave_requests` keeps its existing key and levels; its role-editor label is now **Approvals — request review** in Leave. `/manage/approvals` admits either an approver or a request-review reader. Pending review rows may include non-actionable and own requests for review readers; Home counts and badges still use the actionable queue. `app_approval_history_v2` adds authorized archive history, search/status/type filters before pagination, and employee IDs for avatars. Approvers without review permission retain their own-decision history. HR travel/correction/cancellation controls keep their existing guards. `/manage/requests` redirects.

Finance's `finance_forms` is read-only, shown as Yes/No and dependent on `finance` read. It defaults off for existing non-admin roles; admin access is implicit. `app_request_print` additionally admits same-company pending/approved work errands and settled cancelled travel requests when both permissions are present. It includes the complete form's reason, signatures, extensions and corrections. It does not grant leave reads, approval authority, profile browsing or general `leave_requests` RLS access. Existing independent print rights remain valid. Shared `private.request_data_*` implementations are not executable by clients; existing public context/signature/progress RPCs retain their original guards.

## ERP tables engine (FR-102, 2026-12-01; PR to main 2026-12-09)

- **Shipped with two known gaps (owner 2026-12-09):** (1) the interim Links rule below — every ERP
  reader sees all linked values, prices and private customer fields included (no per-field hiding);
  (2) `erp_ops` (replay results with row snapshots) is never purged and replay is not bound to the
  function / target. Acceptable while only the admin and the CEO role hold `erp`; both must be fixed
  before staff enter real data.

- Catalog key **`erp`** (shape R, read only): opens the ERP section. 41 catalog keys.
- Per table: `erp_table_access` gives a role **view**, **form** (FR-102 g) or **edit**. `private.erp_can(table, level)`:
  admin → yes (builder); test accounts → no; table / module retired → no for non-builders; else `erp`
  read and an access row for one of the caller's roles. Builder = `private.erp_can_build()` = admin.
- Bootstrap / people readers need `erp` read and not a test account (`private.erp_reader()`).
- Every `app_erp_*` is `security definer`, checks one of these first, works only in the caller's
  company. Errors: `erp: forbidden` 42501, `erp: not found` P0002, `erp: invalid input` 22023 (JSON
  detail `{reason,…}`), `erp: conflict` **PT409** (HTTP 409; never 40001 — PostgREST retries it forever).
- View as: writes fail read-only (25006); the UI hides write controls.
- **Links (FR-102 b), interim rule:** any ERP reader (`erp_reader()`) may read any row (`app_erp_row`),
  its History, link picker options and every linked value (names, lookups, rollups), whatever the
  per-table access rows say. Saving still needs `edit` on the table of the field being saved; a save
  also changes the reverse field on rows of the other table. Must be tightened (per-field hiding)
  before Sales data moves onto the engine.
- **Forms (FR-102 g):** per-table level **form** between view and edit (`erp_can(table,'form')`).
  `form` holders read like view and write **only** through `app_erp_submit_form`: only the form's input
  fields, never assignment fields (editors assign), never deletes; update forms only on rows they
  created or are assigned to (`private.erp_row_mine`; `edit` holders and the admin: any row). Grid
  writes keep needing `edit`. Building forms = admin. Row-level read limits come later (reads stay
  open per the interim rule above).

### FR-105 automation and form rules

- Only builders configure rules, form role lists, finished options and reminders. No new permission
  key. The rule, run, form access and assignment tables have RLS enabled and no client grants.
- `private.erp_can_form` checks table access and the form restriction on reads and submissions,
  including child forms. Admin and Edit holders can use every form. Form holders need a listed role
  when restricted. Removing the final listed role leaves the form restricted.
- The builder saves form edits first and role changes second. If the second step fails, the previous access list still applies. When narrowing access to sensitive fields, save and verify the restriction before adding those fields.
- A permitted save can trigger a rule even when the caller lacks access to the destination. The
  caller is recorded as creator, but a generated row never qualifies as their own through creation.
  To update a generated row through a form, the caller needs assignment or Edit. Manual creators can still update their own rows. Conflict details omit hidden row names.
- Kept copies and the "change linked rows" action also write without the caller having access to the
  destination. The confirmation names the rows to everyone who triggers it.
- `app_erp_people(…, p_table)` needs view access to the table and lists the admin and active people who
  can open it (`private.erp_person_sees`). It limits the picker only; a stored person stays valid.
- Staff see unfinished work on accessible, active tables. Assigned to me uses assignment fields. Created by me excludes generated rows. Opening a row or update form marks only the caller’s assignment seen. Test accounts cannot read either list. View as stays read-only.
- Any table reader can save a personal view. Only its owner can change it. Builders manage shared views. Adjustments by staff stay personal and grant no extra access. `erp_views` and `erp_ui_prefs` use RLS and have no client grants.

### FR-107 exchange rates and form rules

- No new permission key. Builders set a currency's source, read the market status and press Update now. Every ERP reader gets the rates
  (`app_erp_rates`) and sees a currency's source. `private.erp_fx` and the functions of the job have no client grants.
- "Show only when" is a convenience on the page, not a secret: a form's definition and the record's cells still reach everyone who can open the
  form. To hide values from people, use form or table access.

## ERP › Sales (FR-94, 2026-11-16, not deployed)

Seven catalog items in a new section **ERP · Sales**; **no preset role holds any** (the admin
holds every key, as always). The owner switches them on per role in Settings › Roles.

| Key | Shape | Gives |
|---|---|---|
| `sales` | Read / Edit | The module. Read: records, items, documents, deadlines, activity — never prices or guarantee details. Edit: create and change records, move stages, documents, deadlines, notes. |
| `sales_prices` | Read / Edit | Unit prices, our total price, contract value, winning bid, quote history. Edit: type them. |
| `sales_bonds` | Read / Edit | Guarantee details and payments. Edit: record them (finance). |
| `sales_decide` | Yes / No | Bid / no-bid, won / lost / cancelled, closing and reopening records, editing closed ones. |
| `sales_reports` | Read | The Reports page (price history also needs `sales_prices`). |
| `sales_settings` | Yes / No | Stages, extra fields, numbering, document template, ledger import and batch removal. |
| `project_items` | Read / Edit | The items table. Edit: rows, parts, columns (engineering). |

All six others depend on `sales` (read).

**Enforcement.** The tables have no client access. Every `app_sales_*` / `app_project_*` function
starts with `private.sales_company(key, level)`: the caller must hold `sales` read **and** the
named key, else `sales: not allowed`. A reader without `sales_prices` receives JSON **without**
the price keys (`our_price`, `winning_bid`, `winner_name`, `total_value`, `unit_price`,
`quote_revisions`); without `sales_bonds`, guarantees arrive as kind + status only and payments
not at all. Failed CHECKs are re-raised as `sales: invalid input`, so a row is never echoed.
**Archive / delete / restore a whole record** (`app_sales_archive`, `app_sales_delete_record`, `app_sales_restore_record`, 2026-11-23) is **admin role only** (`private.sales_is_admin()`, never a test account); no catalog key. Only the admin sees deleted records (Records › Deleted, read-only).

Records are scoped to the caller's company (`sales: not found` otherwise). Item rows (and item-number search) need `project_items` read. A closed record takes notes, documents, deadlines and field edits only from a `sales_decide` holder (`private.sales_writable`); items and guarantees / payments stay open to their own holders.
**Files, products, currencies (2026-11-20).** Files: list / download = `sales` read on the record (no price or bond restriction — owner decision); upload = `sales` edit + `sales_writable`; delete = uploader or `sales_settings`, + `sales_writable`; View as cannot upload or delete. The bytes are served only by `/api/sales/files/<id>` after `app_sales_file_get`, always as an attachment. Products and currencies: read with `sales`, edit with `sales_settings`. `private.sales_can` is false for FR-95 test accounts.

**Hidden.** No nav entry, Home line or page without `sales`: `/sales/*` answers 404, and the
module's strings are sent to the browser only from its own layout.

**Customer registry (FR-98, 2026-11-26).** Two more Sales items (37 in the catalog), both Yes / No:
`sales_customers` (needs `sales`): create and edit customers, create categories / cities from the
pickers, and read a customer's managing director, address and contacts — nobody else receives those
fields from any function. `sales_customers_import` (needs `sales_customers`): the customer import
dialog, its batches and their removal. The migration gave `sales_customers` to every role that held
`sales = edit` (they could create customers before). Category / city rename and hide stay
`sales_settings`; merge and rename of customers stay `sales_settings`.

**Change history (FR-99, 2026-11-27).** One more Sales item (38 in the catalog), read only:
`sales_activity` (needs `sales`): the Sales › Activity page (every Sales change, records included;
events of soft-deleted records only for the admin). Granted to nobody by the migration. The History
tab on a customer or product page needs only `sales` read. Private customer values (CEO name /
phone, address, phone book) inside history bodies are stripped by the database
(`private.sales_strip_private`) for callers without `sales_customers`. `sales_audit` is append-only
(a statement trigger refuses update / delete / truncate for every role but `supabase_admin` /
`postgres`). Key-person titles are edited with `sales_settings` only (no create from pickers or the
import).

**Record fields (FR-100, 2026-11-30).** Two more Sales items (40 in the catalog), both edit-only:
`sales_fields` (needs `sales`): the Record fields table's Edit mode, `app_sales_save_fields` and
`app_sales_save_field` for `rfp` fields (item columns keep `sales_settings` / `project_items`);
`sales_fields_io` (needs `sales_fields`): the Export / Import buttons and `app_sales_save_fields(…, true)`.
The migration gave `sales_fields` to every role holding `sales_settings` (edit); `sales_fields_io` to
nobody. Sales › Settings opens with `sales_settings` **or** either new key; holders of only the new keys
see just the Fields section. The field list itself is sent to every Sales user (no secrets).

**D4 applies.** Because the keys count in `private.can_act_on`, someone holding Sales permissions
can be edited (or have a password reset) only by a caller holding at least the same — in practice
the admin. Intended: nobody weaker may sign in as a Sales holder.
