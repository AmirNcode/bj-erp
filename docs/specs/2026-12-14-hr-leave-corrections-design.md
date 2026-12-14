# HR leave corrections: absent after hourly leave, came to work on leave day (FR-103)

**Status:** approved by owner 2026-12-14 · **Date:** 2026-12-14 · **Tier:** Large (two migrations, ledger)
**Source:** HR feedback via owner, decisions taken 2026-12-14 (see §2).
**Amends:** FR-15 (who may cancel approved leave, and when), FR-91 (an edit may not create unpaid time),
FR-92 (strict annual cap, for HR corrections only).

## 1. Problem

1. **Absent after hourly leave.** An employee takes approved hourly leave (e.g. 2 h in the morning) and
   then does not come in for the rest of the day. HR must record the whole day as leave. Today HR can
   already turn the approved hourly request into a daily one (FR-91 edit), but when the balance cannot
   cover the extra time the edit is refused (`an edit cannot make leave unpaid` / `request exceeds
   available balance`). HR needs the extra time to use whatever balance is left and record the rest
   as **unpaid**.
2. **Came to work on an approved leave day.** An approved leave (hourly or daily) turns out not to
   have been taken. HR must cancel it and give the paid time back. Today an approved leave can only be
   cancelled before its start date (`cancel_leave_request`: `start_date > today`), so the day itself
   and anything later cannot be undone.

## 2. Owner decisions (2026-12-14)

| # | Question | Decision |
|---|---|---|
| D1 | Case 1 shape | **Extend the same request** (FR-91 edit), not a second HR-filed record. One request, one printed form. |
| D2 | Out of balance | **Keep the FR-92 per-person rule:** people with the borrow grant (`overdraft`) go negative and stay fully paid; everyone else gets the part the balance can't cover as unpaid. |
| D3 | Case 2 scope | **Full cancel, any date** (today, past or future). Re-confirmed after HR said they act the same day: missed days (weekends) must still be fixable. Partial ("came in for half the day") keeps using the FR-91 edit to shorten. |
| D4 | Who / approval | **HR, final**, gated by the existing FR-91 per-type edit permissions; reason + HR signature required; shown on the printed form and in request history; requester and approvers see it; **no SMS**. No new permission key. |
| D5 | Cancel after "Convert negatives to unpaid" | **Refuse** (§5.1 check 6). Expected never to happen; if HR hits it, they tell the owner and the case is designed then. Tracked in TASKS. |

## 3. Scope

In: approved **leave** requests (`kind = 'leave'`), daily and hourly, of other employees.
Out: work trips / errands (keep FR-91 and FR-70 as they are), pending requests (existing cancel),
one's own requests (see §4.3 and §5.2), SMS, a new permission, any change to accrual or to the
"Convert negatives to unpaid" tool.

## 4. Case 1 — HR edit may create unpaid time

### 4.1 Rule

In `private.edit_request_impl`, for a leave of a balance type (`affects_balance`), when the editor is
**not the requester** (an "HR correction"), the edit is never refused for lack of balance. The new
amount is split as follows (`v_old_paid = requested_minutes − unpaid_minutes` before the edit,
`v_minutes` = new amount):

