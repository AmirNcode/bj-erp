# Plan: FR-103 HR leave corrections

**Spec:** `docs/specs/2026-12-14-hr-leave-corrections-design.md` (owner decisions D1–D5 in §2).
Each task below carries the rules it needs; the spec is background.
**Tier:** Large. **Branch:** `feat/hr-leave-corrections`, worktree `../bj-hr-corrections` (from `main`).
**Migrations (two files, one deploy):**
`supabase/migrations/20261214100000_hr_leave_corrections_edit.sql` (Task 1) and
`supabase/migrations/20261214100001_hr_leave_corrections_cancel.sql` (Task 2). Two files so that
Tasks 1 and 2 share no file; they always ship together.

## Global Constraints

- Work only in the worktree `../bj-hr-corrections` on branch `feat/hr-leave-corrections`.
- **Never apply a migration or run a `tests/sql` file against db `postgres` of `:3501`.** Dry-run on
  a clone: `scripts/local-stack.sh clone <name>` → apply with
  `scripts/local-stack.sh psql x_<name> < supabase/migrations/<file>.sql` → test with
  `scripts/local-stack.sh sqltest x_<name> tests/sql/<file>.sql` → `scripts/local-stack.sh drop <name>`.
  Re-clone after every change to a migration file. `sqltest` stops at the first failing file:
  run one file per call when comparing.
- **Baseline rule:** the clone holds live data and has anon/ACL drift, so some `tests/sql` files fail
  on any clone (TASKS lists `unpaid-conversions`, `approval-delegation`, `client-feedback-2026-10-12`
  among them). For every SQL file a task lists, run it once on a fresh clone **without** the new
  migration(s) and once **with**; only failures that appear with the migration count. If a file you
  must change already fails at baseline before reaching your assertions, stop and report it.
- Lock order in every new write function: `perform private.approval_lock(company)` →
  `perform pg_advisory_xact_lock(hashtextextended('leave:' || employee::text, 0))` → `select … for update`.
- SQL functions: `security definer`, `set search_path to ''`. Public functions:
  `revoke all on function … from public, anon;` + `grant execute on function … to authenticated;`.
  Private functions: `revoke all on function … from public, anon, authenticated;`.
  Never raise SQLSTATE `40001`/`40P01`.
- Read functions (`stable`) never write or lock (View as runs them in a read-only transaction).
- `messages/fa.json`, `messages/en.json`, `lib/errors/db-error.ts`, `lib/supabase/types.ts` and
  `lib/travel/extensions.ts` are written by the lead in Task 0. Implementers do not edit them; if a
  key is missing, stop and report.
- UI: `docs/DESIGN.md` (Blueprint). Client components read copy with `useTranslations`; no `shadow-*`,
  no `rounded-[Npx]`, no `text-[Npx]`; Save buttons take `pending={…}`; no `crypto.randomUUID()`.
- Minutes are shown with `formatDuration(minutes, hoursPerDay, locale, durationLabelsFrom(tLeave))`
  (`lib/leave/duration.ts`, `lib/leave/durationLabels.ts`, `tLeave = useTranslations('leave')`).
- TS checks per task: `npx tsc --noEmit`, `npm run test:unit -- <files>`, `npx eslint <changed files>`.
- Commit per task (`git add <files>`, never `-A`). No push. No AGENT-LOG / CHANGELOG / CLAUDE.md edits.

## Review Focus

- Own edits (`editor = requester`) keep today's refusals byte for byte; only HR edits may create unpaid time.
- Preview and save share one split helper; the preview never shows balances without `leave_balances` read.
- Cancel: lock order, re-checks after the locks, ledger reversal = paid part only, D5 refusal.
- Old app during the deploy window: no dropped column, no changed signature it calls (it reads
  `request_trip_corrections` by column name; extra columns are harmless).
- No new permission key: catalog counts and `sales-history.sql` untouched.

## Task 0 — Lead: worktree, shared files

1. From the main checkout: `git worktree add ../bj-hr-corrections -b feat/hr-leave-corrections main`;
   in the worktree `cp -Rc ../bj/node_modules node_modules` and `cp ../bj/.env.local .env.local`.
   The spec and this plan are untracked in the main checkout: copy both into the worktree
   (`docs/specs/…`, `docs/plans/…`) and commit them as the branch's first commit.
2. `messages/en.json` / `messages/fa.json`:
   - `requestEdit` (existing namespace) gets:
     | key | en | fa |
     |---|---|---|
     | `preview.title` | What this edit records | آنچه این ویرایش ثبت می‌کند |
     | `preview.paid` | Paid | باحقوق |
     | `preview.unpaid` | Unpaid | بدون حقوق |
     | `unpaidWarning` | {amount} will be recorded as unpaid leave. | {amount} به‌صورت مرخصی بدون حقوق ثبت می‌شود. |
     | `unpaidPart` | , of which {amount} unpaid | ، که {amount} از آن بدون حقوق است |
     | `cancelLine` | Cancelled by {name}: {reason} | لغو توسط {name}: {reason} |
     (Requested / Balance now / Available / the overdraft line reuse the existing
     `approvals.summary.requested`, `.balanceNow`, `.available`, `.overdraft`.)
   - New namespace `requestHrCancel`:
     | key | en | fa |
     |---|---|---|
     | `open` | Cancel leave | لغو مرخصی |
     | `title` | Cancel this leave | لغو این مرخصی |
     | `body` | The employee came to work. The leave is cancelled and its paid time goes back to their balance. This cannot be undone. | کارمند سر کار آمده است. مرخصی لغو می‌شود و بخش باحقوق آن به مانده برمی‌گردد. این کار برگشت‌پذیر نیست. |
     | `paidBack` | Back to the balance: {amount} | برگشت به مانده: {amount} |
     | `unpaidDropped` | Unpaid time removed: {amount} | مرخصی بدون حقوق حذف‌شده: {amount} |
     | `reason` | Reason for cancelling | دلیل لغو |
     | `reasonRequired` | Write why this leave is being cancelled. | دلیل لغو این مرخصی را بنویسید. |
     | `submit` | Cancel leave | لغو مرخصی |
     | `done` | Leave cancelled. | مرخصی لغو شد. |
   - `dbErrors` (existing namespace, beside `requestEditUnpaid`):
     | key | en | fa |
     |---|---|---|
     | `requestHrCancelNotApproved` | Only an approved leave can be cancelled here. | فقط مرخصی تأییدشده را می‌توان اینجا لغو کرد. |
     | `requestHrCancelOwn` | You cannot cancel your own approved leave here. | مرخصی تأییدشدهٔ خودتان را نمی‌توانید اینجا لغو کنید. |
     | `requestHrCancelConverted` | This leave's negative balance was already converted to unpaid, so it can't be cancelled here. Tell the system administrator. | مانده منفی این مرخصی قبلاً به بدون حقوق تبدیل شده است، پس اینجا قابل لغو نیست. به مدیر سیستم اطلاع دهید. |
     | `requestCancelNotAllowed` | You are not allowed to cancel this request. | شما اجازهٔ لغو این درخواست را ندارید. |
