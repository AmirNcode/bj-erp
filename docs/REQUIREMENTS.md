# REQUIREMENTS

Numbered and traceable. `FR` = functional, `NFR` = non-functional. Status: ☐ todo · ◐ partial ·
☑ done. Statuses reflect the current build: v1 (Phases 0–6) is complete and merged to `main`.

**Unreleased amendment (2026-10-19):** approval delegation is implemented locally on
`codex/approval-delegation` (one migration, `20261018011333`, applied only to the isolated synthetic
test database). References below to this amendment do not indicate a production release.
Validation/release status stays in `docs/TASKS.md`.

## Functional — Identity & Org

- **FR-1** ☑ A single **admin** (the owner) can create, edit, deactivate employees.
- **FR-2** ☑ Admin can assign/change an employee's **role(s)**, **team/department**, and **manager**.
- **FR-3** ☑ Roles: **admin, manager, employee, security**, plus **hr** (2026-08-18, FR-35).
  A user may hold more than one.
- **FR-4** ☑ Org model: company → departments (3 teams + 1 Security department) → employees, with
  a **manager hierarchy** (`manager_id` self-reference).
- **FR-5** ☑ **Managers** can edit employees that **directly report** to them (subset of fields).
- **FR-6** ☑ Employees can edit a limited set of their own profile fields.
- **FR-7** ☑ Login is **username (employee code) + password**, issued by admin. **No email
  required.** Self-service password change (Profile → Change password; verifies current password).

- **FR-35** ☑ **HR role.** A fifth role, `hr` (منابع انسانی), added to `app_role`. It reads
  company-wide (via `can_read_all`), reaches `/manage/*`, and **may add employees to any department**
  — but every account it creates is forced in-database to the `employee` role alone, so promotion to
  manager/hr/security/admin stays admin-only and an HR account can never mint an admin. HR does not
  reach company Settings or Departments. It is also a required approval step (FR-36) and owns the
  reports screen (FR-37). *(**Role, company-wide read, `/manage` access, employee onboarding into any
  department, request review/printing (FR-38), co-signing (FR-36) and reports (FR-37) all shipped
  2026-08-18.**)*

## Functional — Time-Off

- **FR-8** ◐ Configurable **leave types** seeded with Iranian statutory defaults: paid **annual**
  (~26 working days/yr), **sick**, **unpaid**. Admin can add/edit types.
- **FR-9** ☑ Per-employee, per-type **yearly allocation** (entitlement).
- **FR-10** ☑ **Balance ledger**: every allocation/consumption/adjustment is a ledger row; balance
  is derived, auditable.
- **FR-11** ☑ Employee submits a request: type, date range, **full or half day** (am/pm). Schema
  reserves room for **hourly** leave later without migration.
- **FR-12** ☑ **Working-day count** excludes configured **weekend** days and **holidays**;
  half-day = 0.5. Computed **server-side**. *(Amended by FR-41: a weekday may be off
  every other week, decided by an admin-chosen reference date.)*
- **FR-13** ☑ Paid-leave forms show the **requested duration**, **projected remaining paid
  balance**, and any **unpaid excess** before submit. A request may exceed the available paid
  balance: approval atomically consumes only the available paid minutes, leaves that balance at
  zero, and records the rest as unpaid time. Durations use the configured workday, default 8 hours.
  *(Extended 2026-08-05.)* **Amended 2026-11-12 (FR-92):** the split now follows a per-person rule —
  people whose role holds **Allow negative annual leave balance** (`annual_leave_borrow`, off for every
  role by default since 2026-11-22; no built-in Manager exception) are paid in full (balance may go
  negative), other employees cannot exceed
  available (balance minus their own pending requests, shown on the form), and only other balance types
  (sick) still split; the form shows available, not just balance.
- **FR-14** ☑ **Approval**: the employee's **direct manager** approves/rejects; **admin can
  override** any decision. Manual approval requires the actual deciding approver to supply a digital
  signature and explicitly authorize its use; rejection requires neither. The signature, consent
  timestamp, decision, audit event, and ledger update are committed atomically. *(Extended
  2026-08-05.)* **Amended by FR-36 (planned 2026-08-18):** approval becomes a chain of required
  steps rather than one decision. The manager step described here is retained as the first
  step; the ledger update moves to whichever decision completes the chain. **Shipped 2026-08-18.**
  The unreleased amendment permits attributed one-hop delegated signatures and unsigned automatic
  CEO evidence under explicit recorded authority; it never invents the CEO's signature.
- **FR-15** ☑ Employee can **cancel** a pending request, and an **approved future** request
  (`start_date` after today) — balance restored via a `reversal` ledger row. *(Pending-cancel
  shipped in Phase 2; approved-future in Phase 6.)* **Amended 2026-12-14 (FR-103):** HR cancels an
  approved leave of someone else on any date.

