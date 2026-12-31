# TASKS

Open work only. Finished work lives in `docs/CHANGELOG.md` and git history, so delete an item when
it closes instead of ticking it. Status: ☐ todo · ◐ in progress · ⊘ blocked.

## FR-107 ERP exchange rates, form rules, view names (live 2026-12-31, [PR #70](https://github.com/AmirNcode/bj-erp/pull/70))

- ☐ **Owner:** set US Dollar to **Market** in ERP Settings › Currencies and read the line above the table. Not known before that: whether the Liara server reaches Nobitex and Wallex.
- ☐ **Owner:** in the forms with Bond, set "Show only when Bond is ticked" on the amount and the expiration.
- ☐ Decide after the owner's CEO call: a locked-in rate beside an up-to-date value (spec §8).
- ☐ Own spec: a sub-form inside a sub-form (inquiry → customer → person), agreed 2026-12-31.
- ☐ Euro stays by hand until there is a source for it.

## FR-106 user feedback (live 2026-12-28, [PR #63](https://github.com/AmirNcode/bj-erp/pull/63))

- ◐ Live steps (`docs/plans/2026-12-28-user-feedback-live-steps.md`): done by the owner 2026-12-28. Checked 2026-12-29: the timer pulled by itself, the daily backup holds no feedback data. Left, when it suits: a restart of the home server without signing in.
- ☐ Review leftovers, minor: (a) after "Load more" the number on Clear can include reports that arrived since the page was opened; Clear still leaves those alone. (b) A hand-made call with half an emoji could put part of its own text in the database log. (c) A hand-made JPEG with huge dimensions could slow the admin tab; only signature and size are checked. (d) `liara/backup.sh` run by hand in a terminal may skip the feedback clean-up (needs `</dev/null`); the timer is fine. (e) The dump test misses a `pg_dump` split over several lines. (f) After a send that hangs is closed, other saves in that browser tab, a second report too, wait until it ends: Next.js runs server actions one after another. The cure is an upload route that can be cancelled.

## Small display follow-ups (2026-12-28)

- ☐ Approvals › History cards keep buttons at a fixed half width on phones; check them at larger text sizes (the pending cards were fixed).
- ☐ Home › My team leaves out custom roles (`get_my_team_directory()` returns built-in ones only), so someone with only a custom role shows "—". Needs a migration; decide first whether teammates may see them.

## Browser specs out of date (first full look, 2026-12-25, demo sandbox)

The app was right wherever it was checked by hand; fix the specs, or the app where marked "check".

- ☐ `leave.spec` step 10: expects an over-long leave to become unpaid; the app now refuses it with a limit message (FR-92).
- ☐ `hr-role.spec` "needs both the manager and HR": test id `chain-<id>-manager` is gone (see "e2e testid contract broken" below).
- ☐ `department.spec` "manager cannot reach the new-department page": access is refused correctly, but the redirect goes to `/home` / `/organization` and aborts the spec's next `goto`.
- ☐ `department.spec` "adds a department and hires into it": `code-preview` not found.
- ☐ `hr-leave-corrections.spec`, both tests: no `edit-unpaid-warning`; `progress-toggle-<id>` never clickable (hangs 5 min). **Check the app too:** first time this spec ran.
- ☐ `bulk-import.spec` "import modes": stuck at `import-ack-departments` (hangs 3 min). **Check the app too.**
- ☐ `hr-role.spec` "prints its paper form": failed once of three (search box text lost), passes on a fresh sandbox. Not reproduced on 2026-12-28 (13 of 13).
- ☐ `sales-files.spec`: the test sends a buffer over Playwright's 50 MB limit; not looked into further.
- ☐ `sales-remove.spec`: matches a hidden phone link; not looked into further.
- ☐ `seed-roles.spec`, manager and security: fail on `nav-manage`; not looked into further.
- ☐ `team.spec`: the click on `role-manager` is blocked (hangs 2 min); not looked into further.
- ☐ `weekend-frequency.spec`: no `h1` (hangs 3 min); not looked into further.
- ☐ `trip-correction.spec` "goes back to procurement": no `travel-tick` (hangs 4 min); seen once only, not looked into further.
- ☐ `approval-step-person.spec` and `replacement.spec`: fail when repeated on one sandbox, because they find people left by their own earlier run.
- ☐ Not run on 2026-12-28: `leave`, `department`, `hr-leave-corrections`, `bulk-import`, `accrual`, `view-as`, `hr-role` "needs both the manager and HR". `trip-correction` ran once, not repeated.

## FR-103 HR leave corrections (built, branch `feat/hr-leave-corrections`, owner-tested on :3501)

- ☐ **Watch (owner, 2026-12-14):** HR cancel of a leave whose negative balance was already converted to unpaid is refused (spec D5). If HR ever hits it, design the fix then (undo the conversion vs keep it). Same gap exists for FR-91 edits that shorten such a leave.
- ☐ `app_edit_request` does not refuse a `test-*` caller (`private.is_test_account`); FR-103's new functions do. Decide whether to add it there too.

## Faster signed-in reads and automatic signature cleaning (PR #58, deployed 2026-12-22)

- ☑ Before / after comparison done 2026-12-27 (AGENT-LOG): Home's data p50 −26 %, p95 −52 %; the page shell's median unchanged, its p95 −29 %; Umami TTFB about the same (p75 1.95 → 1.91 s). The −30 % and 1.6 s targets were not met.
- ☑ Home CLS p75 is 0.061 (n 191), down from 0.142 since the grey-signature card went away, which fits it being the main cause. Not fully back to 0.044, and 0.112 on 12-27 alone (n 47): look once more in a week.
- ◐ **Live on Liara since 2026-12-27 23:21 UTC:** PostgREST keeps idle database connections for an hour (`PGRST_DB_POOL_MAX_IDLETIME`; the default 30 s made more than half of page loads pay ~380 ms for new ones). Left: after two working days, compare the `perf` log with the numbers in `docs/plans/2026-12-27-rest-pool-idle-live-steps.md` §5 (undo steps are there too).
- ☐ `app_approval_history_v2`: check `has_perm` once instead of per decided request (live mean 1.76 s, growing with every request; migration).
- ☐ `app_approval_queue`: last to finish in 121 of 134 Home loads over 1 s; find what it spends per pending request.
- ☐ `/manage/approvals` layout shift: CLS p75 0.062 → 0.265 since 2026-12-24 (n 90). Suspected: PR #58, which changed that page and the saved-signature hook; not proven.
- ☐ Optional: photo uploads still use `whitenBackground` (with a preview), which can leave dark patches where the photo has a shadow; the steps in `whitenSavedSignature` could replace it.

## Request forms and page speed

- ☐ Run the Request browser specs on the isolated stack. Check that saved signatures prefill across tabs, consent resets, and the submitted request and confirmation appear together after refresh.
- ☐ After deployment, follow Part C, Task 10 of `docs/plans/2026-12-12-request-tabs-and-page-speed.md` for redirect, font, tab and server timings, then compare Umami vitals after seven days.

## Usage statistics — Umami (branch `feat/umami-analytics`, worktree `../bj-umami`)