3. `lib/errors/db-error.ts`, in the FR-91 block (after `requestEditUnpaid`):
   `{ re: /^only an approved request can be cancelled here$/, key: 'requestHrCancelNotApproved' }`,
   `{ re: /^you cannot cancel your own approved leave here$/, key: 'requestHrCancelOwn' }`,
   `{ re: /^leave was already converted to unpaid$/, key: 'requestHrCancelConverted' }`,
   `{ re: /^not allowed to cancel this request$/, key: 'requestCancelNotAllowed' }` (today unmapped:
   `cancel_leave_request` raises it too and falls to `unexpected`). Add the four to
   `tests/unit/db-error.test.ts` if it lists rules one by one.
4. `lib/supabase/types.ts` (there is no `request_corrections` Tables entry; leave it so):
   - `request_trip_corrections.Returns[]` gets `action: 'edit' | 'cancel'`,
     `unpaid_before: number | null`, `unpaid_after: number | null`.
   - Functions `app_request_edit_preview: { Args: { p_request: string; p_unit: Database["public"]["Enums"]["leave_unit"]; p_start: string; p_end: string; p_day_part: Database["public"]["Enums"]["day_part"]; p_start_time: string | null; p_end_time: string | null }; Returns: Json }`
     and `app_hr_cancel_request: { Args: { p_request: string; p_reason: string; p_signature_data: string; p_signature_authorized: boolean }; Returns: string }`.
5. `lib/travel/extensions.ts` `RequestCorrection`: add `action?: 'edit' | 'cancel'`,
   `unpaid_before?: number | null`, `unpaid_after?: number | null` (optional: rows from the old app).
6. `npx tsc --noEmit`, `npm run test:unit -- db-error`, commit.

## Task 1 — SQL: HR edits may record unpaid time (spec §4)

Files: create `supabase/migrations/20261214100000_hr_leave_corrections_edit.sql`, create
`tests/sql/hr-leave-edit.sql`; modify `tests/sql/request-edit.sql`, `tests/sql/manager-overdraft.sql`.
Do **not** touch `supabase/schema.sql` (Task 2 patches it for both migrations).

### The rule

For an approved leave whose type `affects_balance`, `p_hr = (editor <> requester)`.
`old_paid = requested_minutes − unpaid_minutes`, `extra = new_minutes − requested_minutes`,
`balance = public.current_leave_balance(emp, type)`,
`available = balance − private.pending_leave_minutes(emp, type, request)` (strict only),
rule = `private.balance_rule(emp, type)` (`'overdraft' | 'strict' | 'split' | 'none'`).

| case | paid after | unpaid after |
|---|---|---|
| HR, `overdraft` | `new` | 0 |
| HR, `strict`, `extra > 0` | `old_paid + least(extra, greatest(available, 0))` | `new − paid` |
| HR, `split`, `extra > 0` | `old_paid + least(extra, greatest(balance, 0))` | `new − paid` |
| HR, `strict`/`split`, `extra <= 0` | `least(new, old_paid)` | `new − paid` |
| own, any | today's code, unchanged (below) | |
| rule `none` (no balance) | `new − unpaid` | `new` if the type is unpaid (`not coalesce(is_paid,false)`), else 0 |

Today's own-edit code (from `private.edit_request_impl`, schema.sql ~1580–1605), kept exactly:
`overdraft` → paid `new`, unpaid 0; `strict` → paid `least(new, old_paid) + greatest(new − requested, 0)`,
error `request exceeds available balance` when `paid > old_paid and paid − old_paid > available`;
`split` → paid `least(new, greatest(balance, 0) + old_paid)`, error `an edit cannot make leave unpaid`
when `new − paid > requested's unpaid_minutes`.

### Test first

Create `tests/sql/hr-leave-edit.sql`. Copy the header, `begin;` + `drop index public.user_roles_one_admin;`,
the `pg_temp` helpers (`fx`, `login`, `as_scalar`, `expect`, `assert`, `sig`, `err`, `approve`, `fin`,
`mk`, `mkh`, `edit`, `row_of`, `ledger`, `bal`, `history`, `msg`) and the fixture `do $$` block style of
`tests/sql/request-edit.sql` (its fixture sets `weekend_days '{}'`, so every day is a working day;
8 h = 480 min a day; work 07:00–15:00, lunch default 13:00 + 60 min). Own fixture: company + other
company, personnel numbers `99901030xx`; users `admin`, `mgr`, `hr` (system `hr` role: holds the four
type edit keys + `leave_requests` read), `hrnb` (custom role with the four type keys only, **no**
`leave_balances`), `hrbal` (custom role: four type keys + `leave_balances` read), `own` (custom role:
four type keys + `edit_requests_own`), employees `e1…e6`, `borrower` (custom role with
`annual_leave_borrow` edit, like `tests/sql/manager-overdraft.sql`), approval steps manager + hr.
Leave types: `annual` with `affects_balance, is_paid, manager_overdraft, allow_hourly` all true
(strict; overdraft for `borrower`), `sick` with `affects_balance, is_paid` true and
`manager_overdraft` false (split). Set balances with an `adjustment` ledger row (copy `pg_temp.setbal`
from `manager-overdraft.sql`). Use dates in 2027.

