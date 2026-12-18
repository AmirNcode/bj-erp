# ERP tables engine — automations, assigned work, form access (FR-105)

**Status:** approved by the owner 2026-12-15 (builder check: 7 points settled as A14–A20) · **Date:** 2026-12-15 · **Tier:** Large ·
**Branch (when building starts):** `feat/erp-automations` in its own worktree, from `main` ·
**Builds on:** `2026-12-01-erp-tables-core-design.md` ("core"), `2026-12-07-erp-links-design.md`
("links"), `2026-12-07-erp-forms-design.md` ("forms"), `2026-12-08-erp-link-subforms-design.md`
("sub-forms"). § numbers without a file name refer to this spec.

## 1. Why

An inquiry becomes a sale when the sales admin sets its status to Bid. Today someone must then
retype it in the Sales Table, and nobody is told that work is waiting for them. The owner wants
to set up such steps himself, on tables he builds, without a developer.

The flow this must serve (owner, after the CEO meeting):

1. The business development manager (BDM) registers an inquiry and assigns a sales admin.
2. The sales admin works with the client, names one or more sales, and sets the status to Bid.
3. The app asks for confirmation, then creates one Sales Table row per name.
4. The Sales Engineer Manager runs the whole Sales Table and assigns direct reports to each sale.
   The sales admin stays on the sale to follow up.
5. When a sale reaches the technical offer stage, Technical offer revision 0 is created.

**The live ERP already holds the owner's real tables and forms.** Every migration is additive and
leaves existing tables, forms and rows working unchanged.

## 2. Owner decisions (chat, 2026-12-15)

| # | Topic | Decision |
|---|---|---|
| D1 | Who configures | The owner, in the app. Nothing about Inquiries or Sales is hard-coded. |
| D2 | When it runs | Together with the save: the status change and the new rows are saved as one, or not at all. |
| D3 | Confirmation | Before rows are created, the person sees what will be created and must confirm. Nothing is saved until they do. |
| D4 | Several sales | A new field type holds a list of typed names. Bid creates one sale per name. |
| D5 | No names | One sale is created, named after the inquiry. |
| D6 | After Bid | A new name creates another sale. Existing sales are renamed or deleted only in the Sales Table. Leaving Bid deletes nothing; returning to Bid creates no duplicates. *Extended 2026-12-16, §13: copied values can follow the inquiry, and a rule can update the linked sales.* |
| D7 | People on a sale | The sales admin is copied from the inquiry. The Sales Engineer Manager is in charge of every sale and assigns direct reports. |
| D8 | Who registers inquiries | A role the owner creates (BDM). No special setting for it. |
| D9 | Form access | Each form can be limited to chosen roles, so sales admins can't use "New Inquiry". |
| D10 | Finding work | An "Assigned to me" list on the ERP page, and a Home tile for people with ERP access that opens the ERP page. |
| D11 | Reminders | In that list and tile only: "due soon" from 3 days before, then "overdue", until the row reaches a finished status. No bell, no SMS. |
| D12 | Technical offers | The first revision is number 0, created automatically. |
| D14 | Inquiry number | Every sale shows its inquiry's record number, because that is how the company refers to projects. |
| D15 | Who can be assigned | Limiting whom a person field offers comes later. For now the picker offers everyone. *Changed 2026-12-16, §13 D18.* |
| D13 | Scope | Two actions (create linked rows, fill in fields) plus reminders. |

## 3. Agent calls (owner confirms by approving this spec)