- ◐ Built 2026-12-10, PR open; merge when the owner says. Umami → bjeng.app → Replays & Heatmaps already on (owner 2026-12-10: sample rates 1, mask moderate, max 5 min). After the Liara deploy the owner checks a visit, a replay (typed input masked, password boxes blank) and the personnel-number tag.
- ◐ 2026-12-11: replays were all "Replay unavailable" (snapshot uploads > ~50 KB stall Liara → stats server) → recorder upload cap 20 KB (`public/stats/recorder.js` `m=2e4`) + one connection per forward (`postFresh`), on branch `fix/liara-pull-deploy`. After deploy: owner opens a new replay; check the app log for `stats: record upload not delivered`. If it shows, the stall threshold dropped further.
- ◐ 2026-12-12: admin left out of the stats (branch `fix/stats-skip-admin`). After deploy: an admin visit on bjeng.app adds no session in Umami; optionally delete the admin's old sessions on the stats server.
- ☐ `app/stats/api/websites/[id]/recorder/route.ts` fails silently: log one `stats:` line when the settings cannot be read (an outage like 2026-12-21 left no trace).
- ☐ Heatmap page background: not possible with bj's framing rules (decided 2026-12-11: keep `frame-ancestors 'none'`); revisit only if Umami adds snapshot-based heatmaps.
- ☐ Later, if wanted: custom events (request filed, approval signed) + goals; `umami.captureException` once bj has error boundaries.

## Liara deploys stall on the international link (2026-12-11)