Cases (HR = `hrbal` unless stated; "preview" = `public.app_request_edit_preview` with the same
arguments, called **before** the save; assert its `paid`/`unpaid` equal what the save then stores):
1. Strict, 60 left: setbal e1 annual 180; hourly 09:00–11:00 (120) approved → balance 60. Preview of
   unit `day`, same date, `full`, compared as jsonb (`(<preview>)::jsonb = '<expected>'::jsonb`, never
   as text: `jsonb::text` reorders keys) → `{"minutes":480,"paid":180,"unpaid":300,"paid_before":120,"unpaid_before":0,"rule":"strict","balance":60,"available":60}`.
   Save → ok; `row_of` = `day/<d>/<d>/full/-/-/480/300/null`; `ledger` = `consumption:-120,consumption:-60`;
   balance `0`; the new `request_corrections` row has `unpaid_before 0`, `unpaid_after 300`.
2. Strict, pending counts: setbal e2 annual 150; file hourly 09:00–11:00 (120) and, on another date,
   hourly 09:00–09:30 (30) — both pending; approve only the 120 one → balance 30, pending 30. HR edits
   the 120 one to a full day → paid 120, unpaid 360, no new ledger row, balance 30.
3. Overdraft: setbal borrower annual 180; hourly 120 approved → 60. HR edits to a full day → paid 480,
   unpaid 0, ledger `consumption:-120,consumption:-360`, balance `-300`; preview `rule` `overdraft`.
4. Split: setbal e3 sick 960; daily 1 day (480) approved → 480. HR edits to 3 days → `1440/480` unpaid,
   balance 0. Then shortens to 2 days → `960/0`, no new ledger row (unpaid removed first), balance 0.
   Then to 1 day → `480/0`, ledger gains `reversal:480`, balance 480.
5. Preview privacy: `hrnb` previews case-1-like input on another request → keys `balance` and
   `available` absent (`not (j ? 'balance')`), `paid`/`unpaid` present.
6. Own edit, split: `own` files sick 1 day with balance 480 (setbal own sick 960 first, approve) and
   edits own request to 3 days → `ERROR 22023 an edit cannot make leave unpaid`; own preview of the same
   returns `error = 'an edit cannot make leave unpaid'`, no `paid` key, and raises nothing.
7. Own edit, strict: setbal own annual 480; `own` files 1 day annual (480), approved → balance 0;
   `own` edits it to 2 days → `ERROR 22023 request exceeds available balance`; request unchanged.
8. Preview writes nothing: `count(*)` of `request_corrections` and of `leave_ledger` for the request
   are equal before and after a preview. Preview by `e4` (no keys) → `ERROR 42501 not allowed to edit this request`.
   Preview on a pending request → `ERROR 22023 only an approved request can be edited`. Preview of an
   hourly shape with `p_end_time <= p_start_time` → `ERROR 22023 end time must be after start time`.
9. Payroll still counts it: as `admin`, `public.app_payroll_unpaid('2027-01-01','2027-12-31')` has a row
   for case 1's employee with `source 'unpaid_part'`, `unpaid_minutes 300`. (Readers checked:
   `app_payroll_unpaid` and `app_employee_leave_totals` already count `unpaid_minutes` of approved
   balance-type leave; no SQL change.)
10. Grants: `has_function_privilege('anon','public.app_request_edit_preview(uuid,public.leave_unit,date,date,public.day_part,time,time)','execute')` is false; `authenticated` true.

Clone without the migration (`clone fr103e`) → `sqltest x_fr103e tests/sql/hr-leave-edit.sql` must fail.

### Existing tests that change meaning

HR (`ed_all`, `ed`) edits that today are refused now succeed. Wrap each in a savepoint so the state the
later assertions expect stays as it is:
```sql
savepoint fr103_1;
select pg_temp.expect('<label>', pg_temp.err(<same edit call>), 'ok');
select pg_temp.expect('<label>: split', <check>, '<value>');
rollback to savepoint fr103_1;
```
- `tests/sql/request-edit.sql`:
  - `'grow past the balance is refused'` (s1 → 2027-06-01..06-06): label `'FR-103: HR grows past the balance, the extra is unpaid'`; check
    `(select requested_minutes||'/'||unpaid_minutes from public.leave_requests where id=pg_temp.fx('s1'))||'/'||pg_temp.bal('e2','annual')` = `'2880/480/0'`.
  - `'growing the unpaid part is refused'` (u1 → 2027-07-01..07-07): check same shape on `u1`/`e3` = `'3360/960/0'`.
  - `'hourly to a daily leave that would be unpaid is refused'` (dh → 2027-09-01..09-06): check on `dh`/`e5` = `'2880/480/0'`.
  The `'that wrote nothing'` assertion after the first stays as is (it holds after the rollback).
- `tests/sql/manager-overdraft.sql`:
  - `'edit emp unpaid refused'`: expect `'ok'` from `pg_temp.err(...)`, check `pg_temp.unpaid('ed2')::int > 0` via `pg_temp.assert`.
  - `'pending reservations block even a one-day increase'`: same treatment (`'ok'`, unpaid > 0).
  Update the comment above them (`-- an employee: … edit to 4 days is refused.`) to say HR edits now
  record the uncovered part as unpaid (FR-103).
- The own-edit refusals keep their coverage in `tests/sql/hr-leave-edit.sql` cases 6–7.
- Checked: no other `tests/sql` file has an `app_edit_request` call that expects a refusal
  (`lunch-break.sql` edits keep the same net minutes). If the dry-run shows any other assertion that
  flips from refused to ok, give it the same savepoint treatment and list it in your report.

### Migration `20261214100000_hr_leave_corrections_edit.sql`

Header comment: FR-103 (2026-12-14), what changes, "function bodies copied from supabase/schema.sql
with only the FR-103 lines changed".
1. `alter table public.request_corrections add column action text not null default 'edit', add column unpaid_before integer, add column unpaid_after integer;`
   `alter table public.request_corrections add constraint request_corrections_action_check check (action in ('edit','cancel'));`
   `comment on table public.request_corrections is 'FR-84/FR-91/FR-103: one row per edit (action edit) or HR cancel (action cancel) of an approved request. Append-only; RPCs only. Rows from before FR-91 are daily trips: unit day, day part full, minutes null. unpaid_before/after: leave only, null before FR-103.';`
