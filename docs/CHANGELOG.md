# CHANGELOG

Format: [Keep a Changelog](https://keepachangelog.com/). Releases are named by the commit that
was deployed; semantic versioning starts at the first tag.

> This file records **what shipped**, for a release reader. For *what the last agent actually
> did this session* — including investigations, dead ends, and commands run against the client's
> live server — see **`docs/AGENT-LOG.md`**, which every agent is required to append to.

## [Unreleased]

### Dollar rate from the market, form fields only when needed — FR-107, live 2026-12-31 (PR #70, 73f61c9)

- **Settings › Currencies:** a rate can be typed, taken from the market (US dollar: the price of Nobitex and Wallex, every evening at 21:00 and on "Update now"), or follow another currency by a percent, for example −30 %. Every currency stays as it is until someone changes its source.
- **Forms** no longer ask for a deal rate. Amounts follow the rate in Settings; a rate already on a record is kept.
- **Forms, "Show only when":** a field can appear only when a box is ticked or a list has a chosen option. Unticking asks before it clears the hidden fields.
- **Views** no longer need a name; without one they are called by their type (Grouped, Grouped 2).
- Two people editing one form at the same time no longer overwrite each other: the second is told and can reload.
- When two fields clash, the form no longer saves over one of them before you have decided about both.

### Signature button and role names — 2026-12-28

- Approvals on phones: the text of "View signature" no longer spills over its border, also at larger text sizes. An opened signature shows under both buttons.
- Home › My team shows role names ("Manager, Employee") instead of the stored keys ("manager, employee").

### User guide brought up to date — version 2.0 (PR #66)

- The Farsi guide under Help, and its PDF, now match the app: all screenshots are new and every section was checked.
- New sections: forgotten password by text message, signing as a colleague's replacement, what happens when the balance is not enough, sending feedback, and past decisions and trip extensions for managers.
- Updated: password rule, half days and the lunch break, month calendar, profile tabs (photo, mobile for texts, text size), approval filters and summary.
- Removed: the Employees page for managers, which they no longer have, and the trial-period note.

### ERP formula box keeps fast typing in order — 2026-12-28 (PR #62)

- After picking a field from the suggestions, the next few characters could land behind it, and the formula was refused (`{Qty}{Unit price} * `). The cursor is now placed at once.

### Send feedback — FR-106, live 2026-12-28 (PR #63, f7fd1d4)

- **Send feedback** in the side panel (an icon in the phone top bar): write what is wrong or could be better and add up to 3 screenshots. The page and device details are attached.
- Admin panel › **User Feedback**: read, save, and clear everything that is not saved.
- Feedback is left out of the backups. The owner's home server fetches a copy once a day (on since 2026-12-28).

### Quicker first page after a quiet spell — live 2026-12-27 (PR #61, 609b18c)

- The server keeps its database connections open for up to an hour without use instead of 30 seconds. Before, the first page after a pause waited about 0.4 s longer (median) while they reopened, which was more than half of page loads. The real gain will be measured after two working days. Nothing changes on screen.

### Faster signed-in pages — deployed 2026-12-22 (PR #58, 79c7eb0)

- Access rules check who is signed in once per query instead of once per row, and a page reads the approval queue once instead of twice. On a copy of the live data, HR and admin counts of requests and leave balances went from about 0.3 s to under 1 ms. Nobody sees more or less than before.

### Saved signatures clean themselves — deployed 2026-12-22 (PR #58, 79c7eb0)

- A saved signature with a grey background is made white automatically the next time its owner opens Home, Profile or a signature box. The Home reminder and the "Make background white" button are gone.
- Shadows in the photo no longer turn into black patches, and lightly tinted paper is now cleaned too. Signatures on past requests are unchanged.

### ERP new look — deployed 2026-12-18 (PR #57, c44c84b)

- **ERP home** remembers the open module for each browser tab. Staff can switch between assigned work and records they created, then filter for new or upcoming and overdue work.
- **Table pages** use module and table switchers with Data, Forms, Automations and Access sections according to role. Long module names leave room for the section menu on phones.
- **Saved views**: save filters, sorting, grouping and hidden columns as a view. Staff can adjust a shared view for themselves, reset it, or save it as their own.
- **Group by** a field or open a **calendar** for a date field. The calendar includes every page of the filtered month. Expand a busy day to open more records. The grid footer adds up the first number or money field, per currency.
- **Manage fields** replaces Hide fields and Arrange columns: drag fields into order, tick the ones to show, Apply (saved into the view). The field form has a **Primary column** box (the frozen first column and each row's name); the grid's last header is **+ Add column**.
- **Side panel**: counts sit on the icon's corner when the panel is narrow; the **ERP** icon counts new assigned records (staff). Farsi "اتوماسیون" everywhere.
- **Forms** list per module with "+ New form"; the form builder shows a live preview in English and Farsi; filling a form ends on a summary of what changed and what automations did.
- **Automations** list per module (when, what it does, last run, on / off) and a full-page editor written in plain words. Rules on any field ("Is filled in / Changes / Is cleared") and "Also change finished rows" use the new editor; skipped finished rows show in amber.
- **Access** is its own page: one row per role, None / View / Forms / Edit.
- **Assigned work** opens as a side panel; the field dialog, retired fields and record history have a cleaner layout.

### ERP automations, assigned work and form access (FR-105) — deployed 2026-12-18 (PR #57, c44c84b)

- Copied links follow changes made by fill rules. Resubmitting an unchanged link leaves the copy alone. A linked update skips children added on the same form. Changing the primary column cannot make the automatic record name trigger another rule.
- A status choice or yes/no change can fill fields and create linked rows. Review the proposed
  entries together before saving. Cancelling keeps your form draft and discards the save.
- Use a **Name list** to create several sales from an inquiry, then add more names later without
  duplicating existing sales. Rules can copy the inquiry number and assign people.
- **Assigned to me** and the Home tile show new work and deadlines. Finished rows leave the list.
- Builders can restrict each form to selected roles. Existing forms keep their current audience.
- Builders can add a column before the first record and on phones. The next-number warning uses the current language’s digits.
- **Keep up to date** on a copied field: the created row follows later changes of the inquiry until someone changes that field there by hand.
- **Change the linked rows** asks before updating and skips finished rows by default. Builders can opt in to updating finished rows.
- "Assigned to me" starts with **Inquiry No.**; builders choose the field in "Assigned work…".
- Person fields offer only people who can open that table. Filters still offer everyone.
- Fixed: restoring a table could block saves when a rule's target table was still retired; two quick edits that both ask no longer lose the first; an automation with nothing to fill in can't be saved.
- The grid's "No." column always shows the row number, also in tables with an auto-number field. Adding a row updates the row count.
- An automation can start from any field you can fill in: when it **is filled in**, **changes** or **is cleared**. Lists and yes / no fields still have their values.
- "Change the linked rows" has a switch **Also change finished rows**. When finished rows are left alone, a message after the save names them.
- The "No." column is narrower: the open button sits right after the number.

### ERP: phone dashes, Province and City fields, default values (FR-104) — deployed 2026-12-15 (PR #56)

- Phone numbers get dashes when you leave the box: `0912-345-6789`, `021-8888-7777`, `+98-912-345-6789`, `123-456-7890`. Anything else stays as typed. Older numbers show dashed without being rewritten; search finds a number with or without dashes and with `0` or `+98`.
- New field types **Province** and **City**: searchable single-choice lists, the same lists old Sales uses. A City field follows a Province field of its table; changing the province clears the city.
- ERP Settings has a **Cities** tab: pick a province, then add, rename or hide its cities. Changes show in old Sales too.
- Single choice, multiple choice and yes / no fields can have a **default value**, filled in on forms and on new grid rows. Existing rows don't change.

### ERP forms: one sub-form at a time — deployed 2026-12-15 (PR #56)

- "+ New …" opens one sub-form and does nothing more until that one is finished with Done or removed. The new row's chip appears after Done. Done on an empty sub-form asks for at least one entry.
- Add (pick from the list) keeps an open sub-form and what was typed in it.
- Submit also sends an open sub-form when its required fields are filled; otherwise the missing fields show "Required" together with the main form's. A sub-form left empty is ignored and does not count for a required field. On a single link, the row picked before comes back when the new one is removed or left empty.

### Department fills in the manager; white signature backgrounds — 2026-12-14, branch `feat/qol-dept-manager-signature`

- Add / Edit employee: picking a department fills in that department's manager. The manager can still be changed by hand afterwards. A department with no manager (or whose manager is the employee themself) leaves the current pick.
- Saved signatures: a photo's grey or uneven paper is turned white and the ink darkened (drawn signatures are unchanged). Someone whose saved signature is still grey sees a warning on Profile with a one-tap "Make background white" that shows the result before saving.
- Grey saved signatures are also flagged on Home (a card that comes back 3 days after it is dismissed, until fixed) and next to every signature box it fills in (requests, approvals, clearance), each linking to Profile.

### HR leave corrections (FR-103) — 2026-12-14, branch `feat/hr-leave-corrections`

- HR can extend an approved leave even when the balance runs out: the part the balance can't cover is recorded as unpaid leave on the same request (people allowed a negative annual balance go negative instead). The Edit dialog shows what will be paid and unpaid before saving; balance figures only for people who may read balances.
- HR can cancel an approved leave on any date when the employee came to work ("Cancel leave", reason and signature required); the paid time goes back to the balance. A leave whose negative balance was already converted to unpaid can't be cancelled this way.
- Request history and the printed form show each cancel and the unpaid part of an edit.

### Request forms and page speed — 2026-12-12, branch `perf/request-one-page`

- All four forms share the Request page. Switching tabs clears the draft and updates browser history locally. Each heading, submit button and confirmation names the form in Farsi and English. Old form links still work.
- Request guards share one live role lookup. The app reads custom roles alongside other layout data. Redirects and prefetches use canonical locale paths. Rubik ships as one full variable WOFF2 file.
- Server logs report page data timings. After a successful health check, CI warms Login and Home and warns if the gateway still closes connections.

### Usage statistics leave the admin out — 2026-12-12, branch `fix/stats-skip-admin`

- The admin account no longer shows up in Umami: no visits, page views, replays or heatmaps, including while viewing as someone and on print pages. Only a short anonymous sign-in page visit before the admin signs in can still be counted. Admin sessions stored before this release stay in Umami until deleted there.

### Deploys survive a slow link into the Liara VM — 2026-12-11, branch `fix/liara-pull-deploy`

- The VM now downloads each release itself (resuming on fresh connections; 134 MB took 63 s in a real test) instead of CI pushing it in by `scp`, which crawled at ~10 KB/s and cancelled the PR #49 deploy. The push stays as an automatic fallback; the deploy log says which path delivered.

### Usage statistics: replays play again — 2026-12-11, branch `fix/liara-pull-deploy`

- Every replay showed "Replay unavailable.": the first upload of each page (the full page snapshot, up to 500 KB) never reached Umami, because a connection from Liara to `stats.datafort.ca` stalls after ~40–60 KB in total. The recorder now sends uploads of at most 20 KB (it splits the snapshot; Umami joins the pieces), and bjeng.app forwards each one over a connection of its own. Replays recorded before this release stay unavailable.
- The stats route logs one line per upload Umami did not receive.
- Heatmaps keep a blank background: Umami draws the page there by framing the live site, which bjeng.app refuses (clickjacking protection), and the frame would not be signed in anyway.

### Reports: one "Time off by department" chart — 2026-12-11, `main` (PR #49 merged; Liara deploy cancelled, not live)

- Department capacity and Time off by department are merged into one full-width chart: bar + days off for the period, then (admin and hr) the department's headcount and how many people are off today. Departments with people but no time off are listed too, last.
- A number off today above 0 opens a dialog: who is off (name, personnel number), leave type or errand, and dates. "Off today" = approved full-day leave or errand covering today (hourly and half-day leave do not count), as on the old capacity card; under 80 % present still shows the warning sign.
- Fixed: department names in the chart were always Farsi; they now follow the language. Long names wrap instead of being cut; phones drop the bar.

### Usage statistics and session replays (Umami) — 2026-12-10, branch `feat/umami-analytics`

- bjeng.app reports page views, session replays and heatmaps to the owner's self-hosted Umami (`stats.datafort.ca`, website `37c51425-…9d5f`), requested by the CEO to see how people use the app and to help when someone hits a problem.
- The tracker and recorder are served from bjeng.app (`public/stats/`); reports go to `/stats/api/*`, which forwards them to Umami **without cookies**. LAN test stacks and dev builds send nothing.
- Replays record page text as shown (mask level "moderate", owner's choice); typed input is masked; generated passwords (new employee, password reset, bulk credentials) are never recorded.
- Each visit is tagged with the person's **personnel number** (no name). Nothing is sent while an admin is viewing as someone.
- Record and ERP IDs in addresses become `[id]`; query strings are dropped except `tab`, `stage`, `view`.

### ERP tables engine (FR-102) — owner feedback, release prep — 2026-12-09, branch `feat/tables-engine`

- The field-type list in Add / Edit field is no longer cut off by the dialog and scrolls with the mouse wheel.
- Form builder: the sub-form setting reads **"Create new rows from this form"** (Not allowed / Allowed, with form «…»); new **Add all fields** button (every input field; automatic and computed fields stay out).
- On a form, **Add** on a link drops an empty open "New …" draft; a draft with entries must be finished or removed first.
- Fixed: editing an existing link field (e.g. unticking "Allow several rows") failed with "This value is not valid".
- `dompurify` 3.4.17 → 3.5.1 (via `jspdf`): a new high advisory would have failed the deploy audit gate.
- Known gaps at release (owner accepted): linked data is visible to every ERP user (no per-field hiding); `erp_ops` is never purged. ERP is visible only to the admin and the CEO role.

### ERP tables engine (FR-102) — (h) field types, automatic columns, English names — 2026-12-09, branch `feat/tables-engine`

- Six new field types: **Email**, **URL**, **Phone number**, **Percent**, **Duration**, **Rating** (stars); each is checked on save, filterable, sortable and usable in lookups / rollups / formulas. URLs only accept `http(s)`; email is strict.
- Four automatic columns on every table: **Created time / Created by / Last modified time / Last modified by** (hidden until shown from the Hide menu; times in Jalali +03:30). An existing field named like one is converted in place when safe.
- **Auto-number** has a **Next number** setting. The field type is picked from a searchable, grouped list; a blocked type change lists the offending values in plain sentences.
- **English names are required** for fields, tables, forms and modules; Farsi names are optional and the English name shows where Farsi is missing.
- Review fixes: strict email + encoded `mailto:` link; rating accepts Persian digit keys. Demo seed + e2e added.

### ERP tables engine (FR-102) — sub-forms in link fields — 2026-12-08, branch `feat/tables-engine`

- A link field on a form can **add new rows** of the linked table right there (e.g. "+ New contact" on the Add customer form), besides picking existing ones. The admin chooses which add form to use (form builder › "New rows use form").
- Everything is saved together on Submit, or nothing is; the new contact's Current company fills itself in.
- Picking a contact who already belongs to another company is refused with a sentence naming both (also in the grid).
- Demo: table Contacts, forms "New contact" and "Add customer".

### ERP tables engine (FR-102) — (c) Formulas — 2026-12-08, branch `feat/tables-engine`

- New field type **Formula**: computes a number, amount or date from the row's fields, e.g. line total `{Qty} * {Unit price}`, days left `DAYS({Deadline})`, working days left `WORKDAYS({Deadline})` (company weekend and holidays). Also TODAY, ROUND, ABS, MIN, MAX.
- The field dialog suggests fields after `{`, checks the formula as you type and previews the first rows. Every mistake is explained in a full sentence (which field, which operation, how to write the function).
- Amounts stay in the row's currency and can show their Rial value; rollups and lookups can read formulas (e.g. a bid total that sums line totals).
- Fields a formula uses can't change type or be retired while it uses them.

### ERP tables engine (FR-102) — (g) Forms — 2026-12-08, branch `feat/tables-engine`

- Admins build **forms** on a table (Table menu › Forms…): pick fields, order them, add headings, help text and required fields. Add forms create a row; update forms change a row.
- New table access level **Forms**: people add and change rows only through the table's forms; editors keep editing in the grid.
- Update forms list only the rows the person added or is assigned to. Person fields can **allow several people** and can **count as assignment**.
- Forms work on phones, open from the ERP home page or the row panel ("Update with form"), and every change made through one shows "via form …" in History.
- Saving a form in the builder opens a **Form saved** message (keep editing, or open the form); the fill page has an **ERP home** button beside its title.

### ERP tables engine (FR-102) — (b) Links, lookups, rollups — 2026-12-07, branch `feat/tables-engine`

- New field types **Link** (with an automatic reverse field), **Lookup** and **Rollup** (count, sum, average, min, max; optional condition; money per currency + Rial).
- Linked rows show as chips; clicking one opens it over the current panel, with Back.
- Deleting rows that other tables link to lists those links first and asks to confirm.

### ERP tables engine (FR-102) — owner feedback round 1 — 2026-12-03, branch `feat/tables-engine`
- A thin line now separates every column, in the header and the rows, so the resize edge is easy to find.
- Column headers always sit at the start side (left in English, right in Farsi); number and money values stay at the end.
- Builders move a column by dragging its header (on touch: press and hold, then drag) or with Alt + ← / → on its `…` button. "Move earlier / later" and the Column width items are gone from the menus; width changes by dragging the header's edge.
- Double-click a header opens the field's settings (builders). "Rename and settings" stays in the `…` menu for phones and keyboards.
- View as works on the plain-HTTP test stacks: the cookie is marked `Secure` only when the request came over HTTPS.
### Approved absences in the next 30 days: leave on working days only — 2026-12-03
- On Home and the Approved absences page, leave dates skip Fridays, the every-other-week day off and official holidays: a Wed–Fri leave with Thu and Fri off shows as Wed only, and leave on days off only is not listed. Work errands show as filed.
- Calendar: Fridays, the every-other-week day off and official holidays are greyed out, and leave (approved or pending) is not shown on them, in the cell or in the day's list; work errands still are. Each day has two count tags, navy with a palm tree for leave and teal with a briefcase for work errands, explained by a legend beside the month arrows.

### ERP › Sales record fields import: files from another server — 2026-11-30
- A Key that names no field here (e.g. a file exported from the test server) no longer fails the row: the row updates the field with the same name, or adds a new field.
- Fields marked inactive in the file are listed before importing, with "Yes, import" / "No, skip". Skipping leaves new inactive fields out and keeps existing fields active (their other changes still apply).

### ERP › Sales record fields: table editing + Excel import / export (FR-100) — 2026-11-30, branch `feat/sales-fields-bulk`
- **Edit** on Settings › Fields turns the Record fields table into an editable sheet: Farsi and English name, type, Values (List, comma-separated), Show in records list, **Active**. New fields are typed into the empty last row. **Save** / **Discard** sit above and below; all changes save together or none, and a row with a problem is outlined with the reason. The Add field button and the edit dialog are gone.
- A field's type can change only while no record holds a value in it. Two active fields cannot share a name (Farsi and English counted together).
- **Export** writes every record field to Excel, built-in ones included, so the file shows what exists and serves as the import template. **Import** adds and updates fields from that file (built-in rows skipped, missing fields untouched) after a preview of new / updated / unchanged / errors.
- New role permissions **Sales: record fields — edit** and **Sales: record fields — import / export**. Roles that had Sales settings received the edit permission. Someone holding only these sees just the Fields section of Settings.
- The contract ledger import **no longer creates fields**. An extra column fills the active field with the same Farsi or English name. Any other column is listed as not imported. Farsi column headers are no longer dropped.
- The Fields tab uses the full page width and the table no longer scrolls sideways: fixed column widths, long names, values and headers wrap (in Edit mode too).

### ERP › Sales Settings › Fields — 2026-11-30, branch `feat/sales-fields-table`
- The **Extra fields** tab is now **Fields** and lists every record field: the 36 built-in ones (tagged **Built-in**, read-only, with their type and whether the records list shows them), then the company's own fields as before.

### ERP › Sales Settings › Extra fields table — 2026-11-29, branch `feat/sales-fields-table`
- The Record fields table follows the app's table style: padded cells, full width, the field name as a blue link, and a click anywhere on the row opens the field (the separate Edit button is gone).
- **Field**, **Type** and **Show in the records list** headers sort the table; until one is clicked, fields keep their saved order.
- Same table style for **Stages**, **Currencies** and the three **Customer lists** tables (categories, cities, contact titles): padded cells, full width, blue name, row click opens Edit; the order arrows move to the first column; Customer lists keep a Hide / Show button at the row end.

### ERP › Sales List fields + Products page — 2026-11-29, branch `feat/sales-list-fields`
- Extra field type "Choice from a list" is now called **List**; its values are still typed one per line, and a List with no values cannot be saved.
- Settings › Extra fields shows Record fields only; item columns are made on product pages.
- **Products** list looks like Customers: search, sortable headers, clickable rows, cards on phones.
- **Add product** opens its own page, pre-filled with Size, Rating, Qty and Unit. The columns table shows each column's **Type**; **Add column** adds an empty row where you type a name, pick a type and a default. A name that matches an existing column reuses it. A new List column takes its values comma-separated on one line; the first is the default.

### ERP › Sales change history + customer phone book (FR-99) — 2026-11-27, branch `feat/sales-customer-phonebook`
- **Every Sales change is recorded** — who, when, and what changed (old → new) — for records, customers, products, Settings, Name matching and imports. Nobody can edit or delete the log.
- **History** tab on every customer and product page; **Sales › Activity** lists every change with filters (person, dates, type) for holders of the new permission **Sales: activity log**. Private customer details show as "Private details changed" to people without customer rights.
- **Customer phone book:** one **Key people** section replaces CEO + contacts: the CEO with an optional direct phone, then any number of key people (title picked from a list, several numbers, email) and company lines. Titles are managed only in Settings › Customer lists.
- **Activity description** (شرح فعالیت) on every customer, and a third company type **Private**; a customer is complete with a rank + category **or** an activity description, plus at least one phone number.
- Customer import template: two more columns at the end (CEO phone, Activity description); type accepts Private; contact titles are matched to the list.
- The Activity page's person filter lists only people with a Sales permission at edit level (migration `20261127130000`), not the whole company.

### ERP › Sales customer form feedback (FR-98 follow-up) — 2026-11-26, branch `feat/sales-customer-form-feedback`
- A contractor customer can hold several rank + category pairs (CEO): "Add rank / category" in the customer form, every pair on the customer page. The first pair stays the main one (completeness, import); further pairs live in `sales_customer_grades` (migration `20261126150000`), and a merge keeps both customers' pairs.
- The "is it one of these?" company matches now open as a dropdown under the name / English name field instead of growing the form; Escape closes the list, not the dialog (any open picker in a Sales dialog).
- The form no longer shows "Managing director" twice.

### ERP › Sales customer registry (FR-98) — 2026-11-26, branch `feat/sales-customer-registry`

- **Add customer** on the Customers tab and **Create "…"** in the record form's customer picker open one full form: Farsi name, English name / abbreviation, government / contractor, rank + category (contractors), managing director, province / city / address, and a contact list. Missing information can be added later: the customer is saved as a draft and tagged **Incomplete** until complete (a **Missing data only** filter finds them).
- **No typed company names on records:** records store the picked customer; while registering, every company sharing a word with the typed name is listed so duplicates are caught.
- **Word search** in the picker, the Customers tab and the Records list: every typed word, any order (ی/ک, half-spaces, digits folded).
- **English UI** shows a customer's English name / abbreviation when there is one.
- **Customer page:** company details card and contact list (with call / email links) for permission holders, and **Edit**.
- **Import customers** from an Excel template (one sheet, one contact per row): unknown categories / cities can be created, mapped or left empty; existing customers can be skipped, updated (empty fields only) or overwritten; an import can be removed again.
- **Settings › Customer lists:** add, rename and hide contractor categories and cities.
- New permissions **Customers: create and edit** and **Customers: bulk import** (roles that could edit Sales get the first one).
- Migrations `20261126100000`–`20261126100400`. Spec `docs/specs/2026-11-26-sales-customer-registry-design.md`, plan `docs/plans/2026-11-26-sales-customer-registry.md`.

### Clearance: English unit name optional — 2026-11-25

- **Unit (English) is optional** on default clearance rows and on each form's rows. A row with no English name shows its Farsi name in English and on the print. Migration `20261125120000_clearance_optional_name_en.sql` (blank stored as `''`, still at most 100 characters).

### Speed on slow links — 2026-11-24, branch `feat/speed-feedback`

- **Every tap shows something at once.** Save buttons (88) show a spinner over their label and cannot be pressed twice while saving; nav items, the phone bottom bar, section tabs, Sales record rows and history paging show they are loading the next page.
- **Section skeletons** for the Sales list, a Sales record, Sales reports and the Manage Requests / Approvals / Employees lists appear immediately while the server answers.
- **Static files stay on the device:** a service worker keeps the app's script, style and font files after the first visit, so later visits and pages download only data. It never stores pages or data (no personal, leave, price or guarantee data on devices).
- **Offline page:** with no connection the app opens a Farsi/English "No internet connection" page instead of a browser error.
- Liara Caddy change (keep-alive + zstd; HTTP/2 after testing from Iran) ships separately on `perf/caddy-keepalive`. Spec `docs/specs/2026-11-24-perceived-speed-design.md`, plan `docs/plans/2026-11-24-perceived-speed.md`.

### UI readability and desktop layout (FR-97) — 2026-11-23, branch `claude/ui-readability-layout`

- Fields never trigger the iPhone zoom: on touch screens every input, select and textarea is at least 16px, in portrait and landscape.
- **Text size** (Profile › Preferences): five steps, 100–140 %, with a live sample; saved on your profile and used on every device. Same scale for Farsi and English (100 % is the original size). Text only, layout stays; View as keeps the admin's own size; printouts never scale. Fields grow with large text instead of clipping it.
- Profile tabs are now **Profile · Personal info · Preferences · Account security** (language and text size on Preferences; password and Log out on Account security). Old `/profile/account` links open Preferences.
- Desktop pages sit in one centred 1280px column; only the Employees list, the Sales records list and Finance use the full width. Settings, Roles, Admin, Approval steps, Edit Employee and Profile forms use annotated sections (title and explanation beside the fields) with fixed field widths.
- Phones at large text: bottom tab labels truncate instead of overflowing; Employees names wrap; duplicate titles removed from Edit Employee.
- Migration `20261123140000_profile_font_step`. Spec `docs/specs/2026-11-23-ui-readability-layout-design.md`.

### ERP › Sales: Delete / Archive a record (FR-94) — 2026-11-23, branch `feat/erp-sales-module`

- **Delete / Archive** button on the record page (admin only). The dialog offers **Archive** (record moves to the Archived stage, closed) or **Delete** (record hidden from lists, reports, metrics, customers, deadlines and searches), then Confirm or Cancel.
- Contracts gain an **Archived** stage.
- **Records › Deleted** (admin only) lists deleted records; a deleted record opens read-only with a **Restore** button. Record numbers are never reused.
- Imports skip rows that match a deleted record (counted as "deleted").
- Migration `20261123100000_sales_record_remove`. Spec `docs/specs/2026-11-23-sales-record-delete-archive-design.md`.
- Annual leave borrowing now requires an explicit role permission. Requests, increases and final approval use earned leave minus other pending requests. Existing debt continues to be covered by accrual.

- Settings now has separate Working Times and Official Holidays tabs.

- Sized employee, settings, admin and profile forms for widescreen desktops, with compact numeric fields and responsive card layouts.

- Edit Employee now groups personal information, time off and account actions into full-width tabs. Switching tabs keeps drafts. Each editable tab saves its own fields, and password resets offer a Copy button. Admin Panel, Settings and Profile also use the full available width.

- Employees can recover a forgotten password by confirming their registered mobile. Administrators can delegate single-person password resets through Settings → Roles.

- Employees can submit daily and hourly work trips on dates with hourly personal leave, including overlapping hours.

- Finance now offers CSV and Excel Worksheet downloads for the filtered requests. The worksheet keeps personnel numbers as text and costs and durations as numbers.

### ERP › Sales: CEO feedback round 1 (FR-94) — deployed 2026-11-20 as `96da80b`

- **Section title is a button** (phones, every section): tapping it goes to that section's main page (ERP on a record → the records list).
- **Currencies in Settings › Sales**: add, rename (fa + en), symbol, decimals (display only), hide; codes are free (e.g. Toman) and permanent once used. Seeded IRR, EUR, USD, AED, CNY.
- **"Our total price"** replaces "Our price" everywhere (fa «قیمت کل ما»).
- **Products** tab: product families with their item columns and default values. Picking a product on an item row fills its empty cells and adds its columns; values are copied, so later product edits never change existing offers.
- **Files** tab on every record: uploads per stage (the RFP pack on Received, …), up to 50 MB each, any type; every Sales reader of the record sees and downloads them; the uploader or a Sales-settings holder deletes. Closed records take no new files. Bytes on a server volume, backed up to a mirror (deleted files kept 30 days).
- FR-95: test accounts (`test-…` roles) never reach Sales.
- Migrations `20261120100000_sales_currencies`, `20261120110000_sales_products`, `20261120120000_sales_files`. Spec `docs/specs/2026-11-20-sales-ceo-feedback-design.md`.

### Profile layout + SMS history (FR-96) — 2026-11-19

- **Profile tab**: photo and name/code share one tile; Saved signature and Mobile for SMS are half-width tiles of equal height side by side (signature left). Card hints sit under the titles. Account tab is half width with Log out under Change password.
- **Mobile for SMS**: the number shows as text with Edit; editing gives Save (enabled only after a change) and Discard. Below it, your latest three texts with date and status (password texts masked).
- **Phones**: Updated, Organization and Help share one row of equal buttons; Settings (under Manage) and Log out (Account tab) left that row.
- Migration `20261119160000_my_recent_sms` (`app_my_recent_sms`).

### Profile tabs + self-service SMS mobile (FR-96) — 2026-11-19

- **Profile is now three tabs**: Profile (name, code, photo, mobile for SMS, saved signature — two columns on a computer), Personal information, Account (language, password).
- **Everyone can add or change their own mobile number** on the Profile tab; SMS notifications go to it. It is the same number Personal information shows. Persian digits and `+98` are accepted; leaving it blank removes it. Save asks for confirmation and shows the exact number first.
- **Phones**: Organization, Help, Settings and Log out are one row above the tabs; the repeated "Profile" title is gone.
- Migrations `20261119120000_self_service_mobile` and `20261119140000_self_service_mobile_blank_no_row` (clearing a number you never had no longer creates an empty personal-information row).
### SMS: Send test follows How to send (FR-78) — 2026-11-19

- With **How to send = Pattern**, Admin › SMS › Send test now goes through an approved template you pick (Request filed, Request result, Temporary password), filled with sample values: your name, daily leave, today's date, «تأیید شد», and a fake password `Test1234` / code `0000`. From the line it still sends the free-text test.
- A template without a body ID is refused with a clear message. The log shows the test with its body ID.
- Migration `20261119100000_sms_pattern_test` (`sms_outbox.test_template`, `app_sms_test(p_mobile, p_template)`, `sms_dispatch`).

### Built-in test role `test-emp` (FR-95) — 2026-11-18

- **For outside reviewers.** A new fixed role, **test-emp**, shows the Employee screens without anyone else's data: the org chart shows only the person's own managers, themselves and their direct reports ("Top of the organization" is disabled); the calendar and Team page show no teammates (the Team page keeps their manager); the replacement list is empty, and nobody can choose a test account as their replacement.
- **No requests.** Request pages open as usual with a "test account" notice and the Submit button disabled; the server refuses any request too, so no approval step or SMS is ever triggered. Profile, personal information, signature and photo still save as for an employee.
- Applies even if the person also has other roles. Later test roles named `test-…` (e.g. `test-mgr`) get the same limits.
- A test account can never be named as someone's replacement, even through a direct call (security review follow-up).
- CI's audit gate now runs `scripts/audit-gate.mjs`: it still fails on any advisory, except a listed one with no fixed version yet (today only picomatch GHSA-fc5q-39xc-vjpf, reached through next-intl's file watcher).
- Migrations `20261118100000_test_emp_role_enum`, `20261118100100_test_emp_role`, `20261118100200_test_emp_no_replacement`.

### ERP · Sales module (FR-94) — built 2026-11-16, not deployed (branch `feat/erp-sales-module`)

- **A second module, hidden until switched on.** Seven permissions in a new **ERP · Sales** section of Settings › Roles; no role has them at first. Holders get an **ERP** entry in the menu; for everyone else the pages do not exist.
- **Records**: one per RFP or contract, with a record number, company and client, a stage, a person in charge, and an activity log. RFPs move through Received → Bid decision → Technical proposal → Pricing → Ready to send → Submitted and end as won, lost, no bid or cancelled; a won RFP continues as a contract (New → Current → Hold → Finish / Cancel).
- **Items**: engineering lists each item of a record and its parts; numbers like `8997-1-3` are given on save and never reused. Columns can be added per level. Any number can be typed in the search box.
- **Prices** (their own permission): unit prices, our price, contract value, winning bid. What was quoted is frozen when the proposal is submitted and can be searched later.
- **Guarantees and payments** (their own permission): bid, performance and advance-payment guarantees; payments received.
- **Deadlines**: proposal, quote, bond, offer validity, guarantee expiry and delivery dates are tracked automatically; a Deadlines page and a line on Home show what is overdue or close.
- **Reports**: where records stand, bid results, price history, how deadlines are met; each table downloads as CSV.
- **Settings**: stages, extra fields, numbering, the document list of a new RFP.
- **Ledger import**: the contract Excel file is read in the browser (not uploaded), previewed, and imported; importing again updates the same records; an import can be removed to clear test data. A template with the right column names can be downloaded.
- Not included: file uploads, SMS reminders.
- Migrations `20261116200000_sales_tables`, `20261116200100_sales_functions`, `20261116210000_sales_access_fixes`.
- **Stage pages (2026-11-17).** The stage bar is now the record's navigation: each stage opens its own page with only what belongs to it (Received: intake; Bid decision: Bid / No bid; Technical proposal: items and documents; Pricing: item prices; Ready to send: documents and guarantees; Submitted: delivery details and the result; contract stages: terms, payments, hold / finish). Fields wait for **Submit**; **Next stage** moves on once the stage is complete. Earlier stages stay editable, later ones are view-only. The Move stage / Bid decision / Record result / Edit buttons are gone ("Record result" used to show on records still in Received). The activity log shows each Submit with who, which stage and every field as old → new; prices only say "changed". Typed changes are kept per stage until Submit (a dot marks unsaved stages; leaving the record asks first); extra fields merge per field, so two people editing different ones no longer overwrite each other. Migrations `20261117100000_sales_stage_pages`, `20261117110000_sales_custom_merge`.
- **Inquiry register import (2026-11-17).** Settings › Sales › Import has two tabs: Contract ledger and **Inquiry register**. The register (the client's sheet of every inquiry, won, lost or unanswered) is read as `.csv` or `.xlsx` in the browser and previewed: what each record becomes (won, lost, no bid, cancelled, open, archived), companies that look the same (merge or keep apart), in-charge names matched to employees, rows that need a look. It then imports in parts of 1,000 with a progress bar. Same record number as a contract = one record: the register only fills its empty fields. Inquiries with no result received before a cut-off (default six months ago) go to a new closed stage, **Archived**. Importing a newer file updates the same records; removing an import keeps records another import also wrote. 11,360 real rows import in about 11 s.
- **Records list at scale.** Filters and search run in the database; the list shows up to 500 records with a "narrow the search" note.
- **Company lookup.** Company and client on a record are picked from the customer list; a new one is added with "Create …", which first shows similar existing names. Typing alone no longer creates a customer.
- **Customers tab.** Every customer with its records, open / won / lost / no bid / archived counts, win rate, contract value and quoted totals per currency (price holders only), first and last inquiry, next deadline, main person in charge. A customer page adds inquiries per year, where it is the end user, what it asks for most, its records, and Rename / Merge into… for Settings holders.
- **Reports** are computed in the database (no longer load every record). Migrations `20261117120000_sales_inquiry_import`, `20261117130000_sales_customers_reports`.
- **Name matching** (Settings › Sales › Name matching, also "Fix names" on each earlier import): match in-charge names from the files to employees, merge likely-duplicate companies, see and forget saved matches. Every match and merge is remembered, so importing a newer file keeps them.
- **Tables** (Records, Customers, a customer's records) follow the Employees / Finance format, every column sortable; money is one column per currency.
- **Metrics and filters**: the Customers tab and each customer page show sales all time / this year / last year, projects, active projects, win rate, open bids, customers and new customers (a customer page: share of all sales, last sale), and filter by received dates, result, person in charge and (tab) company type.
- **Fixes**: imported results are dated by the file (offer, else received date), not by the import, so old wins no longer count as this year's sales; a EURO cell above 20 million is imported as Rial with a warning. Migrations `20261117140000_sales_name_matching_metrics`, `20261117150000_sales_import_result_dates`.

### SMS: sign in to Melipayamak with the panel username + API key (FR-78) — deployed 2026-11-16

- **Admin › SMS › Connection** has two choices. **Username + API key (web service)** is the new default and the usual setup: the panel username plus the API key from the Melipayamak panel › Developers › Web service settings. **Console key** is the old way and needs the separate key from console.melipayamak.com. The old way caused the “key is wrong” error: the panel API key does not work as a console key.
- **Live needs a username** with the web service. Line sending and pattern (template) sending both work over it.
- **Melipayamak's refusals are written out:** wrong username or key, server IP not on the allowed list (-109), IP blocked (-108), API key required (-110), or “Melipayamak code N”.
- **Sending pauses itself after a refused sign-in.** A red note on the SMS tab says so, and texts wait in the queue. Saving the settings again, or a successful **Check balance**, resumes sending. Melipayamak blocks a server's IP after repeated failed sign-ins, and the pause keeps that from happening.
- Migration `20261116150000_sms_webservice_connection`.

### SMS: company name on the first line; last line optional (FR-78) — 2026-11-16

- **Admin › SMS › First line of each text** (new) sits above every free-text SMS: request waiting, decision, temporary password and the test text. It is set to «سامانه پرسنلی بهسازان جنوب»; empty adds nothing.
- **"Link at the end of each text" is now "Last line of each text"** and may be empty. It stays «لغو11», because Melipayamak's docs require it at the end of texts sent from a line (error 15 without it).
- Example: «سامانه پرسنلی بهسازان جنوب / درخواست مرخصی روزانه شما (۱۴۰۵/۰۸/۲۵) تأیید شد. / لغو11», one line each.
- Migration `20261116180000_sms_header_line`.

### SMS: Melipayamak's refusal codes in plain English (FR-78) — 2026-11-16

- The SMS log now explains Melipayamak's refusal codes in plain English and keeps the raw reply after it for troubleshooting, e.g. *The text contains a link; … — InvalidData (RetStatus 35, Value 14)*. Covered: wrong user/key, low credit, limits, invalid sender line, panel inactive or documents incomplete, filtered word, link in the text (14), «لغو11» missing (15), invalid mobile (18). Unknown codes still show raw.
- **First live text sent 2026-11-16** once the link was removed: the owner set "Link at the end of each text" to «لغو11», since the account may not send links (code 14).
- Migration `20261116170000_sms_ws_error_codes`.

### SMS: no double texts, no stalled sender (PR #17 review F4, F5) — deployed 2026-11-16

- **No more double texts (F4).** A text is retried only when the request never reached Melipayamak: it could not connect, could not find the server, or the secure connection failed. A timeout, a server error or no reply within 10 minutes now marks the text failed with "not resent (it may have been delivered)", because Melipayamak may already have sent it.
- **One bad text no longer stops all texts (F5).** Each text and each balance check is handled on its own. If one fails unexpectedly, only that row is marked failed (or the balance check shows an error) and the others still go out. A failed row is never sent. The API key is removed from error messages.
- Migration `20261116160000_sms_dispatch_f4_f5`.

### Lunch break not deducted from hourly leave (FR-93) — deployed 2026-11-16 (PR #26)

- **Settings › Working hours and hourly leave** has two new fields: **Lunch starts** (default 13:00) and **Lunch duration (minutes)** (default 60; 0 = no lunch break). It must fall inside the working hours. Same permission as the rest of the card (`work_settings`), so HR can edit it.
- **Hourly leave no longer counts the lunch break.** 12:00–15:00 deducts 2 hours; 13:30–15:00 deducts 1 hour. The 4-hour daily limit counts the same net time (11:00–16:00 is allowed). The request form says "Lunch break (1 hour) is not deducted."
- **Leave wholly inside lunch** (e.g. 13:00–14:00) is still filed and approved, so security sees who leaves the building, but it deducts nothing and does not use up the one-hourly-leave-a-day slot.
- Errands and daily leave are unchanged (a day is still 8 hours). Requests filed before this release keep their amounts; editing one recounts it with the lunch break.

### Manager negative balance and Employees balances (FR-92) — deployed 2026-11-12

- **Managers can borrow annual leave.** A Manager may request annual leave (daily or hourly) past their balance: the whole request is paid and the balance goes negative. The request form first asks them to confirm ("balance will go to −X, monthly accruals will cover it"). A negative carries over at Farvardin 1; nothing is split off as unpaid any more for Managers.
- **Everyone else is capped at what they have available.** Available = balance minus your own pending requests of that type, shown on the form. Asking for more is refused and the form points to the unpaid leave type. Sick leave is unchanged (paid up to the balance, the rest unpaid).
- **Approve dialog shows the whole request** to every approver: who, type, dates and times, duration, reason, replacement (trips: destination or description) and the balance figures (balance now, other pending, available, requested, after approval), with the overdraft or unpaid part called out. The Home card's "balance after" now shows the real figure, negative included.
- **Employees page:** new **Balance**, **Used this year** and **Unpaid** columns (Jalali year to date, days and hours; everyone who can open the page sees them). There is no horizontal scroll: lower-priority columns move into an expandable row, with Edit inside, on every width. The phone card list is replaced by the same compact table.
- **Convert negatives to unpaid:** a button on the Employees page lists everyone below zero with checkboxes (select all, untick the exceptions); confirming returns each balance to 0 and records the amount as unpaid time with an audit row. On a person's edit page HR can convert only part of a negative.
- **Warning when changing a balance** (quick add, set balance, convert) for someone with a pending request of that leave type; HR can still save.
- **Reports › Payroll section** (needs Reports access, so HR has it): per person and period, unpaid leave from unpaid-type requests, unpaid parts of requests and converted negatives, each with date and source, plus the current annual balance, negatives highlighted; CSV for payroll. It is a section under the dashboard for now, not a tab.
- **Past Manager requests are backfilled:** the unpaid part of every current Manager's annual leave moves onto the ledger (a negative balance) in the release migration. A dry-run list is produced first for HR; if payroll already deducted one, HR converts that amount back to unpaid. The dry run on the 2026-11-12 live backup found nothing to move. The release migration now stops with an error if a company's annual type is not flagged.
- **CSV exports** (Finance, Reports, Payroll, personnel and others) prefix cells that start with `=`, `+`, `-` or `@` with an apostrophe so a spreadsheet cannot run them as a formula; imports strip it again.
- **Fresh installs:** the seed flags Annual Leave for manager overdraft (a migration alone left new stacks without it).
- **My balances on the Request page:** one line under the title, as wide as the New request section, with each leave balance (annual, sick; a negative one in red). On a phone the label hides and each type name sits under its amount.
- **"Signing as" shows the signature-box title** of the step (Manage › Approval steps, e.g. «اداری و منابع انسانی») in the approve and reject dialogs, for trips and leave alike; steps without a title keep the person's or role's name.

### HR leave access, per diem on a named HR step, saved signature retry — not deployed

- **HR can change anyone's leave.** Leave balances, Add to balance, the accrual policy and leave outside the list (marriage, bereavement) are no longer locked when the person holds access HR lacks (e.g. Procurement). Still never your own leave and never the admin's. The rest of such a record stays locked; its note now says leave can still be changed (also for someone who can only grant leave outside the list).
- **Per diem and travel booking on the HR step when HR is a named person.** A named approval step whose person holds the HR role counts as the HR step: its approve dialog (Home and Approvals) shows the per diem field and "needs travel booking" for daily work trips, so HR no longer has to approve and then edit the request. When a chain has two HR steps (e.g. a named HR person and the HR role step), only the first one asks for the per diem and travel booking, so a later signer can no longer overwrite it.
- **Approvals page tiles:** the "Needs travel booking" box is gone from pending tiles (it is in the approve dialog); View form now looks like History's (printer icon) and sits beside View signature.
- **Fix:** the approve dialog's signature box stayed empty for the rest of the page when loading the saved signature failed once (e.g. a tab opened before an update). It now tries again on the next dialog; reloading such a tab fixes it at once.

### Replacement on paper only (FR-90) and Edit requests (FR-91) — not deployed

- **Replacement (جانشین) is a name on the paper form, nothing more.** Naming a replacement no longer gives anyone approval authority, the CEO included: requests go to the original approver also while they are away. Saved delegates (Manage › Approval steps) are unchanged. The replacement's sign-off, Home card, calendar entry and paper box stay; the temporary-authority notices and CEO attestation on the request forms are gone. Any temporary grants are revoked by the migration.
- **Edit approved requests, per request type.** Five new toggles in Settings › Roles, section "Edit requests": edit daily leave, edit hourly leave, edit daily work trip, edit hourly work errand, and edit own requests (off for every role by default). The HR role gets the four type toggles, so HR loses nothing; the old HR-only trip correction is replaced by them.
- **Edit button on Manage › Requests** (was Correct): change dates, times, day part, or switch daily and hourly within leave or within work trips (needs both toggles); a daily trip also takes a per diem. Reason and signature are required. Same limits as a new request, but an edit cannot make a balance leave unpaid (a leave of an unpaid type can be lengthened). The leave balance is corrected with a ledger row that Home's "used" counts. A trip made hourly loses its per diem and is refused once procurement started booking or the trip was extended. An hourly errand can be moved to any time of day.
- **Records:** all signatures stay valid; the printed form shows the signed values, then one line per edit (editor-neutral wording). The requester and approvers see the edits on the request. No SMS.
- **Edit on My requests:** someone whose role has "edit own requests" plus the toggle of the request's type sees Edit on their own approved requests on the Request page.
- **Approval steps page has a Save button.** Box names, order, Active and "Require the order to be followed" are no longer saved as you change them; Save (greyed out until something changed) writes them together. Add and Remove still act at once.
- **Fix:** the arrow of the from/to time lists (hourly requests, Edit dialog) sat on top of the time in Farsi; it is on the right again.

- **Calendar:** the List/Month toggle and the list view are gone; the page always shows the month grid with the selected day's requests below it.

### Form signature boxes come from the approval steps (FR-89) — not deployed

- **Approval steps page:** each step now has a **signature box name** (typed when adding a step, editable on the row later). Order, Active and Remove sit in fixed columns that no longer move with the name's length.
- **Printed forms:** after the requester (and, on daily leave, the replacement) the signature row is exactly the active approval steps, in step order, up to four per row, each titled with its box name and showing the signer's name, signature and time. No "Step N" line, no Security box, no separate "Additional approvals" strip.
- A box prints empty until signed; a step the request skips (e.g. department manager = direct manager) prints **"Not required"**. Daily leave without a replacement prints **"No replacement selected"**. Each signature keeps the box name it was signed under, so renaming or removing a step later doesn't change old forms. Renaming a box doesn't flag pending requests as "configuration changed".
- The Replacement box shows the replacement's own signature once they sign (FR-88), or "Declined".

### The replacement signs in the app (FR-88) — not deployed

- A request that names a replacement asks them to sign: Home shows "Sign as replacement", My requests lists "You are the replacement", and the Calendar shows the requests they cover. Sign uses the same pad and consent box as requesters and approvers; it can happen at any time and never holds up an approval.
- The replacement can decline with a note. The request stays as it is and goes back to the requester (Home + My requests), who picks someone else or continues without a replacement.
- Approvals cards show whether the replacement signed. The printed Replacement box shows their signature.

### Blueprint theme — not deployed

- **New look across the app:** near-square corners (3px), white page, no shadows, hairline borders. Side panel and the new phone top bar use the logo's blue (`#20409a`); buttons keep the brand navy.
- **Tabs are underlined text**, not pills: Settings, Admin panel, Employees filters. The language switch is plain text.
- **Tables:** tinted header band instead of a boxed card. Employees and Finance use the full page width, so title, filters and table share the same edges (replaces the 80% table breakout from FR-87).
- **Finance:** one filter row with equal-height controls; totals shown as ruled figures; numbers line up under their headers. On phones each request is a stacked row instead of a sideways-scrolling table.
- **Phones:** top bar with the section name and company logo (logo on the right in English, left in Farsi); flat bottom bar. Add Employee and Excel export are full-width buttons above the filters (the floating add button is gone).
- **Approvals:** request cards rebuilt. Phones show one centred column with equal-size buttons; ticking "Needs travel booking" no longer breaks the card; History uses the same cards. Pending cards have no Cancel (Reject ends the request); in History, Cancel shows for everyone allowed to cancel, not only on trips ticked for booking.
- **All tables highlight the row under the pointer.** The logo opens Home. Design rules are written down in `docs/DESIGN.md`.
- **Fixed:** inputs and outline buttons turned grey on devices set to dark mode; border colour utilities never applied; the Admin panel tab was not highlighted in Farsi.

### Approvals and Finance usability (FR-87) — not deployed

- Approvals absorbs Request archive, preserving authorized review and HR controls. Shared search/status/type filters, photos/personnel IDs, and centered history actions; old archive links redirect.
- Finance has exact Persian calendar dates, separate name/ID/department columns, search, department filtering, sortable data columns and form links. Finance and Employees tables use the full desktop width (see Blueprint theme).
- Settings › Roles › Finance adds a Yes/No **View/print work-errand forms** permission, off for existing non-admin roles. It includes reasons/signatures for eligible work errands, without approval or leave access. Apply migration `20261108200021` before deploying the app.

### View as (FR-86) — not deployed

- **Admin panel › View as:** search a person by name or personnel number and open the app as them, to check
  what they can see. Read-only for 30 minutes: nothing can be saved, buttons still show and say so when pressed.
  The person is not told; Audit records each view.
- An amber strip shows who you are viewing, with a language switch and **Exit**. Exit returns to View as.
- A view that ended (time, another browser) refuses presses on a stale page and sends the next load back to
  View as with a note.
- Deploy: the setting that turns it on lives in `deploy/lib/sync-view-as-hook.sql`, run by every deploy; run it
  again after any `pg_restore` (`docs/DEPLOY-LIARA.md`).

### Correct approved trips (FR-84) — not deployed

- **Manage › Requests:** a **Correct** button on approved daily work errands. HR can change the start date,
  end date and per diem, with a reason and a signature. It also works after the trip has ended, so a forgotten
  per diem can be added any time.
- The signed form keeps its original dates and per diem, then lists each change in order. The employee sees
  corrections on their request. No SMS is sent.
- Changed dates send a booking back to procurement, with the old and new dates. `/finance` marks a corrected
  trip, and the CSV has the correction date.
- Not available on leave, hourly errands or your own trip, or while an extension is waiting.

### Add to leave balance, with history (FR-85) — not deployed

- **Edit Employee:** a new **Add to balance** section for adding days and hours with a reason, saved at once.
  **See history** lists every change to the person's balance, with who made it.
- Each balance shows its total split into quick-added time and the rest, with the reasons.
- **Leave balances** and **Monthly accrual policy** are now collapsed by default. The totals stay visible.
- Someone back early from leave: add the unused time here. The request keeps its dates, so the calendar and
  approved absences still show the original period.

### First and last names, sortable Employees table (FR-83) — `claude/employee-name-fields` (not deployed)

- **Manage › Employees** has separate First name, Last name, ID and Hire Date columns. Click a header to
  sort; click again to flip. The sort stays through search, department, tabs, paging and reload. Default
  is Last name, A to Z, in correct Persian order; 9 comes before 10 in ID.
- **Existing people:** two-word names are split. Longer names stay whole in First name with an empty
  Last name. To find them, sort Last name Z to A; open each person and move the surname across. Nothing
  else changes until then, and every other screen keeps showing the full name.
- **Add Employee** and **bulk import** take first and last name separately, both required. Old import
  files with one name column are refused: download the new template.
- **Personal-info export** has first and last name instead of the full name.
- **Phones:** a Sort control above the list; the number on each card is now the personnel number.
- Only the admin and HR can change a name. The number under each name on desktop is gone (see ID).

### Profile photos (FR-82) — `claude/profile-photos-spec` (not deployed)

- **Profile › Profile photo:** add, change or remove your own photo. Pick a picture or take one on
  the phone, drag and zoom it into the circle, save. Any size works: a 48-megapixel selfie is stored
  as a 256×256 photo of about 15–30 KB, and the phone's location data is dropped.
- **HR** (Manage › Employees › Edit employee) sets anyone's photo and can **lock** it; a locked
  photo shows "Set by HR" on the person's Profile and cannot be changed there.
- Faces next to names in the employee list, approvals, Manage › Requests, Home's pending approvals,
  the org chart, the replacement and approver pickers, and the side-panel profile. Initials when
  there is no photo.

### SMS log history (FR-78) — `main` (not deployed)

- Admin › SMS › Log: each text has **Show history** with every step and its time — queued, the
  request to Melipayamak, Melipayamak's reply (HTTP code and raw answer), sent / failed / retry, or
  why it was skipped or only a dry run. Texts sent before this change show only their start and end.
- The API key box has an eye button to check a pasted key before saving.

### Admin panel v2: sign-ins and sign-out (FR-79) · password rule (FR-80) — `claude/admin-panel` (not deployed)

- **Admin panel is English only** now, left to right, whatever language the admin uses elsewhere.
- New **Sign-ins** tab: the latest sign-ins and everyone signed in now (devices, last activity), with
  **Sign out on all devices** per person and **Sign out everyone except me**. Manage › Employees ›
  edit has the same per-person button for the admin. Resetting a password or deactivating someone
  signs them out too. A page already open keeps working for up to 60 minutes.
- **Passwords** now need at least one digit and one special character (still 8 or more characters).
  Current passwords keep working; the rule applies the next time a password is set. The
  change-password and first-login forms show the rule.
- **Audit log:** filter by who did it (**Done by**) and whom it was about (**About**).
- **System:** shows when the owner's Mac last reported its backup copies, and turns red if copies stop,
  one is missing or one differs. `pull-backups-to-mac.sh` reports after each pull (re-run `install`).
- Scheduled-job history older than 7 days is deleted nightly.
- Migration `20261104090000_admin_panel_v2`.
- **Security fix (PR #17 review F1):** a refused SMS settings save (for example a too-short sender
  line) no longer sends the saved API key back in the error details or writes it to the database log.
  Migration `20261104120000_sms_settings_errors_hide_key`.

### Admin panel (FR-77) · SMS notifications (FR-78) — `claude/admin-panel` (not deployed)

- **Admin panel** (side panel under Settings; Manage on mobile), for the admin only: **Overview**
  (people, sign-ins, requests by type and status, approval speed, requests waiting over 3 days, approved
  leave by department, SMS counts), **SMS**, **System** (version, service checks, database size and
  biggest tables, recent migrations, scheduled jobs, backups) and **Audit log** (filter by period, area,
  action; each entry opens to its before/after; signatures, passwords and keys hidden).
- **SMS** through Melipayamak: texts to the people who can sign the next step when a request is filed or
  a step is approved, to the requester on the final approval or rejection, and to an employee when the
  admin resets their password and ticks **Text it to the employee**. Modes Off / **Dry run** (default:
  logged, never sent) / Live; sending from the line or by approved pattern; test text, balance check and
  a log with reasons (e.g. no mobile on file). The API key is typed once and never shown again.
- The database queues and sends (pg_cron every 30 s + pg_net): no new secret or setting in the app
  container, no compose change. `backup.sh` records each dump for the System tab; release images carry
  their commit for the Version box.
- Migrations `20261103140000_admin_panel`, `20261103140001_sms_notifications` (enables `pg_net`).

### Security staff without Employee: no requests or leave (FR-76) · role buttons — `claude/absence-watchers` (not deployed)

- People with the **Security** role and **without Employee** (subcontractor security staff) no longer
  see the **Request** tab, and Home no longer shows them **My Recent Requests** or **My Balances**. The
  database refuses any request for them and monthly accrual skips them. Anyone with Security **and**
  Employee keeps everything.
- Review fixes: the skipped months stay skipped if Employee is added later (no back-pay of leave);
  a request filed before Employee was removed can be rejected but not approved; work-trip extensions
  are refused for them too; the Request tab and pages follow a role change on the next page load
  instead of after the sign-in token refreshes (up to an hour).
- **New / Edit Employee:** the roles are now on/off buttons (filled blue with a check when on)
  instead of small checkboxes, with a hint under them about Security without Employee.
- Migration `20261103120000_security_only_no_time_off`.

### Absence notifications per person (FR-75) — `main` (not deployed)

- **Manage › Approval steps** has a new **Absence notifications** section. Add a person by name or
  personnel number and switch on what they follow (daily leave, hourly leave, daily work trip, hourly
  work errand) and where (the 30-day **Home tile**, the **full Absences page**). Edit or remove them
  later. Only these people see approved absences, and only their types; the admin still sees
  everything in Manage › Absences.
- The **Approved absences** item is gone from Settings › Roles (and from the HR and Security presets).
  Everyone who had it was moved to the list with all four types and the Home tile, so nothing
  disappears on deploy. A watcher with the full page on finds Absences in the Manage menu.
- Migration `20261102150000_absence_watchers`: table `absence_watchers`, function
  `watched_absences(from, to)`.

### Admin may enter any personnel number — `main`

- On Add Employee and in the Edit Employee personnel-number dialog the **admin** may now type
  any personnel number (letters, symbols, Persian, 1–64 characters), e.g. for security staff,
  who are a subcontractor with no company number. HR, bulk import and the personal-info CSV keep
  the 1–10-digit rule. A number with spaces, @ or non-English letters cannot be the login code,
  so the admin must then enter one. The absences board and finance list show such numbers as
  typed. Migration `20261102140000_admin_free_personnel_no`.

### Manager UX batch — `review/integration-2026-11-02` (not deployed)

- **Employees** is shown only to people with `people` read (HR, admin). Managers without it no
  longer see the page; they read their team on the org chart.
- **Admin login codes:** on Add Employee the admin may type any login code (letters, digits and
  symbols, no spaces or @); empty keeps the personnel number. On Edit Employee the admin clicks
  the code at the top to change the personnel number, and the login code becomes the new
  number. Migration `20261102130000_admin_login_code`.
- **Home absences card:** "Approved absences in the next 30 days", split into Work errands and
  Leave, now right after the greeting. The day picker is gone from Home; absences already under
  way are included.
- **Approvals history:** under the queue, the requests you approved or rejected (the admin sees
  every decided request), newest first, 20 a page, each linking to the printable form.
  Migration `20261102130001_approval_history`.

### Finance sees work errands only — `claude/finance-errands-only` (not deployed)

- `/finance` listed every request, leave included. It now lists only work errands (hourly and
  daily); leave requests no longer reach the finance role at all — the database functions
  filter them out. The filter offers All / Daily / Hourly, and the CSV drops its Kind column.
  Migration `20261102120000_finance_errands_only`.
### Absences board looks 30 days ahead — `claude/absences-lookahead` (not deployed)

- The approved-absences board (Home for hr and security, Manage › Absences for the admin) now
  also lists the approved leave and work errands that **start in the next 30 days**, by start
  date. HR can enter them into the fingerprint attendance system before the day instead of
  finding out on the day.

### Help & guides page — `main`

- New **Help** page (`/help`) for guides, instructions and how-tos. Desktop: link at the bottom
  of the side panel, above "Updated". Mobile: a card on the Profile screen.
- First guide: the Persian user guide for employees and managers (from the 2026-10-31 SOP), with
  its annotated screenshots and a PDF download. Shown in Persian in both languages.

### Admin can finish a request stuck after an approval step was removed — `main` (not deployed)

- When an approval step is turned off (or stops applying to the employee) after the other steps
  already signed, the request had nothing left to sign and stayed pending; Approve and Reject
  failed with "You have already signed this request" (Liara 1405-0001: manager and HR signed,
  then the security step was turned off). The admin's Approve now completes such a request with
  the admin's signature and Reject rejects it. Migration `20261031120000_stranded_request_override`.
- Checked, no change needed: requests can be dated in the past (time off taken without a
  request) and can be approved or rejected after their dates; nothing expires.

### Security: Next.js 16.4.3 — `main`

- `next` and `eslint-config-next` 16.3.8 → 16.4.3 for critical advisories GHSA-2464-fhr4-w9xw,
  GHSA-p3m5-59mp-jv5r, GHSA-673q-mjm6-r5xr (CI's `npm audit` blocked deploys).

### iPhone home-screen app: bottom bar clears the home indicator — `main` (not deployed)

- On an iPhone with the app installed to the home screen, the bottom tab bar now sits above the
  home indicator, and the page leaves room for it. Browsers and desktop look the same as before.

### Home: every-other-week day off tile — `main` (not deployed)

- Home shows a tile for each "Off every other week" day in Settings › General (e.g. Thursday):
  whether its coming occurrence is a day off or a working day (today, when today is that day),
  and the Jalali date of the next off one. No tile when no such day is set; one line per day,
  soonest first, when several are set. Every role sees it. Weekly rule only: an official holiday
  on that day is not reflected here.

### Hourly work errands carry no per diem — `main` (FR-61, not deployed)

Migration `20261022120000_hourly_errand_no_per_diem`.
- The hourly work errand form no longer shows the Head of HR's own per diem field.
- HR's approval of an hourly errand no longer asks for a per diem; only daily work errands do.
- The database refuses a per diem on anything but a daily errand (amounts already saved stay).
  Hourly errands still never reach procurement (travel booking was already daily-only).

### Sign once, Home request details, finance range — branch `codex/approval-fixes` (FR-71, FR-72, FR-62, not deployed)

Migrations `20261021120000` (sign once), `20261021120001` (Home removals).
- One signature approves every step the signer holds on a request (own and delegated), e.g. the Head
  of HR who is also the employee's manager; the approve dialog lists the steps instead of a picker.
- Home's recent requests: "Show more" opens the full details (procurement's transport and note
  included); requests stay until the return-to-work day; rejected ones have a Remove button.
- `/finance` opens on the current and next month.
- Organization chart shows "<name> - <personnel no>" on the focused card, direct-report cards, the
  chain above and the "Reports to" link (migration `20261021120002`: `get_org_chart` returns
  `personnel_no` to every signed-in colleague).
- Trip extensions waiting for HR appear on Home's Pending requests (approve or reject in place) and count in
  "Awaiting your approval".
- Calendar: arrows beside the month label move to the previous / next month (`?month=`); list or month view
  and the selected day carry over.
- **Structured travel itinerary (FR-73, migration `20261021120004`).** Procurement's booking form has
  Getting there (flight legs with one-way option, or company car with optional fields), Hotel (several stays,
  or No hotel) and Other notes. The traveller sees an itinerary card (boarding-pass legs, stays, note) with
  Save as PDF / Save as image (`html-to-image`, `jspdf` 4, loaded on click). Each hotel stay has its own
  cost; the total (what finance gets) shows under the stays (migration `20261021120005`).
- An approved errand still waiting on procurement reads «تایید شده · در انتظار رزرو سفر» / "Approved · travel
  arrangements pending" on My Requests and Home until the booking is done (migration `20261021120003`:
  `my_travel_pending()`).
- Org chart cards show the direct-report count as a bare number ("4", full phrase kept as tooltip/label).

### Travel booking for out-of-town errands — branch `codex/travel-booking` (FR-70, PR #10, not deployed)

Migrations `20261020120000`–`20261020120011`.
- HR ticks «نیاز به رزرو سفر» on a daily work errand when approving (or later on the Requests page),
  with a warning when the traveller's details are missing.
- New Procurement preset and «رزرو سفر» permission; `/procurement` lists approved trips to book, with
  the traveller's details live; procurement records transport, ticket and hotel cost and a note the
  traveller sees on My Requests.
- Managers extend a trip (new end date + reason) from Approvals; HR approves (signed) or rejects;
  procurement updates the booking. The print form shows the signed end date and "extended to".
- HR can cancel travel trips; procurement records the amount lost.
- `/finance` adds transport, ticket, hotel, lost and total columns (and CSV), and a total-cost card.
- Owner review: `/finance` lists pending requests too, in a "Pending approval" section with its own
  totals and the step each one waits on (label only); approved travel trips show at once, marked
  "booking not finished" until procurement is done; the CSV covers both with a status column
  (`finance_requests`, migration `…07`; `finance_approved_requests` kept for the old app).
- Owner review: a Manager-role holder can ask to extend their own trip (HR decides, `…08`). The Head
  of HR's own trips skip HR: they tick «نیاز به رزرو سفر» on their daily errand form and extend their
  own trip at once (`…10`, replacing `…09`'s refusal; `…11`: only while they are still Head of HR). Reject
  extension asks for confirmation; the travel switch and Cancel trip are hidden on the viewer's own
  requests; missing-field lists use the locale's "and"; "1 trip waiting on procurement" is singular.

### Internal cleanup — branch `codex/refactor-cleanup` (not merged or deployed)

No visible change. Plan and status: `docs/REFACTOR_PLAN.md`.
- Removed the unused `getAllEmployees` server action (an open endpoint nothing called) and dead
  helpers (`lib/device.ts`, `lib/auth/permissions.ts`, `frequencyOf`).
- One shared copy each of the signature / per-diem pre-checks, work-settings defaults, CSV download,
  ISO-date and working-day helpers, and the `.env.local` loader.
- Client screens read their own translations instead of ~600 lines of `labels` props built by pages.
- `npm run test:deploy` now runs all four deploy suites (needs Docker), as CI does.

### Wording — branch `codex/per-diem-wording` (not committed or deployed)

- Settings › Roles: shorter delegate and CEO / Head of HR descriptions (Farsi and English).
- Farsi now calls per diem «حق ماموریت روزانه» everywhere in the app (was «فوق‌العاده ماموریت»).
- Request forms: the approval coverage box is hidden from people who approve nothing. For approvers it
  lists "Away from", "Until" and "Back at work" on separate lines, saying start/end of day instead of
  midnight. Everyone sees "Back at work" (next working day, skipping weekends and holidays; same day
  with a time after hourly leave/errands and morning half days).

### Head of HR enters their own per diem — branch `codex/hr-head-per-diem` (FR-68, not deployed)

Migration `20261019120000_hr_head_own_per_diem.sql`.
- The designated Head of HR's hourly and daily errand forms ask for their own per diem (optional,
  whole Rials). Their HR step is exempt, so before this no one could ever enter it.
- Saved at submission and not editable afterwards. Shown as "Entered by requester (Head of HR)" on
  My Requests, the printed form and the finance list and CSV.

### Approval delegation and automatic CEO step — branch `codex/approval-delegation` (PR #7, not merged or deployed)

Local branch only; nothing below is live. Spec `docs/specs/2026-10-17-ceo-delegate-approval-design.md`.
Migration `20261018011333_approval_delegation.sql`.
- New Yes/No **approval delegate** permission (twentieth access item). Settings › Roles gains a saved
  approval delegate (admin for anyone; holders for themselves) and admin CEO/HR-head/HR-step mapping.
- An eligible leave replacement becomes a temporary delegate for the exact absence (half days use the
  configured workday halves, previewed on the form); otherwise the saved delegate continues.
- When the CEO's appointed delegate (for example the head of HR) submits their own request with a
  separate responsibility confirmation, the CEO step is approved automatically at once; other
  required steps still apply. Every other request needing the CEO can be signed by the CEO or the
  delegate ("on behalf of").
- Approval queue, home inbox, progress and print keep exact step identity; automatic approvals print
  their recorded authority statement with no fictitious signature.

### Sensitive role access — 2026-10-15

- Admin confirms sensitive permissions before saving a new or existing role; write-capable items
  show a warning icon and text in Farsi and English. Read-only access does not trigger a warning.
- Only admin assigns roles with write access or HR/Finance identity powers. HR retains its duties
  but can assign only Employee/Manager. Manager remains available through `role_manager`.
- Forward migration: `20261015153112_sensitive_role_assignment.sql`.

### Admin-configurable roles and permissions — FR-55 (2026-10-13)

Migrations `20261013200001`..`200007`. Spec `docs/specs/2026-10-07-configurable-roles-design.md`.
- **Settings › Roles** (admin): create, edit and delete custom roles, and edit the HR, Security and
  Finance presets. Each of 19 access items is Allowed, Read only or Not allowed, in collapsible
  sections with a section-level dropdown; dependent items are raised automatically with a note.
  Role names are English. Deleting a role lists its holders and copies their personnel numbers.
- **Role checkboxes** on Add Employee and Edit Employee list every role by its English name (the raw
  slugs and the label-based e2e selectors are gone); boxes the caller may not toggle are disabled.
- **Transfer admin** (Settings › Roles): the only way the single admin changes (own password plus the
  new admin's personnel number). A unique index now allows exactly one admin row.
- **Every grant is a permission, not a role literal.** About 60 policies, RPCs and triggers and the
  server actions moved from `admin` / `hr` checks to `private.has_perm(uid, key, level)`. The
  subset rule `private.can_act_on` stops a delegate acting on themselves, on the admin, on anyone who
  holds more access, or on the people whose password would let them sign as a manager, department
  manager, hr holder, named approver or clearance signer. A non-admin can no longer make themselves a
  department's manager.
- **Presets keep today's behaviour**; HR also holds work settings, holidays, special leave, absences
  and finance (owner ruling, 2026-10-13). New items from main: `absences`, `finance`,
  `personal_info_own` (the per-role «may edit own personal information» switch, on no preset),
  `special_leave`. «Enforce approval order» follows `approval_steps` edit; hours per day stays
  admin-only.
- Navigation follows permissions: Finance is a Manage item for callers who already have the group,
  else a bottom tab; the old HR `/manage/settings` page forwards to `/settings`.
- Add-first: `private.has_permission` keeps every legacy key as an alias and
  `app_set_user_roles(uuid, app_role[])` still works (it delegates to the new
  `app_set_user_role_ids(uuid, uuid[])`), so the app still running during a deploy is unaffected.
- Behaviour change: `app_create_employee` now refuses the `admin` role on every branch.
- **Password resets stay admin-only** (review decision, 2026-10-14, `20261013200006`/`200007`): no
  role can hold a Passwords item, the bulk-reset checkboxes appear only on rows the database accepts,
  and the reset error names the employee code when there is no personnel number.
- Transfer admin accepts Persian/Arabic-Indic digits and a Farsi keyboard layout, as login does.
- Tests: `tests/sql/fr55-roles-permissions.sql`, the four earlier SQL files kept green as the parity
  proof, `tests/unit/permissions-catalog.test.ts` and friends, `tests/e2e/roles.spec.ts`.

### Request page sections and approval steps on My Requests (2026-10-13)

- «درخواست»: «ثبت درخواست جدید» and «درخواست‌های من» are collapsible sections, closed by default.
  With a pending request, My Requests opens showing only pending ones, and «نمایش درخواست‌های قبلی
  (n)» at the bottom reveals the rest; with nothing pending, opening it shows every request.
- Each request card shows its approval steps (who signed, who it waits on), open by default while
  the request is pending.
- The approver banner's «نمایش» opens «تأییدها»; the daily-leave tab opens the form section.

### Request outcome banner for requesters (2026-10-13)

- On any page, a requester whose pending request is approved (every approval step signed) or
  rejected (at any step) sees a banner: «درخواست شما «مرخصی استحقاقی (۱۴۰۵/۰۷/۲۲)» تأیید شد.» or
  «… رد شد.» with the rejection reason. It stays until «نمایش», which opens My Requests with every
  request listed.
- Checked every minute while the app is open and on return to the foreground, only while the
  person has a pending request.

### Leave type as one-tap choices (2026-10-13)

- «نوع مرخصی» on the daily and hourly leave forms is now a row of tappable options instead of a
  dropdown: every type is visible and one tap picks it. With only one type, it is preselected.

### New-requests banner for approvers (2026-10-13)

- Home and «تأییدها» re-check the approver's queue every minute while the page is open, and again
  when the app comes back to the foreground. New requests show a banner («۲ درخواست جدید — نمایش»);
  tapping it refreshes the page. The page never refreshes by itself.
- A request that leaves the queue while the page is open (the requester cancelled it, or another
  approver decided it) disappears on the next check without a banner.
- Approving or rejecting a request that is no longer pending now says so («این درخواست دیگر در
  انتظار نیست؛ لغو شده یا قبلاً بررسی شده است.») and removes it from the page.
- Fixed: after a refresh, the Home pending card and the approvals queue now show the current queue
  (both kept their first list until the page was reloaded).

### Leave outside the list, HR order switch, quicker person pickers — FR-65–FR-67 (2026-10-13)

Migration `20261013130001`.
- **«مرخصی خارج از لیست»** at the bottom of Edit Employee (hr, admin): «ازدواج» adds 3 days of annual
  leave once, for a first marriage (only while personal info says مجرد; it then switches to متأهل);
  «فوت اقوام نزدیک» adds 3 days for each death, with a required note (who and when), listed with
  dates and notes. Either can be removed if added by
  mistake.
- **HR** can turn "Require the order to be followed" on and off.
- **Person pickers** (approval steps, direct manager, clearance): a single match or an exact
  personnel number is selected automatically; several matches ask you to pick one.
- The hourly leave form now says one hourly leave per day is allowed.

### Approval steps on the requester's Home — FR-64 (2026-10-13)

Migration `20261013120001`. Each recent request on Home has «مراحل تأیید»: tap to see every approval
step in order — signed (by whom, when), rejected, or still waiting (and on whom) — so the requester
knows whom to follow up with.

### Client feedback: security board, admin override, HR settings, per diem — FR-56–FR-62 (2026-10-12)

Migrations `20261012120001`–`20261012120004`. Spec
`docs/specs/2026-10-12-client-feedback-approvals-settings-design.md`.
- **Security board («غایبین تأییدشده») on security's Home screen:** security sees everyone who is out on a day
  with every approval in place — daily and hourly leave, daily and hourly errands — defaulting to
  today, with a date picker. Pending requests never show. Security no longer approves anything:
  security and admin approval steps are switched off and can no longer be added.
- **Hourly leave:** at most one hourly leave per person per day (pending or approved; cancel or
  rejection frees the day), and the daily cap can never be set above 4 hours.
- **Admin override:** admin is no longer an approval step. Pending requests still reach the admin,
  whose approval signs every remaining step at once (named-person steps included) and completes
  the request. An admin who also holds a step (e.g. hr) signs just that step unless they tick
  «تأیید همه مراحل باقی‌مانده». Admin can reject any pending request.
- **HR settings:** HR opens Settings: working hours, hourly cap, weekly and every-other-week days
  off, official holidays (incl. CSV import). The approval-order switch stays admin-only.
- **Unlimited carryover:** the whole remaining balance carries into the next Jalali year; nothing is
  forfeited at Nowruz. The carryover-cap field is gone from the leave policy editor.
- **Per diem:** HR's approval of a work errand has an optional «فوق‌العاده ماموریت (ریال)» field.
- **Finance (`/finance`):** finance (and admin) see every fully approved request in a month range,
  with per diem, totals and an Excel (CSV) export.
- **Personal information is view only for its owner (FR-63, migration `20261012130001`):**
  Profile › Personal information shows it read-only; HR and admin edit other people's from
  Manage › Employees (HR never an admin's, nor their own; the CSV import enforces the same). The Home
  reminder no longer asks people to fill in information they cannot change.
- **Demo seed:** HR test account `hr-101` and finance `4002` (password `Demo!2026`).

### Clearance form — FR-54 (2026-10-07)

Migrations `20261007150001`–`20261007150003`. Spec `docs/specs/2026-10-07-clearance-form-design.md`.
- **Manage › Employees › «تسویه حساب»:** hr or admin files a departure clearance form: reason, last
  working day, father's name and birth certificate number (taken from personal info, or typed and
  saved there), and the sign-off rows.
- **Rows:** start from a default list (Profile › Clearance forms › Default rows): HR (always),
  warehouses, maintenance, QC, the employee's department, cashier, asset custody, IT, executive
  manager, management. Each row is a department's manager or a named person; HR adds, removes or
  reassigns rows on each form.
- **Signing:** every row signs in any order with a remark and a signature (the saved one is
  offered); then **finance**, a new role, signs last with the settlement date. Signers see what
  waits for them on Profile and on Home.
- **Deactivation:** the account switches itself off at 00:05 on the day after the last working day
  (immediately if that day is already past), and the person's pending requests are cancelled.
- Printable sheet matching the paper form. hr can cancel a form until the account is switched off.
- **Employees page:** the filter, search and department picker now span the table's width.
- **Person pickers** on clearance forms (employee, row signers, default-row people) are a search box:
  type 2+ characters of a name or personnel number and pick from up to 5 suggestions, sorted by
  personnel number. The **Direct Manager** field on Add Employee and Edit Employee works the same way.

### Saved signature and personal information — FR-52, FR-53 (2026-10-07)

Migration `20261007140001`. Spec `docs/specs/2026-10-07-saved-signature-and-personal-info-design.md`.
- **Saved signature (Profile):** draw it, or upload a photo that is cropped to the signature,
  fitted to the box and compressed. Request forms and approve dialogs open with it filled in; the
  consent box is still ticked every time, and «پاک کردن امضا» draws a one-off instead. Only the
  owner can see it.
- **Personal information (Profile › Personal information):** identity, bank, contact and
  employment details, all optional. National ID, Sheba and card numbers are checksum-validated;
  Persian digits and spaces are accepted.
- **HR and admin** see and correct it on the employee's edit page (HR read-only on an admin), filter
  Manage › Employees by «اطلاعات ناقص», and export or import it as CSV under «اطلاعات شخصی».
  Every change, export and import is audit-logged without the values.
- **Home** shows a dismissible reminder until personal information and a signature are saved.
- Signature images on request forms are drawn aspect-fit instead of stretched.

### Home balances (2026-10-07)

- **My Balances** shows only what remains, in bold («۵۲ روز و ۱ ساعت مانده»), and wraps instead of
  running out of the card. The progress bar, the "used" line and unpaid leave (no balance) are gone.
- Durations say "1 hour" / "1 day" instead of "1 hours" / "1 days" in English.

### HR administers employees and departments — FR-51 (2026-10-07)

Migration `20261007130001`. Spec `docs/specs/2026-10-07-hr-employee-admin-design.md`.
- **HR edits employees:** name, hire date, department, direct manager and the new **job title**
  field; deactivate and reactivate; add or remove the **manager** role. Not on admins, and not on
  their own record (shown read-only with a note). Personnel number, password reset and other roles
  stay admin-only.
- **HR manages departments:** the Departments page is open to HR. Add, **rename** (new inline
  Farsi + English edit, also for admins), set the department manager, view members, post monthly
  accrual. The department code stays admin-only.
- **Fixed (security):** the database never checked `job_title` or `personnel_no` on profile updates,
  so an employee could change their own (and a manager a report's title) through the API.
- **HR cannot set the manager of their own department** (`20261007130002`, from the security
  review): that person signs the department-manager step on HR's own requests. The picker is
  disabled on HR's own department. Department managers must be from the same company.
- New grants go through `private.has_permission`, the seam for admin-configurable roles later.
- The Edit Employee "Admin actions" card is now "Account" / «حساب کاربری».

### Leave amounts as days + hours (2026-10-07)

UI only, no migration.
- **Fixed: Edit Employee refused to save balances with hours.** A balance was shown as decimal days
  in a box that stepped by half days. An imported «۳ روز و ۶ ساعت» (3.75 days) failed the browser's
  step check, so the whole form, roles included, would not submit. The stored balances were
  always correct.
- Balances, opening balances and the three accrual-policy fields on the Add and Edit Employee
  forms are now **whole days + whole hours**. A balance may be negative (minus sign on both
  parts; mixed signs refused, as in the CSV import). Hours stay below one working day.
- Minutes below a whole hour (from 30-minute hourly leave) are kept on save, with a note under the
  field. Policy values are no longer rounded to 2 decimal days on every save.
- Policy labels drop "(days)": «تعلق در هر ماه», «سقف سالانه», «سقف انتقال به سال بعد».

### Pre-pilot hardening (2026-10-06)

Migrations `20261006120003`–`…04`. Spec `docs/specs/2026-10-06-first-login-password-design.md`.
- **Fixed: unpaid leave counted as paid.** The seed marked «مرخصی بدون حقوق» as paid, so an approved
  unpaid-leave request stored 0 unpaid minutes and the reports under-counted unpaid time. The type is
  corrected and existing requests are backfilled.
- **First-login password (FR-50):** new, imported and admin-reset accounts must choose their own
  password before using the app. The issued password is refused.
- **Same-password change refused** (`20261007120001`): `app_change_my_password` rejects a new
  password equal to the current one, so the first-login flag cannot be cleared without a real change.
- **Login slips:** the one-time credentials screen (new employee import, password regeneration)
  prints one cut-out slip per person: name, login code, temporary password, site address.
- **Uptime check:** `.github/workflows/uptime.yml` checks app, Auth, database and certificate expiry
  every 15 minutes; a failed run emails the committer of its schedule.
- **Offsite backups:** `deploy/liara/pull-backups-to-mac.sh` copies the VM's daily dumps to the
  owner's Mac (launchd, daily), verifies checksums, and warns on stale backups or a full VM disk.

### Org chart, personnel import v2, two-level sign-off (2026-10-05)

Spec `docs/specs/2026-10-05-org-chart-and-personnel-import-design.md`, plan
`docs/plans/2026-10-05-org-chart-and-personnel-import.md`. Migrations `20261005120001`–`…05`.
- **Organization tab (FR-44):** every role browses the org chart — opens on your own card, the
  chain above you and your direct reports below, click any card to move, Back to return, search by
  name. Desktop side panel; on mobile a link on Profile.
- **Bulk import v2 (FR-45):** the template now takes the client's personnel list as-is —
  supervisor + manager numbers, department code or names (new departments are listed and must be
  acknowledged), remaining leave as signed days + hours. Rows may be in any order. The uploader
  picks the date the balances were counted to; accrual resumes the next Jalali month. Department
  managers are derived from the file. Replaces `annual_days` / `sick_days`.
- **Department codes (FR-46):** 2–4 uppercase letters/digits, shown on Manage › Departments.
  Existing codes were uppercased (`qc` → `QC`).
- **Two-level sign-off (FR-47):** new *Department manager* approval step (seeded **off** —
  activate on Manage › Approval steps) plus a department manager picker on Manage › Departments.
  The department manager's signature prints in the strip below the paper form's boxes.
- **Negative balances (FR-48):** opening balances and HR corrections may go below zero; displayed
  as «−۱ روز و ۴ ساعت».
- **Import modes (FR-49):** Add new only · Add & update · Replace. Replace lists who the file
  leaves out (deactivate/keep, per-person override), asks about conflicts, deletes unused empty
  departments and confirms with the counts. Optional "also overwrite balances". A deactivated
  department manager is now replaced by the file's manager in every mode.
- Deactivating an employee (Edit Employee › Admin actions) now asks for confirmation first.
- `docs/files/Personnel_CLEAN.csv` cleaned for upload (supervisor numbers rebuilt, two supervisor
  names completed, `MKT` code, Mansour Kheiri to `EXEC`).

### HR admin redesign (2026-10-05)

From the design handoff in `docs/design/design_handoff_hr_admin_redesign/README.md`:
- **App shell:** the top header is gone. The side panel carries the logo, Home / Request /
  Calendar, a labelled **Manage** group (Employees, Departments, Approvals with a pending-count
  badge, Request archive, Approval steps, Reports; each role sees only what it can reach),
  **Settings** on its own (admin), and a footer with refresh, the profile link and a fa/en switch.
  Mobile keeps the bottom bar, now with a Profile tab; its Manage tab opens a `/manage` list.
- **Home:** the four request buttons are removed. Approvers get a pulse band (present today, on
  leave by type, on errand, awaiting approval with the oldest age) scoped to their team or the
  company, and the top five pending requests with inline approve/reject, a short-staffed warning
  and the balance after approval. Everyone sees entitled / used per leave type and the next
  official holiday.
- **Manage › Employees:** search by name or personnel number, an all / my direct reports /
  inactive filter, a department filter, localized role chips, the next upcoming leave, lock hints
  for managers, and server-side pagination at 25 per page. `/team` now redirects to the
  direct-reports filter.
- **Settings** moved to `/settings` (admin only) and holds only weekly days off with working hours
  and official holidays, each card with its own save. Departments (with members and accrual) moved
  to `/manage/departments`, the approval chain to `/manage/approval-steps` (admin + hr); the old
  `/manage/settings` URL forwards each role.
- **Reports** shows two bar cards (department capacity today, time off by department); the period
  selects apply immediately and the five CSV reports sit behind one Excel export menu.
- Middle-dot separators next to Persian digits in Home and Manage became hyphens.

### Codebase cleanup (2026-10-04) — no user-visible change

Driven by `docs/CLEANUP-AUDIT-2026-10-04.md`, to cut what agents must read:
- `lib/actions/leave.ts` (1,619 lines) split into `lib/actions/leave/{requests, balances,
  reference, approvals, signatures, calendar, review}.ts`. Every server action now starts with
  the shared `requireCaller()` guard; the error messages users see are unchanged.
- The four request forms share their date, time, errand, replacement, balance-preview and
  feedback pieces (`request/_components/FormParts.tsx`, `useRequestForm.ts`); both employee
  forms share their roles, accrual-policy and date pieces. Every date input is now
  `components/PersianDateField`.
- New `supabase/schema.sql` (`npm run schema:dump`): the one current copy of every table,
  function and policy, so nobody has to find the last of nine definitions across 55 migrations.
- Removed dead code: unused UI primitives, server actions (`setTeam`, `setManager`) and helpers,
  the `next-themes` dependency, 11 unused translation keys, unused fonts and images, scaffold
  files. `deploy/migrations` and `deploy/sql/seed.sql` became symlinks into `supabase/`.
- Tests: source-text assertions replaced by behaviour tests or dropped; e2e helpers live once in
  `tests/e2e/_helpers.ts` and honour `E2E_ADMIN_CODE` / `E2E_ADMIN_PASSWORD`.

### Removed (2026-10-04)

- The admin-only `/manage/allocations` screen. Nothing linked to it since opening balances moved
  to the Add and Edit Employee forms (FR-43), which remain the way to set a balance.

## a0cb7b1 — 2026-10-01 (Liara testing release)

Everything below is in this release. The on-prem client server runs the older `8ba15e9`.

### Dependency security updates (2026-09-30)

Updated Next.js and eslint-config-next from 16.2.9 to 16.3.8 and refreshed
vulnerable dependencies within their existing version ranges. Full `npm audit`
now reports zero vulnerabilities, including development tools. Clean lockfile
installation, 440 unit tests, lint, deployment checks, and the production build
passed. These changes are now deployed to Liara; see the hosting entry below.

### Private deployment files excluded from Docker builds (2026-09-30)

The build context now excludes `backups/`, `.bj-deploy/`, and `.env*` at every
folder depth, including `deploy/.env`. Database dumps and deployment secrets
are kept out of the builder's `COPY . .` inputs. Verified with synthetic private
files and required app/deployment inputs in an actual Docker scratch build.

### Liara VM deployment (2026-09-30) — testing rollout

The app is hosted on **Liara** (liara.ir), an Iranian cloud provider, instead of the
company's own server. The company's IT could not create a public subdomain for the on-prem server,
so it could never be reached from outside the office without the VPN. Still in testing.

The initial PaaS/one-click proposal was superseded on 2026-09-30 by one Debian VM
running the minimal Docker stack, with public HTTPS and Linux releases built off-VM.
The fresh stack has public IP HTTPS, verified desktop/mobile login and session
persistence, a daily backup timer and a successful 33-table restore rehearsal.
GitHub Actions builds/tests Linux releases; its approved `bj-deploy` account is
restricted to the deployment entrypoint and the environment accepts only `main`.
Push-triggered build and deployment passed in run `36806814730`, deploying `a0cb7b1`.
Post-deployment browser checks and controlled app-image rollback also passed;
evidence is in `docs/AGENT-LOG.md`.

Runtime proxy tests corrected two client-IP configuration errors: use Caddy's
`{client_ip}` placeholder, and overwrite the header without a conflicting delete.
Both pinned Caddy versions now pass spoofing/forwarding tests. The live Auth
burst probe returned 30 credential rejections followed by 10 rate-limit rejections.
Public HTTPS uses HTTP/1.1 and closes connections after responses to avoid observed
external connection stalls; private service connections still reuse connections.

### Login rate-limit units corrected (2026-09-30)

Renamed the setting to `RATE_LIMIT_TOKEN_PER_IP_5_MINUTES` to match pinned
GoTrue v2.170.0: the default 300 refills at one request/second, with burst capacity
30. The old `RATE_LIMIT_TOKEN_PER_IP_HOUR` remains a fallback; existing numeric
values are preserved without conversion. Corrected docs/tests and the claim
that a missing rate-limit header falls back to the peer IP: this version skips
limiting when the header is absent. No service version or live setting changed.

### Login rate limiting, per client IP (2026-08-31)

Preparation for publishing the login page on the public internet. Caddy stamps
`X-BJ-Client-IP` from the connection and the app forwards it for server-side Auth
calls. An external caller cannot choose the value. Employees behind one public
NAT address still share a bucket; this is not a per-person limit.

The token endpoint serves password logins and refreshes. In pinned GoTrue,
missing rate-limit headers skip limiting; a gateway/app address used as the
header would collapse all clients into one bucket. The private internal
listener preserves the original trusted stamp. See the five-minute unit and
burst-capacity correction above.

Two `.env` settings are documented in the runbook:
`RATE_LIMIT_TOKEN_PER_IP_5_MINUTES` and `TRUSTED_PROXY_CIDRS` (which upstream
proxy may declare the real client IP). This does not replace a password policy.

### HR can now set leave balances and monthly accrual (2026-08-19)

An HR user adding an employee saw no time-off section at all — no opening balance, no yearly cap, no
monthly accrual — so every new hire they created had to be finished off by an administrator. Those
fields now appear for HR exactly as they do for an admin, on both the **Add Employee** and **Edit
Employee** screens.

This was never a deliberate split. The fields were hidden because the database refused HR those
three operations, and showing them would have produced a form that failed on save. Both halves moved
together.

**What HR still cannot do**, unchanged: assign roles, or change an employee's name, hire date,
department or manager. Those remain with administrators and direct managers.

**One new limit:** nobody except an administrator can change *their own* leave balance or accrual
rule. An HR officer granting themselves leave is the kind of thing an audit asks about, and the app
already draws the same line for approvals — nobody but an administrator signs off their own request.


### Dates that do not exist are now refused instead of silently changed (2026-08-18)

**Fixed.** A date typed into either import file — an employee's hire date, or a holiday — was
accepted even when that day does not exist, and was then stored as a *different* date with no
warning. 30 Esfand in a year where Esfand has 29 days became 1 Farvardin of the following year;
30 February became 2 March. Nothing was shown back to the person importing, so there was no way to
notice.

For a hire date this mattered beyond tidiness: monthly leave accrual skips months that ended before
someone was hired and pro-rates their first month, so a shifted date moves the leave they earn.

Such a row is now reported as an invalid date on its own line, like any other bad cell, and the file
is not imported until it is corrected. Genuine month-end dates are unaffected — 31 Shahrivar and
30 Esfand of a leap year are real days and still import.

Both import files now share one date reader, so the two cannot drift apart again.

### A date outside the supported calendar now says so (2026-08-18)

**Fixed.** Requesting leave for a date before Farvardin 1400 (March 2021) was refused with
*"An unexpected error occurred"*, which gave no clue that the date was the problem. It now explains
that the date is outside the range the system can record.

Worth knowing: this limit applies to **leave request dates only**. Hire dates have no limit —
an employee hired decades ago is entered, stored and displayed correctly, and their leave accrues
normally.


### Approval steps can now name a specific person, and HR can set them up (2026-08-18)

The approval chain could only require a **role** — the requester's manager, then anyone in HR. It can
now also require **one named individual**, chosen by name, personnel number or login code. Their
signature is then needed on every request.

A named step belongs to that person alone. **Not even an administrator can sign in their place** —
that is the whole point of naming someone, and an override would quietly turn a required signature
into an optional one. If that person's account is disabled, requests needing their signature stop
rather than sliding through, and the step is flagged in red on the Settings screen so somebody fixes
the configuration instead of wondering why approvals have stalled.

**HR can now manage the approval chain too**, not just administrators — adding steps, reordering
them, switching them off, and removing them. This is the only setting HR gains: work settings,
holidays, departments and roles all remain administrator-only, and an HR user opening Settings sees
the approval card by itself.

Removing a step never erases history. Signatures already collected stay on the request and still
print, because only the future requirement is removed.

If the chain ends up with more approvers than the client's paper form has boxes, the extra
signatures print in an **additional approvals** strip beneath them, rather than being left off the
sheet.


### A weekday can now be off every other week (2026-08-18)

The working week was previously "these weekdays are always off". The real week at the client is
**Friday off every week and Thursday off every other week**, which that could not express.

Each weekday in Manage → Settings is now a three-way choice: **working day**, **off every week**, or
**off every other week**. Choosing the last one reveals a reference-date field — pick any date that
*is* a day off and the app alternates from it indefinitely. The reference date is required: without
it there is no way to know *which* Thursdays are off, so the setting is refused rather than guessed.

Leave duration, half-days, hourly leave and the calendar all honour it. A leave request spanning two
weeks is charged for one Thursday, not two. Work errands are unaffected — they may fall on a weekend
or holiday, as before.

Nothing changes for a company that has not set an every-other-week day.

### Bulk upload for official holidays (2026-08-18)

Manage → Settings → **Bulk upload** takes a CSV of holidays with the same four fields as the form:
date, Farsi name, English name, and repeats-yearly. A template downloads from the same dialog.

Dates may be Persian (`1405/01/01`) or Gregorian (`2026-03-21`); repeats-yearly accepts بله/خیر as
well as yes/no. The whole file is checked before anything is saved, and every bad line is listed
with its line number — so a file is never half-imported. A date already in the list is **updated**
rather than duplicated, which makes re-uploading a corrected file the natural way to fix a typo. The
result reports how many were added and how many overwritten.

Repeats-yearly remains a note only: Persian holidays do not fall on the same Gregorian day each
year, so each year's dates still have to be uploaded.

### A personnel number that is already taken now says so, on the field (2026-08-18)

**Fixed.** Adding an employee with a personnel number that already belongs to someone showed
*"An unexpected error occurred. Please try again."* in a red bar at the top of the form. Nothing
told the admin which field was wrong or that the number was the problem, so the natural response was
to retype the same number.

The message now appears directly under the **Personnel number** box and reads
*"This personnel number is already in use by another employee."* / «این شماره پرسنلی قبلاً برای
کارمند دیگری ثبت شده است.» It clears as soon as the number is edited, and the top bar no longer
appears for this case — the same problem is never reported twice on one screen.

The cause was not the form. The database has always rejected a duplicate with a precise message, but
the app's table of known database messages had no entry for it, so it fell into the catch-all
"unexpected error" reply. Two related messages were missing the same way and are now covered: the
database's own uniqueness check (which catches two people saving the same number at the same instant)
and a personnel number that is not 1–10 digits.

Screen readers announce the message and the box is marked invalid, so the error is not colour-only.

### HR reports, downloadable for Excel (2026-08-18)

- New **Reports** screen for HR and admins, with five reports over any period you pick:
  - **Leave balance by employee** — every active employee, one column per leave type.
  - **Requests by status** — how many, how many days, and how many unpaid days.
  - **Absence by department** — which departments lost the most days. Work errands are excluded,
    because an errand is work, not absence.
  - **Requests waiting** — what is still pending, how many days it has been waiting, and **who it is
    waiting on** (the manager, HR, or both).
  - **Headcount by department** — active staff, plus who joined in the period.
- Each one downloads as a **CSV that opens directly in Excel** with Persian text intact. Day figures
  are plain numbers, so they can be summed and sorted in the spreadsheet.
- The period you choose is part of the web address, so a report can be bookmarked or sent to someone.
- Managers do not get this screen — it is company-wide, and a manager's remit is their own team.

### Requests now need two signatures: the manager and HR (2026-08-18)

- A request is no longer approved by one person. It waits until **both the employee's direct manager
  and HR have signed**, and only then does it count as approved and come off the leave balance. Until
  then it stays pending — a single signature changes nothing.
- **Either of them can go first.** That is what the client asked for, and it is the default.
- **You can change that later without new work.** Manage → Settings has a new *Request approval
  steps* card: give each step a number, turn steps on or off, and switch on "require the order to be
  followed" to make them sign in sequence instead.
- The approvals screen now shows the whole picture — who has signed and who is still needed — rather
  than just "pending".
- Rejection stays with either of them: if the manager or HR rejects, the request is rejected
  immediately, and whoever already signed is still recorded.
- An admin can sign in place of either party, but still has to sign — nobody can skip a step. Nobody
  except an admin can sign their own request.
- The printed form fills itself in properly now: the manager's signature goes in the تصویب کننده box
  and HR's in the امور اداری و منابع انسانی box.
- Requests decided **before** this change keep their existing approval and are shown as signed by the
  manager, which is who decided them. They are not re-opened.
- Three migrations, no data loss. The one that adds history to existing requests can be re-run safely.

### HR can review and print every request (2026-08-18)

- HR now has a **Request review** screen listing every request in the company — pending, approved,
  rejected and cancelled — searchable by name, personnel number or tracking number, and filterable by
  status and request type.
- Each request can be **printed as the paper form the company already uses**: the daily leave form
  (BJ-F 50210), the hourly leave form (BJ-F 50208) or the work errand form (BJ-F 50207), each with
  its own four signature boxes laid out as on the original.
- The two signatures the app captures — the requester's and the approver's — print as real images
  with the date and time they were given. The remaining boxes (جانشین, حراست, and HR's own) print
  empty for a handwritten signature, and the sheet says so, so nothing looks missing by accident.
- The daily leave form also prints the employee's remaining annual leave on the HR line, noting that
  the figure is as of printing.
- **HR can now see the private reason on a request.** This is a deliberate change, made because HR
  already signs and files the completed paper form today. Nothing changed for anyone else — teammates
  still see only that a colleague is away, never why.
- One question for the client: is there a paper form for the **daily** work errand? We have
  photographs of the other three but not that one, so it currently prints on the errand form.

### New HR role — first step (2026-08-18)

- Added a fifth role, **HR (منابع انسانی)**, alongside admin, manager, employee and security. An admin
  assigns it from the employee's edit screen, the same way as any other role.
- An HR user now gets the **Manage** tab and can see **every employee in the company**, not just their
  own department — which is what they need in order to co-sign requests and run reports later.
- HR is deliberately kept out of company configuration: work settings, holidays, leave allocations and
  departments all still refuse anyone who is not an admin, and refuse them by redirecting rather than
  by merely hiding a button.
- **HR can add employees** to any department and set who they report to. Every account HR creates is
  an ordinary employee: only an admin can make someone a manager, HR, security or admin, and that
  limit is enforced inside the database rather than by hiding a control. Bulk import from a
  spreadsheet works the same way — a role column in the file is ignored for an HR user.
- New employees created by HR get the standard leave amounts automatically, with no admin step.
- HR cannot yet co-sign requests or open reports — those are the next steps.
- Four migrations (`20260818130001`, `130002`, `140001`, `150001`), no data change, safe to re-run.

### The chosen language now sticks (2026-08-18)

- **Fixed:** picking English in Settings did not survive opening the app again. The preference was
  saved but never actually used to decide the language — that came only from the web address, and
  Farsi is the address with no `/en` in it. So any way into the app that didn't already carry `/en`
  silently went back to Farsi, while Settings still showed English. The two could disagree forever.
- The worst case was the installed phone app: its launcher opens the bare address, so an English
  user was thrown back to Farsi on **every single launch**. Old bookmarks and typing the plain
  address did the same.
- Now the saved preference decides the language whenever the address doesn't name one, and it is
  applied the moment it is changed, at sign-in, and on a device that has never seen the setting
  before. Typing `/en` or `/fa` still wins, so shared links keep working.
- The phone's own browser language is still deliberately ignored: someone who chose Farsi must not
  be flipped to English by their handset's settings.
- Under the hood: a `bj-locale` cookie for instant effect, plus an `app_locale` claim carried in the
  login token so the choice follows the person to a new phone. Neither costs a database lookup, so
  page-to-page speed is unaffected. One migration (`20260818120001_locale_claim.sql`), no data
  change, safe to re-run.

### Local development environment repaired (2026-08-18)

- `npm run dev` could not talk to the database at all: `.env.local` pointed at an address the Mac had
  moved off, and carried an access key the local database rejected outright. Both fixed, and the
  address is now loopback so a changing home-network address can never break it again.
- The local stack now exposes the plain-HTTP port that development traffic needs, bound to this
  machine only. The client's server is untouched by this — there, the port stays closed.

### Request type is a dropdown on phones, and the form says which form it is (2026-08-17)

- The four request tabs (daily leave, hourly leave, daily errand, hourly errand) no longer fit
  across a phone — they were cut off and needed sideways scrolling to reach. Below the `sm`
  breakpoint the tab strip is replaced by a **Request type** dropdown, which opens the phone's own
  picker.
- The chosen form's name is now shown as a heading at the top of the form on phones, so nobody has
  to reopen the dropdown to check which of the four forms they are filling in.
- Tablet and desktop are unchanged: the tab strip is exactly as it was.

### Add/Edit Employee explains the difference between a starting balance and monthly accrual (2026-08-17)

- The leave figures on **Add Employee** were being read as "the employee's yearly entitlement",
  when they are a **one-off starting balance** that monthly accrual then adds to. Setting 12 days
  plus 1 day/month capped at 12 gives 24 days over a full Jalali year, not 12.
- Renamed the section to **Starting balance — one-off** and added a note saying it is normally 0
  for a new hire, is meant for carrying a balance over from the paper records, and is not limited
  by the yearly cap.
- Added a note to each accrual field: that 0 turns accrual off, that the yearly cap is the annual
  entitlement and counts accrual only, and that the carryover cap is what survives Nowruz. Also
  spelled out that accrual starts from the current Jalali month rather than the hire date, so
  someone added mid-year earns only the remaining months.
- The accrual notes appear on **Edit Employee** as well. No change to how any balance is
  calculated, and no database migrations.

### Daily work errand reachable from the home board (2026-08-17)

- Added a **Daily errand request** shortcut to the home board, alongside daily leave, hourly leave,
  and hourly errand. The daily work errand form shipped on 2026-08-06 but was reachable only
  through the tab strip on the request screen, so people looking at the home board concluded the
  feature was missing.
- The four shortcuts now appear in the same order as the request-screen tabs, and wrap two-by-two
  on phones instead of being squeezed into one row.
- Deployed to the client's server as `20260817-042022-faf3305`. No database migrations.

### Guided local and production deployment assistant (2026-08-06)

- Added `./deploy/bj-deploy`, an interactive and command-line assistant for local ARM64 and client
  AMD64 doctor/status/logs, restart, app-only redeploy, safe update, fresh database, factory reset,
  and reconnecting to interrupted production monitoring.
- Production work now builds on the Mac, verifies AMD64, transfers checksummed offline artifacts by
  SSH/rsync, and runs as a detached server job. A dropped Mac terminal or SSH session no longer kills
  the server operation; the printed run ID can be resumed.
- Destructive production resets cannot start until a custom-format database backup passes
  `pg_restore -l`, is downloaded to the Mac, and matches the server SHA-256. Exact project-labeled
  volumes and a run-specific typed phrase guard deletion; database reset preserves the Caddy CA,
  while factory reset explicitly replaces it.
- Added private immutable migration tracking (`bj_deploy.schema_migrations`) by filename/checksum,
  including a verified adoption path for the original 38-migration client baseline. Interrupted
  adoption of known later migrations now resumes only after complete schema fingerprints prove the
  SQL is already installed, preventing an existing function from being replayed. App-only deploys
  are refused when the source/database migration manifests differ.
- Hardened deployment resume behavior: every new migration and ledger row now commit atomically,
  detached runs use immutable per-run migration/seed inputs, and the server re-verifies the source
  manifest before app, update, or reset mutations. Installed manifests and reset backups remain
  privately readable by the SSH transfer owner.
- Fixed the container boundary in that migration path: the verified run-scoped SQL is now streamed
  to `psql` inside the database container instead of being passed as a server-host filename that the
  container cannot open. Regression coverage requires container-visible stdin while preserving the
  single transaction shared by each migration and its ledger row.
- Fixed the follow-on ledger failure exposed by the first client run: `psql` did not interpolate the
  `:'filename'`/checksum/release placeholders when the ledger insert was supplied through `-c`.
  Migration SQL and its ledger insert now travel through one `-f -` stdin stream inside the same
  `--single-transaction`; a regression test rejects the broken split stdin/`-c` form.
- Fixed the subsequent cutover failure: `update.sh` changed `APP_VERSION` in `.env` after it had
  already exported the old value, and Compose correctly gave that stale shell value precedence.
  Cutover and rollback now update the file and exported environment together, so the requested image
  tag is the one recreated and health-checked.
- Fixed the last step of that same client update: the server records the dump it took relative to
  the installer directory, but the Mac accepted only the absolute form, so a completed, health- and
  row-count-verified deployment ended with `server returned an unexpected backup path`. `update.sh`
  now records a canonical absolute path, and the controller resolves either form against the
  configured remote directory before downloading. The check was tightened rather than relaxed: the
  file name must be a single `A-Za-z0-9._-` component, so traversal, nesting, a leading dash, shell
  metacharacters, and any location outside that one backup directory are refused. Resuming a run the
  server already marked `SUCCEEDED` now reliably collects only the missing backup evidence.
- Added `retry-uploaded FAILED_RUN_ID` for this bounded recovery case. It never reopens a terminal
  run: it creates a new guarded update, accepts only an unchanged migration/seed set and matching
  local/server artifact checksums, takes a new verified backup, and reuses the existing large upload.
- Added `/api/health` so deployment health no longer mistakes Next's normal HTTP 307 locale redirect
  for failure. Checks independently prove database, app, Auth, and image architecture from the
  target machine.
- Added dedicated `*-client-amd64` service tags/Compose overlay alongside the native ARM64 local
  overlay, removed secrets from deployment command arguments, made first-admin creation reliable
  after a DB wipe, and documented the complete workflow in `docs/DEPLOY-ASSISTANT.md`.
- Server host/user/port overrides now also select the matching SSH destination unless an explicit
  `BJ_SSH_DEST` alias is supplied, so diagnostics and the actual connection cannot silently diverge.
- Fixed a detached-worker error path that could label a failed server preflight `SUCCEEDED` and
  write installed-state metadata. Worker failures now persist their real exit code, Safe Update
  success requires verified backup metadata, and server disk space is checked before the lengthy
  local AMD64 build and transfer as well as immediately before server mutation.
- The local demo/E2E seeder now calls the current employee-creation RPC and uses numeric personnel
  numbers (`1001`–`3002`) as login codes, matching the database rule introduced in July.
- No client server was contacted or modified while implementing this assistant. Its live production
  execution remains an explicit operator action after these changes are committed on `main`.

### Daily work errands and paid-leave overage (2026-08-05)

- Requests now has four localized forms. **Daily Work Errands** accepts separate Persian-calendar
  Start/End dates, a required location, optional description, requester signature, and consent; the
  former Errands tab is now labelled **Hourly Work Errand**.
- Daily errands are company work rather than leave: they may include weekends/holidays, use the
  existing errand approval/tracking/privacy behavior, and never debit a leave balance.
- Paid daily and hourly leave previews now show **Requesting**, the projected **Remaining Balance**,
  and conditional **Unpaid Time Off**. Durations use configured minutes, with 8 hours per day as the
  default, so day/hour remainders stay exact.
- A paid request may exceed the available balance. Signed approval recomputes the split under the
  existing ledger lock, debits only available paid minutes, leaves the paid balance at zero, and
  records the excess in `leave_requests.unpaid_minutes`. Cancelling restores only the amount that
  was actually debited.
- The migration was exercised and applied only to the preserved native-ARM64 local database. The
  client's AMD64 production server was not contacted or changed.

### Native ARM64 local Docker workflow (2026-08-05)

- Local Apple-Silicon testing now uses `deploy/docker-compose.local-arm64.yml`, which pins every
  service to `linux/arm64` and uses dedicated `*-local-arm64` tags. This prevents an AMD64 image
  loaded by the client packaging workflow from being emulated by the local stack.
- `deploy/prepare-local-arm64.sh` pulls the ARM64 variants of the existing pinned Postgres, GoTrue,
  PostgREST, and Caddy versions, builds the app for ARM64, and verifies every architecture without
  touching containers or volumes.
- The production path is unchanged: `deploy/package.sh` and `deploy/release.sh` continue to build
  and verify `linux/amd64` artifacts for the client's Linux server.
- The local stack was converted by recreating containers against the existing `bj-erp_db-data`
  volume after a verified backup. All eight business-table counts matched before and after, and the
  app and Auth health endpoints returned 200.

### Signed approvals and Persian-only calendars (2026-08-05)

- **Approvals now carry the manager/admin's own signature.** Approving from either the queue or the
  team calendar opens the same mouse/touch signature pad used by requesters and requires an explicit
  digital-signature authorization checkbox. Rejecting a request remains unsigned.
- The signed approval RPC commits the decision, approver identity, signature, database consent
  timestamp, balance consumption, and audit event atomically. The former unsigned approval RPC is
  removed, including for admin overrides. Historical approved rows remain valid without evidence.
- Cancelling a signed, not-yet-started approval preserves both requester and approver evidence while
  reversing only its paid ledger portion; the signature-shape constraint permits that retained proof.
- Authorized users can open requester and approver signatures separately; teammate calendar reads
  receive neither image nor consent metadata.
- **The application is now Persian-calendar only.** Gregorian was removed from Profile settings and
  all request, employee, holiday, allocation, home, approval, and calendar surfaces display or pick
  Jalali dates. Stored PostgreSQL dates remain Gregorian ISO at the database boundary. Existing
  profile preferences are normalized to `jalali` and constrained against future drift.

### Daily date fields and requester signatures (2026-08-05)

- **Daily leave now has separate Start date and End date fields.** Both use the Persian calendar,
  End date cannot precede Start date, and the hourly leave and errand
  forms remain single-date.
- **Every new request now requires a fresh drawn signature and explicit authorization.** The shared
  canvas works with a mouse, stylus, or touch; includes Clear; and resets after a successful daily,
  hourly, or errand submission.
- **Signature evidence is permanent and private.** Postgres stores a bounded PNG and records the
  consent time itself in the same transaction as request creation. The requester, direct manager,
  security, and admin can open it on demand; request lists never carry the image, and teammates'
  calendar view exposes neither the image nor its metadata.
- Historical requests remain valid without signatures. This implements the requester's evidence
  only; the separate multi-step manager/security/HR paper-form signature workflow remains deferred.

### Header, request, and employee-form UI polish (2026-08-04)

- **The Updated control now has one permanent home in the app header.** It no longer repeats above
  every page title; it sits immediately before the profile control in English and immediately after
  it visually in Farsi/RTL.
- **Recent requests can be cancelled directly from Home.** The Home card and My Requests now share
  the same eligibility rule, confirmation dialog, server action, success/error feedback, and refresh
  behavior for pending and approved-future requests.
- **Replacement selection is dropdown-only.** The broken name/code search and its filtering code are
  gone. The empty prompt is now “Select a replacement”, and an explicit “No Replacement” checkbox
  clears, disables, and greys the dropdown.
- **Add Employee now respects the saved calendar preference.** Its hire-date picker uses the same
  Persian/Gregorian configuration as request forms, stores the selected date as Gregorian at the
  action boundary, and defaults to the Persian calendar whenever the preference is missing or unknown.

### Hourly work errand, and login codes without a department prefix (2026-07-30)

Spec: [`docs/specs/2026-07-30-work-errand-and-login-codes-design.md`](specs/2026-07-30-work-errand-and-login-codes-design.md).
Driven by a third client form and a clarification about numbering.

#### Added
- **Hourly work errand (ماموریت ساعتی), form BJ-F 50207.** A new request screen at
  `/request/errand` for an off-site work trip on a single date: departure time, return time, محل
  ماموریت, and an optional شرح ماموریت. An errand is **work, not leave** — it deducts nothing from
  a balance. It is approved by the direct manager in the same queue as leave, appears on the team
  calendar, and carries its own tracking-number sequence. Teammates see that a colleague is out;
  the location and the description stay private to the requester, their manager, security and admin.
- **Departments panel in Manage → Settings.** Tapping a department opens a floating panel listing
  its people as Managers, then Workers. Closes with the X, an outside tap, or Esc.
- **Add Department moved into Settings**, at the bottom of the Departments card, and Cancel now
  returns there. It is gone from Manage → Employees — one home instead of two.

#### Changed
- **New login codes are the personnel number alone** (`1042`), not `prod-1042`. Everyone hired
  before today keeps the code they have, and both shapes sign in. Nothing to re-issue.
- **Department codes are no longer typed or edited.** They prefix nothing now, so the field is gone
  from the create form and the code is generated behind the scenes. Admin editing is switched off at
  the client's request and can be switched back on without a migration.
- **The request number is now labelled شماره پیگیری / Tracking no.** The client clarified that the
  شماره on their paper forms is the requester's personnel number — a different thing — so the app's
  own number is named so the two cannot be confused. Leave and errands number independently.

#### Fixed (pre-merge review, 2026-07-31)
- **Errands could not be submitted at all.** The first errand of each year collided with an existing
  leave request's number. Caught before anyone saw it.
- **The calendar showed a two-hour absence as a whole day off**, and told teammates the person was
  back "tomorrow". It now shows the actual hours. This affected hourly leave too, not just errands.
- **An approved errand could not be cancelled.** A called-off trip stayed on the books and kept
  blocking that time slot.
- **Leave could be silently under-credited** if an administrator corrected an employee's accrual
  start month to an earlier month — the months in between were never added.
- The department panel's close button announced itself in English to screen readers; the "you are
  covering X" card on Home omitted the hours.

#### Notes
- An errand may be booked on a weekend or a public holiday, unlike hourly leave. Urgent company
  business does not respect the holiday calendar.
- Neither change is on the client's server yet; both stack on the still-undeployed leave v2.
- **Before this can be deployed**, the installer's migration replay must be fixed — it currently
  stops on the first migration when run against an existing database.

### Security and reliability review (2026-07-30)
- **Deactivated accounts are now actually blocked.** Existing or newly issued login sessions cannot
  read HR data or submit/cancel leave; the login screen clears the session and explains that the
  account is inactive.
- **Manager authority now requires both the manager role and the reporting relationship.** Removing
  the role takes effect at the database boundary immediately, even if the org chart still lists
  reports. Employees also cannot be assigned as their own manager.
- **Audit history is trustworthy.** Signed-in clients can no longer invent audit events; real profile,
  department, holiday, work-setting, company, and leave-type changes are recorded automatically in
  the database. Role/profile creation must use the guarded, transactional RPCs.
- **Catastrophic/lockout paths are closed:** the seeded single company cannot be deleted at runtime,
  the last active administrator cannot be deactivated, and password resets reject missing targets,
  weak/overlong values, and reset selected employees atomically.
- **Hourly approval is time-aware.** Adjacent hourly requests on the same date can both be approved,
  and the replacement warning no longer reports false conflicts for non-overlapping times.
- **Request reliability improved:** submit stops when newly earned leave cannot be accrued; reasons,
  holiday dates, work windows/caps, and zero-row edits are validated instead of silently accepted.
- **Deployment/browser hardening:** app container runs non-root with no Linux capabilities; installer
  host/port input is allow-listed and secret files forced to mode 600; CSP/HSTS/cross-origin headers
  are enabled; the server/client “Updated” timestamp no longer causes a hydration mismatch.
- Full evidence and the one blocked external dependency-audit check:
  `docs/SECURITY-REVIEW-2026-07-30.md`.

### Leave v2: request serial numbers (2026-07-29)
- **Every request now has a number** — `۱۴۰۴-۰۰۴۲` — the شماره the paper forms carry, so HR can quote a
  request on the phone, write it on a file, or reference it in an insurance claim. It appears on the
  employee's own requests and on approval cards.
- Numbering is per company and per Jalali year, restarting at `۱۴۰۵-۰۰۰۱` at Nowruz, matching how they
  file paper. **Existing requests were backfilled** in the order they were filed.
- Gapless even when two people submit at the same moment: the counter is bumped under a row lock, which
  the per-employee lock elsewhere in the writer does not provide.

### Leave v2: the replacement person (2026-07-29)
- **Requests can now name who covers for you** — جانشین on the daily form, جایگزین on the hourly one,
  matching the client's paper forms. Optional, searchable by name or employee code, and limited to
  colleagues in your own department.
- **Someone already on leave cannot be chosen.** They are still listed, marked "در مرخصی" and disabled,
  so a worker is told why rather than wondering where a colleague went. The server refuses an unavailable
  pick at submit, and **re-checks at approval** — a cover can book leave in between, and approving anyway
  would quietly leave nobody covering.
- **The named person sees "You are covering …" on their Home page.** No approval waits on them: with no
  notification channel yet, a consent step would stall requests on an off-shift worker.
- Deliberate asymmetry, documented: being named as someone's cover never blocks your *own* leave request.
  You are warned and the manager sees the clash; a coworker's paperwork does not veto your leave rights.
- The cover's name appears on your own requests and on the approvals queue, where a clash is flagged.

### Leave v2: hourly leave (2026-07-29)
- **Workers can request a few hours off instead of a whole day** — مرخصی ساعتی, on its own screen that
  mirrors the client's BJ-F 50208 form: one date, a from-time and a to-time. Available for annual and
  unpaid leave; **not** for sick leave, matching the paper form.
- **Times come from the company's working hours** (a new setting, default 07:00–15:00) as 30-minute
  slots, and hourly leave is **capped per day** (default 4 hours, configurable) across all of that
  day's requests — so the hourly form cannot be used to take a full day in pieces.
- **Two non-overlapping errands in one day are both allowed.** The overlap rule compares times rather
  than dates, and treats 08:00–10:00 and 10:00–12:00 as adjacent. A whole-day request still blocks
  everything else that day. One accepted limitation, documented: a half-day plus an hourly request on
  the same date is refused.
- Hourly requests show their **time range** in My Requests, the approvals queue, and the team calendar
  — a manager approving one sees ۰۹:۰۰–۱۱:۰۰ rather than a bare duration that reads like a full day.
- Home now offers both request buttons, and each request screen links to the other.

### Leave v2: monthly leave accrual (2026-07-29)
- **Leave now accrues every month instead of being a number an admin typed once.** Each employee has
  a per-leave-type policy — days earned per month, yearly cap, carryover cap, start month —
  pre-filled from the leave type and editable on the create and edit forms.
- **Anchored to Jalali month starts**, with the hire month pro-rated by calendar days so an employee
  can check the figure against a payslip by hand. Annual leave defaults to 1 day/month with a 12-day
  year; sick leave does not accrue, because in Iran it is certified rather than earned.
- **Carryover is capped, and the excess is forfeited visibly.** At Farvardin 1 anything above the cap
  (default 9 days, ماده ۶۶) is written off as a `carryover_forfeit` ledger row — an audited entry,
  never a silent reset — and it happens *before* that month's accrual is credited.
- **Nothing is scheduled.** Missing months are posted whenever a balance is read, and by an admin
  button in Manage → Settings that reports how many employees and rows it wrote. That choice is
  deliberate: the client's server is LAN-only and can be powered off, so a cron job would need
  catch-up logic anyway. A partial unique index makes double-crediting impossible rather than
  unlikely, which is what makes posting-on-read safe.
- The accrual **start month defaults to the current Jalali month**, never the hire date, so switching
  accrual on cannot retroactively credit months nobody worked.
- **Fixed a latent balance bug this exposed:** "current balance" was the latest ledger row by
  `created_at`, but `now()` is frozen within a transaction, so the several months accrual writes at
  once all shared a timestamp and the tie-break fell to a random uuid — a balance of 1440 could read
  back as 960. Ledger rows now carry a monotonic `seq`, and every reader orders by it.

### Leave v2 foundations: minutes as the stored unit + Jalali calendar table (2026-07-29)
- **Leave durations are now stored as integer minutes** instead of fractional days, across
  `leave_ledger`, `leave_requests`, and `leave_allocations`. Nothing about the request flow changes
  for a worker; what changes is that a balance can now express **"۹ روز و ۴ ساعت"** — the way HR
  already words it on the paper daily form — which is the prerequisite for hourly leave.
- **`work_settings.hours_per_day`** (default 8) defines what one day of leave means. Existing rows
  were backfilled with a frozen constant of 480 minutes/day, deliberately *not* the live setting:
  history was recorded when a day meant 8 hours, so changing the setting later cannot retroactively
  move anyone's past balance.
- Migrated in **three replayable steps** — `20260729130001` (calendar table), `20260729130002`
  (add + backfill + sync triggers), `20260729130003` (functions write minutes; day columns dropped)
  — so the conversion could be verified against real data before anything was destroyed, and every
  intermediate state stayed deployable. `docs/plans/2026-07-29-leave-v2-foundations-acceptance.sql`
  is the check to run against a dump of the client's database before this ships to their server.
- **Breaking RPC changes** (all callers updated): `allocate_leave` takes `p_minutes`,
  `set_leave_balance` takes `p_target_minutes`, `compute_requested_days` became
  `compute_requested_minutes`, and `current_leave_balance` returns minutes. Admin-facing inputs are
  still day-denominated and convert at the boundary through `lib/leave/duration.ts`.
- **New `jalali_months` reference table** (1400–1450, 612 generated rows) plus `jalali_month_of()`.
  Monthly accrual anchors on Jalali month starts, carryover fires on Farvardin 1, and request serial
  numbers key on the Jalali year — this turns all three into joins instead of calendar arithmetic
  inside a `SECURITY DEFINER` function. A documented exception to the never-persist-Jalali rule: it
  is a calendar dimension, and no user row stores a Jalali value.
- Design record: `docs/specs/2026-07-29-hourly-accrual-replacement-design.md`. Still to come in that
  spec: monthly accrual, hourly requests, the replacement person, and request serial numbers.

### Rejection reason; employee-code field latin-only (2026-07-29)
- **Rejecting a request can now carry a reason.** Optional free-text field (max 500 chars) in
  both reject dialogs — the approvals queue and the calendar's day-detail decide buttons.
  Leaving it blank behaves exactly as before. A dropdown of preset reasons is the planned
  follow-up; this is the free-text stage.
- **The reason is stored where the employee can read it.** `reject_leave_request` already
  accepted `p_reason` but wrote it only to `audit_log`, which employees cannot read — so the
  reason was invisible to the person it was for. New nullable
  `leave_requests.decision_note` (migration `20260729120001_reject_reason.sql`) is set on
  reject and shown on the employee's own request row in `/request`.
- Deliberately separate from `leave_requests.reason`: that one is the requester's and is
  FR-25-private from peers; `decision_note` is the decider's and follows the row's own RLS
  (own · manager-of · admin · security). `team_leave_calendar` selects an explicit column list
  and is untouched, so the note is never exposed through the shared calendar.
- **The employee-code field on `/login` is now latin-only and left-to-right**, matching the
  password field: `toLatinCode()` (`lib/employees/code.ts`) converts Persian/Arabic-Indic digits
  and drops everything outside printable ASCII, spaces included. The code becomes the synthetic
  auth email, so a Persian character could only ever produce an unmatchable login.
- The login code placeholder is now `prod-1042` (a generated-code example) instead of `admin` —
  the login page no longer names the administrator account.
- Tests: `toLatinCode` unit cases (147 unit tests total) + the approval e2e now types a Farsi
  rejection reason and asserts the employee reads it back on their request.

### Login password field: reveal toggle + latin-only entry (2026-07-29)
- **Show/hide password toggle** on `/login` (eye button inside the field, `password-toggle`
  testid, localized `aria-label`). The field and its toggle sit in a `dir="ltr"` wrapper so the
  button stays at the visual end of the input inside the Farsi RTL layout.
- **Passwords are latin-only, left-to-right.** On a Farsi keyboard the field silently collected
  Persian characters, producing a password that could never match while the user saw only
  bullets. `toLatinPassword()` (`lib/auth/passwordPolicy.ts`) converts Persian/Arabic-Indic
  digits and drops anything outside printable ASCII.
- Applied to the **change-password form** too (`profile/ChangePasswordForm.tsx`, all three
  fields): filtering only the login field would let a user set a Persian password here that
  they could never type again. Pre-existing non-latin passwords, if any, need an admin reset.
- Tests: `toLatinPassword` unit cases (143 unit tests total) + an `auth.spec.ts` case asserting
  `dir="ltr"`, the Persian→latin filtering, and the reveal toggle round-trip.

### Configurable HTTPS port; port 80 dropped (2026-07-29)
- **The published HTTPS port is now a first-class setting.** The client's IT reserved 443 and 80,
  so the app had to move to 3500. Editing only the compose `ports:` line is not enough and
  **breaks login**: `NEXT_PUBLIC_SUPABASE_URL` was derived as `https://${APP_HOST}` and is baked
  into the browser bundle, so the page still loaded over the new port while every login request
  went to `https://<host>` — port 443, where nothing was listening any more.
- `.env` now carries three related values instead of one. `APP_HOST` is the **bare** host/IP (the
  TLS certificate name and Caddy site address — never a port), `APP_PORT` is what the server
  publishes (default `443`), and `APP_ORIGIN` is the full URL employees type. Every public URL —
  `NEXT_PUBLIC_SUPABASE_URL`, `API_EXTERNAL_URL`, `GOTRUE_SITE_URL`, `GOTRUE_URI_ALLOW_LIST` —
  now comes from `APP_ORIGIN`, declared with `${APP_ORIGIN:?…}` so a `.env` missing it fails
  compose loudly instead of silently rendering empty URLs.
- Caddy still listens on **443 inside the container** (`ports: '${APP_PORT:-443}:443'`); it
  ignores the port in the `Host` header when matching, so the site block needs no change. The
  Caddyfile carries a comment saying so, because "just add the port to APP_HOST" breaks
  `default_sni` and the certificate name.
- `install.sh` prompts for the port, derives `APP_ORIGIN`, splits a port off `APP_HOST` if one
  was typed there, and **backfills `APP_PORT`/`APP_ORIGIN` into pre-existing `.env` files**.
- `update.sh` health-checks `${APP_ORIGIN}/` instead of `https://${APP_HOST}/` — on a non-443
  install the old check could never succeed and would have rolled back every good deploy.
- **Port 80 is no longer published**, so there is no `http://` → `https://` redirect: employees
  must use the full address including the port. Requirements list, phone-install steps, and
  troubleshooting in `deploy/RUNBOOK.md` updated to match.

### One-command release pipeline (2026-07-26)
- **Deploying an update is now a single command on the developer's Mac** —
  `./deploy/release.sh <version>` — replacing the manual build → `scp` → `docker load` →
  restart ritual. Step-by-step operator instructions: **`docs/DEPLOY-GUIDE.md`**.
- `deploy/release.sh` (Mac): validates the version string, checks Docker and SSH reachability
  **before** the slow build, warns on a dirty working tree, runs `lint` + `test:unit`,
  cross-builds for **linux/amd64** and *verifies the built architecture* (an arm64 image dies on
  the server with `exec format error`), gzips, ships with resumable `rsync --partial`, triggers
  the remote update, and copies the pre-deploy database dump back to the Mac.
- `deploy/update.sh` (server, re-shipped every release): `flock` so two updates cannot
  interleave; preflight on disk space and database health; **verified** `pg_dump -Fc` backup
  (proven restorable with `pg_restore -l` — an empty or invalid dump aborts the deploy before
  anything changes); row-count snapshot; image load with an architecture guard; idempotent
  migration replay; cutover of **only** the `app` container; 90s health check on the app and
  GoTrue; **automatic image rollback** if it fails; a second row-count pass that fails loudly
  with the restore command if any table shrank; retention of 3 images and 14 backups.
- `deploy/setup-release.sh`: one-time SSH key + `bj` host alias with connection multiplexing,
  so a release involves no SSH password prompts (only the server's `sudo` password, once).
- **Database safety, by construction:** the only Docker commands used against the stack are
  `docker load` and `docker compose up -d app`; `docker compose down`, `down -v` and
  `volume rm` appear nowhere. All SQL is piped to `psql` over **stdin** rather than the
  container bind mounts — `./sql/seed.sql` is a single-*file* mount, so a replaced file gets a
  new inode while the mount keeps serving stale content. `release.sh` ships `seed.sql` with
  `rsync --inplace` to preserve the inode for `install.sh` re-runs.
- `deploy/RUNBOOK.md`: the update section now documents the pipeline (with a manual fallback),
  and the **backup command is corrected** — it documented `pg_dump -U postgres`, but the image's
  superuser is `supabase_admin` and requires password auth even over the local socket; added a
  `pg_restore -l` verification step and a Farsi summary of the new update flow.
- `backups/` added to `.gitignore` — pre-deploy dumps contain employee PII and password hashes
  and must never be committed.
- Plan: `docs/plans/2026-07-26-release-pipeline.md`. The earlier server-side-build plan
  (`docs/plans/2026-07-25-deploy-automation.md`) is **superseded** and kept as the decision
  record: building on the server would depend on Docker Hub and npm being reachable from an
  Iranian network at deploy time, and a blocked registry mid-deploy would strand a live system.

### Add departments from the app (2026-07-25)
- **Admin can create departments in the UI.** Manage → Employees gains an **Add Department**
  button beside *Add Employee* (admin only), opening `/manage/departments/new`: Farsi + English
  name, the latin `code` that becomes the login-code prefix (auto-suggested from the English
  name, editable), and the descriptive `kind`. Existing departments and their taken codes are
  listed under the form, and the success screen links straight into *Add employee* — closing
  the gap where a new hire could only join a department that already existed in the seed.
- New server action `createDepartment` (`lib/actions/departments.ts`), admin-guarded and
  enforced by the existing `departments_insert_admin` RLS policy — **no migration needed**;
  writes an `audit_log` row (`create_department`) and invalidates the app cache.
- Code validation shared by the form, the action, and the settings editor
  (`lib/departments/code.ts`, mirrors the `departments_code_format` check + Persian-digit
  normalization). New `dbErrors` entries map duplicate/invalid codes and missing names to
  fa/en messages (the old unmapped "invalid department code" now localizes too).
- Tests: `tests/unit/department-code.test.ts` (139 unit tests total) and
  `tests/e2e/department.spec.ts` — admin creates a department, hires into it, and the new
  employee logs in with the generated `<code>-<personnel_no>`; a manager is bounced from the
  page and never sees the button. Test departments use the reserved `zz` code prefix and are
  deleted by `scripts/cleanup-e2e.mjs` (plain admin DELETE under the existing RLS policy).
  Gates: unit 139/139, e2e 25/25 serial, lint + tsc + build green.

### Employee onboarding & logout UX (2026-07-13)
Spec: `docs/specs/2026-07-13-employee-onboarding-design.md` · plan: `docs/plans/2026-07-13-employee-onboarding.md`

- **Logout moved + confirmed**: button now sits at the very bottom of the profile page
  (outside any card) and opens an AlertDialog before signing out — no more accidental logouts
  (`profile/LogoutButton.tsx`; `settings-logout` testid preserved, confirm is `logout-confirm`).
- **Generated employee codes**: `departments.code` (latin, admin-editable in Manage → Settings)
  + `profiles.personnel_no` (client HR number, typed by the creator) compose the login code
  in-DB as `prod-1042`; nobody hand-types codes anymore (read-only live preview in the form).
  New display-only `profiles.job_title`. Existing users keep their codes.
- **Manager-scoped creation**: managers get the new-employee page with department locked to
  their own, themselves as manager, employee role only — enforced inside the rebuilt
  `app_create_employee` (SECURITY DEFINER), which also applies default leave quotas for the
  manager path via the extracted `private.allocate_leave_impl` (advisory-lock pattern kept).
  Admin path unchanged. Old text-code RPC signature dropped.
- **Admin bulk CSV import** (`/manage/employees/import`): Farsi template download, client-side
  parse/validation preview (Excel BOM, Persian digits, Jalali *or* Gregorian hire dates,
  duplicate/unknown-reference checks; managers may be referenced from earlier rows of the same
  file), then one-transaction `app_bulk_create_employees` (all-or-nothing). Credentials
  (name, code, password) are returned **once** and downloaded as CSV — passwords stay
  bcrypt-hashed and unrecoverable, so the employees list gains admin bulk-select →
  **Regenerate passwords** as the recovery path (self excluded to prevent lockout).
- Migration `20260713120001_employee_onboarding.sql`; e2e cleanup pattern extended
  (test personnel numbers are `999#######`). e2e suite migrated to the generated-code flow and
  de-flaked: login/upload helpers retry through the cold-dev hydration race, and "today" in
  range helpers is now Asia/Tehran (UTC drifted one day behind every night 20:30–24:00 UTC).
- Dev/e2e now run against the **local Docker stack** (`.env.local` → gateway `:8080`; cloud
  demo project is paused). Gateway fixes shipped to `deploy/caddy/Caddyfile`: `default_sni`
  so browsers can reach the site by raw IP, and CORS preflight answers on the internal
  listener (GoTrue does none itself — Kong used to, on Supabase Cloud).

### Self-host installer package (2026-07-03)
- **`deploy/` — turnkey offline installer** for running the whole product (app + Postgres +
  auth + data API + HTTPS gateway) on the client's own Linux server: `deploy/package.sh`
  builds `dist/bj-erp-installer-<version>.tar.gz` (all container images saved inside — no
  registry/internet needed on the server, sanctions-safe); the client runs `sudo ./install.sh`,
  answers two prompts (server address, first-admin password), and the stack comes up with all
  migrations + baseline seed applied and the roles-in-JWT auth hook enabled.
- HTTPS via Caddy's internal CA; `install.sh` exports `bj-root-ca.crt` for the one-time phone
  trust step (required for PWA install). `deploy/RUNBOOK.md` documents requirements, backups,
  restore, updates, and day-2 ops in English + Farsi.
- App changes to support it: `output: 'standalone'` in `next.config.ts`; server-side Supabase
  clients (`lib/supabase/server.ts`, `proxy.ts`) prefer a runtime `SUPABASE_URL` (internal
  plain-HTTP gateway) over the baked public URL; build-time placeholder env values substituted
  at container start; **auth cookie name pinned** to `bj-auth` in all three Supabase clients
  (`lib/supabase/constants.ts`) — the default is derived from the Supabase URL's host, which
  differs between browser and server in the package and broke the session hand-off. Existing
  demo sessions are invalidated once by the rename (users just log in again).
- Verified end-to-end on a local Docker install: `install.sh` from scratch → HTTPS login as
  the bootstrapped admin → home board renders; roles claim (`app_roles: ["admin"]`) present in
  self-host-issued JWTs (auth hook enabled via GoTrue env). Also fixed en route: a
  `package-lock.json` gap (`next-intl`'s nested `@swc/helpers` missing — npm 10 in the Docker
  build rejects what local npm 11 tolerated).

### Navigation performance — the round-trip diet (2026-07-02, evening)
Implements `docs/plans/2026-07-02-nav-performance.md` (P1–P5; P6 cleanup deliberately
skipped). Per-navigation server work drops from **5–6 serial Supabase round-trips to 1–2**,
and recently visited tabs re-render instantly from the client router cache.

- **Local JWT verification (P1):** both per-request `auth.getUser()` network calls
  (middleware + layout guard via `getCachedUser`) are now `auth.getClaims()`, which
  verifies the token **locally** (WebCrypto; the project's asymmetric ES256 signing key
  was confirmed active via JWKS). Session refresh behavior is unchanged — `getClaims()`
  still refreshes near-expiry tokens. `getCachedUser` returns a lean `{ id, email }`;
  no call site used anything else. Root locale page + profile/password actions switched
  to the shared cached helper too.
- **Roles ride inside the JWT (P2):** new migration `20260702150001_custom_access_token_hook.sql`
  adds a Supabase **Custom Access Token hook** that embeds the caller's role slugs as an
  `app_roles` claim; `getCachedRoles` reads the claim (0 round-trips) and falls back to
  the old `user_roles` query for tokens that predate the hook — so the app behaves
  identically until the hook is enabled (dashboard → Auth → Hooks; local stack wired in
  `supabase/config.toml`). Accepted trade-off: an admin's role edit reaches the affected
  user on their next token refresh (≤ 1 h), not instantly; RLS still enforces from the
  table in real time.
- **Home page streams instantly:** the greeting `profile` read no longer blocks the page
  shell — the header moved inside the Suspense boundary, and profile + board data +
  pending approvals now fetch in **one parallel burst** (approvals used to be a second
  serial leg after the board batch).
- **Client router cache (P3):** `experimental.staleTimes.dynamic = 300` — a tab visited
  in the last 5 minutes re-renders from cache with zero server work. Correctness: every
  mutating server action (leave submit/cancel/approve/reject, allocations, balance set,
  employee CRUD/roles/team/manager, holidays/work-settings, own prefs) now calls a shared
  `invalidateAppCache()` (`revalidatePath('/', 'layout')`), so the acting user always
  sees their own change on the next navigation; other users get freshness via the
  staleness window or the per-page refresh pill (`router.refresh()` bypasses the cache).
- **Vercel region pinned (P5):** new `vercel.json` pins functions to `fra1` (Frankfurt),
  co-located with the eu-central-1 Supabase project — the remaining server↔DB legs become
  ~1–5 ms on the demo deployment.
- **Operator steps (pending, in this order):** (1) apply migration
  `20260702150001_custom_access_token_hook.sql` to the hosted project, (2) enable the
  hook: Dashboard → Authentication → Hooks → Customize Access Token (Postgres function
  `public.custom_access_token_hook`). Until then the fallback path keeps everything
  working at the old roles-query cost.

### UI polish, e2e hygiene & perf investigation (2026-07-02, later)
- **Approve/reject from the calendar:** approvers (admin: all; manager: own reports) now
  see approve/reject buttons — with the same confirm dialogs as `/manage/approvals` — on
  pending entries in both the calendar list view and the month view's day detail. Display
  scoping reuses `getPendingApprovals()`; the SQL function still re-checks permission on
  write. Plain employees see no buttons (asserted in `calendar.spec`).
- **Today highlighted on the calendar:** the current day's tile in the month view now
  has a gold fill (`#DACC3E` at 70% transparency) and a darkened-gold border, so today
  stands out from the other tiles. "Today" is the company timezone (Asia/Tehran).
- **Calendar month view (fixed):** in Farsi/RTL the per-day people-count badge overlapped
  the day number (both top-right). The badge now uses logical positioning (`end-*`) —
  top-left in Farsi, top-right in English.
- **Profile moved to the header:** the Profile tab left the bottom-tab/side-rail nav; a
  profile button now sits in the app header opposite the logo (`data-testid="nav-profile"`
  preserved). Nav is Home · Request · Calendar (+ Manage). Route still prefetched.
- **Demo DB cleanup:** deleted 380 throwaway accounts (and, by cascade, their requests,
  ledger rows, allocations, roles) accumulated from Playwright runs — codes matching
  `mgr|emp|cxl|auth|peer|lv|non|ov|e2e|set` + 13-digit timestamp or `set|pwd` + 6 digits.
  16 real accounts remain (admin, 12 seeded, 3 manually created).
- **Self-cleaning e2e:** new admin-guarded `app_cleanup_e2e_users()` RPC (migration
  `20260702140000_e2e_cleanup_fn.sql`, hardcoded test-code patterns only, audited),
  `scripts/cleanup-e2e.mjs` (`npm run cleanup:e2e`), and a Playwright `globalTeardown`
  that runs it after every e2e run.
- **Navigation performance:** investigated the 1–2 s tab-switch lag; root cause is a
  serial waterfall of 5–6 Supabase round-trips per navigation (double session validation
  in middleware + layout, then roles/profile/data) amplified by dev-mode compile &
  no-prefetch. Findings + ranked fix plan (local JWT verification via `getClaims`,
  roles-in-JWT, router cache reuse, region co-location): `docs/plans/2026-07-02-nav-performance.md`.
  Nothing implemented yet.

### Security & hardening — production-readiness review (2026-07-02)
A full codebase review (security, correctness, i18n, performance) with fixes. Two new
migrations (`20260702120001_hardening.sql`, `20260702120002_perf_rls_initplan.sql`) are
applied to the demo project and are idempotent.

- **Ledger concurrency (fixed):** `allocate_leave`, `approve_leave_request`,
  `cancel_leave_request` (reversal), and `set_leave_balance` all read the latest
  `balance_after` and then wrote a new row; two concurrent writers could write stale
  balances. All four now take a per-employee `pg_advisory_xact_lock` first.
- **Approval integrity (fixed):** approving could drive a balance negative (several
  pending requests could each pass the submit-time check) and could double-book dates.
  `approve_leave_request` now re-reads under the lock and rejects insufficient balance
  or overlap with an already-approved request.
- **Request validation (added):** `submit_leave_request` now rejects ranges longer than
  366 days (bounds the per-day counting loop — a DoS vector) and ranges overlapping the
  caller's own pending/approved requests.
- **Roles (fixed):** replacing a user's roles was a non-atomic delete-then-insert (a
  failed insert lost all roles) and an admin could remove their own admin role
  (lockout). New atomic `app_set_user_roles()` RPC guards both; the app now calls it.
- **Employee codes (fixed):** codes become the synthetic auth email
  (`code@bj-app.internal`); non-latin/whitespace codes produced accounts that cannot
  log in. Codes are now normalized (lowercase/trim) and validated in the form, the
  server action, and in-DB; duplicates get a friendly error.
- **Temp passwords (fixed):** were generated with `Math.random()` (predictable); now
  CSPRNG via `node:crypto` `randomInt` (same charset/length).
- **Localized errors (added):** raw English Postgres errors were shown in the Farsi
  UI. New `lib/errors/db-error.ts` maps every SQL-raised message (and known constraint
  violations) to fa/en `dbErrors` translations; unknown errors are logged server-side
  and replaced with a generic message so internals never leak.
- **Misc security:** `refreshRoute` server action now requires auth (was anonymous
  cache purging); security headers (`X-Frame-Options: DENY`, `nosniff`,
  `Referrer-Policy`, `Permissions-Policy`) added in `next.config.ts`;
  `get_my_team_directory` search_path tightened to `''`.
- **Data integrity:** unique `work_settings(company_id)` (updateWorkSettings now
  upserts instead of silently updating 0 rows) and unique
  `holidays(company_id, holiday_date)`, both with dedupe of existing data; holiday
  update/delete now company-scoped in the action too.
- **Performance:** all RLS policies now use `(select auth.uid())` (advisor lint 0003 —
  evaluated once per statement instead of per row); covering indexes added for every
  advisor-flagged FK plus the `leave_ledger` latest-balance hot path.
- **UX polish:** approve/reject now `router.refresh()` so home-board counts update;
  employee-code inputs are LTR with a latin-only pattern; leave reason capped at 500
  chars; recurring-holiday checkbox now explains that day counting only honors exact
  saved dates; "cancellable" date check no longer freezes at page load.
- **Company timezone (fixed):** server-side "today" used the server clock (UTC on
  Vercel/Supabase), so between 00:00 and 03:30 Tehran time the home-board range, the
  calendar "current month", and the cancel-eligibility check were on yesterday's date.
  New `lib/appDate.ts` (Asia/Tehran) drives the home board and calendar month;
  `cancel_leave_request` compares against the Tehran date
  (`20260702120003_company_tz_cancel.sql`).
- **Supabase advisor status:** remaining lints are the documented by-design
  acceptances (0010 security-definer view, 0029 self-guarded RPCs). "Leaked password
  protection" stays off — passwords are set via our in-DB RPCs, which GoTrue's HIBP
  check does not cover; policy is enforced by `lib/auth/passwordPolicy.ts` + in-DB
  length check.

### Added — Navigation prefetch + manual page update pill (2026-06-30)
- **Performance/UX:** the app shell now prefetches every role-visible bottom/side-tab route after
  login so tab changes can reuse the client route cache instead of showing empty panels while each
  page fetches from scratch.
- **Manual freshness:** every app page header now includes a pill-shaped update button above the
  page title. It shows the last loaded time, invalidates the current route, and refreshes the page
  payload when tapped.

### Added — Home My Team + mobile calendar/manage polish (2026-06-30)
- **Home:** replaced the Team Time-Off card with **My Team**, showing the caller's manager,
  same-department teammates, role labels, team/title context, and each member's upcoming time off.
  Added the scoped `get_my_team_directory()` security-definer function so employees can see
  teammate role labels without broad `user_roles` access.
- **Calendar:** month view now uses explicit seven-column tracks on mobile and keeps multi-day leave
  names visible on every covered date.
- **Manage Employees:** mobile header actions now stack below the page title instead of squeezing
  beside it.

### Added — Calendar month view + locale polish (2026-06-30)
- **Calendar** now has a List/Month toggle. Month view highlights each in-month day with visible
  time-off, shows a localized per-day count badge, previews the first names with `...` overflow, and
  opens a selected-day detail panel showing who is off and the next configured working return date.
- **Request page localization:** leave-type selects, date picker locale/digits, working-day previews,
  balance previews, request-row dates, and request-row day counts now follow the user's language
  preference (English or Persian). User names remain unchanged.

### Added — UI polish + allocation at create/edit (2026-06-30)
- **Admin employee forms:** create employee now accepts initial PTO/annual and sick balances, and
  edit employee now sets current leave balances through the audited `set_leave_balance` RPC
  (`20260630120001_set_leave_balance.sql`).
- **Brand polish:** app/login logo, light-only color-scheme lock, Rubik primary font with Vazirmatn
  fallback for Persian glyphs, opaque mobile/desktop chrome, clearer active nav state, and more
  prominent primary buttons.

### Changed — Frontend Overhaul (UI/UX redesign)
- **Design system:** brand OKLCH tokens derived from the Behsazan Jonoob logo (primary `#2E3C92`),
  mapped via Tailwind v4 `@theme`; self-hosted **Rubik** font with **Vazirmatn** fallback for
  Persian glyphs; **shadcn/ui** primitives (new-york) with RTL migration. Light-only v1.
- **Responsive shell:** new `AppShell` — sticky app bar + a nav that is a bottom tab bar on mobile
  and a left side-rail on desktop (replacing the stretched-phone bottom bar); `Toaster` mounted once.
- **All 11 screens reskinned** onto Card/Input/Button/Select/Badge/Dialog primitives plus
  `StatusBadge`/`PageHeader`/`EmptyState`: login, home, request, my-requests, calendar, approvals,
  manage employees/allocations/settings, profile, team. Behavior and every `data-testid` preserved;
  FR-25 reason-privacy verified intact.
- **UX / perf:** lazy-loaded date picker (off the initial bundle); `router.refresh()` + `revalidatePath`
  instead of a full-page reload on submit; native `confirm()` → styled `AlertDialog` throughout;
  `toast` result feedback; `Suspense` + skeletons on data pages; consistent focus rings; PWA
  `theme-color` set to the brand.
- **Tooling:** e2e leave dates computed dynamically (no longer rot over time). All gates green —
  lint clean, unit 73/73, e2e 20/20 (serial), build clean. Branch `feat/frontend-overhaul`.

### Added
- Project documentation scaffold: `CLAUDE.md` (agent onboarding) and `docs/` —
  `PLAN.md`, `REQUIREMENTS.md`, `DATA_MODEL.md`, `PERMISSIONS.md`, `TASKS.md`, this changelog.
- Approved v1 design spec: `docs/specs/2026-06-23-hr-timeoff-design.md` (HR / Time-Off).
- Phase 0–2 implementation plan (TDD, file-level): `docs/plans/2026-06-23-hr-timeoff-v1.md`.
- Recorded key decisions: fresh build on Next.js + Supabase reusing Frappe HR's leave data model;
  admin-issued username/password auth; Farsi-default RTL + English; full Supabase with self-host
  for production; direct-manager approval with admin override; statutory leave types + balance
  ledger; full/half-day (hourly reserved); configurable Friday weekend + seeded Iranian holidays.

### Implemented — Phase 0 (Scaffold)
- Next.js (App Router) + TypeScript + Tailwind; Vitest + Playwright harness.
- Farsi-default **RTL** via next-intl (fa/en); PWA manifest (installable, persistent session).
- Supabase project `bj-app` (eu-central-1); typed server/browser clients (`@supabase/ssr`, Next 16 async cookies).

### Implemented — Phase 1 (Identity & Org)
- Schema: `companies, departments, profiles, user_roles, audit_log` (+ enums); generated TS types.
- **RLS** on all tables; helper fns in a PostgREST-hidden `private` schema; security advisor: 0 accidental lints. Visibility matrix verified (employee→own team; manager/security→all; write-scoping correct).
- **Auth**: employee-code + password login (synthetic-email mapping), persistent session, route guard; next-intl + Supabase session refresh composed in `proxy.ts`.
- **Admin** employee CRUD: create (in-DB `SECURITY DEFINER` RPC — no service_role secret), update (role-aware column subset), roles/team/manager assignment, activate/deactivate, password reset; audit logged.
- **Manager**: "My Team" view + edit of direct reports (RLS-scoped, column-limited).
- Seed (interim): 1 company, 4 departments (3 teams + Security), 1 admin (`admin`).

### Implemented — Phase 2 (Leave core)
- Leave schema: `work_settings, holidays, leave_types, leave_allocations, leave_requests, leave_ledger` (+ enums). Transactional tables are **SELECT-only** for clients.
- Write-path via guarded `SECURITY DEFINER` functions (no client fabrication): `submit_leave_request` (computes working-days server-side + validates balance), `cancel_leave_request`, `allocate_leave`; `compute_requested_days` + `current_leave_balance` internal-only.
- Pure `countWorkingDays` (TS, weekend + holiday aware) for UI preview, mirrored by the SQL counter; parity confirmed (preview = server).
- **Request form** on `react-multi-date-picker` — Persian **or** Gregorian per `calendar_pref`, RTL; live working-day + remaining-balance preview; half-day gated by leave type. My-Requests list with cancel. Admin allocation UI.
- Seed (interim): work settings (Friday weekend) + 3 leave types (annual 26d, sick, unpaid).

### Implemented — Phase 3 (Flow & visibility)
- **Approval** via guarded `SECURITY DEFINER` fns (`approve_leave_request` / `reject_leave_request`): the direct manager — or admin (override) — approves/rejects a pending request; approval atomically writes a `consumption` ledger row (−requested_days) with a row-count guard against double-debit; both decisions audit-logged.
- **Approvals queue** UI (`/manage/approvals`, admin + manager), pending list narrowed to the viewer's reports by the pure `filterApprovable` (admin sees all).
- **FR-25 reason privacy**: `leave_requests` SELECT tightened to `own | is_manager_of | security | admin` (teammates can no longer read another's free-text `reason`); a reason-less `team_leave_calendar` `SECURITY DEFINER` view (scoped `own | same_team | can_read_all`, pending+approved) backs the calendar. Verified on the live DB (a same-team peer reads the view, not the base row).
- **Calendar** (`/calendar`, FR-22): viewer-scoped, agenda-style month view (type-colored, Jalali/Gregorian per pref), never showing `reason`.
- Migrations 0008 (approval fns) + 0009 (reason privacy + view) applied; types regenerated. Tests: unit 34/34, e2e 11/11 (added approval + calendar suites, serial/CI). FR-15 approved-future cancellation still deferred.

### Implemented — Phase 4 (Home board, Nav, Settings)
- **Role-driven bottom-tab nav** (FR-21): Home · Request · Calendar · Profile, + Manage for admin/manager (pure `tabsForRoles`); inline SVG icons, RTL, active-by-pathname, safe-area padding.
- **Home status board** (FR-20): role-aware cards — balances, recent requests, team time-off, and (managers/admins) a pending-approval card — composed by the pure `buildHomeBoard` view-model over existing reads (`getMyBalances` added).
- **Profile / Settings** (FR-23): calendar (jalali/gregorian) + language (fa/en) toggles persisted to `profiles` (`updateMyPrefs`); language switch via new `i18n/navigation.ts` (next-intl locale-aware `router.replace`); logout via `signOut`.
- **Responsive + device detection** (NFR-1, NFR-7): pure `parseDeviceType`/`isMobileWidth` + `useViewport` hook; e2e verifies no horizontal overflow at 375/1280 px and ≥44 px nav touch targets. `/team` re-surfaced from the Manage employees header.
- No schema / RLS / SQL changes. Tests: unit 54/54, e2e 14/14 (serial). Deferred to Phase 5: admin work-settings/holiday UI (FR-24), self-service password change (FR-7 tail), balance-preview race polish.

### Implemented — Phase 5 (Seed & demo) — v1 demo release
- **Demo seed** (`scripts/seed-demo.mjs`, `npm run seed`): BJ Manufacturing with 3 teams (Production Line A, Quality Control, Maintenance) + Security; 12 curated users (3 managers, 6 employees, 3 security) with Iranian names, annual + sick allocations, and minimal 2026 holidays. Idempotent; created via the guarded `app_create_employee` / `allocate_leave` RPCs (no `service_role`). Non-curated e2e-throwaway profiles deactivated → 13 active (admin + roster). Password `Demo!2026`.
- **Portable config baseline** `supabase/seed.sql` (company / departments / leave types / work settings).
- **Polish:** the request form shows a balance loading state instead of flashing "unknown"; `/team` clarified as the manager's direct-reports view.
- **Deploy runbook** `docs/DEPLOY.md` (Vercel + self-host parity); the demo deploy is the operator's to run.
- e2e smoke (`seed-roles.spec`) logs in as manager / employee / security. Suite: unit 54/54, e2e 17/17 (serial).
- **v1 is feature-complete** except FR-24 (admin work/holiday editor) and FR-7 (self-service password change), deferred to **Phase 6** with FR-15 (cancel approved leave) and the official Iranian holiday list.

### Implemented — Phase 6 (Settings, password, cancel-approved)
- **FR-15**: `cancel_leave_request` now also cancels an **approved** request whose `start_date` is in
  the future, writing a `reversal` ledger row (+requested_days) for balance-affecting types (atomic,
  row-count guarded). My Requests shows Cancel on eligible approved rows (pure `isCancellable`).
- **FR-7**: self-service password change — guarded `app_change_my_password` verifies the current
  password in-DB (`crypt`; no `service_role`); a Change-Password form on Profile/Settings.
- **FR-24**: admin work-settings (weekend days) + holiday add/edit/delete editor at
  `/manage/settings`, writing directly via the pre-existing admin RLS policies on
  `work_settings`/`holidays` (no new RPC/migration). Linked from Manage for admins only.
- Migrations `20260626120001` (cancel reversal) + `20260626120002` (password fn); types regenerated.
  No table/enum/RLS-policy changes. Tests: unit 65/65 (+11), e2e 20/20 (+3, serial).

### Next
- Official Iranian 1404–1405 holiday dataset (entered via the FR-24 editor) · demo deploy
  (`docs/DEPLOY.md`) · then PLAN §6 modules (attendance, shifts, …).