`v_old_unpaid = unpaid_minutes` before the edit; `v_extra = v_minutes − requested_minutes`.
**Existing unpaid time never turns back into paid** (today's `strict` branch keeps it on purpose):

| `balance_rule` | Paid after the edit | Unpaid after the edit |
|---|---|---|
| `overdraft` (borrow grant) | `v_minutes` (unchanged: balance may go negative) | 0 |
| `strict` (annual, no grant), longer (`v_extra > 0`) | `v_old_paid + least(v_extra, greatest(available, 0))`, where `available = balance − pending_leave_minutes(employee, type, this request)` | `v_minutes − paid` |
| `split` (sick, other balance types), longer | `v_old_paid + least(v_extra, greatest(balance, 0))` | `v_minutes − paid` |
| `strict` / `split`, same length or shorter | `least(v_minutes, v_old_paid)` (unpaid removed first) | `v_minutes − paid` |

Example: 480 min with 300 unpaid, balance now 500, shortened to 400 → paid 180, unpaid 220.
- The split is computed by **one private helper** (`private.edit_balance_split`) used by both
  `edit_request_impl` and the preview read (§4.2), so the preview and the saved result cannot differ.
- The ledger row stays as today: `consumption` / `reversal` for `old_paid − new_paid` only.
- Non-balance types: unchanged (unpaid type = fully unpaid; other non-balance paid type = 0 unpaid).
- **Own edits** (`edit_requests_own`, editor = requester): today's refusals stay exactly as they are.
- Every other FR-91 limit stays: same family only, overlap, one hourly leave per day, hourly cap,
  working hours, approved status, lunch (FR-93).

The rule applies to **any** HR edit that grows a leave (hourly → daily, a longer daily leave, later
end time), not only the hourly → daily case: that is the same situation with different numbers.

### 4.2 What HR sees (Manage › Requests › Edit, `EditRequestDialog`)

- Below the new dates/times, a preview (owner, 2026-12-14: simpler rows): **Original request** and
  **Updated request** always; **Available balance** and the "X will be recorded as unpaid leave" line **only when the viewer is admin or has `leave_balances` read**
  (security review 2026-12-14: the split alone lets an editor work out the balance by trying dates);
  without it, a note that time the balance can't cover becomes unpaid — edit keys
  depend only on `leave_requests` read, so balances must not leak to editors who can't see them
  elsewhere. Source: new stable read `public.app_request_edit_preview(p_request, p_unit, p_start,
  p_end, p_day_part, p_start_time, p_end_time)` → `{minutes, paid, unpaid, rule, balance?, available?}`,
  gated by `private.can_edit_request`, no writes or locks (View as safe); called debounced as the form
  changes. Shape errors return the same error keys as a save.
- When **Unpaid after > Unpaid before**, a warning line: "*N* will be recorded as unpaid leave"
  (fa + en), and Save stays enabled. For `overdraft`, when the balance goes negative, the existing
  negative-balance wording is shown instead.
- The preview checks shape and balance only; overlap, hourly cap and working hours are checked on
  save, as today. The overdraft "balance goes negative" note needs `leave_balances` read like the
  other balance figures.
- Error key `requestEditUnpaid` stays for own edits; its text is unchanged.

### 4.3 Record

- `request_corrections` gets two nullable columns `unpaid_before int`, `unpaid_after int` (null on
  older rows). `edit_request_impl` fills them for every leave edit.
- The change line (`lib/leave/requestChanges.ts`: history, print, My requests) adds "of which *N*
  unpaid" when `unpaid_after > 0` and it differs from `unpaid_before`.
- The unpaid part lives in `leave_requests.unpaid_minutes` like any older unpaid part, so the Payroll
  section and the Employees **Unpaid** column must count it. The plan must check both readers
  (`app_payroll_unpaid`, the Employees balances read) and fix any that only count conversions or
  unpaid-type requests.

## 5. Case 2 — HR cancels an approved leave on any date

### 5.1 New function

`public.app_hr_cancel_request(p_request uuid, p_reason text, p_signature_data text,
p_signature_authorized boolean) returns uuid` (the new `request_corrections` id), security definer,
`search_path ''`, granted to `authenticated` only. `cancel_leave_request` is **not** changed (the
employee's own cancel, pending cancels and FR-70 travel cancels keep their rules).

Checks, in order (same error texts as `app_edit_request` where they exist; new ones get keys in
`lib/errors/db-error.ts` + fa/en):

1. Authenticated, active, same company.
2. Request exists, `kind = 'leave'`, `status = 'approved'` (else `only an approved request can be cancelled here`).
3. Caller is not the requester (`you cannot cancel your own approved leave here`).
4. `private.can_edit_request(caller, request, request.unit)` as it stands (admin passes; otherwise the
   per-type key `edit_leave_daily` / `edit_leave_hourly`, same company; `leave_requests` read comes
   via the permission dependency).
5. Reason 1–1000 characters after trim; signature present and `p_signature_authorized = true`.
6. **Converted leave (D5):** refuse with `leave was already converted to unpaid` when the type
   `affects_balance`, paid minutes > 0, and a `leave_unpaid_conversions` row exists for the same
   employee and leave type with `converted_at` (Asia/Tehran date) ≥ the request's `start_date`.
   Re-checked after the locks. The dialog shows the error text (fa + en): "This leave's negative
   balance was already converted to unpaid, so it can't be cancelled here. Tell the system
   administrator." 

Locks: `private.approval_lock(company)` **then** the `'leave:'||employee` advisory lock (CLAUDE.md
lock order), then `for update` on the request, then re-check 1–4.

Writes, one transaction:

- `leave_requests`: `status = 'cancelled'`, `decided_by = caller`, `decided_at = now`. Dates,
  minutes and unpaid minutes are left as they were (the record shows what was cancelled).
- `leave_ledger`: if the type `affects_balance` and paid minutes (`requested − unpaid`) > 0, one
  `reversal` row of `+paid`, `balance_after` from `current_leave_balance`, note `request cancelled by HR`.
- `request_corrections`: one row with new column `action text not null default 'edit'
  check (action in ('edit','cancel'))` = `'cancel'`; old_* = new_* = the request's values;
  `minutes_before = requested_minutes`, `minutes_after = 0`; `unpaid_before = unpaid_minutes`,
  `unpaid_after = 0`; reason, signature, `corrected_by/at`, `signature_consent_at`.
- `audit_log`: `leave.hr_cancel` with request id, employee, paid minutes returned, unpaid dropped.

Consequences, accepted by D3 (and by the spec author, 2026-12-14, for the delegation one): cancelling a past request changes past Payroll figures and frees the
day for a new request; it drops out of `watched_absences` (approved-only) like any cancel. A saved
approval delegation whose source is this leave stops counting at once
(`private.effective_approval_delegate` reads approved leave only): correct, the person is at work.
Decisions the delegate already signed stay valid.

HR practice (owner, 2026-12-14): HR catches both cases **the same day** and acts that day, so past
cancels and the D5 refusal are expected to be rare.

### 5.2 What HR sees (Manage › Requests)

- On an **approved leave of someone else** where the viewer has the edit key for its unit, a
  **"Cancel leave"** button (next to Edit) opens a dialog: request summary, paid minutes that will
  return to the balance, unpaid minutes that will be dropped (both from the request row; no balance
  figures), reason (required), signature pad with the
  consent tick (same components as `EditRequestDialog`). Destructive button style.
- For those requests the existing `RequestCancelButton` is not shown (one cancel per card). Everywhere
  else (pending, own requests, errands, travel HR, `leave_requests`-edit holders without an edit key)
  the current button and its `isCancellable` rule stay.
- The TS mirror for showing the button goes in `lib/leave/requestEdit.ts` (`canHrCancel(r, viewer)`:
  approved, leave, not own, has the key for its unit) with unit tests.

### 5.3 Record seen by others

- History / print / My requests: a cancel correction renders as one line "Cancelled by *HR name*:
  *reason*" (fa + en) in time order with the edit lines, plus the existing Cancelled status.
- Printed form: the cancel is a **text line** like edit lines today (edit signatures are stored but
  not printed; the cancel's is the same). Existing approval signatures stay.
- No SMS, no new notification.

## 6. Data and code touch list (for the plan)

- Migrations (plan splits them in two: edit side `…100000`, cancel side `…100001`): `request_corrections.action`, `unpaid_before`, `unpaid_after`; new
  `private.edit_balance_split`; redefine `private.edit_request_impl` (§4.1, fill new columns); new
  `public.app_request_edit_preview` and `public.app_hr_cancel_request`; redefine
  `private.request_data_request_trip_corrections` to also return `action`, `unpaid_before`,
  `unpaid_after` (return type changes → drop + recreate, check its callers) and make the "edited"
  markers (schema.sql ~21025, ~21096) ignore `action = 'cancel'` rows; grants.
- Deploy window: until the new app is up, the old app shows a cancel row as an edit to the same
  dates (0 minutes). Accepted (minutes long, cancels are rare).
  Patch `supabase/schema.sql` by diffing as CLAUDE.md describes.
- `lib/supabase/types.ts` (hand-edited): new columns + function.
- `lib/actions/leave/edit.ts` (or a sibling): `hrCancelRequest` server action, `requireCaller` first.
- `lib/leave/requestEdit.ts` (`canHrCancel`), `lib/leave/requestChanges.ts` (unpaid + cancel lines),
  `lib/errors/db-error.ts`, `messages/fa.json` + `en.json`.
- `EditRequestDialog.tsx` (preview + warning; drop any client-side split math in favour of the read), new `HrCancelRequestDialog.tsx`,
  `RequestReviewActions.tsx` (button choice).
- Docs: REQUIREMENTS (FR-103 + amend notes on FR-15/91/92), DATA_MODEL (`request_corrections`, edit
  balance rule, new function), PERMISSIONS (who may cancel approved leave), CHANGELOG, TASKS.

## 7. Tests

- **SQL** (`tests/sql/hr-leave-corrections.sql`, synthetic users, own transaction):
  - strict employee with 60 min left, approved 120 min hourly → HR edits to full day: paid 180,
    unpaid = workday − 180, ledger `consumption −60`, balance 0; correction row has unpaid 0 → rest.
  - same with 0 balance and a pending annual request of 30 min: paid stays 120, all extra unpaid.
  - `overdraft` person: full day paid, balance negative, unpaid 0.
  - sick daily lengthened past balance by HR → unpaid grows; shortened → unpaid removed first.
  - own edit (`edit_requests_own`) that needs unpaid → still `an edit cannot make leave unpaid`.
  - HR cancel of an approved past daily leave → cancelled, `reversal` = paid, unpaid dropped,
    correction `action = 'cancel'`, audit row; hourly variant; unpaid-type request (no ledger row).
  - refusals: own request, pending, errand, conversion dated on/after the start (D5; a conversion
    before the start does not block), no key for the unit (daily key on hourly leave), no
    reason, no signature, other company, already cancelled.
  - `tests/sql/sales-history.sql` / catalog counts unaffected (no new permission key): assert nothing.
- **SQL:** `app_request_edit_preview` returns the same paid/unpaid the save then stores (each case
  above), and hides balance / available without `leave_balances` read.
- **Vitest:** `canHrCancel`, change-line text for unpaid and cancel in fa/en.
- **Playwright** (own `999…` users): HR extends an hourly leave to a full day with zero balance and
  sees the unpaid warning; HR cancels yesterday's approved leave and the balance is back on Home.

## 8. Open points for the owner

- None open. D5 settled 2026-12-14 (refuse; watch item in TASKS). Noted: HR can now create unpaid annual time inside an annual request (since FR-92
  only the unpaid leave type or "Convert negatives" did). Payroll keeps counting it as an "unpaid part".