2. `create function private.edit_balance_split(p_request uuid, p_new_minutes integer, p_hr boolean)
   returns table(rule text, paid integer, unpaid integer, balance integer, available integer, error text)`,
   `language plpgsql stable security definer set search_path to ''`. Reads the request row
   (`employee_id, leave_type_id, requested_minutes, unpaid_minutes`) and its `leave_types` row; returns
   exactly one row per the table above. `balance` is null for rule `none`; `available` is non-null only
   for `strict`. It never raises for the own-edit refusals: it returns `error` (the exact message) with
   `paid`/`unpaid` null. Revoke from public, anon, authenticated.
3. `create or replace function private.edit_request_impl(...)` — full body from `supabase/schema.sql`
   line 1390 onward (same signature). Change only:
   - The block `-- Balance. …` inside `if v_shape_changed` (lines ~1580–1605): for `r.kind = 'leave'`,
     `select * into s from private.edit_balance_split(r.id, v_minutes, p_uid <> r.employee_id);`
     `if s.error is not null then raise exception using message = s.error, errcode = '22023'; end if;`
     `v_unpaid := s.unpaid; v_balance := s.balance;` and, when `s.rule <> 'none'`,
     `v_old_paid := r.requested_minutes - r.unpaid_minutes; v_new_paid := s.paid; v_delta := v_old_paid - v_new_paid;`.
     Errands keep `v_unpaid := 0`. Drop the now-unused `v_rule` variable or keep it; `lt` is still read
     (the hourly `allow_hourly` check needs it).
   - The `request_corrections` insert: add `unpaid_before, unpaid_after` with values
     `case when r.kind = 'leave' then r.unpaid_minutes end, case when r.kind = 'leave' then v_unpaid end`.
   - The ledger insert keeps `v_balance + v_delta` as `balance_after_minutes`.
   Nothing else changes (lock order, checks, audit row).
4. `create function public.app_request_edit_preview(p_request uuid, p_unit public.leave_unit, p_start date,
   p_end date, p_day_part public.day_part, p_start_time time, p_end_time time) returns jsonb`,
   `language plpgsql stable security definer set search_path to ''`:
   - `v_uid := auth.uid()`; null → `not authenticated` (42501). Request missing → `request not found` (P0002).
   - `not private.can_edit_request(v_uid, p_request, p_unit)` → `not allowed to edit this request` (42501).
   - `status <> 'approved'` → `only an approved request can be edited` (22023).
   - Shape checks copied from `edit_request_impl` (same messages): dates null → `start and end dates are required`;
     end < start → `start date must not be after end date`; > 366 days → `date range too long`; hourly
     not one day / times null / end ≤ start → `end time must be after start time`; hourly with a day part
     ≠ full, or daily with times, or an errand with a day part ≠ full → `invalid request shape`.
     It does **not** run the hourly cap, working-hours, one-per-day or overlap checks; the save does.
   - Shape equal to the request's → minutes/paid/unpaid = the request's current values. Otherwise
     `v_minutes := public.compute_requested_minutes(r.company_id, p_start, p_end, coalesce(p_day_part,'full'), p_unit, p_start_time, p_end_time, r.kind)`,
     with the same `<= 0` refusal and FR-93 lunch-only exception as `edit_request_impl`.
   - Errand → `jsonb_build_object('minutes', v_minutes)`.
   - Leave → split via the helper with `p_hr := v_uid <> r.employee_id`; return
     `minutes, rule, paid_before, unpaid_before` plus `paid, unpaid` (or `error` when the helper returns
     one), plus `balance` (rule ≠ none) and `available` (strict) **only when**
     `private.is_admin(v_uid) or private.has_perm(v_uid, 'leave_balances', 'read')`. Use
     `jsonb_strip_nulls` only if no wanted key can be null.
   - No locks, no writes. Grants: public pattern.

### Dry-run

`clone fr103e` → apply the migration → `sqltest x_fr103e` with, one file per call:
`tests/sql/hr-leave-edit.sql`, `tests/sql/request-edit.sql`, `tests/sql/manager-overdraft.sql`,
`tests/sql/lunch-break.sql`, `tests/sql/trip-correction.sql`, `tests/sql/unpaid-conversions.sql`,
`tests/sql/approval-delegation.sql`; compare with a baseline clone (Global Constraints). `drop fr103e`.

Commit: `feat(leave): HR edits may record unpaid time (FR-103)`.

## Task 2 — SQL: HR cancels approved leave on any date (spec §5) + schema.sql