| # | Topic | Call |
|---|---|---|
| A1 | Trigger | A rule fires when a **single list** or **yes/no** field reaches a chosen value (one or more values for a list). It also fires when a row is created with that value typed in (never by a default, A18). |
| A2 | No chains | Rows and cells written by a rule never fire another rule. This rules out loops. |
| A3 | Existing rows | Turning a rule on does nothing to rows already at that value. Such a row fires only when it next reaches the value, or gets a new name (A5). |
| A4 | Once per name | The app remembers which row each name created (A15). That record, not the link field, is what prevents duplicates, so unlinking a sale never creates it again. |
| A5 | New name after Bid | While the row is still at the trigger value, saving a new name fires the rule for **the names added in that save only**, with its own confirmation. Older names that never ran wait until the row reaches the value again. The unnamed sale (D5) is created only on reaching the value, never because a list became empty. |
| A6 | Created names are locked | A name that already created a row can't be edited or removed in the list. If that row is deleted in its own table, the name is marked "deleted", may be removed, and is not created again. |
| A7 | D5 then names | If the single unnamed sale exists and names are added later, each name creates a further sale. |
| A8 | Confirmation switch | Each "create rows" rule has **Ask before creating**, on by default. "Fill in fields" never asks. |
| A9 | Filling repeats | "Fill in fields" runs every time the row reaches the value and replaces what was there (e.g. the decision date). History keeps the old value. |
| A10 | Who may cause it | Anyone allowed to change the trigger field. They need no access to the table where rows are created. `created_by` is that person. |
| A11 | Finished rows | Finished statuses are set per table, not per reminder. Finished rows leave the "Assigned to me" list and stop reminding. |
| A12 | "New" | Assigned to you by someone else, and not opened by you since. Opening the row panel or its update form clears it. |
| A13 | No flood | Rows already assigned when this ships, or when a person field is switched to "Counts as assignment", count as already seen. |
| A14 | No extra rights | Rows made by a rule don't count as "created by me". The person who set Bid can update the sale through forms only if assigned to it (or holding Edit). `created_by` still shows who caused it. |
| A15 | What is remembered | With a name list: per source row, name, list and **target table**, so replacing a rule with a new one into the same table creates nothing twice. Without a list: per rule, so two stages can each create a row in one Tasks table. Editing a rule never clears the memory. |
| A16 | One confirmation per save | A form that saves several rows plans them all first and asks once, grouped by the row each entry comes from. |
| A17 | Rules can't set off rules by accident | Because of A2, a rule can't be saved if it would write a trigger value into a field another active rule watches; copying into such a field is refused too, a fixed value that triggers nothing is fine. Checked from both sides: also when saving the rule that watches the field. |
| A18 | Defaults | A field's default value can't be a trigger value of an active create rule, checked when saving either one. So an empty new grid row never creates a sale. |
| A19 | Unnamed sale's name | The inquiry's own name, else its auto-number (`#123`). With neither, the save is refused: "Give this row a name first." |
| A21 | How D14 works | The rule copies the inquiry's auto-number into a text field on the sale ("Inquiry no."). A copy is safe because record numbers never change, and unlike a lookup it can be searched, sorted and filtered. The Technical offer rule copies it on from the sale. The confirmation also names the inquiry by number. |
| A20 | Direct reports | "Assigns direct reports" describes how the manager works. The person picker offers everyone with access to the table (D18). |

### 3.1 Approaches considered

- **A. With the save (chosen, D2).** Results appear at once, all or nothing, and History shows who
  caused them. If a rule can't run, the save is refused with a sentence saying why.
- **B. Background job.** Never blocks a save, but people wait, and failures need a screen and retries.
- **C. A button on the row.** Nothing by accident, but easy to forget. D3 gives A the same safety.

## 4. The "Name list" field type

| | |
|---|---|
| Type key / picker name | `names` · **Name list** / **فهرست نام‌ها**, in the Choices group |
| Stored | array of `{id, text}`; `id` is a uuid made in the browser with `newId()` |
| Rules | 0–20 names; each 1–200 characters after trimming; no two equal by `erp_name_key` |
| Editor | one box per name, Add, Remove, Enter adds the next; works in the grid, row panel and forms |
| Display | chips; a name that created a row links to it and shows a lock |
| Filter / sort | filter `empty` / `not_empty`; search matches names; no sort |
| Not allowed | primary field, type change to or from it, lookup / rollup / formula target |

`private.erp_cell` validates it. A6 is checked in the write path: a save that changes or drops a
locked name is refused with reason `name_used` and the name.

## 5. Rules

### 5.1 Storage

`erp_automations`: `id, company_id, table_id, kind ('create' | 'fill'), name_en (required), name_fa,
trigger jsonb, action jsonb, ask boolean, active boolean, version, position, created/updated columns`.
No client grants, like every `erp_*` table.