- ☐ Run 48823002756 (PR #49) was cancelled at the 25-minute job limit while `scp` was still sending the 134 MB release (21.7 MB arrived ≈ 14 KB/s; the previous run took ~8 min in total). Measured the same day: transfers **into** the VM from abroad ≈ 10 KB/s (5 MB scp from Canada), while downloads the VM starts are fast (Cloudflare 5.4 MB/s, GitHub 1.35 MB/s). The server itself is healthy (disk 66 %, RAM ok, app `f8acab8` up, health 200). Options: re-run when the link recovers, or change the deploy so the VM **pulls** the release (e.g. a short-lived GitHub artifact URL) instead of the runner pushing it. Leftover partial file: `/var/lib/bj-deploy/incoming/3cef1ca….tar` (21.7 MB, owner may delete).

## FR-105 and ERP UI redesign

- ◐ [PR #57](https://github.com/AmirNcode/bj-erp/pull/57) deployed at c44c84b. Owner to test ERP live before staff rollout, including Farsi wording, restricted forms, unopened counts, Manage fields, switching the primary field and expanding a busy calendar day.
- ☐ Owner to check **Also change finished rows** on Bid after cancellation. Enabling it can reopen other finished sales too. Bid → No bid refreshes the decision date and person as agreed.
- ☐ Deferred design work includes the two-step field type picker, currency side panel, Options editor restyle and Access member counts. Phase 7 removes old links only after launch sign-off.
- ☐ Row-level read limits for Forms users remain deferred (D20). Keep real prices and costs out of linked records until field visibility is enforced.
- ☐ **Agreed order after it (owner, after the CEO meeting):** (1) scan and clean the Liara VM disk (~6 GB free; each file is stored twice, volume + mirror), then the **Attachment** field with files on the VM; (2) **Items field** + technical offer
  revisions (from 0, several per sale); (3) **hiding linked prices and costs** (costs: Sales Engineer Manager and CEO only), before any real price is entered.

## FR-102 ERP tables engine

- ☐ Eleven non-ERP `tests/sql` files fail on a live-data DB (same failures without the ERP migrations): admin-free-personnel-no, admin-panel-v2, approval-delegation, client-feedback-2026-10-12, fr52-53, fr55, sales-fields-bulk, sales-files, sales-history, unpaid-conversions, view-as — they assume a synthetic DB; make them data-independent or document it.

- ☐ Column drag not yet tried on a real phone / tablet (long-press, scroll blocking) or on Windows (Alt+← is the browser's Back; the grid cancels it, unverified).
- ☐ Future views include kanban. Calendar and grouped views are part of the redesign.
- ☐ Check the remaining form screens on physical devices and watch for a recurrence of the update-form “Nothing changed yet” issue.
- ☐ (g) follow-ups: `DateEditor` and the currency picker in forms have no `invalid` / `describedBy` (a required date can't take focus on error); the Saved panel shows a count for link fields, not names.
- ☐ (g) review leftovers: `app_erp_my_rows` checks `erp_can` / `erp_row_mine` per row (one check per table + a `cells` index when tables grow); a form holder's link from their own row writes the reverse side on rows they can't pick, without the target table's access check (as edit holders today, links L4) — settle with permissions before (h).
- ◐ (c) Formulas built 2026-12-08 (spec `docs/specs/2026-12-08-erp-formulas-design.md`, plan `docs/plans/2026-12-08-erp-formulas.md`): owner tests on `:3502` (demo: Sales items › Line total, Records › Bid total / Days left / Working days left). Not checked by the agent: editing an existing formula, the phone width, a server-side `bad_formula` message (the live check catches errors first).
- ◐ (h) **Field types, automatic columns, English names** built 2026-12-09 (spec `docs/specs/2026-12-09-erp-field-types-design.md`, plan `docs/plans/2026-12-09-erp-field-types.md`): owner tests on `:3502`.
- ☐ Other field requests include Button, Barcode and a choice of watched fields for Last modified. See FR-105 above for the current order of projects.
- ☐ Check whether `private.erp_prefs_clean` drops stale filter operators after a field type change.
- ☐ (c) review leftovers (low): `erp_formula_expr` splices the operator unquoted (unreachable today; whitelist it next time the function is redefined).
- ☐ (c) follow-ups: Farsi field names inside the LTR formula box render with mixed direction (text correct); `WORKDAYS` loops day by day (measure inside big rollups once real data exists); a read-only formula on a form can show values computed from fields the form omits — settle with field hiding before (h); History shows no formula text.
- ☐ Future product specs templates store specs per product kind and share Parts across products.
- ◐ **Sub-forms in link fields** built 2026-12-08 (spec `docs/specs/2026-12-08-erp-link-subforms-design.md`, plan `docs/plans/2026-12-08-erp-link-subforms.md`): owner tests on `:3502` (demo: Customers › form «Add customer» with Contact people + «New contact»; one demo contact already at a customer to try the refusal). Not checked by the agent: a signed-in pass by eye (fa / en, desktop), the builder's "New rows use form" select (e2e builds forms through SQL), the grid / row panel refusal sentence (no automated test).
- ☐ FR-104 limits, low: typing `98912…` without `+` does not find `+98912…`; an update form with City but no Province can answer "city not in this province" until reloaded if someone changed the province meanwhile; a browser tab opened before the release that saves a list's options drops that field's default.
- ☐ (g2) follow-ups: "a similar contact exists" warning when adding a new row (A16); "+ Add new" in the grid / row panel link picker (A2); refusal names must fall back to "another row" once row-level visibility exists (A18); one child form under two link items of one parent hides both back-links (lead call); the lock-order (A19) test is a static check only.
- ☐ Later (owner 2026-12-07): **row-level visibility** (people see only rows they created / are assigned to; heads see all) using `private.erp_row_mine`; the **"assigned to me"** screen on the ERP page (backend `app_erp_my_rows` exists); a link picker rule for row-level access.
- ☐ (b) Links: owner checks on `:3502` (Records → Customer link, Customer city lookup, Won total rollup in the demo seed); signed-in browser pass in fa / en / phone not done by the agent.
- ⊘ (b) UI polish on hold (owner 2026-12-07: features first, UI/UX shaped later around users' tasks): code-only review `docs/design-review/2026-12-07/report.md` W3–W11 open (W1 skipped by owner, W2 fixed). Re-review when the UI is near final.
- ☐ Before staff enter real data (shipped as a known gap, owner 2026-12-09): linked data is open to every ERP user (links spec L4, §9) — per-field hiding for prices / private customer fields.
- ☐ (b) security review 2026-12-07, low: `app_erp_delete_rows` locks rows, then other tables `for share`, then rows again (breaks table-before-row order; a deadlock returns `erp: conflict busy`); client-chosen ids (`create_row p_id`, link `reverse_id`) collide without a company filter → existence oracle across companies (pre-existing pattern from the core).
- ☐ (b) follow-ups: `RollupConfig` ↔ `FieldDialog` circular import (`DecimalsSelect`); unused `erp.row.deleteRowTitle/Body` copy; link picker not full-screen on phones; no unit test for the 1 000-id request cap.
- ☐ Low priority, after the core: in-app notifications (banners + bell with a red count) and basic automations. No SMS for now.
- ☐ Not covered by the e2e yet: builder UI (add field, change type, access dialog), `/erp/settings` editors, phone layout, View as.
- ☐ Security review 2026-12-02, low: `erp_ops` replay is bound to the actor but not to the function / target, and `erp_ops.result` (row snapshots) is never purged — bind `fn` + target and add a retention job before staff enter real data (shipped as a known gap, owner 2026-12-09).
- ☐ Design review left these views unreviewed: Change type / Access / Currency / Name dialogs, Retired fields, delete confirms, conflict note, View as, Sort / Hide popovers, phone "Filter and sort" sheet, a non-builder's home.
- ☐ Number / money editors show the typed fraction digits when at rest (max 4), not the field's decimals: the editors don't receive `decimals` (W11 note).

## FR-100 record fields table + import/export (2026-11-30, branch `feat/sales-fields-bulk`)

- ☑ Merged (PR #43) and live on Liara 2026-11-30.
- ☐ Ledger import writes raw text into a matched Number / Date / List field with no type check (old behaviour, easier to hit now that Farsi headers match). FR-101 blocks bad values; fix there or sooner.
- ☐ Leaving Settings › Fields with unsaved edits through an in-app link (not a Settings tab switch) is not guarded.
- ☐ Not yet verified: the Save error display (red row + reason) and the real Settings page signed in (agent could not sign in); the e2e `tests/e2e/sales-record-fields.spec.ts` has never run.

## FR-101 single record import (owner decisions 2026-11-30; after FR-100 merges)

- ☐ Spec, then build. Owner decisions so far:
  - **One template and one import** replace both the contract ledger and the inquiry register imports.
  - **Columns** = the Record fields table only, built-in fields included. That table is the source of truth: the import never creates fields.
  - **New columns:** the uploader is told and either continues without them or cancels and adds the field first.
  - **Similar headers** (e.g. "Enquiry Date" vs "Inquiry Date"): the uploader is asked to merge with the existing field or cancel. A merge is **remembered** as an alias of that field.
  - **Retired fields:** a column matching a retired field counts as an unknown column.
  - **Bad values:** a value that does not fit its field's type (bad date, number, or List value) **blocks the import**.
  - **Guarantees and payments** (PBG / APG blocks, Payment 1…n) are not imported; they will become record fields later.
  - **Row kind and stage:** a built-in **Stage** column (stage names from Settings › Stages) decides bid vs contract and the stage. It replaces the Status / Result phrase guessing and the cut-off date.
  - **Currency:** one Currency column for every price on the row.
  - **Where:** Import and Export sit on the **Records page** for all records, not in Settings. Records are the merge of the contract ledger and the inquiry register.
  - **Export rows:** what the Records list shows with its current filters and search (no filter = every record); deleted records are never exported. The file doubles as the import template.
  - **Permissions:** two new role switches, **Sales: records — export** and **Sales: records — import**.
  - **Prices:** price columns (Our total price, Contract value, Winning bid) follow Sales prices. They appear only in the export of someone who holds it. On import, price columns are refused unless the uploader holds Sales prices at edit. Guarantee values follow Sales guarantees the same way.
  - **Old imports:** Settings › Ledger import and the inquiry register import keep working until FR-101 lands, then FR-101 removes them. Their past imports stay removable from the Records page import history.
- ☐ Open for its spec: company type (G / C) and in-charge person columns; matching existing records by Record no.; what happens to the old templates and to the "remove import" batches.

## Sales List fields + Products page (2026-11-29, PR #39)

- [ ] **Come back later (owner, 2026-11-29): a place to manage item columns.** Settings › Extra fields no longer lists item columns, so nothing can rename an item column, retire / reactivate it, or add values to an existing item List. A retired column that still holds a default on a product makes every save of that product fail. Owner's choice for now: leave it; when picked up, likely on the product page's columns table.
- [ ] e2e `tests/e2e/sales-products.spec.ts` updated for the new-product page but not run.
- [ ] A product save that fails after its new columns were made leaves those columns in the library (a retry reuses them; not atomic).

## FR-99 Sales change history + phone book (2026-11-27, branch `feat/sales-customer-phonebook`)

- [ ] Owner / CEO check on `:3501`, then merge on the owner's OK.
- [ ] Admin: grant **Sales: activity log** to the CEO's role (Settings › Roles) after deploy.
- [ ] e2e spec for the phone book form and the History tab (checked by hand on `:3501`).
- [ ] Customers registered before 2026-11-27 have no history (shown as "Registered before history began").
- [ ] History rows for stages, currencies and general settings show raw field keys (`decimals`, `warn_days`, …): add `history.field.*` labels.

## FR-98 Sales customer registry (2026-11-26, branch `feat/sales-customer-registry`)

- [ ] Owner / CEO check on `:3501` (or Liara after merge): add a draft customer, complete it, picker "Create …", import a small file.
- [ ] e2e spec `tests/e2e/sales-customers.spec.ts` (add draft → complete → picker Create → small import) not written; the flow was checked by hand in the browser on `:3501`.
- [ ] Known gap (older than FR-98): removing an old ledger / inquiry batch still deletes *pre-FR-98* hand-made customers created after it and unused (all old rows have `updated_by` null). Tie the delete to the batch (record the creating batch on ledger/inquiry imports too) if this matters.
- [ ] During the deploy swap only: the old app's typed buyer + buyer type no longer fills an empty customer type (minutes-long window; no action needed after deploy).
- [ ] Review the seeded city list (396 county seats, written from memory; uncertain towns left out — e.g. Karun, Bavi, Hamun, Bahestan): fix or add in Settings › Customer lists.
- [ ] Several rank / category pairs (2026-11-26): the customer import still takes one pair per row (the main pair); add extra pair columns if the CEO wants them imported.
- [ ] e2e for the customer form should also cover: Add rank / category rows, the name-match dropdown + Escape.
- [ ] Owner: every existing customer starts Incomplete — fill the data in the form, or import it with the template (action Update).

## Speed on slow links (spec 2026-11-24)

- ◐ Gateway restarted 2026-12-12 22:26 UTC (owner OK): keep-alive + zstd now live (18 → 1 connection, page + files 14 s → 5 s from Canada). Watch for stall reports from Iran; revert copy `/var/tmp/Caddyfile.loaded-until-2026-12-12` on the VM. Deploys still don't reload Caddy by themselves: plan `docs/plans/2026-12-12-request-tabs-and-page-speed.md` step 2.2.
- ◐ **Part 1 — Liara Caddy:** step 1a (keep-alive + zstd) applied on disk 2026-11-24, **live since 2026-12-12** (see above) (PR #33, owner applied the Caddyfile on the VM, run 45445230881). Owner: test from an Iranian mobile network, the office network and Canada (spec §5). Iran OK → step 1b (`protocols h1 h2`, plan Task 2; again needs the Caddyfile applied on the VM before CI deploys) + update the HTTP/1.1 paragraph in `docs/DEPLOY-LIARA.md`. Iran stalls → revert.
- ◐ **Parts 2–3 merged (PR #34)** (pending buttons/links, section skeletons, service worker + offline page): owner check on `:3501` with DevTools "Slow 4G" (signed in: save a Sales stage, file a leave request, switch tabs); run `nav.spec`, `leave.spec`, `settings.spec`, `sales-products.spec` e2e (not run yet).
- [ ] Owner measures real user speeds from Iran (mobile + office) before/after the Caddy change.
- [ ] Later, if needed: ERP offline level 2 (IndexedDB read cache) and level 3 (offline edits); resumable uploads for users under ~1.4 Mbps; optimistic update for `TravelTickToggle` (spec §8).

## FR-97 UI readability and layout (built 2026-11-23 on `claude/ui-readability-layout`, local only)

- [ ] **Run the touched e2e specs on an isolated/demo stack** (`touch-fields`, `settings`, `password`, `view-as`, `admin-settings`, `holiday-import`, `hr-role`, `approval-step-person`): not run, because global-setup rewrites the admin's language and weekend settings on the real-roster DB (`:3501`).
- [ ] Admin › SMS: consider merging the "First line" and "Last line" sections into one.
- [ ] Owner: review the uncommitted fix set F1–F6 (see `docs/AGENT-LOG.md`), then commit, PR, merge.

## Local sign-in on port 3501 (2026-11-21)

- [ ] Make fresh sign-in work through both localhost and the LAN address. The deployed browser bundle sends localhost users to the LAN Auth URL, where the browser blocks the cross-origin request. Use `http://192.168.2.85:3501/login` on the current stack. Show a connection error when Auth cannot be reached.

## FR-96 profile tabs + self-service mobile (merged 2026-11-19)

- [ ] Signed-in browser check + e2e (`signature-personal-info`, `settings`, `password`, `view-as` specs were edited for the new tabs but never run; the local test account's password does not match the local DB): screens checked on a temporary no-login page only. Owner: on bjeng.app, set a mobile on Profile and confirm an SMS arrives.
## FR-95 test-emp role (2026-11-18)

- [ ] Give the Melipayamak reviewer account `test1` the test-emp role; deactivate it after the templates are approved.

## ERP · Sales module (FR-94, deployed 2026-11-20 as `96da80b`)

- ◐ **CEO feedback round 1 — deployed to Liara, owner testing remains** (spec `docs/specs/2026-11-20-sales-ceo-feedback-design.md`, plan `docs/plans/2026-11-20-sales-ceo-feedback.md`): Tasks 0–8 done and committed on the branch; `:3501` runs the branch (`compose-sales`). Left: (1) owner checks title link, currencies, Our total price, Products, Files on `:3501`; (2) run `tests/e2e/sales-files.spec.ts` + `sales-products.spec.ts` (written, never run — need the local admin password as `E2E_ADMIN_PASSWORD`; each run leaves one `E2E …` record + one product in the DB). Deployment and all seven pending Sales migrations verified on Liara (run `44829916567`, retry 2); rsync and the file-backup mirror verified.
- ◐ **Delete / Archive a record — built 2026-11-23** (spec `docs/specs/2026-11-23-sales-record-delete-archive-design.md`, plan `docs/plans/2026-11-23-sales-record-delete-archive.md`): SQL + UI committed on the branch; migration `20261123100000` not yet applied to `:3501`. Left: apply on `:3501` + browser check; run `tests/e2e/sales-remove.spec.ts` (never run; leaves two `E2E …` records).
- [ ] Watch Liara VM disk once files ship: `sales-files` volume + `/var/backups/bj-erp/files/` mirror.

- [ ] **Owner re-imports the register once on :3501** (fixes the 6 Rial-in-EURO rows: 8894, 8902, 9098, 9958, 9965, 10384), then tests Name matching, sorting, metrics and filters.
- [ ] **Owner tests the inquiry import (local :3501, migrations applied)**: Settings › Sales › Import › Inquiry register with the real `.csv`, then the ledger; Customers tab; merge a duplicate company.
- [ ] **Client questions from the register check** (`erp-module/reports/Inquiry register - data issues.md`): what WINNER / LOSER mean (36 contracts have a LOSER price), Y / N in In-charge, Date = arrival?, two companies in one cell, Request No. vs project name, Inquiry No. channel values, Tender/Project values, "در ادامه رکورد …" links, Rial units, contact phone numbers.
- [ ] **Phase B — predefined inputs** (plan `docs/plans/2026-11-17-sales-inquiry-import.md`): lists table, competitor / site / reason / bank / deadline-type / item-type pickers, Settings › Lists.

- [ ] **Owner tests on the local stack (:3501)**: create a CEO role with the seven ERP · Sales permissions, import `B1.xlsx`, try a new RFP end to end. Then PR → merge (a push to `main` deploys).
- [ ] **Owner tests the stage pages** (2026-11-17) on :3501: click through each stage, Submit, Next, the activity log's old → new lines. Checked only with fake data on a temporary page; no signed-in or e2e test yet.
- [ ] **Old → new on list rows** (owner: later): items, documents and deadlines log who + which row only; add their changed values to the event (non-price fields only).
- [ ] **Closing a bid before Submitted**: the result (Won / Lost / Cancelled) is now only on the Submitted page; an RFP the client cancels during Technical proposal has to be moved to Submitted first. Ask the owner whether Cancelled should be reachable from every stage.
- [ ] **Before any push to `main`: upgrade Next.js to 16.4.6.** `npm audit --omit=dev` (a CI step) now reports GHSA-mfr8-8qww-v76h (moderate) against 16.4.3, so the next deploy fails at the audit step whatever it contains.
- [ ] No signed-in browser test and no e2e spec yet (agents do not type real passwords). Screens were checked with fake data only.
- [ ] Client answers spec §13: is there a separate inquiry register; record number format (`BJ11511M/0`); who decides bid / no-bid; guarantee fields finance needs; document list per customer type; should the admin see the module.
- [ ] Deferred by design (spec §15): SMS deadline reminders (SMS is on hold), file attachments, customers screen, "create N units / copy parts", offer print, import of past bids.
- [ ] Import only reads the first sheet that has a `Rec` header; numeric Excel dates in date columns are reported as "not a date".

## FR-93 lunch break (deployed 2026-11-16, PR #26)

- ☐ No signed-in browser check by the agent (UI checked on a temporary no-login page, en + fa). Owner/HR: try Settings lunch fields and a 12:00–15:00 / 13:00–14:00 hourly leave on http://localhost:3501.
- ☐ Minor (PR review): clearing *Lunch duration* saves 0 (no lunch break) without a warning; a fractional value is rounded.
- ☐ Minor: outside the request form a lunch-only request shows its duration as "0 days" (approval queue, lists, print).
- ☐ Minor: `private.lunch_overlap_minutes` / `private.is_working_day` take any company id (reveal only another company's lunch time / working days).
- ☐ `tests/sql/lunch-break.sql` lacks overdraft / split / unpaid-type lunch-only cases (the PR reviewer checked them ad hoc).
- ☐ Local `postgres` has anon/ACL drift (anon holds grants on many app functions and tables): 15 `tests/sql` files fail on any clone of it, FR-93 or not. Check whether Liara has the same drift.

## FR-92 manager negative balance (deployed 2026-11-12, PR #25)

- ☐ **Before merge (owner/HR):** owner tests on the local stack `bj-approvals-finance` (http://localhost:3501, FR-92 migrations applied 2026-11-12). Backfill dry run on `daily-20261112T020206Z` (2026-11-12): **0 requests, 0 people** move (the only annual request with an unpaid part belongs to a non-Manager). 2 people already have a negative annual balance from earlier edits: they appear in "Convert negatives" after deploy.
- ☐ Import "overwrite balances" (`app_bulk_import_employees`) lacks the pending-request warning that quick add, set balance and convert show (spec 10, final review #12). Idea: the dry-run step counts people with pending annual requests.
- ☐ Phone details panel on Employees repeats "Last name" although the full name is in the row.
- ☐ Partial convert on the edit page has no client-side max (the server refuses with a mapped message; the field is prefilled with the full negative).
- ☐ Payroll is a section under the Reports dashboard, not a tab. Revisit when Reports gets tabs (`lib/ui/tabs.ts`) or a Payroll module appears; `app_payroll_unpaid` and `lib/reports/payroll.ts` are self-contained for that.
- ☐ HR feedback on the convert-to-unpaid process (spec 15): the owner expects it may change; keep the tool simple until then.
- ☐ Minor: `ConvertNegativesDialog` shows the department through `localizedLeaveTypeName` (works for any `{name_fa,name_en}`, misnamed); rename to a generic helper.
- ☐ Local `postgres` (stack `bj-approvals-finance`) now has the FR-92 migrations applied (frozen locally): SQL fixes need new migration files.
- ☐ Minor: Payroll books a request on its start date, so a request spanning two Jalali months shows whole in the first month.
- ☐ Minor: approve-dialog balance figures reach every reader of a pending request, `leave_requests` read holders included (not only approvers).
- ☐ e2e not run for FR-92 (no spec added); no signed-in browser check of the Employees page and the dialogs.

## PR #24 review leftovers (named HR step, 2026-11-11)

- ☐ `private.is_hr_step` follows the named person's live hr role and active flag: if they lose hr or are deactivated while a trip is pending, the per diem disappears, also for the admin override. Decide whether to test `user_roles` without the active check.
- ☐ Two definitions of "the HR step": the HR-head exemption list (`approval_executive_settings.hr_step_ids`) and `is_hr_step` can disagree. Document or align.
- ☐ SQL tests: inactive named approver, role lost mid-request, delegate signing a named HR step.

## FR-90 / FR-91 replacement on paper only, edit requests (local, not deployed)

- ☐ e2e specs for request edit not yet run against a stack (`request-edit.spec`, `trip-correction.spec`).
- ☐ Deploy FR-90/FR-91 (migrations `20261110100000`, `20261110110000`, `20261110120000`). After deploy (owner): tell HR the Correct button is now Edit and covers all four request types; the admin switches the toggles per role in Settings › Roles (edit own requests is off for everyone).

## FR-89 signature boxes (local, not deployed)

- ☐ Owner tests on the local demo stack (`http://localhost:3501`), then PR + review. Before Liara: check the backfilled box names on the real steps after deploy (Approval steps page) and rename as wanted.
- ☐ e2e not run for `approval-step-person.spec` / `hr-role.spec` after the box-id changes.

## FR-88 replacement sign-off (local, not deployed)

- ☐ e2e spec for sign / decline / choose again (only SQL + unit tests so far).

## Liara (production host, testing phase)

- ◐ **Cold-start check:** after initial post-power-on timeouts, a provider restart restored access
  on 2026-10-04. New boot ID, all five services, persistent volume mounts, public HTTPS, renewed
  certificate and active backup timer verified. Owner confirmed login on bjeng.app (2026-10-06).
  Original timeout cause remains unknown; investigate with Liara if it recurs (the uptime workflow
  now emails on an outage).
- ☐ Real data: roster imported on Liara and login slips printed (2026-10-07). Not yet confirmed:
  the 1404–1405 official holidays (CSV upload in Settings), the **Department manager** approval
  step activated, Meysam Ayasi's `hr` role (if wanted), and `docs/files/Personnel_CLEAN.csv`
  deleted.
- ☐ Personnel list follow-ups (owner): hire a supervisor for «رنگ و بسته بندی» (PNP, 12 people;
  Milad 490 left — until then they report to Sahraei); HR corrects the three balances counted to other dates (notes column: Fateme
  Fouladi "to year end", Sousan Fouladi "incl. Mehr", Mousavi "incl. Shahrivar").

- ☐ **Stuck request 1405-0001 (owner, after the stranded-request fix deploys):** as admin, open
  Approvals and approve or reject it (manager + HR signed; its security step was turned off on
  2026-10-12). It is the only stuck request in the 2026-10-31 backup.
- ☐ **Clearance form setup (FR-54, after release):** in Manage › Employees › «تسویه حساب» › Default rows,
  assign a signer (person or department) to every row except HR, or untick the ones not used; give
  the finance manager the `finance` role. Until then new forms start with unassigned rows HR must
  assign or remove. Confirm with the client whether «مدیریت» stays a regular row (Amir: may change).
- ☐ **After the first FR-54 deploy on Liara:** check `select jobname, schedule from cron.job` shows
  `bj-apply-separations`, and after the first night `cron.job_run_details` shows a succeeded run.

## Pilot launch (owner)

- ☐ `www.bjeng.app`: add the DNS record; then the Caddy site needs the extra hostname and a redirect
  to `bjeng.app`.
- ☐ One-page Farsi user guide: login code = personnel number, install to home screen (Android
  Chrome / iPhone Safari), submit a request, first-login password, whom to call for a forgotten
  password.
- ☐ Tell approvers to open the app daily until notifications exist.

## Before expanding beyond the pilot group

- ☐ **Login rate limit.** GoTrue's `/token` limiter allows a burst of 30, then about one login or
  session refresh per second, **per public IP**, and the whole factory shares one. A company-wide
  first login (training session) will hit it. Onboard in groups, or raise
  `RATE_LIMIT_TOKEN_PER_IP_5_MINUTES` (default 300) in the VM `.env` and recreate `auth`. See the
  comment in `deploy/docker-compose.yml`. **Owner, 2026-11-03:** HR onboards person by person or one
  department at a time, so no change for now. Liara check the same day: sessions show distinct public
  client addresses (the gateway does not collapse everyone into one bucket).
- ◐ **Admin panel + SMS notifications (FR-77, FR-78)** built on branch `claude/admin-panel` (not committed,
  not deployed). After deploy (owner): SMS starts in **Dry run**; check Admin panel › SMS log for who would
  be texted and how many are `skipped: no mobile` (fill mobiles in personal info). When IT sends the
  Melipayamak **console API key**: save it, **Check balance**, send one test text to your own number, then
  switch to Live. Ask IT whether the `5000…` line is service or promotional; if promotional, get pattern
  templates approved for the three events and switch to Pattern. Check `select jobname from cron.job`
  shows `bj-sms-dispatch` and `bj-purge-sms-outbox`, and that the System tab lists a backup the next day.
- ◐ **Admin panel v2 (FR-79 sign-ins + force sign-out, FR-80 password rule; audit by person, off-server
  copy status, cron-history purge)** built on `claude/admin-panel` (not committed, not deployed); ships
  with FR-77/78. Spec `docs/specs/2026-11-03-admin-panel-v2-design.md`. After deploy (owner): run
  `bash deploy/liara/pull-backups-to-mac.sh install` once on the Mac so the installed copy reports to
  the System tab; check System › Backups shows "Off-server copy" green the next day. Not checked in a
  signed-in browser yet (no local admin login): open Sign-ins and sign out a test person.
- ◐ **SMS: pattern templates approved and live (2026-11-19).** Owner set Pattern with 589006 / 589007 / 589008; a manager received a real approver SMS. Send test now uses the chosen template. Still to check: the decision and password texts, delivery at night and to 09163066264. Earlier notes: Live mode,
  web service (username + API key), "From the line" on the promotional `5000…` line. Free-text texts
  reach Melipayamak, but none of the first tests reached the phones: advertising texts are held at night
  (~21:00–08:00), and 09163066264 got code 11 (likely blocks ads). Plan: resubmit the 3 templates **without
  `bjeng.app`** (links are refused, code 14), then switch Admin › SMS › How to send to **Pattern** and enter
  the body IDs. Ask support whether service-line patterns are delivered at night and to ad-blocking numbers.
  Handoff: `docs/plans/2026-11-16-sms-templates-handoff.md`.
- ☐ **PR #17 review leftovers** (`docs/reviews/pr-17-review.md`; F1 fixed before merge). Owner
  decision first: **F2** GoTrue's `PUT /auth/v1/user` lets a signed-in user set a password with only
  GoTrue's 6-character rule (FR-80 bypass); fix with `GOTRUE_PASSWORD_MIN_LENGTH` +
  `GOTRUE_PASSWORD_REQUIRED_CHARACTERS` on `auth`, or a Caddy block (both need a compose/Caddy
  release). **F4/F5 fixed 2026-11-16** (`20261116160000`). Small migration: **F3** revoke `anon`/`authenticated` on schema `net`,
  **F6** revoke write grants on `sms_outbox`. Low: F7–F12.
- ☐ **Reminder (owner, 2026-11-04): come back to the error log (FR-81).** Design is §4 of the v2 spec
  (server errors via `instrumentation.ts` `onRequestError`, browser crashes via error boundaries, an
  admin Errors tab, 30-day purge). Open question there: the writer is open to the public anon key
  (hourly cap), because the app has no server-only secret without a compose change.
- ☐ **Editable SMS templates:** on hold until the client's IT says whether the line is service or
  promotional (in pattern mode the texts live at Melipayamak).

## Product backlog

- ◐ **Approvals and Finance usability (FR-87):** implemented on `codex/approvals-finance-layout`, uncommitted and not deployed. Apply `20261108200021` before the app. After deployment, owner: enable **Finance → View/print work-errand forms** for desired roles (off by default), confirm the renamed Leave review permission, and check the merged Approvals/HR controls with a real account. Existing local Farsi redirect loop remains outside this change; RTL components were validated in a locale fixture.

- ◐ **View as (FR-86):** built on `claude/view-as` (committed, not pushed, no PR; not deployed). Pushing `main`
  deploys it; the deploy runs `deploy/lib/sync-view-as-hook.sql` by itself. Owner: check the Farsi strip copy.
  Parked idea, only if reported problems turn out to be about actions: a trial mode (run an action, then roll
  it back; PostgREST `Prefer: tx=rollback`). The owner dropped it for now (spec §1).
- ◐ **Approved trip corrections + quick balance add (FR-84, FR-85):** built on
  `claude/approved-trip-corrections` (not merged, not deployed). Ships with FR-83. After deploy (owner): tell HR
  about Edit (was Correct, FR-91) on Manage › Requests and Add to balance on Edit Employee, and that early return = add the unused
  time (not any unpaid days on that request). Tell finance what the "Corrected" marker means.
- ◐ **First and last names (FR-83):** merged to main as `8224e81`, not deployed. Owner (2026-11-05): ships with FR-84/85 when merged.
  After deploy (owner/HR): sort Manage › Employees by Last name Z to A and fix each blank (about 54
  expected). Tell HR old import files are now refused and the personal-info export has two name columns.
- ☐ **FR-83 follow-up (one release after it deploys):** remove `p_full_name` from `app_create_employee`
  and the `full_name` branch of `app_bulk_create_employees` / `app_bulk_import_employees`. They exist only
  for the old app during the deploy window.
- ◐ **Profile photos (FR-82):** built on `claude/profile-photos-spec` (not merged, not deployed).
  Owner: review the as-built amendment (spec §8: HR may set anyone's photo but the admin's; manager
  selects show no face). After deploy: upload your own photo from a phone (camera and gallery); as HR,
  set and lock one person's photo and check their Profile shows "Set by HR".
- ☐ **Security-only staff (FR-76) after deploy (owner):** sign in as a security-only person (Security,
  no Employee; 3 on the local roster): no Request tab, no My Recent Requests / My Balances on Home.
  Anyone who should keep leave needs Employee ticked too.
- ☐ **Absence notifications (FR-75) after deploy (owner):** on Liara, Manage › Approval steps ›
  Absence notifications should list the old HR/Security holders (all four types, Home tile). Add the
  fingerprint clerk with only the types they enter; untick the rest for people who do not need it.
  Settings › Roles no longer shows "Approved absences".
- ☐ **`tests/sql/approval-delegation.sql` fails on a clone of the local DB** ("submission failed for
  ceo: overlapping leave request exists"), with or without FR-75 — likely the real roster's data
  colliding with its fixture dates. Investigate (found 2026-11-03).
- ☐ **Absences look-ahead feedback (owner, after deploy):** ask the HR clerk who updates the
  fingerprint system whether the 30-day list on Home is enough. If items slip, next step is a
  worklist with a per-request "entered in attendance system" tick, flagging cancelled-after-entry
  and back-dated approvals (see AGENT-LOG 2026-11-02 design advice).

- ☐ **Production test of sign once, Home details, finance range (FR-71, FR-72, FR-62 amendment)**
  (owner; [PR #11](https://github.com/AmirNcode/bj-erp/pull/11), live since 2026-10-22): Head of HR as manager signs once; employee's Home shows procurement's note under Show more;
  Remove on a rejected request; `/finance` opens on this + next month.

- ☐ **FR-70 travel booking follow-ups** ([PR #10](https://github.com/AmirNcode/bj-erp/pull/10), live;
  migrations `20261020120000`–`…11` are frozen, so fixes go in new migrations).
  **Confirm the traveller field list with procurement** (placeholder: full name, national ID,
  birth date, mobile, gender — `private.travel_traveller_fields()` + `lib/travel/fields.ts`).
  **Deferred by the owner (2026-10-20 review), no code yet:**
  - An hr holder's approval delegate can tick, cancel or decide extensions on that hr holder's OWN trip
    (`private.acts_as_travel_hr` / `is_travel_hr`, migration `…06`, check only `employee_id <> delegate`).
    Accepted for now as an HR exception to the no-delegated-self-signing rule.
  - `app_set_travel_booking` reads the request status without a lock, so ticking at the instant of
    final approval can leave `travel_bookings.opened_at` null for good (narrow race; the trip never
    reaches procurement).
  - HR can approve an extension after the trip has ended (`app_decide_errand_extension` has no end-date
    check). Kept on purpose as a last-minute buffer; revisit with real data.
  **Security review findings, skipped by the owner 2026-10-20 (come back later):**
  - `…06` `private.is_travel_hr` / `acts_as_travel_hr` is company-wide: an hr holder's delegate passes on
    the hr holder's own trip and on the delegation's source request (same as the first deferred item).
    Fix idea: per-request check, `r.employee_id <> principal` and `source_request_id is distinct from request`.
  - `…05` `cancel_leave_request` travel branch lacks the `leave_requests` branch's exclusions: HR can cancel
    admin-owned travel trips (owner: fine, admin is a test account) and the delegating principal's own trips.
  - `…04` `app_decide_errand_extension` does not refuse `e.requested_by = v_uid`: a direct manager who also
    holds `hr` can request and approve their report's extension. Fix idea: 42501 after the lock, and hide
    such rows in `app_pending_errand_extensions`.

- ☐ **Approval delegation follow-ups** ([PR #7](https://github.com/AmirNcode/bj-erp/pull/7), live; spec
  `docs/specs/2026-10-17-ceo-delegate-approval-design.md`). From the second review of `def6861`
  (2026-10-19). Migration `20261018011333` is frozen, so SQL fixes go in a new migration; line numbers
  refer to it. Credential/session hardening stays deferred (risk R9).
  - **Revoke blocked while principal is ineligible (most important):** `app_set_approval_delegate`
    (:389-391) demands the principal's `approval_delegate` permission + `natural_approver` even when
    `p_delegate_id` is null. If the CEO is deactivated or loses the manager role/permission, admin cannot
    clear the appointment; when restored, the saved `ceo_authorized` grant silently takes effect again.
    Workaround until fixed: unset and re-set the CEO in executive settings (clears `ceo_authorized`).
    Fix: skip those checks for a revoke; SQL test: role removed → revoke → role restored → no auto step.
  - **`app_set_executive_settings` validation is a no-op** (:425-430): `from unnest(...) id ... where
    p.id=id` / `s.id=id` resolve `id` to the inner table column, so inactive or other-company CEO/HR head
    and any step UUID pass. Fix: `unnest(...) as v(eid)`, compare `v.eid`; add negative tests.
  - **Automatic set can include an HR-mapped step** (`enroll_request_delegation` :531): if the CEO owns
    a step listed in `hr_step_ids` (e.g. named approver), a non-HR-head delegate's HR step is auto-approved.
    Add `and not s.id = any(x.hr_step_ids)`.
  - **Config drift blocks the delegate's submission** (:533-534): if the CEO no longer owns a step for a
    request kind, submit raises "CEO has no natural applicable approval step" while the preview still asks
    for consent. Skip the automatic path instead, or reflect it in `auto_approval_eligible`.
  - **Admin can nominate themselves** as someone's delegate (`delegate_eligible` :108 checks only
    principal ≠ delegate); spec §4 says nobody may. Reject `p_delegate_id = auth.uid()`.
  - **e2e testid contract broken:** `ApprovalQueue.tsx:170` is now `chain-<id>-<step_id>`;
    `tests/e2e/hr-role.spec.ts:355-380` still expects `chain-<id>-manager` / `-hr`. Restore a role-based
    testid or update the spec.
  - **Wider `leave_requests` RLS reaches unscoped queries:** `lib/actions/reports.ts:119` and
    `lib/actions/absences.ts:44` had no employee filter, so named step approvers now also see pending /
    self-decided requests there. Confirm intended or filter. (Absences no longer reads `leave_requests`
    since FR-75: `watched_absences` is approved-only; the reports query remains.)
  - **Nits:** trigger `approval_before_authority_mutation` does `to_jsonb(new)` on full `leave_requests`
    rows (signature PNGs) just to read `company_id` (:1803); `app_approval_queue(p_status)` accepts any
    status (HR could build whole-company history) — pin to pending; queue sort changed from `start_date`
    to `created_at`; separate responsibility consent is not stored distinctly (evidence `consent_at` =
    signature consent); legacy `approve_leave_request` / `request_approval_progress` still granted to
    `anon` (pre-existing, safe, revocable).
  - **Test gaps:** no SQL tests for executive-settings negatives, automatic approval refused when the CEO
    is inactive / lost the permission, the revoke path, the HR-step exclusion; multi-session lock races not
    rerun after the timer removal.
  - **Post-deploy check (read-only, Liara):** count pending requests holding a legacy `step_id is null` manager
    approval where both manager steps apply — the new mapping no longer lets one row fill both, so those
    show "reconciliation required" and need an admin override.

- ☐ **Settings › Roles save notices vanish ~1 s after saving** (found 2026-10-19,
  shipped with PR #7): `settings/roles/page.tsx` keys `DelegationPanel` on `JSON.stringify(context)`;
  the save action's `invalidateAppCache()` re-renders the page, the key changes and the panel remounts,
  dropping the "saved" status for delegate and executive saves. Values do update. Fix by
  keying on `principal_id` only (state is already refreshed client-side) and re-run the browser phases.
- ☐ **Farsi print shows the recorded automatic-authority statement in English** (shipped with PR #7): the
  statement is stored immutable evidence text written by SQL in English.
- ☐ **e2e cleanup fails when a throwaway approver signed a throwaway user's request** (pre-existing,
  found 2026-10-19; same FKs on `main`): one `delete from auth.users` removes both, and the approver's
  `ON DELETE SET NULL` update on `leave_request_approvals` re-checks a request row already cascaded
  away (23503). Delete the junk users' `leave_requests` first inside `app_cleanup_e2e_users`. Decide whether to store both
  languages at decision time or print a localized summary beside the recorded original.

- ☐ **Encrypt backups** now that they hold national IDs and bank details (FR-53): the Liara backup
  copies on the owner's Mac belong on an encrypted disk (owner action), or encrypt the dump files.

- ☐ **FR-55 follow-ups** (release `20261013200001`..`200007`):
  - After the FR-55 release is live, drop the `private.has_permission` legacy keys and
    `app_set_user_roles(uuid, app_role[])`, and `private.can_read_all`. First move
    `finance_approved_requests` (still `has_permission(…, 'finance.view')`) to `has_perm`.
  - **At release:** recheck Liara has exactly one active admin and `pgrst_ddl_watch` enabled;
    verified read-only on 2026-10-15. More than one admin is rejected by the migration, but zero
    or inactive admins are not rejected. Refresh the backup before deploying; use only the
    fresh-database restore procedure if rollback is needed.
  - Admin lockout has no recovery path (D1, owner accepted).
  - `getRoleHolders` (`lib/actions/roles.ts`) sends every holder id in one `.in()` filter. A
    custom role held by several hundred people may exceed the URL limit and break the delete
    dialog. Use an RPC or a join instead.
  - SELECT policies on `holidays`, `work_settings` and `approval_steps` are company-blind (fine with
    one company per deploy; the write policies are company-scoped).
  - The Reports page pulse is identity-scoped: its capacity card shows for admin and hr only
    (company-wide); a custom Reports-only role does not see it.
  - A screen to cancel someone else's request: `leave_requests` edit allows it in the database
    (`cancel_leave_request`), but no screen offers it yet (the permission text says so).
  - D7 is a guard against honest mistakes, not a control: hr can still create a hire, give them
    Manager, appoint them department manager and sign in as them (owner question, with the D7
    analogues below).
  - **Deferred (review decision 2026-10-14): account control and D3.**
    The 2026-10-15 sensitive-role restriction closes the reproduced self-role pawn path: only admin
    may assign write-capable roles, and HR is restricted to Employee/Manager. The manager/approver
    creation-credential issue below remains deferred; warnings do not close it. Password resets are
    admin-only (`20261013200007`), which closes the peer-reset path. NOT closed: impersonation
    through credentials a non-admin issues when creating an employee. Every creator
    (`people_create`, a Manager onboarding to their team, bulk create) picks the initial password
    and can complete the first-login change, `must_change_password` is enforced in the app layout
    only, and a reset does not end the target's sessions (no SQL touches `auth.sessions` /
    `auth.refresh_tokens`). Pre-existing on main: HR creates a hire, makes them the only named
    approver, signs in as them and approves HR's own request (code reading, not reproduced).
    Options from the review: an account-control rule ("D13": control keys, never reset or empower
    someone who decides for you) and issuer tracking + session revocation ("Tier 2"). Before
    re-delegating password resets, decide these and add SQL scenarios for every path. D3 is not
    fully protected until then.
    **Reaffirmed 2026-10-17 during delegation review:** owner chose to keep credential/session
    protection outside the delegation release and record the residual risk. Retained credentials or
    sessions may be used to configure or exercise another account's delegated approval authority;
    delegation does not close this gap. See `docs/REVIEW-2026-10-17-approval-delegation.md`, R9.
  - Owner questions pending, the D7 analogues: a `people` editor setting themselves as a report's
    manager (and a Manager doing so for their own reports), an `approval_steps` editor naming
    themselves as approver, a `clearance` editor naming themselves as signer, a `people_create`
    holder setting themselves as manager of a new hire.

- ☐ FR-8: leave types cannot be added or edited in the app. Only the seeded types exist.
- ☐ Rejection reason: preset reasons in a dropdown, keeping free text as "other" (owner's plan).
- ☐ Ask the client whether the daily work errand has its own paper form. It reuses BJ-F 50207
  today.
- ☐ Optional: extend `jalali_months` below 1400 for historical leave records. Regenerate with
  `scripts/gen-jalali-months.mjs`, and update the error text that names Farvardin 1400.
- ☐ Notifications (push, SMS or email) once a channel is chosen.
- ☐ Later modules (PLAN §6): attendance, shifts, overtime, advances and loans, payslips,
  announcements, documents, QC, finance, procurement.

## Known gaps, left on purpose

- `login.codePlaceholder` still shows `prod-1042`. Changing it is the mixed-format hint that D14
  ruled out (`docs/specs/2026-07-30-work-errand-and-login-codes-design.md`).
- The on-prem deploy code stays in `deploy/` (the `bj-deploy` `client` target, `package.sh`,
  `release.sh`, `setup-release.sh`, the amd64 compose overlay, `RUNBOOK.md`) in case the app moves
  back on-site (owner, 2026-10-04). If it is ever removed, tag the last commit that has it first.

## Codebase cleanup

Plan and status: `docs/CLEANUP-AUDIT-2026-10-04.md` (§0 says what was applied on 2026-10-04).

- ☐ `updateDepartmentCode`, its skipped test (`tests/e2e/department.spec.ts`) and the
  `departments_update_admin` policy: owner said leave them for now (2026-10-04).
- ☐ Local disk, owner to confirm: stale detached worktrees `/Users/amir/Workspace/bj-fr55` (FR-55,
  merged in PR #6; its scratch DB `bj_fr55`) and `.claude/worktrees/objective-kilby-c2fe28`, plus a
  prunable scratchpad worktree (`git worktree prune`); 18 old `bj-erp-app` Docker image tags and
  ~18 GB of Docker build cache.
- ☐ Incremental, when touching the area: SQL-level tests instead of TS mirrors (D9); trim history
  from comments (D10); drop the vestigial `profiles.calendar_pref` (C8). (D3, labels props →
  `useTranslations`, is done (PR #9).)
- ⊘ **R-10 of `docs/REFACTOR_PLAN.md`** (delete the test-only TS mirrors in `lib/leave/approvals.ts`,
  `hourly.ts`, `accrual.ts`, `personal-info/fields.ts`): blocked until `tests/sql/*.sql` run in CI
  (a Postgres service job); add SQL cases for order enforcement, self-signing and hourly overlap first.
- ☐ Owner decisions left open by the refactor plan: Q2 (one definition of "approver"), Q3
  (formula-injection guard on all CSV exports; not on credentials, passwords may start with `@`),
  Q5 (delete `personnel-clean-csv.test.ts` with the roster CSV).