Needs Task 1's migration committed. Files: create
`supabase/migrations/20261214100001_hr_leave_corrections_cancel.sql`, create
`tests/sql/hr-leave-cancel.sql`; modify `supabase/schema.sql` (both migrations' hunks).

### Test first

Create `tests/sql/hr-leave-cancel.sql` with the same header/helpers/fixture style as
`tests/sql/request-edit.sql` (own personnel numbers `99901031xx`; users `admin`, `mgr`, `hr` (system hr
role), `hrdaily` (custom role: `edit_leave_daily` only), `hrown` (custom role: four type keys +
`edit_requests_own`), employees `e1…e5`, an editor `xhr` of another company with the four keys;
`annual` strict type as in Task 1, an `unpaid` type (`affects_balance false, is_paid false`)).
Past-dated approved requests are inserted directly (as `manager-overdraft.sql` does for `legacy`:
`insert into public.leave_requests(... status 'approved', requested_minutes, unpaid_minutes, serial_year 1406, serial_seq 9999xx)`
plus a matching `consumption` ledger row via setbal-style insert). Helper
`pg_temp.hrcancel(p_actor, p_req, p_reason default 'came to work', p_sig default null, p_auth default true)`
calling `public.app_hr_cancel_request(...)::text` through `as_scalar`.

Cases:
1. Past daily (2 days, 960, unpaid 0, balance 0 after its consumption) cancelled by `hr` → result is a
   uuid; request `status 'cancelled'`, `decided_by = hr`; dates/minutes unchanged; ledger gains
   `reversal:960` with note `request cancelled by HR`, balance 960; `request_corrections` row with
   `action 'cancel'`, `minutes_before 960`, `minutes_after 0`, `unpaid_before 0`, `unpaid_after 0`,
   old_* = new_*; one `audit_log` row `action 'leave.hr_cancel'`, `entity_id` = request.
2. Hourly leave dated today (120; via `submit_hourly_leave_request_v2` + approve, or inserted
   directly like case 1 if the submit refuses the time) → reversal `+120`.
3. Request with an unpaid part (960 requested, 480 unpaid) → reversal `+480` only; correction
   `unpaid_before 480`, `unpaid_after 0`.
4. Unpaid-type request → cancelled, no ledger row.
5. Refusals (each leaves the request approved): own request (`hrown` on their own leave) →
   `ERROR 22023 you cannot cancel your own approved leave here`; pending → `ERROR 22023 only an approved
   request can be cancelled here`; an approved errand → same; an already-cancelled one → same;
   `hrdaily` on an hourly leave → `ERROR 42501 not allowed to cancel this request`; `xhr` (other
   company) → same; `e1` (no keys) → same; reason `'  '` → `ERROR 22023 a reason is required`;
   `p_auth false` → `ERROR 22023 signature is required`; not logged in → `not authenticated` (42501;
   `as_scalar` always logs in, so use the `do $$ … set_config('request.jwt.claims','',true) … exception
   when insufficient_privilege …` block of `tests/sql/manager-overdraft.sql` ~line 297).
6. D5: a `leave_unpaid_conversions` row (insert an `adjustment` ledger row first for its `ledger_id`)
   for the same employee + type with `converted_at` on the request's start date (Tehran) →
   `ERROR 22023 leave was already converted to unpaid`; with `converted_at` the day before the start →
   the cancel succeeds.
7. Readers, on a **future** daily leave filed and approved through the normal path (`pg_temp.mk`, so it
   has approval rows and a policy snapshot) and then cancelled by `hr` (any date is cancellable): as the
   requester, `public.request_trip_corrections(<id>)` returns one row with `action 'cancel'`,
   `unpaid_before 0`, `unpaid_after 0`; as `hr`, `public.app_request_print(<id>)#>>'{corrections,0,action}'`
   = `cancel`; as `admin`, `public.app_approval_history_v2()` rows carry `unpaid_minutes`
   (`jsonb_path_exists(j, '$.rows[*].unpaid_minutes')`).
8. Grants: anon cannot execute `public.app_hr_cancel_request(uuid,text,text,boolean)`; authenticated can.

Clone with Task 1's migration only (`clone fr103c`, apply `…100000…`) → the new file must fail.

### Migration `20261214100001_hr_leave_corrections_cancel.sql`

1. `create function public.app_hr_cancel_request(p_request uuid, p_reason text, p_signature_data text,
   p_signature_authorized boolean) returns uuid`, `language plpgsql security definer set search_path to ''`.
   `cancel_leave_request` is **not** changed. Checks, in this order:
   1. `v_uid := auth.uid()`; null → `not authenticated` (42501); `not private.is_active(v_uid)` →
      `account is inactive` (42501).
   2. Read the request; missing → `request not found` (P0002). Caller's company ≠ request's company →
      `not allowed to cancel this request` (42501).
   3. `kind <> 'leave' or status <> 'approved'` → `only an approved request can be cancelled here` (22023).
   4. `employee_id = v_uid` → `you cannot cancel your own approved leave here` (22023).
   5. `not private.can_edit_request(v_uid, p_request, r.unit)` → `not allowed to cancel this request` (42501).
   6. `v_reason := btrim(coalesce(p_reason,''))`: empty → `a reason is required`; > 1000 chars →
      `reason is too long`; signature: `not coalesce(p_signature_authorized,false) or p_signature_data is null
      or p_signature_data !~ '^data:image/png;base64,[A-Za-z0-9+/]+=*$'` → `signature is required` (all 22023).
   7. D5: type `affects_balance`, `requested_minutes − unpaid_minutes > 0`, and
      `exists (select 1 from public.leave_unpaid_conversions c where c.employee_id = r.employee_id and c.leave_type_id = r.leave_type_id and (c.converted_at at time zone 'Asia/Tehran')::date >= r.start_date)`
      → `leave was already converted to unpaid` (22023).
   Then lock (`approval_lock(r.company_id)` → `'leave:'||r.employee_id` → `select * into r … for update`)
   and run checks 1–5 and 7 again on the locked row.
   Writes (`v_now := clock_timestamp()`):
   - `update public.leave_requests set status = 'cancelled', decided_by = v_uid, decided_at = v_now where id = r.id and status = 'approved'`;
     `get diagnostics` row count ≠ 1 → `only an approved request can be cancelled here`.
   - Type `affects_balance` and paid > 0: `insert into public.leave_ledger(employee_id, leave_type_id, request_id, entry_type, delta_minutes, balance_after_minutes, note)`
     values `(r.employee_id, r.leave_type_id, r.id, 'reversal', v_paid, public.current_leave_balance(r.employee_id, r.leave_type_id) + v_paid, 'request cancelled by HR')`.
   - `insert into public.request_corrections` (request_id, company_id, old/new start/end = the request's,
     per_diem_before/after = `r.per_diem_rials`, reason, corrected_by = v_uid, corrected_at = v_now,
     signature_data, signature_consent_at = v_now, old/new unit, day part, start/end time = the request's,
     `minutes_before = r.requested_minutes`, `minutes_after = 0`, `unpaid_before = r.unpaid_minutes`,
     `unpaid_after = 0`, `action = 'cancel'`) returning id.
   - `insert into public.audit_log(actor_id, action, entity, entity_id, after)` values
     `(v_uid, 'leave.hr_cancel', 'leave_requests', r.id, jsonb_build_object('employee_id', r.employee_id, 'paid_minutes_returned', <paid or 0 when no ledger row>, 'unpaid_minutes_dropped', r.unpaid_minutes, 'correction_id', v_id))`
     — never the signature.
   - Nothing on `leave_request_approvals` (its `decision` allows only approved/rejected; there are no
     pending rows to close). The `approval_source_lifecycle` trigger revokes a delegation sourced from
     this leave by itself.
   Return the correction id. Grants: public pattern.
2. Readers: `drop function public.request_trip_corrections(uuid);` then
   `drop function private.request_data_request_trip_corrections(uuid, boolean);` (no `cascade`: the
   callers are string bodies, Postgres tracks no dependency), then recreate the private one and then the
   public one exactly as in `supabase/schema.sql` (~6185 and ~21522) with three more output columns at
   the end — `action text, unpaid_before integer, unpaid_after integer` — and `c.action, c.unpaid_before,
   c.unpaid_after` at the end of the select list. Grants as in
   `supabase/migrations/20261110120000_request_edit.sql`: private `revoke all … from public, anon, authenticated;`,
   public `revoke all … from public, anon; grant execute … to authenticated;`. `public.app_request_print`
   needs no change (`jsonb_agg(c)` picks up the new columns).
3. `create or replace function public.app_approval_history_v2(...)` — full body from `supabase/schema.sql`
   ~10774, same signature; add `'unpaid_minutes', r.unpaid_minutes,` after `'requested_minutes', r.requested_minutes,`.
   Nothing else.
4. No change (checked): `finance_requests` / `finance_requests_v2` "edited" markers read only
   `kind = 'errand'` rows and cancel rows are leave-only; `private.travel_booking_state` /
   `app_travel_booking` filter on changed dates (cancel rows keep old = new).

### Dry-run + schema.sql

1. `clone fr103c`; apply `…100000…` then `…100001…`; `sqltest x_fr103c`, one per call:
   `tests/sql/hr-leave-cancel.sql`, `tests/sql/hr-leave-edit.sql`, `tests/sql/request-edit.sql`,
   `tests/sql/trip-correction.sql`, `tests/sql/approval-history.sql`, `tests/sql/approval-delegation.sql`,
   `tests/sql/unpaid-conversions.sql`; compare with a baseline clone. `drop fr103c`.
2. schema.sql (CLAUDE.md "anon/ACL drift": never commit a raw dump): `clone fr103s`, then
   `docker exec bj-approvals-finance-db-1 sh -c 'PGPASSWORD="$POSTGRES_PASSWORD" pg_dump -h localhost -U supabase_admin -d x_fr103s --schema-only --no-owner --schema=public --schema=private' > <scratch>/before.sql`;
   apply both migrations; same dump to `<scratch>/after.sql`; `diff -u <scratch>/before.sql <scratch>/after.sql > <scratch>/fr103.diff`;
   `patch --dry-run supabase/schema.sql < <scratch>/fr103.diff`, then apply. Drop any hunk that only
   re-parenthesizes a `CHECK`. `git diff --stat supabase/schema.sql` should show only the functions,
   the table columns/constraint/comment and their ACL lines. `drop fr103s`.

Commit: `feat(leave): HR cancels approved leave on any date (FR-103)`.

## Task 3 — TS: helpers + server actions

Needs Task 0. Files: `lib/leave/requestEdit.ts`, `lib/leave/requestChanges.ts`,
`lib/actions/leave/edit.ts`, `tests/unit/request-edit.test.ts`, `tests/unit/request-changes.test.ts`.

Test first:
- `tests/unit/request-edit.test.ts`: `canHrCancel` — approved leave of someone else, viewer holds
  `editKeyFor(r)` → true (daily and hourly); own request even with `edit_requests_own` → false;
  pending / cancelled → false; errand → false; viewer holds only the other unit's key → false; no keys
  → false; all five keys (admin) on someone else's leave → true.
- `tests/unit/request-changes.test.ts`: `correctionChanges` maps `action: 'cancel'` to `kind: 'cancel'`,
  a row without `action` to `kind: 'edit'`, and `unpaid_before/after` to `unpaidBefore/After`
  (`null` when absent); `printedChanges` of a request whose only row is a cancel → `body` = that row's
  `before`, `signedLine` null.

Code:
1. `lib/leave/requestEdit.ts`:
   ```ts
   /** FR-103: HR "Cancel leave" on an approved leave of someone else. Mirror of the gate of
    *  `app_hr_cancel_request` (approved leave, not own, the edit key for its unit). */
   export function canHrCancel(
     r: RequestShape & { status: string; employee_id: string },
     viewer: { id: string; keys: readonly EditKey[] }
   ): boolean
   ```
2. `lib/leave/requestChanges.ts`: `RequestChange` gets `kind: 'edit' | 'cancel'`,
   `unpaidBefore: number | null`, `unpaidAfter: number | null`; `correctionChanges` fills them
   (`c.action ?? 'edit'`, `c.unpaid_before ?? null`, `c.unpaid_after ?? null`). `requestChanges` and
   `printedChanges` keep using `changes[0]?.before` as the signed values (a cancel's `before` is the
   current request, so this holds). Update the file header (FR-103: a row may be an HR cancel).
3. `lib/actions/leave/edit.ts` (keep `'use server'`):
   ```ts
   export type EditPreview = {
     minutes: number;
     rule?: 'overdraft' | 'strict' | 'split' | 'none';
     paid?: number; unpaid?: number; paid_before?: number; unpaid_before?: number;
     balance?: number; available?: number;
     /** Absent unless the caller is admin or holds `leave_balances` read (only `minutes` then). */
     /** Own-edit refusal, already localized. */
     error?: string;
   };
   export type EditPreviewInput = Omit<EditRequestInput, 'perDiemRials' | 'reason' | 'signatureData' | 'signatureAuthorized'>;
   export async function previewRequestEdit(input: EditPreviewInput): Promise<{ ok: true; preview: EditPreview } | DbErrorResult>
   ```
   `requireCaller()` first (`if (!c.ok) return c;`); rpc `app_request_edit_preview` with the seven
   args; `error` → `dbErr(error.message)`; when the returned json has `error`, replace it with
   `await localizeDbError(raw)` (import from `@/lib/errors/db-error`). No cache invalidation.
   ```ts
   export type HrCancelInput = { requestId: string; reason: string; signatureData: string; signatureAuthorized: boolean };
   export async function hrCancelRequest(input: HrCancelInput): Promise<{ ok: true } | DbErrorResult>
   ```
   `requireCaller()` first; `if (!input.signatureData || !input.signatureAuthorized) return dbErr('signature is required');`
   rpc `app_hr_cancel_request` (`p_request, p_reason, p_signature_data, p_signature_authorized`);
   error → `dbErr`; success → `invalidateAppCache()`, `{ ok: true }`. Update the file header (FR-103).
4. `npm run test:unit -- request-edit request-changes`, `npx tsc --noEmit`, eslint, commit.

## Task 4 — UI: HR cancel dialog (new component)

Needs Task 3. Files: create `app/[locale]/(app)/manage/requests/HrCancelRequestDialog.tsx` and
`tests/unit/hr-cancel-request-dialog.test.tsx`.

Props:
```ts
export function HrCancelRequestDialog(props: {
  requestId: string;
  requestedMinutes: number;
  unpaidMinutes: number;
  hoursPerDay: number;
  locale: string;
  buttonClassName?: string;
})
```
Model on `EditRequestDialog.tsx` (same `AlertDialog` pieces, `Textarea` reason with `maxLength={1000}`,
`RequestSignatureFields` from `../../request/_components/RequestSignature` with
`signatureLabelsFrom(useTranslations('signature'), 'approverTitle')`, `Button pending`). Copy from
`requestHrCancel.*` (Task 0). Trigger: `Button size="sm" variant="outline"` with
`text-destructive hover:text-destructive` (like `RequestCancelButton` with a `buttonClassName`),
`data-testid={`hr-cancel-${requestId}`}`. Body: `requestHrCancel.body`, then
`paidBack` with `formatDuration(requestedMinutes − unpaidMinutes, …)` and, when `unpaidMinutes > 0`,
`unpaidDropped`. Submit: `variant="destructive"`, `data-testid="hr-cancel-submit"`, disabled until
reason, signature and consent are set (same validation messages as the Edit dialog; reason message
`requestHrCancel.reasonRequired`). On success: close, `toast.success(t('done'))` (sonner), `router.refresh()`;
on error show `res.error` in a `role="alert"` line (`data-testid="hr-cancel-error"`).

Test (mock like `tests/unit/edit-request-dialog.test.tsx`: `@/lib/actions/leave/edit`
→ `{ hrCancelRequest: mocks.cancel }`, `next/navigation`, `RequestSignature`, `sonner`): shows paid back
(`requestedMinutes 480, unpaidMinutes 180` → paid 300 = "5 hours" in en with `hoursPerDay 8`) and
unpaid lines; no unpaid line when 0; submit disabled without reason; calls `hrCancelRequest` with the
trimmed reason; shows the error text on `{ ok: false, error }`.

Run `npm run test:unit -- hr-cancel-request-dialog` (fails first, then passes), `npx tsc --noEmit`,
`npx eslint` on both files. Commit `feat(leave): HR cancel dialog (FR-103)`.

## Task 5 — UI: history and print lines (spec §4.3, §5.3)

Needs Task 3. Files: `components/RequestProgress.tsx`, `app/[locale]/(print)/print/request/[id]/page.tsx`,
`tests/unit/progress-extensions.test.tsx`, `tests/unit/print-request-edits.test.tsx`.

1. `RequestProgress.tsx` (corrections list, ~line 186): for `c.kind === 'cancel'` render one `<li>`:
   `tEdit('cancelLine', { name: c.by ?? '—', reason: c.reason })` (reason inside `<bdi>` / `dir="auto"`),
   then the muted `' · ' + when` (no before → after line). For an edit, after the `line` text append
   `tEdit('unpaidPart', { amount: formatDuration(c.unpaidAfter, hoursPerDay, locale, durationLabelsFrom(tLeave)) })`
   when `c.unpaidAfter !== null && c.unpaidAfter > 0 && c.unpaidAfter !== c.unpaidBefore`.
2. Print page (`editLines`, ~line 131): a cancel → text `[tEdit('cancelLine', { name: c.by ?? '—', reason: c.reason })]`
   with `testId: 'print-cancel'`; an edit → `printLine` + the same `unpaidPart` rule (append to the
   `printLine` text, before the per-diem part). The status block already shows Cancelled.
3. My requests: `MyRequestsList` → `RequestDetails` → `RequestProgress`, so the employee sees the same
   line; no change there (checked).
4. Tests: `progress-extensions.test.tsx` — a correction row with `action: 'cancel'` renders
   "Cancelled by <name>: <reason>" and no "→"; an edit row with `unpaid_before 0, unpaid_after 300`
   renders ", of which 5 hours unpaid" (`hoursPerDay 8`). `print-request-edits.test.tsx` — a cancel row
   renders `print-cancel` with the same text; the unpaid part on an edit line.

Run `npm run test:unit -- progress-extensions print-request-edits request-changes`, `npx tsc --noEmit`,
eslint on the changed files. Commit `feat(leave): cancel and unpaid parts in request history (FR-103)`.

## Task 6 — UI: Edit preview + wiring the cancel button (spec §4.2, §5.2)

Needs Tasks 3 and 4. Files: `app/[locale]/(app)/manage/requests/EditRequestDialog.tsx`,
`app/[locale]/(app)/manage/requests/RequestReviewActions.tsx`,
`app/[locale]/(app)/manage/requests/RequestsReview.tsx`,
`app/[locale]/(app)/manage/approvals/ApprovalHistory.tsx`, `lib/actions/leave/review.ts`,
`lib/actions/leave/approvals.ts`, `tests/unit/edit-request-dialog.test.tsx`,
`tests/unit/requests-review-travel.test.tsx`.

1. Data: `lib/actions/leave/review.ts` — add `unpaid_minutes` to the `leave_requests` select, the local
   `Row` type and `ReviewRequestRow` (`unpaid_minutes: number`, mapped from the row);
   `lib/actions/leave/approvals.ts` — `ApprovalHistoryRow` gets `unpaid_minutes: number` (Task 2 adds it
   to `app_approval_history_v2`). Fix `tests/unit/requests-review-travel.test.tsx`'s `row()` helper
   (`unpaid_minutes: 0`).
2. `RequestReviewActions.tsx`: `ReviewActionRequest` Pick adds `'requested_minutes' | 'unpaid_minutes'`;
   new prop `hoursPerDay?: number` (default `WORK_SETTINGS_FALLBACK.hoursPerDay`), passed to both
   dialogs. `const hrCancel = canHrCancel(r, { id: viewerId, keys: editKeys });` The early
   `return null` becomes `if (units.length === 0 && !hrCancel && (own || (!travelTicks && !canCancel))) return null;`.
   Render `<HrCancelRequestDialog requestId={r.id} requestedMinutes={r.requested_minutes} unpaidMinutes={r.unpaid_minutes} hoursPerDay={hoursPerDay} locale={locale} buttonClassName={buttonClassName} />`
   after the Edit dialog when `hrCancel`; when `hrCancel` is true do **not** render `RequestCancelButton`
   (one cancel per card). Every other case keeps today's `RequestCancelButton` rule.
   `RequestsReview.tsx` and `ApprovalHistory.tsx` pass their existing `hoursPerDay` to `RequestReviewActions`.
3. `EditRequestDialog.tsx`: new prop `hoursPerDay: number`. For `request.kind === 'leave'`, when the
   dialog is open and the target is complete (start and end dates set; hourly: both times with end >
   start) and differs from the request, call `previewRequestEdit({ requestId, unit, start, end, dayPart: targetDayPart, startTime, endTime })`
   300 ms after the last change (`useEffect` + `setTimeout`; a request counter drops stale answers).
   Under the fields (above the reason) show a small labelled list (`<dl>`, `data-testid="edit-preview"`,
   title `requestEdit.preview.title`): `approvals.summary.requested` = `minutes`, `requestEdit.preview.paid`,
   `requestEdit.preview.unpaid`, and, only when present, `approvals.summary.balanceNow` = `balance` and
   `approvals.summary.available` = `available`. Format every amount with `formatDuration`.
   - `unpaid > unpaid_before` → `<p data-testid="edit-unpaid-warning">` with
     `requestEdit.unpaidWarning` (amount = `unpaid − unpaid_before`), in the existing warning text style
     of the request forms' balance notes (`MyBalancesStrip` / `FormParts`; no new colours).
   - `rule === 'overdraft'` and `balance` present and `balance − (paid − paid_before) < 0` → instead
     `approvals.summary.overdraft` with value = `formatDuration(−(balance − (paid − paid_before)))`.
   - **No split (lead change after the security review, commit `c852106`):** a viewer who is neither
     admin nor holds `leave_balances` read gets only `{minutes}` (no `paid`/`unpaid`/`rule`/balances).
     Then show only `approvals.summary.requested` plus the note `requestEdit.preview.noSplit`
     (`data-testid="edit-preview-nosplit"`), no warning lines. Test it in step 4.
   - `preview.error` → show it in the dialog's error line and disable Save. A failed call
     (`ok: false`) → show `res.error` there; Save stays as it was (the save reports its own errors).
   Update the header comment: HR edits may now record the uncovered part as unpaid (FR-103); own edits
   are still refused.
4. Tests: `tests/unit/edit-request-dialog.test.tsx` — extend the `@/lib/actions/leave/edit` mock with
   `previewRequestEdit`; add `requested_minutes` and `unpaid_minutes` to its `request` fixture (the
   widened `ReviewActionRequest`); render with `hoursPerDay={8}`; with fake timers: changing the end date shows the
   preview list with paid/unpaid; `unpaid 300, unpaid_before 0` shows the warning "5 hours will be
   recorded as unpaid leave."; no `balance` in the answer → no Balance now row; `error` disables Save;
   an errand never calls the preview. `requests-review-travel.test.tsx` (or a new case there): an
   approved leave of someone else with the unit's key shows `hr-cancel-<id>` and no `cancel-btn-<id>`;
   a pending one shows no `hr-cancel-<id>`.
5. Check in the browser later (lead, Task 8): fa + en, phone width.

Run `npm run test:unit -- edit-request-dialog requests-review-travel approval-evidence`,
`npx tsc --noEmit`, eslint on the changed files. Commit `feat(leave): edit preview and HR cancel button (FR-103)`.

## Task 7 — e2e (write only)

Needs Task 6. File: create `tests/e2e/hr-leave-corrections.spec.ts`, modelled on
`tests/e2e/request-edit.spec.ts` (helpers from `./_helpers`; own throwaway `999…` users only; never
`accrual.spec`).
1. HR extends an approved 2-hour annual leave of an employee with no balance left to a full day:
   the preview shows the unpaid amount and `edit-unpaid-warning`; save; the history line contains the
   unpaid part.
2. HR cancels an approved daily leave dated **today** (if the leave form accepts a past date, use
   yesterday): status Cancelled, the `hr-cancel-<id>` button is gone, and the employee's Home balance is
   back up by the paid amount.
Run only `npx playwright test tests/e2e/hr-leave-corrections.spec.ts --list` here; the lead runs it
after deploying the branch (Task 8). Commit.

## Task 8 — Lead: verify, deploy to :3501, docs, wrap-up

1. In the worktree: `node scripts/audit-gate.mjs`, `npm run lint`, `npm run test:unit`,
   `npm run test:deploy`, `npm run build` (stop running app containers first; never two builds).
2. `scripts/local-stack.sh use ../bj-hr-corrections` + `scripts/local-stack.sh deploy fr103`
   (applies both migrations to `:3501`), then run the e2e spec against it and a browser check in fa + en
   (Edit preview, Cancel leave, history, print).
3. Docs: REQUIREMENTS (FR-103; amendment notes on FR-15, FR-91, FR-92; fix the stale FR-13 note
   "Managers' annual leave is paid in full"), DATA_MODEL (`request_corrections.action/unpaid_before/unpaid_after`,
   edit split, `app_request_edit_preview`, `app_hr_cancel_request`, `app_approval_history_v2.unpaid_minutes`),
   PERMISSIONS (who cancels approved leave), CHANGELOG, TASKS (close the plan item; keep the D5 watch item),
   AGENT-LOG, CLAUDE.md gotcha if one emerged.
4. `/wrap-up` (PR, `pr-reviewer`); stop for the owner's "tested, merge".

## Order / parallelism

0 → 1 → 2 (SQL, sequential: Task 2 applies Task 1's migration first and patches schema.sql for both).
3 needs only 0 (may run beside 1–2). 4 and 5 need 3 and may run in parallel. 6 needs 3 and 4.
7 needs 6. 8 last (needs all). No two tasks share a file.

## Open questions for the lead — resolved 2026-12-14 (lead)

1. Spec status: approved by the owner 2026-12-14; header updated.
2. Spec §5.1 erratum: pending-approval step removed from the spec.
3. Overdraft negative-balance line: only with `leave_balances` read, as the plan says (spec §4.2 updated).
4. Two migration files: accepted (spec §6 updated). Keep them separate.
5. Preview = shape + balance only; save runs the rest (spec §4.2 updated).
6. Test accounts: **add the check.** `app_hr_cancel_request` refuses a caller for whom
   `private.is_test_account(caller)` is true with `not allowed to cancel this request`;
   `app_request_edit_preview` refuses with `not allowed to edit this request`. Add one SQL test case each
   (Tasks 1 and 2). `app_edit_request` stays as it is (out of scope; noted in TASKS).