```
trigger: {field_id, values: [option ids] | true | false}
action (create): {target_table_id, link_field_id, names_field_id?, fills: [...]}
action (fill):   {fills: [...]}
fill:    {field_id, from: [source, ...]}
source:  {t:'field', field_id} | {t:'fixed', value} | {t:'actor'} | {t:'today'} | {t:'name'}
```

`erp_automation_runs`: `company_id, automation_id, source_row, names_field_id, name_id (null for D5),
target_table_id, created_row, at, actor`. Two unique indexes (A15): rules with a list on
`(source_row, names_field_id, name_id, target_table_id)` with nulls not distinct, where
`names_field_id` is set; rules without one on `(automation_id, source_row)` where it is null.

`erp_rows.automation_id` (nullable) marks rows a rule created. `private.erp_row_mine` and the
"created" half of `app_erp_my_rows` / `app_erp_form_rows` ignore `created_by` on those rows (A14).

`link_field_id` is an active link field **on the target table** whose other end is the source
table; either side of the pair works. The new row is always linked back to its source.

### 5.2 Fills

- **field:** copies the source row's value as it is after this save. Same type only, plus any text
  type or auto-number into `text` / `long_text`. Link fields copy when both point to the same table.
  Lookup, rollup, formula, name list and automatic columns can't be copied.