- **FR-26** ☑ **Hourly leave (مرخصی ساعتی).** A worker requests hours on a single date from a separate
  screen mirroring form BJ-F 50208: one date, a from-time and a to-time drawn from the company
  work-hours window, capped per day (default 4h) across that day's requests, and gated by
  `leave_types.allow_hourly` — annual and unpaid only, never sick. Overlap is time-aware, so two
  non-overlapping errands in a day are both allowed. *(2026-07-29; supersedes FR-11's "reserves room
  for hourly later" and the v1 spec's D7 deferral.)*
- **FR-29** ☑ **Request tracking numbers.** Every request carries a human-readable `1404-0042`,
  gapless per company, Jalali year **and request kind**, allocated server-side and shown on the
  employee's own requests and on approval cards. *(2026-07-29; relabelled 2026-07-30.)*
  Originally described as "the شماره on the client's paper forms" — **that reading was wrong.** The
  client has since clarified that the paper شماره is the requester's personnel number. The generated
  value is kept because it is genuinely useful, but it is labelled **شماره پیگیری / Tracking no.** so
  the two cannot be confused. Leave and errands number independently, matching the separate form books.
- **FR-28** ☑ **Replacement / cover person (جانشین · جایگزین).** Optional on both request screens,
  searchable, drawn from the requester's own department. Anyone with overlapping pending or approved
  leave is refused at submit and re-checked at approval; unavailable colleagues are shown disabled with
  the reason rather than hidden. The named person sees "you are covering X" on Home — no consent gate.
  Being named as cover never blocks that person's own leave (deliberate asymmetry, spec §2.1).
  *(2026-07-29.)* The unreleased amendment also permits eligible same-company approval delegates
  outside the department as Replacement. **Amended 2026-11-10 (FR-90):** a Replacement confers no
  approval authority, anyone's; saved delegates (Manage › Approval steps) are unchanged. No
  Replacement leaves the field null.
- **FR-27** ☑ **Monthly accrual.** Each employee has a per-leave-type policy (days earned per
  month, yearly cap, carryover cap, start month), defaulted from the leave type and editable by an
  admin. Accrual is posted lazily and idempotently, anchored to **Jalali month starts**, with the
  hire month pro-rated by calendar days and the excess above the carryover cap forfeited via an
  audited ledger row at Farvardin 1. Admins can also post it for everyone from Manage → Settings.
  *(2026-07-29; supersedes FR-8's fixed annual quota — entitlement is per employee.)*
- **FR-30** ☑ **Hourly work errand (ماموریت ساعتی).** A worker requests an off-site work trip on a
  single date from a separate screen mirroring form BJ-F 50207: departure time, return time,
  **محل ماموریت** (required) and an optional **شرح ماموریت**. An errand is **work, not leave** — it
  deducts no balance, needs no leave type, is not bound by the work-hours window, is not capped by the
  hourly daily limit, and names no replacement. It is approved by the direct manager in the same queue
  as leave, carries its own tracking-number sequence, and **conflicts with overlapping leave in both
  directions** — you cannot be on leave and on an errand at once. Teammates see it on the calendar but
  never see the location or the description. *(2026-07-30.)*
- **FR-31** ☑ **Login codes without a department prefix.** New employee codes are the personnel
  number alone (`1042`), not `departments.code || '-' || personnel_no`. Accounts created before
  2026-07-30 keep their prefixed codes and both forms log in; there is no backfill. `departments.code`
  survives as an auto-generated, unread column, and admin editing of it is deactivated pending the
  client's decision. *(2026-07-30; supersedes the code formula in the 2026-07-13 onboarding spec.)*
- **FR-32** ☑ **Explicit daily dates and requester signature.** Daily leave uses separate
  **Start date** and **End date** calendar fields; hourly leave and hourly errands remain
  single-date. Every new daily leave, hourly leave, daily errand, and hourly errand request requires
  a freshly drawn mouse/touch signature and an unchecked-by-default authorization checkbox. The
  database permanently stores the bounded PNG and records its own consent timestamp. The requester,
  direct manager, security, and admin may open it; teammates cannot. *(2026-08-05.)*
- **FR-33** ☑ **Daily work errand (ماموریت روزانه).** A worker requests an inclusive off-site work
  trip with separate Persian-calendar **Start date** and **End date** fields, a required location,
  and an optional description. It is work rather than leave: it has no leave type, replacement, or
  balance effect; may include weekends/holidays; uses the existing errand tracking sequence; and
  follows the same signed request and signed manager/admin approval flow as hourly work errands.
  Daily and hourly work errands may coincide with hourly personal leave in either filing order. Other overlapping requests conflict. *(2026-08-05.)*

- **FR-36** ☑ **Configurable approval chain.** A request requires satisfaction of every applicable
  **active step** configured for its kind, not a single decision. Steps ship seeded as
  **manager** (order 1) then **hr** (order 2), applying to all four request kinds. Whether the order
  binds is the company setting `work_settings.approval_order_enforced`, **default false** — so by
  default either party may sign first and the request completes when both have. An admin may fill any
  unfilled step but must still sign; rejection by any required approver is unilateral and immediate.
  `leave_status` is unchanged: a request stays `pending` until the chain completes, and the ledger
  consumption happens in the transaction that completes it. A non-admin may never sign a step on
  their own request; an admin may, deliberately, so a company whose admin has no manager above them
  is not stuck. If an admin deactivates every step, approval degrades to the pre-chain single
  manager/admin decision rather than becoming impossible. *(2026-08-18; amends FR-14. Spec
  `2026-08-18-hr-role-and-locale-persistence-design.md`.)*
  **Unreleased:** manual/delegated decisions select exact step IDs, including repeated manager
  roles. Explicit HR-head exemptions and automatic CEO evidence satisfy only their recorded steps;
  automatic CEO completion may precede earlier HR review, but the request remains pending until
  all required steps finish. A delegate cannot manually sign their own request. One old role-only
  approval cannot satisfy multiple ambiguous current steps; show the remaining decisions for review.
- **FR-37** ☑ **HR reports and export.** An `hr` or `admin` user gets `/manage/reports`: leave balance
  by employee, requests by period and status, absence by department, pending-approval ageing, and
  headcount by department, over a Jalali month range. Each downloads as a UTF-8-BOM CSV that opens
  directly in Excel with Farsi intact — no new dependency, reusing the existing credentials-export
  writer. Reports read through existing RLS and add no SECURITY DEFINER surface. Durations export as
  **decimal days**, not formatted strings, because HR sums and sorts them in the spreadsheet. The
  period is a URL parameter, so a report can be linked and reloaded. *(2026-08-18.)*

- **FR-38** ☑ **HR reviews and prints every request.** An `hr` or `admin` user gets
  `/manage/requests`: every request in the company in every status (pending, approved, rejected and
  cancelled), filterable by status, kind and free text over name / personnel number / tracking
  number. Each row opens `/print/request/[id]`, a printable sheet reproducing the client's own
  stationery — **BJ-F 50210(R0)** daily leave, **50208(R0)** hourly leave, **50207(R0)** hourly
  errand — with that form's own four signature boxes. Actual requester and per-step human signatures
  print with their consent timestamps; جانشین remains unsigned. Additional steps print below the
  paper boxes. The daily work errand has no photographed paper
  original and reuses the 50207 layout, saying so on the sheet. *(2026-08-18.)*
  **Unreleased:** scoped print evidence keeps exact step labels, delegated attribution, historical
  authority statement/reference, appointed delegate, submission/consent and actual automatic processing
  timestamps. Automatic/exempt steps never print a human PNG. An unreadable/missing ledger row is
  shown as unknown balance, never assumed zero.

- **FR-39** ☑ **A taken personnel number is reported on the field.** Creating an employee with a
  personnel number that already exists names the problem beside the Personnel number input, with
  `aria-invalid` and `aria-describedby`, instead of the page-level banner. Root cause of the
  original bug: the database raises `personnel number already exists`, no rule in
  `lib/errors/db-error.ts` matched it, and the unmapped-error fallback turned it into "an
  unexpected error occurred". The unique-index message and `invalid personnel number` are mapped
  too, and errors now carry an optional `field` so placement is decided once, by the rule, rather
  than at each call site. No live check as the user types — deliberately, so the company's
  personnel numbering is not probeable. *(2026-08-18.)*
- **FR-40** ☑ **Bulk holiday upload.** Admin uploads a CSV of official holidays with a downloadable
  template carrying the same four fields as the form: date, Farsi name, English name, repeats
  yearly. The date column accepts Jalali or Gregorian, disambiguated by the year (below 1600 =
  Jalali), the same rule the employee import's hire-date column already uses. The whole file is
  validated before anything is written; a date that already exists is then **updated** rather than
  duplicated or skipped, so re-uploading a corrected file is the natural fix. Written through the
  existing `holidays` admin policies — no new RPC, and one upsert statement so the set lands
  atomically. Every bad line is listed by number so a file is never half-imported, and the result
  reports added and updated counts. *(2026-08-18.)*
- **FR-41** ☑ **Weekend frequency.** A weekday may be off **every week** or **every other week**,
  because the real working week is Friday off weekly and Thursday off fortnightly. The alternation
  is anchored on one admin-chosen reference date and alternates from it indefinitely; the week grid
  starts Saturday so a whole Iranian week shares one parity. `weekend_days` keeps its meaning and is
  not migrated — `biweekly_weekend_days` defaults to empty, making the new branch a no-op on every
  existing install. The rule lives once in `private.is_company_weekend`, mirrored by
  `lib/leave/weekend.ts`. Alternating days are **full** days off; fractional weekdays are out of
  scope, and a reference date is **required** whenever any day is fortnightly — without one the
  parity is undefined, so the save is refused rather than guessed. Work errands deliberately still
  ignore weekends (FR-30/FR-33). *(2026-08-18; extends FR-12 and FR-24.)*
- **FR-42** ☑ **Approval steps may name a person, and HR may configure them.** Admin **and hr** can
  add approval steps beyond the seeded manager + HR: either another role, or a **specific person**
  searchable by name or personnel number, whose signature is then required on every request. A
  named approver who is deactivated **blocks** the step and is flagged in Settings rather than
  falling back to their role or silently disappearing from the chain. Steps beyond the four boxes on
  the client's paper stationery print in an additional-approvals strip below them. A named step's
  natural approver is that person; FR-58 later permits explicit admin override, including named
  steps. The unreleased amendment admits their valid one-hop approval delegate as well. Evidence
  rows key on the STEP rather than its role, so several named
  people may share a role without one of them completing another's step. The order-enforcement
  switch now follows `approval_steps` edit (FR-55/66).
  *(2026-08-18; extends FR-36.)*

- **FR-43** ☑ **HR sets the opening leave balance and the accrual policy.** The Add and Edit
  Employee screens show HR the same allocation, yearly-cap and monthly-accrual fields an admin sees,
  and `allocate_leave` / `set_employee_leave_policy` / `set_leave_balance` / `accrue_employee_leave`
  admit `hr` accordingly. Before this, HR created employees who then needed an admin to finish
  provisioning them — the fields were hidden purely because those functions were admin-only.
  **Role assignment, and the name / hire date / department / manager fields, stay with admin and
  direct managers** (FR-35 D4 is unchanged). **A non-admin may not do any of this to their own
  record**, mirroring FR-36's rule that nobody but an admin signs their own request; an admin still
  may, so a company whose admin is also its only HR person is not stuck. *(2026-08-19; extends
  FR-35.)*

- **FR-44** ☑ **Organization chart.** An **Organization** tab (desktop side panel; on mobile a link
  on Profile) shows every active colleague's reporting line, for **every** role. It opens on the
  viewer's own card with the chain above them and their direct reports below; any card refocuses,
  Back walks the path, and a name search jumps anywhere. It shows names, job titles, departments and
  who reports to whom — nothing else. *(2026-10-05; spec
  `2026-10-05-org-chart-and-personnel-import-design.md`.)*
- **FR-45** ☑ **Bulk employee import v2.** The template carries the client's personnel list as-is:
  supervisor **and** manager personnel numbers (an employee's manager is their supervisor if they
  have one), department code or names (missing departments are created after the uploader
  acknowledges them), and the remaining annual leave in signed days + hours. Rows may be in any
  order. The uploader must pick the date the balances were counted to; each balance becomes one
  opening ledger entry and monthly accrual resumes the following Jalali month. Each department's
  manager is derived from the file. *(2026-10-05; replaces the `annual_days` / `sick_days` columns.)*
- **FR-46** ☑ **Department codes** are 2–4 uppercase latin letters or digits, shown read-only on
  Manage › Departments and generated when missing. *(2026-10-05; codes no longer feed login codes
  since FR-31.)*
- **FR-47** ☑ **Supervisor and department manager both sign.** A `department manager` approval
  step (Manage › Approval steps, seeded **off**) requires the requester's department manager
  (Manage › Departments) as well as their direct manager — unless the department manager is the
  direct manager or the requester. *(2026-10-05; extends FR-36.)*
- **FR-48** ☑ **Negative leave balances.** An opening balance or an HR/admin balance correction may
  be below zero (bounded at one year of workdays); requests against a balance at or below zero are
  recorded as unpaid, as overage already was. *(2026-10-05.)* **Amended 2026-11-12 (FR-92):** a
  request by a **Manager** for annual leave may also drive the balance below zero (any amount).

- **FR-49** ☑ **Bulk import modes.** The uploader picks **Add new only** (default; HR gets only
  this), **Add & update** (people already in the app are updated, the file overwrites the names and
  manager of the departments it uses) or **Replace** (also: people not in the file are deactivated
  or kept — one default plus per-person override — conflicts for kept people must be answered, and
  unused empty departments are deleted; a confirmation shows the counts). "Also overwrite balances"
  is a per-upload choice. A deactivated department manager counts as none in every mode. Admin
  accounts are never touched. *(2026-10-06; spec `2026-10-06-bulk-import-modes-design.md`.)*

- **FR-50** ☑ **First-login password.** An account on an admin-issued password (new, imported,
  or reset by an admin) sees only a set-password screen after signing in until its owner picks a
  password of their own. That screen asks for the new password twice (8–72 latin characters), refuses
  the issued one, and offers sign-out. The credentials screen also prints one cut-out login slip per
  person. *(2026-10-06; spec `2026-10-06-first-login-password-design.md`.)*

- **FR-51** ☑ **HR administers employees and departments.** On anyone except an admin, and never on
  their own record, hr edits name, hire date, department, direct manager and job title, deactivates
  and reactivates, and adds or removes the `manager` role. hr also creates departments, renames them,
  sets their manager, views members and posts monthly accruals. Personnel number, password resets,
  other roles and department codes stay admin-only. *(2026-10-07; spec
  `2026-10-07-hr-employee-admin-design.md`.)*

- **FR-52** ☑ **Saved signature.** Every account may save one signature on Profile, drawn on the
  canvas or uploaded as a photo (cropped to the ink, fitted to a 3:1 box, greyscale, compressed).
  Every signature box (four request forms, both approve dialogs) opens pre-filled with it; consent
  is still ticked per signing, and the box can be cleared to draw a one-off signature. Each request
  keeps its own copy, so changing the saved one never alters past evidence. Owner-only: no hr or
  admin access. One saved with a grey background is cleaned automatically in its owner's browser
  (2026-12-22). *(2026-10-07; spec `2026-10-07-saved-signature-and-personal-info-design.md`.)*

- **FR-53** ☑ **Personal information.** Identity (national ID, birth-certificate number, father's
  name, birth date and place, gender, marital status), bank (bank, account, Sheba, card), contact
  (mobile, home phone, address, postal code, emergency contact) and employment extras
  (social-security number, education, military service, children). All optional, checksums
  enforced. The employee edits their own; hr and admin read and correct anyone's in the company (hr
  read-only on an admin); managers, security and peers never see it. Changes are audited by field
  name only. Home nudges until the core five (national ID, father's name, birth date, Sheba,
  mobile) and a saved signature exist; Manage › Employees has an "Info incomplete" filter and a
  CSV export (audited) and import (empty cell = unchanged). *(2026-10-07; same spec.)*

- **FR-54** ☑ **Clearance form (فرم تسویه حساب).** When someone leaves, hr or admin files the form
  (after the written resignation or the dismissal decision): reason (resignation, dismissal, end of
  contract, job abandonment, no longer needed), last working day, father's name and birth
  certificate number (from personal info; typed and saved back when missing). Sign-off rows come
  from a company default list that admin and hr edit (HR row always present; department, the
  leaver's own department, or a named person), adjustable per form. Rows sign in parallel with a
  remark and a signature; then a holder of the new `finance` role signs last with a settlement
  date. At 00:05 Tehran on the day after the last working day the account is deactivated and the
  person's pending requests are cancelled, whether or not the form is finished (pg_cron; a past
  date applies at once). The leaver sees their form read-only; signers see the whole form; admin,
  hr and finance see all. Opened from Manage › Employees (admin, hr) and the Home notice; printable like the paper form. *(2026-10-07; spec
  `2026-10-07-clearance-form-design.md`.)*

- **FR-55** ☑ **Admin-configurable roles and permissions.** The admin creates roles in Settings ›
  Roles (English name, no migration needed) and sets each released catalog item's permitted level
  to Allowed, Read only or Not allowed, in collapsible sections; the role then appears as a checkbox
  on employee forms. There are 19 released items; unreleased `approval_delegate` adds a twentieth
  with exactly Yes (`edit`) / No (absent) under Approval chain.
  HR, Security and Finance are editable presets seeded with today's grants; Admin, Manager and
  Employee are fixed. There is exactly one admin, who moves only by «Transfer admin» (own password and
  the new admin's personnel number); a role holder can never create or become an admin, act on
  themselves, or act on someone who holds more access than they do (managers, department managers,
  hr holders, approvers and clearance signers need the matching access too). Deleting a role lists its
  holders with a «Copy personnel numbers» button. Admin-only for good: the role editor, admin
  transfer, approval override, bulk import Update/Replace, the audit log, hours per day.
  Closes the helpdesk-role and raw-slug-checkbox backlog items. *(2026-10-13; spec
  `2026-10-07-configurable-roles-design.md`.)*
- **FR-56** ☑ **Security board, no security approvals.** Security sees, on Home (not a separate tab),
  everyone with a
  fully approved leave or errand (daily or hourly) on a chosen day, default today; pending requests
  never show; no reason or errand location. Security and admin can no longer be approval steps
  (existing ones deactivated). *(2026-10-12; spec
  `2026-10-12-client-feedback-approvals-settings-design.md`.)* **Amended 2026-11-02 (owner):** below the
  day board, a look-ahead lists approved requests starting tomorrow through 30 days out, by start date,
  so HR can update the fingerprint attendance system in advance. First step; a per-request
  "entered in attendance system" worklist may follow after HR's feedback.
- **FR-57** ☑ **One hourly leave a day, at most 4 hours.** A second pending/approved hourly leave on
  the same day is refused; `max_hourly_minutes_per_day` is capped at 240. Hourly errands unaffected.
  *(2026-10-12.)*
  **Amended 2026-11-16 (FR-93):** the cap counts net minutes (lunch break excluded), and a 0-minute
  (lunch-only) hourly leave neither takes nor is blocked by the one-per-day slot.
- **FR-58** ☑ **Admin override.** Admin is not a step. An admin's approval signs every outstanding
  step (named-person steps included, amending FR-42) and completes the request; an admin holding
  a step of their own signs only that unless they choose the override. Admin may reject any
  pending request. *(2026-10-12.)*
- **FR-59** ☑ **HR edits company settings.** Work hours, hourly cap, days off and holidays
  (`settings.edit`: admin, hr). Approval order and hours-per-day stay admin-only. *(2026-10-12.)*
- **FR-60** ☑ **Unlimited carryover.** No Farvardin forfeit; the whole balance carries over.
  Supersedes FR-27's carryover cap. *(2026-10-12.)*
- **FR-61** ☑ **Per diem on HR's step.** Optional Rial amount (`leave_requests.per_diem_rials`)
  entered when an hr step of an errand is signed. *(2026-10-12.)* Daily work errands only since
  2026-10-22: an hourly errand carries no per diem (no HR field, no own-per-diem field, refused by
  the DB) and never reaches procurement (FR-70 is daily-only). **Amended 2026-11-05 (FR-84):** HR may also
  set or change it on an approved daily trip by a correction. **Amended 2026-11-11 (owner):** "the hr
  step" is a role hr step **or a named-person step whose person holds the HR role**
  (`private.is_hr_step`); the per diem field and the FR-70 travel-booking box show on its approve
  dialog (Home and Approvals). When a chain holds more than one such step, only the **first** (step
  order) takes the per diem and the travel box (`private.request_per_diem_step`); a later HR signer
  cannot overwrite it.
- **FR-62** ☑ **Finance sees completed approvals.** `/finance` for finance and admin: approved
  requests in a Jalali month range, per diem, totals, CSV. Via `finance_approved_requests()`.
  *(2026-10-12.)* **Amended 2026-10-20 (owner review of FR-70):** leave and errands in two sections,
  "Fully approved" and "Pending approval", each with its own totals; the headline totals count approved
  only. A pending row shows the step it waits on as a label (Direct manager, HR, …), never approver
  names, signatures or the reason. The CSV covers both, with a status column. Via `finance_requests()`
  (unreleased).
  **Amended 2026-10-21:** opens on the current Jalali month through the end of the next one, so
  upcoming approved trips show without picking a month (unreleased).

  **Amended 2026-11-02 (owner):** work errands only — hourly and daily; leave never reaches
  finance (`finance_requests()` and `finance_approved_requests()` filter `kind = 'errand'`). The
  filter is all / daily / hourly; the CSV drops its Kind column.
- **FR-63** ☑ **Own personal information is view only.** Users see theirs on Profile but cannot
  change it; hr and admin edit other people's (hr never an admin's). Editing one's own needs
  `personal_info.edit_own` — admin today; FR-55 makes it a per-role switch. Applies to the form and
  the CSV import. The Home nudge no longer asks non-editors to complete it. Amends FR-53.
  *(2026-10-12.)*

- **FR-64** ☑ **Requester follows the approval chain.** On Home, each recent request expands
  («مراحل تأیید») to show every step in order: who signed and when, who rejected, and who it still
  waits on (the person, for a manager or named step; the role, e.g. HR, otherwise). Via
  `request_approval_progress(id)`, names and times only. *(2026-10-13.)*
  **Unreleased:** scoped context adds exact-step delegated/automatic/exempt evidence,
  changed configuration and historical HR-exemption/legacy-reconciliation warnings, without PNGs.
  Closed request evidence survives later approval-chain changes.

- **FR-65** ☑ **«مرخصی خارج از لیست» — marriage and bereavement leave.** At the bottom of Edit
  Employee, hr or admin grants 3 extra days of annual leave: «ازدواج» once, for a first marriage, only
  while personal info says single (the grant sets marital status to married); «فوت اقوام نزدیک» once
  per death, with a **required note** (why it was granted; optional for marriage). Each grant posts
  an allocation on the Annual Leave type; a mistaken grant is removed
  with a reversing adjustment. Not on oneself (non-admin), hr never on an admin. Table
  `special_leave_grants`, RPCs `app_grant_special_leave` / `app_revoke_special_leave`, key
  `special_leave.grant`. *(2026-10-13.)*
- **FR-66** ☑ **HR switches approval order.** hr may turn "Require the order to be followed" on or
  off; only hours-per-day stays admin-only. *(2026-10-13.)*
- **FR-67** ☑ **Person pickers choose a single match.** One search result, or an exact personnel
  number, is selected automatically; several results show «… نفر پیدا شد؛ یکی را انتخاب کنید».
  Approval-step dialog and every PersonSearch box. *(2026-10-13.)*
- **FR-68** ☑ **Head of HR enters their own per diem.** Amends FR-61. The designated HR head's own
  HR step is exempt (and their CEO step may approve at submission), so no approver is offered the
  per diem field. Their daily errand form (not the hourly one, since 2026-10-22) shows an optional per diem (whole Rials, 0
  allowed), saved at submission and not editable by them afterwards (cancel and refile; amended 2026-11-05 by FR-84: another hr holder or the admin may correct it). Only the HR head
  recorded on the request's approval policy; anyone else sending it is refused. The amount is shown
  as "Entered by requester (Head of HR)" on My Requests, the print form and `/finance` (+ CSV
  column), and audited as `set_own_per_diem`. A later hr step signer who enters per diem replaces it
  and clears the marker. *(2026-10-19.)*
- **FR-69** ☑ **Back-at-work day on request forms.** All four forms show when the requester is back:
  the next working day (weekly/fortnightly weekends and holidays skipped); the same day with a time
  for hourly requests ending before work end and for morning half days (midpoint as in
  `approval_bounds`). Display only. The approval coverage box shows only to approvers, the CEO and the
  CEO's delegate. *(2026-10-20.)*

- **FR-70** ☐ **Travel booking for out-of-town work errands (procurement → finance).** HR (an hr role
  holder or the admin, never on their own request) ticks «نیاز به رزرو سفر» on a daily work errand at
  its HR step, or after approval until the trip ends (Head of HR's exempt trips, admin override);
  missing traveller details (placeholder: full name, national ID, birth date, mobile, gender) are
  warned about, not required. Once the whole chain approves, the trip reaches procurement — a new
  Yes/No `travel_booking` permission and a Procurement preset — on `/procurement`: the traveller's
  details read live (only while the booking is open; never own trips), transport (flight / company
  car), ticket and hotel cost (whole Rials), and a note the traveller sees on My Requests (no costs).
  Booking is fulfilment, not an approval step. The direct manager extends an approved trip (new end
  date + required reason); HR alone approves (signed, may change per diem) or rejects; the end date
  moves, the booking returns to procurement, the print form keeps the signed date plus "extended to".
  The Head of HR's own extension is exempt and keeps its per diem. HR (or the requester) cancels;
  every opened booking returns to procurement to record the amount lost (0 allowed). `/finance` shows
  an approved travel trip at once (per diem + ticket + hotel + total; costs not yet recorded show "—"
  with a "booking not finished" marker) and a cancelled one once settled (amount lost only).
  A Manager-role holder may also ask to extend their own trip; HR decides. The Head of HR's own trips
  skip HR at every stage: they tick «نیاز به رزرو سفر» on their own daily errand form, and their own
  extension applies at once (exempt, per diem unchanged). **Amended 2026-11-05 (FR-84):** a date correction
  adds booking state `corrected`.
  *(2026-10-20; spec `2026-10-20-travel-booking-design.md`; owner review 2026-10-20; unreleased.)*
- **FR-71** ☐ **Sign once for several steps.** When one person can sign several open steps of a
  request (own or as a delegate; e.g. the Head of HR who is also the requester's manager), the approve
  dialog lists them and one signature approves them all (`approve_leave_request_steps`, one
  transaction; each step keeps its own signed row). With the approval order on, another person's step
  in between ends the group. Per diem and the travel tick show when the group holds the errand's HR step.
  *(2026-10-21; spec `2026-10-21-sign-once-home-details-design.md`; unreleased.)*
- **FR-72** ☐ **Full request details on Home.** "Show more" on Home's recent requests opens the same
  details as the Requests tab (procurement's transport and note included). A request stays on Home
  until its return-to-work day (hourly / same-day return: through that day); cancelled ones leave at
  once; a rejected one can be removed with **Remove** (`app_dismiss_home_request`; the Requests tab
  keeps it). *(2026-10-21; same spec; unreleased.)*
- **FR-103** ◐ **HR leave corrections (HR feedback).** (1) *Absent after hourly leave:* an HR edit of an
  approved leave (FR-91, editor ≠ requester) is never refused for lack of balance; the extra time uses
  what the balance can cover (strict annual: available = balance − own pending; split types: balance)
  and the rest is recorded as unpaid on the same request. Borrowers (`annual_leave_borrow`) stay fully
  paid and go negative. Existing unpaid time never turns back into paid; shortening removes unpaid time
  first. Own edits (`edit_requests_own`) keep the FR-91 refusals. The Edit dialog previews the original and updated request,
  and for the admin and `leave_balances` readers also the available balance and the unpaid amount
  (`app_request_edit_preview`; without that read, only the requested time and a note). (2) *Came to work
  on an approved leave day:* **Cancel leave** on Manage › Requests and Approvals history
  (`app_hr_cancel_request`) cancels an approved leave of someone else on **any date**, gated by the
  FR-91 per-type edit key of its unit, with a reason and HR's signature; the paid part returns by a
  `reversal` row, the unpaid part is dropped; refused when that leave type's negative balance was converted
  to unpaid on or after the leave's start (D5; owner to revisit if HR hits it), for own requests, for
  errands and for test accounts. History and print show a line per cancel and the unpaid part of an
  edit; no SMS. Amends FR-15, FR-91 and FR-92 for HR corrections only. *(2026-12-14; spec
  `2026-12-14-hr-leave-corrections-design.md`; branch `feat/hr-leave-corrections`, unreleased.)*
- **FR-102** ◐ **ERP tables engine — (a) Core.** An in-house, Airtable-style engine for ERP and
  later business modules (HR stays as it is). Admins build **modules → tables → typed fields** (text,
  long text, number, money, currency, date (Jalali in the UI), single / multi list, yes/no, person,
  auto-number); fields are renamed or retired (never deleted) and change type only through a dry run
  that lists the values that will not convert. Roles get **View** or **Edit** per table (plus the
  section permission **ERP: access**, `erp`). The grid sorts, filters, searches, hides and resizes
  columns (saved per person), edits in place, adds / deletes rows; a row panel shows every field and
  its History. Concurrent edits merge per cell; the same cell edited twice asks the second person
  which value to keep. Currencies are a client-defined list with a general rate; a deal rate may be
  typed per row, and money shows its Rial value. Every write is logged (replayable change log,
  client-generatable ids) for the later offline desktop app. Local only until the core is complete;
  old Sales stays. *(2026-12-01; spec `2026-12-01-erp-tables-core-design.md`; branch
  `feat/tables-engine`.)*
- **FR-102 (b)** ◐ **ERP tables engine — links.** A **Link** field picks rows of another table (any
  module; "Allow several rows" switch, off by default) and adds a **reverse field** to that table;
  a **Lookup** shows one field of the linked rows; a **Rollup** counts / sums / averages / takes the
  min or max of the linked rows, optionally only rows matching a condition (money: one subtotal per
  currency + Rial total). Values are live and read-only; lookup / rollup columns cannot be sorted or
  filtered yet. Clicking a linked row opens it over the current panel (Back returns). Deleting rows
  that other tables link to first lists those links and asks to confirm. For now every ERP user sees
  all linked data (spec `docs/specs/2026-12-07-erp-links-design.md` L4; to settle before Sales moves).
- **FR-102 (g)** ◐ **ERP tables engine — forms.** An admin builds **forms** on a table: an **add**
  form creates a row, an **update** form changes a row the person picks. A form lists chosen fields in
  order, with section headings, label and help text overrides, **required** fields (checked in the
  database) and read-only lookups / rollups / auto-number. A new per-table level **Forms** (view <
  forms < edit) lets people add and change rows **only through forms**; editors keep the grid. Update
  forms list only rows the person added or is **assigned** to (person fields marked "Counts as
  assignment"; only editors set them). Person fields can hold **several people**. History shows each
  change made through a form ("via form …"). Signed-in company users only, no public links. Spec
  `docs/specs/2026-12-07-erp-forms-design.md`; row-level visibility and an "assigned to me" screen later.
- **FR-102 (g2)** ◐ **ERP tables engine — sub-forms in link fields.** On a form, a link field can
  pick existing rows **and** add new rows of the linked table through one of that table's add forms,
  shown inline ("+ New contact"); the admin sets it per form item ("Create new rows from this form":
  Not allowed / Allowed, with form «…»). Add on an item with an open empty draft drops the draft; a
  draft with entries must be finished or removed first. The form builder's "Add all fields" adds every
  input field (automatic and computed fields stay out). Submit creates
  the new rows and the row being filled, and links them, **all or nothing** (no half-made rows); the
  link back (e.g. the contact's Current company) fills itself and is hidden in the inline form. One
  level deep, ≤ 20 new rows per submit, needs form access on the linked table; new rows are checked
  against their own form's required fields. Picking a row that already holds a one-row link elsewhere
  is refused with a sentence naming both rows (grid too). Existing linked rows are not edited inline;
  moving a contact between companies is done by an editor. Spec
  `docs/specs/2026-12-08-erp-link-subforms-design.md`.
- **FR-102 (c)** ◐ **ERP tables engine — formulas.** A **Formula** field computes a number, amount or
  date from other fields of the same row: `{Qty} * {Unit price}`, `+ − × ÷`, brackets, and the functions
  TODAY, DAYS (calendar days to a date, negative once overdue), WORKDAYS (working days, company weekend
  + holidays), ROUND (0–4), ABS, MIN, MAX. Formulas read number, amount, date, auto-number and other
  formula fields; an amount stays in the row's currency (amounts of different currency fields can't be
  combined) and can show its Rial value. Values are computed on every read, never stored; rollups and
  lookups can read formulas; formulas can't be sorted, filtered or searched. The builder suggests
  fields after `{`, checks the formula live and previews the first rows; **every error is a full
  sentence naming the field, operation or function at fault** (owner 2026-12-08). Fields a formula
  reads can't change type or be retired. Spec `docs/specs/2026-12-08-erp-formulas-design.md`.
- **FR-102 (h)** ◐ **ERP tables engine — more field types, automatic columns, English names.** Six new
  formatted types: **Email**, **URL**, **Phone number**, **Percent** (12.5 % shown, stored as a fraction;
  0–2 decimals), **Duration** (h:mm, stored as minutes, up to 9 999:59), **Rating** (stars, 3–10, default 5).
  Every table also gets four **automatic columns**: Created time / Created by / Last modified time / Last
  modified by (read-only, never retired, hidden in the grid until a person shows them, renamable and
  movable; times show in Jalali, +03:30). A new table gets them at once; on existing tables a field already
  named like one is converted in place when that is safe. **Auto-number** takes a **Next number**
  setting. The field type is chosen in a searchable, grouped picker; a blocked type change lists, in plain
  sentences, the values that would not convert. Links are only `http(s)`; `javascript:` and similar are
  refused. **Names (owner 2026-12-09):** an **English name is required** for fields, tables, forms and
  modules; the **Farsi name is optional**, and the English name is shown wherever Farsi is missing. Spec
  `docs/specs/2026-12-09-erp-field-types-design.md`.
- **FR-104** ◐ **ERP tables engine — phone format, places, default values.** **Phone** values get dashes
  by one rule (SQL `private.erp_phone_format` = TS `formatPhone`); search ignores dashes and treats
  `+98` as `0`. Types **Province** and **City** use old Sales' shared lists; a City follows one Province
  field of its table and is cleared when the province changes; a missing city is added only in ERP
  Settings › **Cities** (also rename / hide). Single choice, multiple choice and yes / no fields take a
  **default value** for new rows (forms and grid); existing rows are untouched and a cleared default
  stays cleared. Spec `docs/specs/2026-12-14-erp-places-phone-defaults-design.md`.
- **FR-107** ◐ **ERP exchange rates, form fields shown only when needed, optional view names.** A currency's rate is
  typed by hand, taken from the **market** (US dollar only: the plain Tether price of Nobitex and Wallex, read every
  day at 21:00 Tehran time and on **Update now**) or a **percent** above or below another currency. Forms no longer ask
  for a deal rate: a new amount follows Settings, and a rate already on the record stays while its currency stays.
  A form field can be **shown only when** a yes/no field is ticked or a single choice has one of the chosen options.
  Unticking asks "Unticking “Bond” will clear Bond amount and Bond expiration. Continue?" (Yes / No) and clears them; a hidden field is
  never required, and the database refuses a submit that would leave a hidden value nobody decided about. A saved view
  needs no name: it is called by its type (Grouped, Grouped 2). Open: a locked-in rate beside an up-to-date one, and a
  sub-form inside a sub-form. Spec `docs/specs/2026-12-31-erp-rates-form-rules-view-names-design.md`.
- **FR-106** ◐ **User feedback.** Everyone signed in can press **Send feedback** (side panel above Help; an icon in
  the phone top bar): one text field (2,000 characters) and up to 3 screenshots (PNG, JPEG or WebP, 10 MB each,
  recognised by content, redrawn in the browser as JPEG of at most 400 KB). The page, language, screen, browser and app
  version go with it. 10 per person in 24 hours, 100 MB of screenshots per company; not during View as. Admin ›
  **User Feedback** lists, saves and clears: *Clear unsaved* deletes everything that is not saved, never an item that
  arrived after the page was opened. Feedback is in no database dump. The home server fetches a copy once a day (text,
  screenshots, details, personnel number, no name), deletes it 30 days after a clear and in any case after 180 days.
  Spec `docs/specs/2026-12-28-user-feedback-design.md`; live steps `docs/plans/2026-12-28-user-feedback-live-steps.md`.
- **FR-105** ◐ **ERP automations, assigned work and form access.** Builders choose what starts a
  rule (a list or yes/no field reaches a value, or any field people type into is filled in, changes or is
  cleared) to fill fields or create linked rows during a save. Creation asks by default. One
  confirmation covers all sub-forms. Cancel discards the whole save. A Name list creates one row per
  name, with the source title or record number as fallback for an empty list. A rule can copy the
  inquiry number through to a sale and its first offer at revision 0. Created names lock. Adding a
  name later creates only the extra row. The ERP list and Home tile show assigned, unfinished work
  with new, due soon and overdue indicators, and the inquiry number first. Builders can limit
  individual forms by role. A copied field can be **kept up to date** until someone changes the copy
  by hand. A third action **changes the linked rows** in another table (always asks; skips finished
  rows unless the rule says otherwise, and names the ones left alone). Person fields offer only people who can open that table.
  Linked updates skip children created in the same submission. Kept links follow membership changes on the source, including changes made by fill rules. A rule cannot trigger another rule through the target's automatic name.
  Staff can switch between assigned work and unfinished rows they created manually, filter by urgency and open a record from either list. The ERP badge counts new assignments for non-admin ERP readers.
  Existing forms stay unrestricted by default. Form restrictions apply to child forms too. Editors and builders retain access.
  See `docs/specs/2026-12-15-erp-automations-design.md` and `docs/ERP-UI.md`.
- **FR-100** ☐ **ERP › Sales record fields: table editing + Excel import / export.** Settings ›
  **Fields** lists every record field: 36 built-in (read-only) and the company's own. **Edit** turns
  the table into edit mode: Farsi / English name, type (fixed once any record, deleted included, holds
  a value), Values for List (comma-separated), Show in records list, **Active** (switch off, never
  delete); new fields in the empty last row; Save / Discard above and below; all rows saved together or
  none. **Export / Import** (Excel): built-ins included in the export, skipped on import; a row updates
  the field with its key or name, a new name adds one, missing fields stay. Names are one namespace
  across Farsi and English among active fields. New permissions **Sales: record fields — edit**
  (`sales_fields`) and **— import / export** (`sales_fields_io`). The contract ledger import no longer
  creates fields: an extra column fills an active field with the same name or is listed as not imported.
  *(2026-11-30; spec `2026-11-30-sales-record-fields-bulk-design.md`; branch `feat/sales-fields-bulk`.)*
- **FR-99** ☐ **ERP › Sales change history + customer phone book (CEO feedback on FR-98).**
  *History:* every Sales write is logged with who, when and what changed (old → new): records (as
  before, plus deadline done / reopened), customers (created — also from a record form or an import —,
  edited, renamed, merged, imported, removed by an import undo, aliases), products, Settings
  (currencies, stages, fields, general, categories, cities, titles), Name matching and import batches.
  The log is append-only. Each customer and product page has a **History** tab (every Sales user;
  CEO name / phone, address and phone book values only for **Customers: create and edit** holders,
  others see "Private details changed"); **Sales › Activity** lists everything, filtered by person,
  dates and type, behind the new permission **Sales: activity log**. *Phone book:* the CEO (name +
  optional direct phone) and any number of key people — name, a **title picked from a list** (edited
  only in Settings › Customer lists, never typed), several numbers, email — plus company lines.
  *Activity description* (شرح فعالیت, free text) for every type; a third type **Private** (rank /
  category allowed for contractor and private). Complete = names, type, CEO, province, city,
  address, at least one phone number, and a rank + category pair **or** an activity description.
  *(2026-11-27; spec `2026-11-27-sales-customer-phonebook-history-design.md`; branch
  `feat/sales-customer-phonebook`.)*
- **FR-98** ☐ **ERP › Sales customer registry (CEO request).** Customers are registered once and only
  *picked* on records (no typed company names). Profile: Farsi name, one English name / abbreviation
  field, government / contractor, rank (1–5) + category for contractors (one pair), managing director,
  province + city (lists) + street address, and a contact book (person, job title, office / mobile /
  fax / other, number, optional email). Saving with gaps is allowed (draft); the customer is usable at
  once and tagged **Incomplete** until every field is filled. Typing a name lists every company sharing
  a word (duplicate check); the picker, Customers tab and Records search match word by word in any
  order. Bulk import from an `.xlsx` template (one sheet, one contact per row) with per-row Skip /
  Update / Overwrite, choices for unknown categories / cities, and batch removal. Two permissions:
  **Customers: create and edit** (also reveals CEO, address, contacts) and **Customers: bulk import**.
  English UI shows the English name when there is one. *(2026-11-26; spec
  `2026-11-26-sales-customer-registry-design.md`; branch `feat/sales-customer-registry`.)*
- **FR-97** ☐ **UI readability and desktop layout.** *(1) No iPhone zoom (owner rule):* no input, select,
  textarea or date field is ever under 16px on a touch screen, portrait or landscape, phone or iPad;
  pinch-zoom itself stays allowed. *(2) Text size per person:* Profile › Preferences has a 5-step slider
  labelled 100 · 110 · 120 · 130 · 140 %, a live sample and **Save**; the choice is saved on the profile
  (`profiles.font_step` 0–4, changed by the person only) and follows them to every device. Same scale for both
  languages, Farsi 100 % = the original size (owner, 2026-11-23 round 2). Text only:
  spacing, icons, buttons and the side panel do not scale. **View as** keeps the admin's own size; print
  pages and credential slips never scale; people not signed in get step 0. *(3) Profile tabs:* **Profile ·
  Personal info · Preferences · Account security**; Preferences holds language and text size, Account
  security holds Change password and Log out; `/profile/account` redirects to Preferences. *(4) Desktop
  layout:* every page sits in one centred 1280px column (header, tabs and content share it); full width
  (`data-wide`) only for the Employees list, the Sales records list and Finance; settings-style forms use
  annotated sections (title + explanation at the start, fields card beside it from 1024px, stacked below);
  desktop fields have fixed widths by kind (time 9rem, number 8rem, date 12rem, day + hour 18rem, short
  select 14rem, name or person 20rem, long text up to 36rem), never stretched. Phones keep full-width fields.
  *(2026-11-23; spec `docs/specs/2026-11-23-ui-readability-layout-design.md`; branch
  `claude/ui-readability-layout`; unreleased.)*
- **FR-96** ☐ **Profile tabs + self-service SMS mobile.** Profile is three tabs — **Profile** (name,
  code, photo, SMS mobile, saved signature; two columns on desktop), **Personal information** (the
  FR-53 form), **Account** (language, password; desktop Logout). On phones the Organization / Help /
  Settings links and Logout sit above the tabs and the page title is left to the top bar. Every active
  user sets or clears their own `employee_personal_info.mobile` (the SMS number) through
  `app_set_my_mobile`, without `personal_info_own`; format check only (`09…`, Persian digits and `+98`
  accepted) plus a confirmation dialog showing the number (owner: no password re-check). *(2026-11-19; spec `2026-11-19-profile-tabs-design.md`; unreleased.)*
- **FR-95** ☑ **Built-in test roles (`test-emp`).** A fixed built-in role for outside reviewers
  (first use: the SMS provider checking the link in our templates, 2026-11-18). A holder sees every
  Employee screen with their own data only: the org chart shows their management chain, themselves and
  their direct reports ("Top of the organization" disabled); no teammates (calendar, profiles, Team page
  except their own manager); nobody in the replacement picker, and nobody can pick them. Request pages
  stay visible with a notice and Submit disabled; the database refuses every request. Profile, personal
  info, signature and photo saves stay as for Employee. Wins over any other role the user holds. Any
  role whose key starts with `test-` counts, so a later `test-mgr` reuses the gates.
- **FR-94** ☐ **ERP › Sales module (RFP register, contracts, items, deadlines).** A second module,
  hidden behind seven role-editor permissions in a new **ERP · Sales** section (`sales`,
  `sales_prices`, `sales_bonds`, `sales_decide`, `sales_reports`, `sales_settings`, `project_items`;
  no preset holds them). Nav entry **ERP** → `/sales` for `sales` holders; everyone else gets a 404.
  One record per RFP / contract with a record number, buyer and client, configurable stages in two
  flows (RFP: Received → Bid decision → Technical proposal → Pricing → Ready to send → Submitted,
  closed by No bid / Lost / Cancelled; Contract: New → Current → Hold → Finish / Cancel), a named
  owner, extra fields defined in Settings, an activity log. **Items**: engineering's table of items
  and parts with permanent dash numbers (`8997-1-3`), custom columns per level, number search.
  **Prices**: unit prices per item, our price, contract value, winning bid; what was quoted is
  frozen at submission and searchable (price history). **Guarantees and payments** (bid /
  performance / advance payment; bank / Safteh / cheque). **Deadlines** derived from the record
  (proposal, quote, bond, offer validity, guarantee expiry, delivery) plus typed ones; a Deadlines
  page and a Home line. **Documents** as a checklist (no file is stored). **Reports**: pipeline, bid
  results, price history, deadline performance, CSV. **Ledger import**: the client's contract Excel
  (`.xlsx`, read in the browser), with a downloadable template, a preview, name mapping, re-import
  by record number, and removable batches. Not in v1: SMS reminders. **Round 1 of CEO feedback (2026-11-20):** clickable section title (all sections), currencies managed in Settings, "Our total price", a Products catalog that pre-fills item rows, and a Files tab per record (uploads per stage, 50 MB, any type; spec `docs/specs/2026-11-20-sales-ceo-feedback-design.md`). *(2026-11-16;
  spec `docs/specs/2026-11-16-sales-rfp-module-design.md`; built on `feat/erp-sales-module`, not
  deployed.)*
  **Inquiry register (2026-11-17, spec §16):** bulk import of the client's inquiry register (`.csv` / `.xlsx`), re-importable, merged with ledger records by number; Archived stage for old no-result inquiries; company / client picked through a lookup (new ones via "Create …" with a similar-name check); Customers tab and customer page with per-customer figures, rename and merge. Known-value inputs are picked, never free-typed (§16.5, Phase B).
- **FR-92** ☑ **Annual leave borrowing, pending-aware balances, approval details, Employees balances.**
  An employee with the **Allow negative annual leave balance** role permission (checked at action time) may request annual leave (daily and hourly)
  past the available balance: the whole amount is paid and the balance goes negative (no limit), after
  a confirm dialog on the request form; monthly accruals pay it back and a negative carries over at
  Farvardin 1. Everyone else (HR and the admin included) is **capped at available** = balance minus the
  person's own pending requests of that type; over it the request is refused and the form points to the
  unpaid leave type. Sick leave keeps the paid/unpaid split. The approve dialog shows the full request
  and balance figures (balance now, other pending, available, requested, after) to every approver. If an
  annual request exceeds availability at final approval, it stays pending. Increases to approved requests must fit the extra charge against availability. HR gets a warning
  when changing a balance that has a pending request of that type. Employees page: **Balance**, **Used
  this year**, **Unpaid** columns (Jalali year to date; visible to `people` read), no horizontal scroll
  (low-priority columns move into an expandable row on every width, Edit inside). **Convert negatives
  to unpaid** (`leave_balances` edit): a dialog for everyone below zero (bulk, with "except" by
  unticking) and a partial amount on the edit page; the balance returns to 0 by an adjustment row and a
  `leave_unpaid_conversions` row. **Payroll** section in Reports (`reports` read, CSV): unpaid-type
  requests, unpaid parts and conversions per person plus the annual balance. CSV exports guard cells
  that start with `= + - @`. The original FR-92 migration `20261112120200` moved qualifying managers' unpaid
  annual time onto the ledger. The 2026-11-22 borrowing policy preserves historical balances and
  approved requests. See `docs/specs/2026-11-22-annual-leave-borrowing.md`. Amends FR-13, FR-48 and FR-91.
- **FR-93** ☑ **Lunch break not deducted from hourly leave.** Settings › Working hours and hourly leave
  has *Lunch starts* (default 13:00) and *Lunch duration (minutes)* (default 60; 0 = none), inside the
  working hours, under the existing `work_settings` permission (HR has it). Hourly leave deducts
  `(end − start) − the lunch break inside it`; the daily cap uses that net amount. Errands and daily
  leave are unchanged (a day stays `hours_per_day`). A leave wholly inside lunch on a working day is
  filed and approved as usual (security tracks who leaves) but deducts 0 and does not use the
  one-hourly-leave-a-day slot. Going forward only: existing requests keep their minutes. *(2026-11-16,
  spec `docs/specs/2026-11-16-lunch-break-design.md`.)*
- **FR-91** ☐ **Edit approved requests, per request type.** Five role-editor toggles in a new section
  "Edit requests": edit daily leave, edit hourly leave, edit daily work trip, edit hourly work errand
  (`edit_leave_daily|edit_leave_hourly|edit_errand_daily|edit_errand_hourly`) and edit own requests
  (`edit_requests_own`); each needs `leave_requests` read, the admin always passes, the `hr` preset gets
  the four type keys. Only **approved** requests of other employees in the company can be edited (one's
  own only with `edit_requests_own`); a delegate edits only through their own role. Editable: dates,
  times, day part and the unit inside one family (daily leave <-> hourly leave, daily trip <-> hourly
  errand; both toggles needed), plus the per diem of a daily trip; never leave <-> work, leave type,
  location, description or replacement. Reason (1-1000 characters) and the editor's signature are
  required (`app_edit_request`). Same limits as a new request (overlap, hourly daily limit, working
  hours), except an edit may not create or grow an unpaid part of a balance leave (a leave of an unpaid
  type may be lengthened; **FR-92:** a Manager's edit of annual leave may push the balance further negative). The leave ledger gets a `consumption` (longer) or `reversal` (shorter) row
  for the difference. Trip -> hourly errand clears the per diem and is refused after procurement started
  booking, while an extension is pending, or once an extension was approved; hourly errand -> trip enters
  procurement. The admin's requests are editable like anyone's. All signatures stay
  valid and the signed values stay on the printed form, then one line per later change in time order.
  Requester and approvers see a line per edit; no SMS. Replaces the FR-84 gate. *(2026-11-10; spec
  `2026-11-10-replacement-paper-only-edit-requests-design.md`; implemented locally, not deployed.)*
- **FR-90** ☐ **Replacement is on paper only.** A named Replacement never receives approval authority
  (the CEO included); requests go to the original approver also while they are away. Saved delegates
  keep working. The replacement's sign-off (FR-88), Home card, calendar entry and paper box stay; the
  temporary-authority notices and CEO attestation on the forms are gone. Function signatures stay for
  the old app (`p_temporary_ceo_authorized` is ignored, the preview's `temporary*` keys are empty) and
  the migration revokes any temporary grants. *(2026-11-10; same spec; implemented locally, not deployed.)*
- **FR-89** ☐ **Form signature boxes from the approval steps.** Every approval step has a signature-box
  name (`approval_steps.box_label`, 1–60 chars), set when the step is added and editable later on
  Manage › Approval steps. The printed request form shows the requester's box, the replacement's box
  (daily leave only) and then one box per active step for the request's kind, in step order, titled
  with its box name; the box shows the signer's name, signature and time (no step number). Boxes never
  hide: unsigned ones print empty, a step the request skips prints "Not required", and daily leave
  without a replacement prints "No replacement selected". Each decision snapshots the box name
  (`leave_request_approvals.box_label`); approvals whose step was removed still print, at the end.
  Security is no longer a fixed box and the "Additional approvals" strip is gone.
  *(2026-11-09; spec `2026-11-09-form-signature-boxes-design.md`; unreleased.)*
- **FR-88** ☐ **The replacement signs the request in the app.** When a leave request (daily or hourly)
  names a replacement (جانشین), that person sees it on Home (to sign), under Requests › My requests
  ("You are the replacement") and on the Calendar, and signs it with the usual signature pad and
  consent box (saved signature pre-filled), at any moment while the request is pending or approved.
  Their signature never gates an approval step: approvers sign independently. The replacement may
  **decline** instead (optional note); the request is not rejected: it goes back to the requester
  (Home + My requests), who names someone else (a new sign request for them) or marks "no
  replacement". Approval signatures already given stay valid. The replacement reads only the
  request's explicit columns (no reason, requester signature or balances). The printed form gets the
  replacement's signature, consent time and status (pending / signed / declined).
  *(2026-11-09; migration `20261109120000_replacement_signoff.sql`; implemented locally, not deployed.)*
- **FR-87** ☐ **Unified Approvals and Finance usability.** Approvals combines the existing queue/history with authorized archive review, search/status/type filters, profile photos and personnel IDs. Preserve HR controls and approval authority; redirect old archive URLs and rename its Leave permission label. Finance uses exact Persian calendar dates, split name/ID/department columns, name/ID search, department filtering and sortable data columns; totals/CSV follow filters. Finance and Employees desktop tables use 80% of the area beside the sidebar without widening other content. Finance's separate form permission allows complete eligible work-errand forms (reason/signatures included), defaults off outside admin, and grants no leave or approval access. *(2026-11-08; approved spec `2026-11-08-approvals-finance-layout-design.md`; implemented locally, not deployed.)*
- **FR-86** ☐ **View as.** The admin alone (not a permission, not delegable) opens the app as any active
  person of the company, to check what that person sees after a fix: their nav, pages, data and permission
  outcomes, enforced by the same RLS and RPCs. Admin panel › **View as**: search by name or personnel number
  (`PersonSearch`, a role label per result); a click starts the view, never a single match on its own. Strictly
  **read-only**: the database refuses every write (`read-only transaction`), buttons stay visible and a press shows
  "Read-only while viewing. Nothing was saved." The person is not told; `audit_log` holds `view_as.start` and
  `view_as.end` (entity `profiles`, entity_id = the person). 30 minutes, each admin has one view, a new start
  ends the old one. An amber strip at the top shows "Viewing as {name} ({personnel no}) · Read-only", a language
  switch (swaps the URL locale only, saves nothing) and **Exit**, which returns to the View as tab. Sign-out is
  refused while viewing, `/admin` sends the viewer home as it would the person, accrual is skipped and the
  forced password change is not enforced. A view that ended (timeout, second browser, Exit in another tab)
  fails closed: a press on a stale page gets "This view has ended. Reload the page.", and the next load goes to
  View as with a note. No signing key and no `service_role` in the app. Trial mode (run an action, then cancel
  it) is dropped for now. *(2026-11-07; spec `2026-11-07-view-as-design.md`; unreleased.)*
- **FR-85** ☐ **Quick add to a leave balance, with history.** Edit Employee gets an always-open **Add to
  balance** section: leave type, days + hours, required reason (1–500 characters), saved at once and apart
  from the form's Save (`app_add_leave_balance`; `leave_balances` edit, never own balance unless admin,
  `can_act_on`). It raises the real balance, so the absolute field shows the new total. Add only: deductions
  and mistakes use the absolute field, which keeps no reason for now. Under each balance holding quick adds:
  total, other part + quick-added part, then each add with date, who and reason. **See history** (collapsed)
  lists the whole ledger for anyone who can see the balances. Leave balances and Monthly accrual policy are
  collapsed by default; Leave balances shows its totals while closed. Early return from leave uses this: the
  request keeps its dates. *(2026-11-05; spec `2026-11-05-approved-trip-corrections-design.md`; unreleased.)*
- **FR-84** ☐ **HR corrects an approved daily trip.** *(Gate replaced 2026-11-10 by FR-91's per-type
  permissions; delegates of an hr holder no longer inherit it; FR-91 also covers the other three types.)* On Manage › Requests, HR corrects the start date, end
  date and per diem of an approved daily work errand, with or without a booking and with no time limit:
  required reason (1–1000 characters) and a signature (`app_correct_trip`). Not while an extension is pending,
  not on overlapping dates, not on leave, hourly errands or one's own trip. A delegate of an hr holder acts as
  HR but never on that holder's own trip. The signed values stay: `request_corrections` is append-only and the
  print form shows the signed dates and per diem, then each later change in time order. Changed dates send a
  booking back to procurement (state `corrected`, old and new dates shown); a per-diem change does not.
  `/finance` marks a corrected row and the CSV has the date. The employee sees corrections on their request;
  no SMS. *(2026-11-05; same spec; unreleased.)*
- **FR-83** ☐ **First and last names, sortable Employees table.** `profiles` stores first and last name
  separately; `full_name` stays, kept equal to first + last by a database trigger, so every other screen
  is unchanged. Existing two-word names are split; any other name keeps all its words in First name with
  a blank Last name, which is the only marker that it still needs fixing (no review page). Add Employee
  and bulk import require both names; Edit lets Last name stay blank. Only the admin and `people` edit
  holders may change a name, a holder's own included; nobody else may, on themselves either. Manage ›
  Employees has First name, Last name, ID (`personnel_no`) and Hire Date columns, each sortable on the
  server, default Last name A→Z, with the sort in the URL; Persian names sort in Persian order, IDs
  numerically then text; Last name Z→A lists the blanks first. Phones get a Sort control. The import
  template and personal-info export use the two columns; old one-column import files are refused.
  *(Owner, 2026-11-04; spec `docs/specs/2026-11-04-employee-name-fields-design.md`; unreleased.)*
- **FR-82** ☐ **Profile photos.** Everyone may set their own photo on Profile (pick a file or take one
  on a phone, crop to a circle); HR (`people` edit) and the admin set anyone's on Manage › Employees ›
  Edit employee and may **lock** it so the person cannot change or remove it. The photo shows next to
  the name wherever the app lists people (employee list, approvals, Manage › Requests, Home, org chart,
  replacement and approver pickers, the side-panel profile), to every active colleague of the company.
  Initials stand in when there is none. Each photo is cropped and re-encoded on the device to a
  256×256 JPEG of at most 60 KB (any size of original; EXIF/GPS dropped); the database refuses more
  than 80 000 characters. Kept after someone leaves; every change is audited. *(Owner, 2026-11-04;
  spec `docs/specs/2026-11-04-profile-photos-design.md`; unreleased.)*
- **FR-80** ☐ **Password rule.** Every password a person or the admin sets is 8–72 characters with at
  least one digit (0–9) and one special character (printable ASCII punctuation; a space does not
  count). Existing passwords keep working until the next change; nobody is forced to change. Checked
  by the database (`private.assert_password_ok`) and mirrored in the change-password and first-login
  forms. *(Owner, 2026-11-04; spec `docs/specs/2026-11-03-admin-panel-v2-design.md`; unreleased.)*
- **FR-79** ☐ **Sign-ins and force sign-out.** Admin panel › Sign-ins lists the newest 100 password
  sign-ins and everyone holding a session (devices, last activity). The admin signs one person out on
  all devices (also on Manage › Employees › edit), or everyone except themself. A password reset by the
  admin and deactivation sign the person out too. Pages already open keep working until their token
  expires (≤ 60 min, accepted). Never signs out the admin. *(Owner, 2026-11-04; same spec; unreleased.)*
- **FR-77** ☐ **Admin panel.** The admin alone (not a permission, not delegable) has a nav item
  «پنل مدیر سیستم» with four tabs. **Overview:** people (active, never signed in, still on the issued
  password, signed in within 7/30 days), requests by type and status in a date range, approval speed
  (median and 90th percentile), requests pending over 3 days, leave by department, SMS counts.
  **SMS:** FR-78 settings and log. **System:** version, service checks, database size and biggest
  tables, recent migrations, scheduled jobs and their last run, SMS queue, newest backups (red after
  36 hours). **Audit log:** filterable `audit_log` with a before/after diff; signatures, passwords and
  secrets hidden. *(Owner, 2026-11-03; spec `docs/specs/2026-11-03-admin-panel-sms-design.md`; unreleased.)*
  **v2 (owner, 2026-11-04):** the panel is **English only** (LTR, in either app language); a fifth tab
  **Sign-ins** (FR-79); Audit log filters by **Done by** and **About** (the person a row names); System
  shows the **off-server copy** the owner's Mac reports (red after 36 h, or when a dump is missing or
  differs); pg_cron history older than 7 days is purged nightly. An error-log tab (FR-81) is on hold.
- **FR-78** ☐ **SMS notifications.** Texts go to the people who can sign the next open approval
  step when a request is filed or a step is approved, to the requester when a request is finally
  approved or rejected, and to an employee when the admin resets their password and ticks **Text it
  to the employee** (the stored text is masked right after sending). Numbers come from personal info
  (normalised to `09…`; none → logged as skipped). Modes Off / Dry run (default: logged, never sent) /
  Live. Credentials are typed in the SMS tab and never shown again. Provider adapter: Melipayamak
  (line or approved-pattern sending); the database queues and sends (pg_cron + pg_net). *(Owner, 2026-11-03; same spec; unreleased.)*
  Connection: panel username + API key over the web service (default) or a console key; a refused
  sign-in pauses live sending until the settings are saved again. *(Owner, 2026-11-16; spec §3.4a.)*
- **FR-76** ☐ **Security staff without Employee have no time off.** Security staff are a subcontractor:
  someone with the Security role and without Employee sees no Request tab (every `/request` page sends
  them Home), no **My Recent Requests** or **My Balances** on Home, cannot file a request (refused by the
  database, as is approving one filed before Employee was removed, or extending a work trip) and earns
  no monthly accrual — adding Employee later does not pay those months back. A role change shows on the
  next page load. Security + Employee keeps requests and leave. On New/Edit
  Employee the roles are on/off pill buttons (selected = filled blue with a check), with a hint
  explaining Security without Employee. *(Owner, 2026-11-03; unreleased.)*
- **FR-75** ☐ **Absence notifications per person.** On Manage › Approval steps, whoever edits the
  approval steps adds a person (name or personnel-number search) and switches on the request types
  they follow (daily leave, hourly leave, daily work trip, hourly work errand) and where they see
  them (the 30-day Home tile, the full Absences page with a day picker). Only those people see
  approved absences, filtered to their types; the admin always sees every type in Manage › Absences.
  Replaces the `absences` role permission (HR and Security presets); its holders were moved to the
  list with every type and the Home tile. Purpose: the HR clerk enters approved leave into the
  attendance (fingerprint) system so nobody is marked absent. *(Owner, 2026-11-02; unreleased.)*
- **FR-73** ☐ **Structured travel itinerary.** Procurement records the trip in sections: **Getting there**
  (flight: outbound + return legs, or **One way**; airline, flight no., from, to typed in; company car: every
  field optional), **Hotel** (one stay, **+ Add another stay** up to 10, or **No hotel** with cost 0; a cost per stay, their total goes to finance) and
  **Other notes**. «رزرو شد» needs each leg's flight no., date and departure, and each stay's name and dates.
  The traveller sees an itinerary card on My Requests and Home (never the costs), mobile-friendly, with
  **Save as PDF** / **Save as image** done in the browser. Bookings finished earlier keep the note box.
  An approved trip still waiting on procurement reads "Approved · travel arrangements pending"
  (`my_travel_pending`). *(2026-10-21; spec `docs/specs/2026-10-21-travel-itinerary-design.md`; unreleased.)*

### Unreleased approval delegation amendment

- ◐ **Saved approval delegates** (temporary windows for a Replacement withdrawn 2026-11-10, FR-90). `approval_delegate` lets natural approvers manage
  only their own saved delegate at `/settings/roles`; admin manages other principals and explicit
  CEO/HR-head identities plus actual HR-review step IDs. Role authoring stays admin-only; fixed
  Manager stays locked and gains permission only via an admin-assigned supplementary role.
  Delegates must independently be active same-company managers/approvers; CEO delegates must
  already report directly to the CEO. No borrowed authority qualifies someone for onward delegation.
  FR-55 D4/D5 and ordinary personnel-edit/read scopes remain intact.
- ◐ **Exact absence preview.** All four request forms use server preview JSON and reset consent
  on changed inputs/authority/settings. Absence windows use Asia/Tehran and exclusive ends:
  full calendar days, exact hourly times, AM/PM halves of configured `work_start`–`work_end`.
  Previewed bounds are validated/snapshotted at submission. ~~Eligible Replacement confers temporary
  authority~~ — withdrawn 2026-11-10 (FR-90): a Replacement confers nothing and the preview's `temporary*`
  keys are always empty. Errands gain no replacement field. The original approver keeps authority; no
  multi-hop or delegated self-signing is allowed.
- ◐ **CEO delegate's own new requests.** Saved/temporary CEO automatic appointments need their
  own explicit authority attestation; the request also needs requester signature and separate
  responsibility consent. The CEO must naturally own applicable steps for both leave and errand
  before authorizing that policy. *(Owner amendment 2026-10-19: no waiting period.)* The CEO
  step(s) on the delegate's own request are approved automatically **at submission**, even before
  earlier HR review; every other request needing the CEO goes to the CEO or the CEO's delegate.
  Only the explicitly designated HR head is exempt from mapped HR-review steps, so an HR-head
  delegate's request is approved at submission; non-HR delegates still need HR. Automatic evidence
  has no human signer/PNG or per-diem self-approval. Other required steps still govern overall
  approval, absence activation and ledger use. Re-designating a former CEO never revives their old
  attestation.
- ◐ **Concurrency.** Authority is evaluated at submission/decision time only. Company approval lock
  precedes employee leave lock; caller/company authority is rechecked after waiting and timestamps
  use actual post-wait time. Shared finalization prevents duplicate consumption.
- ◐ **Scoped inbox and operations.** Named/custom-role approvers and delegates reach authorized
  Home/Manage inbox actions through live capabilities; no broad personnel permission is required.
  Exact-step decisions refresh the queue when another step remains for the same actor. Like before,
  the queue and badge show only requests the caller can act on now (later steps wait for earlier
  ones when approval order is enforced). Delegates and role-step holders read full request rows
  only while pending, or for requests they decided.

Contract: `docs/plans/approval-delegation-rpc-contract.md`; policy:
`docs/specs/2026-10-17-ceo-delegate-approval-design.md`. Credential/session hardening is explicitly
deferred: retained initial credentials or sessions can impersonate principals/delegates, and password
reset does not revoke sessions. Preserve this residual risk without adding an activation gate;
password resets remain admin-only.

## Functional — Visibility (see also PERMISSIONS.md)

- **FR-16** ☑ **Employee** sees only **their own team's** time-off + their own requests.
- **FR-17** ☑ **Every manager** sees **company-wide** time-off (read), edits/approves only reports.
  Unreleased delegation adds approval-only access to another principal's exact eligible steps;
  it does not broaden the manager's profile-edit authority.
- **FR-18** ☑ **Security** staff see **everyone's** calendar and time-off (read-only).
- **FR-19** ☑ **Admin** sees and edits everything.
- **FR-25** ☑ A leave request's free-text **`reason` is private**: visible only to the requester,
  their manager, security, admin, and — since 2026-08-18 (FR-38) — **hr**. NOT to teammates. The team calendar shows coworkers' dates +
  status only. (Decided 2026-06-23; enforced in the Phase 3 team-calendar read path via the
  reason-less `team_leave_calendar` view — see PERMISSIONS.md.)
  The unreleased amendment also exposes authorized request context to applicable natural named/
  department/role approvers and valid delegates, without granting broad profile or ledger read.

## Functional — UI / App shell

- **FR-20** ☑ **Home page = status board** (notification surrogate): employee sees own request
  statuses, balances, and **My Team** (manager, teammates, role/title context, upcoming time-off);
  manager additionally sees a pending-approval queue + reports' status.
- **FR-21** ☑ **Bottom tab bar**, role-driven. v1: Home · Request · Calendar · Profile/Settings;
  Admin & Manager get a Manage/Approvals tab. Future roles inject their own tabs.
  Unreleased approval capability checks also expose the inbox to named/custom-role approvers and
  effective delegates, independently of broad role-name gates.
- **FR-22** ☑ **Calendar view** of time-off, scoped by the viewer's visibility (FR-16–19).
  Supports both agenda/list and month-grid views; month cells show per-day off counts, visible names
  with overflow, and selected-day return-to-work details.
- **FR-23** ☑ **Settings**: switch language **Farsi ⇄ English**. The Persian (Jalali) calendar is
  the only calendar used by every picker and date display; it is no longer configurable. Calendar
  labels/digits follow the selected language, while user names are not translated. *(Calendar
  preference removed 2026-08-05.)*
- **FR-34** ☑ **The chosen language persists across every entry into the app.** `language_pref` is
  currently written by Settings and read by nothing that decides the locale, so any URL without an
  `/en` prefix — most importantly the PWA's `start_url: '/'` — renders Farsi regardless of the
  setting, which is why Settings can show English while the app shows Persian. The stored preference
  becomes authoritative **at entry** (carried by a `bj-locale` cookie plus an `app_locale` JWT claim,
  neither costing a database round-trip), while an explicit `/en` prefix in the URL still
  wins so deep links and the switcher keep working. `accept-language` stays ignored deliberately: a
  device's browser language must never override a worker's choice. **Accepted edge:** under
  `localePrefix: 'as-needed'` next-intl normalises `/fa/x` to `/x` before the app sees it, so a user
  whose preference is English cannot reach the Farsi UI by typing `/fa/…` — the preference wins,
  which is the point of the fix. *(2026-08-18.)*
- **FR-24** ☑ Admin can edit **work settings** (weekend days; default `[Friday]`) and the
  **holiday list** (add/edit/delete) at `/settings` (was `/manage/settings` until 2026-10-05). Editor shipped in Phase 6; the
  authoritative Iranian 1404–1405 dates are entered in-app (placeholder seed retained).

## Non-functional

- **NFR-1** ☑ **Responsive** for mobile and desktop; **detect** device (UA + viewport) so future
  modules can serve mobile-optimized forms vs desktop dashboards.
- **NFR-2** ☑ **PWA**: installable to home screen; **persistent session** ("log in once").
- **NFR-3** ☑ **RTL** correctness in Farsi; clean LTR in English.
- **NFR-4** ☑ **Portability**: no proprietary cloud lock-in in data/auth; the app self-hosts
  Supabase + Next.js with config-only changes. Since 2026-09-29 the host is Liara (self-hosted
  Supabase on a cloud VM). The on-prem target was retired on 2026-10-04.
- **NFR-5** ☑ **Security**: RLS on all employee-data tables; passwords hashed by Supabase Auth;
  **audit log** of admin/manager changes; minimize sensitive PII. National ID and bank details are
  stored since FR-53 (2026-10-07), in their own table (`employee_personal_info`) readable only by
  the owner, hr and admin; database backups therefore hold them and belong on encrypted storage.
- **NFR-6** ☑ **Performance**: target a few hundred employees comfortably; list/calendar queries
  indexed. App-tab routes are prefetched after login and each page exposes a manual update pill for
  explicit refresh when fresher data is needed. Approver pages (Home, approvals) poll the queue
  every 60 s while visible and on return to the foreground, and offer a refresh banner on new requests.
  Requesters with a pending request get the same polling (any page) and a banner when it is approved
  or rejected.
- **NFR-7** ☑ **Accessibility**: keyboard-navigable, adequate contrast, labelled controls; touch
  targets sized for factory-floor phone use.
- **NFR-8** ☑ **Documentation** stays current (CLAUDE.md, this file, DATA_MODEL, PERMISSIONS,
  TASKS, CHANGELOG, specs) so any agent can resume cold.

## Out of scope (v1)

Push/SMS/email notifications · payroll calculation · attendance/check-in · shift
scheduling · performance · recruitment · the non-HR modules (QC/finance/procurement). All are on
the roadmap (PLAN §6) and the schema is designed not to block them.