- **fixed:** a value typed with the target field's own editor (a person, a list option, revision `0`).
- **actor:** the person saving, into a person field. **today:** today in Tehran, into a date field.
- **name:** the name being created (D5: the source row's own name, A19), into a text field.
  A `create` rule always fills the target's primary field when that is a text field, by `name` if
  the admin chose nothing else.
- Several sources are allowed only for a person field that takes several people; they are merged
  without repeats. Every other field takes exactly one source.
- **Lists** match by option name (`erp_name_key` on either language), because each field has its own
  options. No match → the cell stays empty and the confirmation says so.
- **Money** may be copied only if the same rule also copies that amount's currency field into the
  target amount's currency field; otherwise the rule can't be saved.
- **Inactive people** are skipped, with a line in the confirmation and a warning on the rule.
- Target fields not filled take their normal default values.

### 5.3 Running

`private.erp_automate(...)` is called once per request by the three functions people save through:
`app_erp_create_row`, `app_erp_save_row`, `app_erp_submit_form` (covering the parent row and its
sub-form rows together). It runs after the row is written and, on forms, after required fields are checked.

1. For every row this call saved, find active rules whose trigger field is at a chosen value
   **after** the save. Compare with the row as it was under its lock, not as the client sent it.
2. Build one plan for the whole call (A16). Per create rule and row: if the row **just reached** the
   value, every name not yet remembered, or with an empty list the single unnamed row if none was
   ever made; if it **was already there**, only names added in this save. A rule without a list
   creates one row on reaching the value, once per source row. Nothing to create → no confirmation.
   Fill rules run only on reaching the value.
3. If the plan creates rows for a rule with `ask` and `p_confirm` is not the plan's token, raise
   `erp: confirm` (§5.4). The whole save rolls back.
4. Run `fill` rules first, then `create` rules, each in position order, so created rows can copy a
   value just filled. Use `private.erp_row_create` and the normal cell checks and log.
5. Return the source row re-read at the end (links and fills raise its version) plus
   `created: [{id, table_id, p, auto_no}]`. Replace the stored `erp_ops` result with it, so a
   repeated request returns the same answer and creates nothing.

**Locks:** before writing, lock every table involved once, in uuid order: the source and every
create target `for no key update`, link targets `for share`. This extends the sub-forms A19 order.
Only tables with active rules pay for it.

**Failure:** any error inside a rule is raised as reason `automation` with the rule's name and the
underlying cause, shown as one sentence. The save is refused and nothing is kept.

### 5.4 Confirmation

The three save functions gain `p_confirm text default null`. The old signatures are dropped and
re-created with the same grants, as in sub-forms §5.1; the running old app keeps working because it
calls by name and no rules exist yet.

`erp: confirm` uses `PT409` with detail
`{token, creates: [{rule, source row and its name, table names, names: [...], notes: [...]}]}`. The token is a hash of the
plan: rule ids and versions, names, and filled values. The browser repeats the same request with the
token and the same `client_op`. If anything in the plan changed meanwhile, the new plan is shown
instead. The check is in the database, so no screen can skip it.

```
┌ Create 2 entries in Sales? ─────────────────┐
│ Inquiry #8990: setting Status to "Bid"      │
│ will create:                                │
│   • Pars Refinery – pumps                   │
│   • Pars Refinery – spare valves            │
│ You can't undo this from Inquiries.         │
│                                             │
│            [ Cancel ]  [ Create 2 entries ] │
└─────────────────────────────────────────────┘
```

The line starts with the row's auto-number, or its name if the table has no auto-number. When one form
save covers several source rows, each group gets its own line.

| English | Farsi (draft, owner to correct) |
|---|---|
| Create 2 entries in Sales? | ۲ مورد در «فروش» ایجاد شود؟ |
| Inquiry #8990: setting Status to "Bid" will create: | استعلام شماره ۸۹۹۰: با تغییر «وضعیت» به «شرکت در مناقصه» این موارد ایجاد می‌شود: |
| You can't undo this from Inquiries. | این کار از جدول «استعلام‌ها» قابل برگشت نیست. |
| Cancel / Create 2 entries | انصراف / ایجاد ۲ مورد |

- **Cancel** saves nothing. The grid and row panel return to the old value. A form stays open with
  everything the person typed.
- Escape and pressing outside count as Cancel. Enter never confirms by accident: focus starts on Cancel.
- After saving, a message names the new entries, with links for people who can view that table.

### 5.5 Keeping rules healthy

- `app_erp_save_automation(p jsonb)`, `app_erp_retire_automation(id, active)`,
  `app_erp_automations(table)`: builder only. Saving checks everything in §5.1–5.2.
- Refused with reason `in_use` and the rule names while an **active** rule uses it: retiring or
  changing the type of a field, retiring a list option, retiring a target table or its module.
  Extend `private.erp_field_users` and the option, table and module checks.
- Saving a rule, turning it on, and changing a field default also check A17 and A18.
- A rule turned off blocks nothing. Turning it on checks it again.
- Retiring the source table leaves its rules dormant.

### 5.6 History

`erp_changes` gains nullable `automation_id`; its `entity` check gains `automation` (rule created,
changed, turned on or off). Entries written by a rule show "by automation «Bid → Sales»" beside the
person's name. The setting `erp.automation_id` is set only by `private.erp_automate`.

## 6. Assigned work

### 6.1 Who is assigned

`erp_assignments(row_id, user_id, company_id, assigned_at, assigned_by, seen_at)`, primary key
`(row_id, user_id)`, kept equal to `private.erp_is_assigned` by a trigger on `erp_rows` (insert,
change of cells, delete) and a rebuild when a person field's "Counts as assignment" switch, its
active state or its shape changes. Removing a person deletes the line; assigning them again makes a
new one. The migration fills it for existing rows with `seen_at = now()` (A13).

`app_erp_seen(p_row)` sets the caller's own `seen_at`. The app calls it when the row panel or an
update form opens, and not under View as, where writes fail.

### 6.2 Table settings

`erp_tables.work jsonb`, edited by the builder in the table menu › **Assigned work**:

```
{finished: {field_id, options: [ids]} | null, reminders: [{field_id, days}]}
```

Up to 3 reminders per table, each a date field and 0–60 calendar days before (default 3).
`finished` uses a single list field. Fields and options used here are protected as in §5.5.

### 6.3 Reading it

`app_erp_work(p_offset, p_limit)`: the caller's assigned, unfinished, live rows in tables they can
view, with `{id, table_id, p, auto_no, new, due: {field_id, date, state} | null}` and totals
`{new, due_soon, overdue, all}`. State is worked out when read, with today in Tehran: **overdue** =
date before today; **due soon** = today up to `days` ahead. With several reminders, the earliest
date that is overdue or due soon is shown. Order: overdue, due soon, new, then newest change.

- **ERP page:** an "Assigned to me" table above the modules (name, table, due date, badges). It opens
  the row in its table. Hidden when empty. Plain on purpose: the owner will redesign this page.
- **Home tile:** for everyone with ERP access, "3 new items · 1 due soon · 1 overdue", or "No new
  items" (Farsi draft: «۳ مورد جدید · ۱ نزدیک مهلت · ۱ عقب‌افتاده», «مورد جدیدی نیست»). Opens the ERP page. Test accounts don't get it.

```
Assigned to me
NAME                        TABLE       DUE
Pars Refinery – pumps       Sales       1405-09-20  Overdue
Kavian – drilling parts     Inquiries   1405-09-27  Due soon  New
Arvand – flanges            Inquiries   —           New
```

## 7. Who can use a form

`erp_forms.restricted boolean default false` and `erp_form_access(form_id, role_id)`. In the form
builder: **Who can use this form**: everyone with Form access (default), or only chosen roles.

- Restricted → the caller needs Form access on the table **and** one of those roles. Edit holders
  and the admin can always use every form.
- One check, `private.erp_can_form(form)`, used by bootstrap, `app_erp_forms`, `app_erp_form`,
  `app_erp_form_rows`, `app_erp_submit_form` and sub-forms. A sub-form the caller can't use shows
  the plain picker.
- Deleting a role removes its lines. A restricted form with no roles left stays closed to Form holders.
- Changing this does not raise the form's version, so nobody loses a form they are filling in.

## 8. How the owner sets up the flow

No code or seed creates this on the live server; the owner does it in the app.

1. **Roles:** BDM, Sales admin, Sales engineer manager, Sales engineer, each with ERP access.
2. **Inquiries Table:** BDM = Edit, Sales admin = Form. "Sales admin" person field counts as
   assignment. Add a Name list field, "Sales to create". "New Inquiry" limited to BDM.
3. **Sales Table:** Sales engineer manager = Edit; Sales engineer and Sales admin = Form. Three
   person fields that count as assignment: In charge, Follow-up, Working on it (several people).
4. **Rule "Bid → Sales":** Status = Bid → create in Sales from "Sales to create"; copy customer and
   deadline; Inquiry no. (a text field) = the inquiry's record number; Follow-up = the inquiry's sales admin; In charge = the Sales Engineer Manager.
5. **Rule "Decision":** Status = Bid or No bid → fill decision date (today) and decided by (the person).
6. **Rule "Technical offer":** Stage = Technical offer → create in Technical offers; Revision = 0;
   Inquiry no. = the sale's Inquiry no.; assigned = the Sales Engineer Manager plus the sale's Working on it.
7. **Rule "Result":** Result = Won or Lost → fill result date.

## 9. Goals, non-goals, anti-goals

- **Goals:** the flow in §1 works with rules made in the app; no accidental or duplicate sales;
  people see what waits for them.
- **Non-goals:** bell, SMS or email; time-based or "row changed" triggers; conditions beyond the
  trigger value; updating rows in other tables (*added 2026-12-16, §13*); deleting rows; chains (A2); later offer revisions
  and the Items field (next design); attachments; hiding linked prices and costs (must land before
  real prices are entered); redesign of the ERP page.
- **Anti-goals:** a sale created without confirmation; a status saved without its sales, or the
  reverse; a silent failure; a rule that gives someone more access than they had.

## 10. Testing

- **SQL** (clone of the newest live backup, plus the existing `erp-*.sql` files): each trigger and
  fill type; 0, 1, 3 and 20 names; D5, A3–A7, A14–A19 (incl. a replaced rule, and names typed while a rule was off); confirm missing, right, stale; nothing left after a
  refused save; repeat with the same `client_op`; all three save paths and a sub-form row; caller
  without access to the target; locked names; unmatched list option; inactive person; every `in_use`
  guard; two people saving Bid at once create one set; assignment trigger and rebuild; seen; due
  states around midnight in Tehran; restricted forms on every function in §7; View as reads only.
- **Unit:** plan and confirmation wording in fa and en, name list editor, rule form, error sentences.
- **e2e** on the ERP sandbox: the flow in §8 from new inquiry to technical offer revision 0, with
  Cancel in both the grid and a form, then the Home tile and the list for the assigned person.

## 11. Rollout

Migrations add first and drop nothing that holds data. The only dropped objects are the old
signatures of three functions, re-created in the same migration (§13 also replaces `app_erp_people`). Dry run on a restore of the newest
live backup, comparing the owner's tables, forms and rows before and after. Docs to update:
REQUIREMENTS (FR-105), DATA_MODEL, PERMISSIONS, CHANGELOG, TASKS, AGENT-LOG, CLAUDE.md gotchas.

## 12. Left to the builder

Exact function splits, how the previous row state reaches `erp_automate`, the rule form's layout
within Blueprint, and test file names. Anything that changes what a person sees, or who may do what,
goes back to the owner.

## 13. Addition after the owner's first test (2026-12-16)

The owner tested on :3501, reported that renaming an inquiry, changing its sales admin or deadline, and
leaving Bid do not reach the sales, and approved the following ("Yes, go ahead").

### 13.1 Owner decisions

| # | Topic | Decision |
|---|---|---|
| D16 | Keep up to date | Each copied field of a "create rows" rule has a **Keep up to date** switch. The created row follows its source until someone changes that field there by hand; after that their value stays. A row named after its source is renamed too; rows made from a name list are not. |
| D17 | Update linked rows | A third action. Example: Status is No bid or Open → set the linked sales' Stage to Cancelled. Asks first. Deletes nothing. Returning to Bid does not set the Stage back. |
| D18 | Person list | A person field offers only people with any access to that table. |
| D19 | Inquiry No. | First column of "Assigned to me". The builder picks the field per table in "Assigned work…"; without a choice the table's auto-number is used. |
| D20 | Own rows only | Forms access keeps showing every row of a table. Limiting it is separate, later work. |
| D21 | Review findings | (a) saves blocked after restoring a table, (b) the lost second confirmation, (c) the empty "fill in" rule are fixed now. |

### 13.2 Agent calls

| # | Topic | Call |
|---|---|---|
| A22 | Which rows follow | Live rows **this rule** created (`erp_automation_runs.automation_id`) that are **still linked** to the source through the rule's link. Not rows of a replaced rule, not rows linked by hand, not a row moved to another inquiry. |
| A23 | When they follow | On any save of the source row that changes a kept source field, **whatever the trigger field's value is now**, finished rows included, and after "fill" rules, so a value just filled follows too. Never asks. A value that can't be carried over (no such option, inactive person) leaves the old value; a source without a name leaves the old name. Emptying the source empties the copy. |
| A24 | No catching up | Turning the switch on changes nothing by itself. A row made earlier by the same rule starts following at the next change of that source field. |
| A25 | "By hand" | The cell has a history line with no automation on it. The builder's switch between one and several people rewrites cells with the same people; those lines don't count. Nor do cells rewritten by a field type change, or a link emptied because the linked row was deleted. Editing the link from the other table does count. There is no way back to following. |
| A26 | Pairs | Amounts and their currency field, and a city and its province, follow or stop together: one hand change stops the whole group on that row, also when the amount or city itself was never copied. A rule can't keep one of a copied pair and not the other (`rule_keep`). |
| A27 | What can be kept | A fill with at least one `field` or `name` source and no `actor` / `today`. Only in create rules. Off for new fills. The automatic name of a row without a Name fill never follows: add the Name fill and switch it on. |
| A28 | Links | A copied link follows when it is changed on the source row itself, not from the other table's side. |
| A29 | Which rows are updated | Live rows linked now through the rule's link field, hand-linked ones included. Rows that are finished by their own table's "Assigned work" setting are left alone and named in the confirmation; rows that would not change are left out. Nothing left to change → no question. |
| A37 | Asking | An update rule always asks: no "Ask before" switch, and the database forces it on. |
| A30 | Repeats | Like "fill": also when the value moves between two chosen values (Open → No bid). |
| A31 | Names in the question | The confirmation names the rows to be updated, for everyone. They are already shown in the source row's link field. |
| A32 | Order in one save | fill, keep up to date, update linked rows, create. A row created by this save is not updated by it. One question and one token cover updates and creations. |
| A33 | Still no chains | A2 holds: a technical offer copied from a sale does not follow the inquiry. A17 covers kept fields and updates. |
| A34 | Restoring (D21a) | When a table or module is restored, its active rules whose target is not usable are turned off and logged. Refusing the restore could lock two tables that point at each other. No message: the rule shows as Off in the Automations list. |
| A35 | Person list | Offered: the admin, and active people with ERP access and a role that has any level on the table. Only the picker: a value already stored, copied by a rule or sent otherwise stays valid. Filters and conditions offer everyone. A rule's fixed person is picked from the target table's list. |
| A36 | Number field (D19) | Text, number or auto-number. Protected like the other fields of "Assigned work". Shown as typed, no thousands separator. |

### 13.3 Storage and functions

- `fill` gains optional `keep: true` (create rules only). Kind `update`: `action {target_table_id, link_field_id, fills}`,
  no name list, at least one fill, sources `field | fixed | actor | today`. An empty `fill` / `update` rule is refused (`rule_empty`).
- `erp_auto_rules` also wakes a create rule when a sent field, or a field written by a "fill" rule woken by this save, is
  read by a kept fill; for a kept `name`, the source table's primary field.
- The plan entry gains `op: 'create' | 'update'`, and the note `{k: 'finished', value: <row name>}`. The three save
  functions also return `updated: [{id, table_id, title, auto_no, p}]` (update rules only).
- `app_erp_people(p_search, p_limit, p_table default null)` replaces the old signature. With a table, the caller needs
  view access to it.
- `erp_tables.work` gains optional `number: <field id> | null`; `app_erp_work` rows gain `no` (text or null).

### 13.4 Screens

- Rule form: "Change the linked rows in another table" between the two existing actions; "Keep up to date" under each fill
  that allows it, with one hint line.
- Confirmation: "Change 2 entries in Sales?" / "Inquiry #101: setting Status to “No bid” will change:"; with both kinds,
  "Create and change entries?" and one block per kind. After the save, "Changed in Sales:" with links. Farsi wording is a
  draft for the owner to check. Confirmations wait in a queue; a second one never replaces the first.
- "Assigned to me": **Inquiry No.** / «شماره استعلام» before Name. Empty when the row has none.

## 14. Addition after the owner's second test (2026-12-17)

The owner asked for automations on any field, and why returning to Bid leaves Stage on Cancelled. He approved both parts below ("Build both").

| # | Topic | Decision |
|---|---|---|
| D22 | Any field can start a rule | Besides values of a list or yes/no field, a rule can run when a field **is filled in**, **changes** or **is cleared**. Offered for every field a person can type into, links and name lists included; a yes/no field keeps yes / no. Not for lookup, rollup, formula, auto-number and automatic columns: they are never part of a save. |
| D23 | Finished rows | An update rule has the switch **Also change finished rows**, off by default. Changes A29. |
| D24 | No silence | When a rule changed nothing because every row it would change is finished, a message after the save names those rows. |

| # | Topic | Call |
|---|---|---|
| A38 | Meaning | Compared before and after the save. *Filled in*: empty → a value. *Cleared*: a value → empty. *Changes*: any difference, filled in and cleared included. |
| A39 | New rows | A value typed while creating a row counts as filled in and as a change, so a form and a new grid row behave alike. A default value never counts (A18). *Cleared* never runs on a new row. |
| A40 | Create rules | Still once per row, or once per name (A4, A15): "changes" does not create again. The form says so. New names added later (A5) create rows only for a chosen value or *is filled in*, which a row can still be at; *changes* and *is cleared* are moments. |
| A41 | Links | Run only when the link is changed from this table's row, not from the other table (as A28). |
| A42 | Cities | A change of province that clears the city counts as a change of the city. |
| A43 | No chains (A17) | Any rule that can write the watched field is refused: every fill for *filled in* and *changes*, copies for *is cleared*. Also counted as writes: the link a create rule sets (both ends), the other end of a filled link, and a city cleared by a filled province. |
| A44 | Defaults (A18) | A create rule can't run on *is filled in* for a field that has a default value. |

Storage: `trigger.values` is a list of option ids, `true` / `false`, or one of `"filled" | "changed" | "cleared"`.
`action.finished: true` on update rules. In the confirmation plan such a trigger has `value: null` and `on`.
The three save functions may also return `skipped: [{target, names}]` (D24).
Migration `20261217120000_erp_rules_any_field.sql`.
