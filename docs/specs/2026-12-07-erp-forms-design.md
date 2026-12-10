# ERP tables engine — (g) Forms, form access, row assignment (FR-102 g)

**Status:** approved by the owner 2026-12-07 (F10 / F11 added after the builder check) ·
**Date:** 2026-12-07 · **Branch:** `feat/tables-engine` (worktree `../bj-tables`) ·
**Builds on:** `2026-12-01-erp-tables-core-design.md` ("core") and
`2026-12-07-erp-links-design.md` ("links"). § numbers without a file name refer to this spec.

## 1. Why

The client runs its business on a shared spreadsheet that everyone can type into: comments land
in date fields, dates in name fields. The engine already enforces types in every cell (a date
cell takes only a date, a list only its options). Forms add what the grid cannot: **which
fields matter for a task, in what order, which are required, and help text**, so a regular
employee enters a new inquiry or updates a project's stage without facing the whole table.

Who may do what (owner):
- **Admin and the CEO** (and anyone else given **edit** on a table) keep editing in the grid;
  History shows who changed what.
- **Everyone else** with ERP access adds and changes rows **only through forms**.
- Later, people will see **only the rows they work on** (row-level access): the head of Sales
  sees everything and assigns records to his staff; an employee assigned to record 8990 sees it
  as "a project assigned to me" on the ERP page. That screen and the visibility rule come later;
  this phase builds the **assignment data and the backend** they will use.

## 2. Owner decisions (chat, 2026-12-07)

| # | Topic | Decision |
|---|---|---|
| F1 | Audience | **Signed-in company users only.** No public links. Nobody outside the company can add or change data in any table. |
| F2 | Access level | New per-table level **form**, between view and edit: **view** < **form** < **edit**. `form` = see rows (as view) + use that table's forms. `edit` = grid editing + forms. Admin keeps everything. |
| F3 | Grid stays | Grid / row-panel editing stays for `edit` holders (the engine already enforces types; History tracks every change). |
| F4 | Kinds | A form either **creates** a row or **updates** an existing row. |
| F5 | Update scope | An update form lists only rows the person **created** or **is assigned to** (§5). |
| F6 | Assignment | **Person fields count as assignment**: the admin marks person fields "Counts as assignment"; whoever is in such a cell is assigned to the row. |
| F7 | Several people | Person fields get an **"Allow several people"** switch (§4). One record may have several people assigned. |
| F8 | Assigned-records UI | Deferred (UI/UX shaped later around users' tasks). This phase ships the backend function only (§6.3 `app_erp_my_rows`). |
| F10 | Who assigns | Assignment fields (`assign: true`) show **read-only** on forms for `form` holders; only admin and `edit` holders set or clear them (grid, row panel, or a form they fill). |
| F11 | Deleting | `form` holders cannot delete rows; deleting stays `edit`-only. A mistake is fixed with an update form or by an edit holder. |
| F9 | Proposal accepted | Builder = admin only; form contents, after-submit, phone and history as in §3–§7 (owner: "looks right"). |

## 3. Agent calls (owner confirms by approving this spec)

| # | Topic | Call |
|---|---|---|
| G1 | Storage | Forms live in a new table `erp_forms` with an ordered `items` JSON list (§3.1). Not inside `erp_tables` (several forms per table, each with its own log entries and retire state). |
| G2 | One write path | Forms submit through a new `app_erp_submit_form` that **reuses the core / links row-write code** (cell validation, links, conflicts, log). Required fields are checked **in SQL** at submit, so no client can skip them. |
| G3 | Required on other paths | "Required" belongs to the form, not the field: the grid and row panel (edit holders) may still leave those cells empty. |
| G4 | Update picker for edit holders | Admin and `edit` holders may pick **any** live row in an update form; `form` holders only rows they created or are assigned to (F5). |
| G5 | "Created" | = `erp_rows.created_by` (whoever created the row by any path). |
| G6 | Form attribution | `erp_changes` gains a nullable `form_id`. Every entry a submit writes (incl. links' other-side entries) carries it; History shows "via form «New inquiry»". |
| G7 | Read-only items | Lookup, rollup and auto-number fields may appear on a form **read-only** (useful on update forms; on a create form they show empty / "assigned on save"). They are never inputs, never required. |
| G8 | Retired things | A retired field in a form is skipped when the form is shown or submitted (its item stays, so restoring the field brings it back). A retired form can't be opened or submitted. A form of a retired table / module can't be used. |
| G9 | No defaults | Prefilled default values, conditional (show-if) items and per-form row filters are **not** in (g). |
| G10 | Interim reads | Links L4 still holds: anyone with ERP access reads all ERP data. `form` changes only who may **write** and through what. Row-level visibility is later (§9). |
| G11 | Switching "several people" | Uses the core A2 bulk-rewrite rule: on → each cell becomes a one-item list; off → refused while any cell holds 2+ people (reason `person_single`, with the count), else one-item lists become single values. Each rewritten cell bumps its row's `version` and gets a log entry. Filters need no rewrite: single and multiple person fields share the op names `any_of`, `none_of`, `me`, `empty`, `not_empty` (the SQL works on both shapes); multiple adds `all_of`. Switching off is refused while an active rollup condition uses `all_of` on the field (reason `in_use`, names); saved grid filters with `all_of` on a single field are dropped on read (`erp_prefs_clean`). |
| G12 | Use today's rate on a form | The fill page's currency editor copies the entry's `general_rate` (already in `app_erp_bootstrap` currencies for every ERP reader) into the deal rate **on the client**; it goes in `p_cells` like any value. `app_erp_use_today_rate` stays edit-only and is not used by forms. |
| G13 | Form version | `erp_forms.version int` (1), bumped by every `app_erp_save_form` / `retire_form` except a position-only reorder. `app_erp_submit_form` takes `p_form_version`; a mismatch → `erp: conflict` with reason `form` ("This form was changed. Reload it; your entries are kept where the fields still exist."). |
| G14 | Field type changes | No item ever becomes a read-only type: core §7.4 and links C5 allow no change into lookup / rollup / auto-number. Any other type change keeps the item (the fill page uses the new editor). Retired list options or a retired link target behave on forms as in the grid. |

### 3.1 Approaches considered

1. **`erp_forms` + `app_erp_submit_form` (chosen).** Forms are data the admin edits; one SQL
   function validates the form's fields, required items and caller rights, then writes through
   the existing row code. Works for any future client (desktop app) the same way.
2. Forms as client-only pages calling `app_erp_save_row`. Rejected: required can't be enforced,
   and SQL can't tell a form write from a grid write, so `form` holders would need full edit.
3. Forms as a kind of saved view in `erp_grid_prefs` / (d) views. Rejected: views are per person
   and about reading; forms are shared, ordered, and about writing.

## 4. Person field: "Allow several people"

- `person` config gains `multiple: bool` (default **false**, so existing fields and cells are
  unchanged) and `assign: bool` ("Counts as assignment", default false). Both editable later.
- Cell: `multiple = false` → profile id string (today); `multiple = true` → array of profile ids,
  no duplicates, order kept, **max 50**, empty array → key removed (core "empty = key absent").
- Validation per id is today's (active profile of the company, not a test account). A cell may
  keep a person who later turns inactive (greyed), as today.
- Filters (core §7.3): single unchanged; multiple: **has any of** (`any_of`), **has all of**
  (`all_of`), **has none of** (`none_of`), **is me** (`me`, contains me), is empty, is not empty.
- Sort: single by name (today); multiple by the **first** person's name.
- Search: matches any person's name.
- Lookups of a multiple person field: `v` = array of ids; names via the response's `people`.
  Rollup `count_filled` counts non-empty cells (no change).
- Type change (core §7.4) multiple person → text: names (fa) joined with "، ". No other new
  conversions.
- History of a multiple person cell shows "added X / removed Y" (client diff of old / new).
- Grid / panel editor: multi-select person picker (chips) when `multiple`.

## 5. Assignment

- A row's **assignees** = the people in all its active person fields whose config has
  `assign: true`. Retired fields don't count. Setting a person in such a cell (grid, panel or a
  form) **is** the assignment; History records it like any cell change.
- `private.erp_is_assigned(p_row, p_uid) → boolean` and `private.erp_row_mine(p_row, p_uid)`
  (= `created_by = p_uid` or assigned) are the one place this rule lives; later row-level
  visibility (§9) will reuse them.
- No new table: assignment is read from `erp_rows.cells`. Builder may add an expression or GIN
  index on cells if `app_erp_my_rows` needs it.

## 6. Data model and SQL

New migration(s) `supabase/migrations/2026120x…_erp_forms*.sql` (never edit earlier ones).

```
erp_forms   id uuid PK (client-generatable), company_id, table_id → erp_tables,
            kind ('create'|'update'), name_fa (1–80, required), name_en,
            intro_fa, intro_en (≤ 2 000 chars, shown above the form),
            items jsonb ('[]'), version int (1), position int, active bool (true),
            created_by/at, updated_by/at
```

- Names unique per table among **active** forms (fa + en one namespace, `erp_name_key`).
- Limits: 50 forms per table (active + retired), 200 items per form.
- `items` = ordered array of:
  - `{"t": "field", "field_id", "label_fa"?, "label_en"?, "help_fa"?, "help_en"?, "required": bool}`
    — label overrides ≤ 80 chars, help ≤ 500 chars. A field appears at most once per form.
    `required` is refused (`bad_item`) on lookup / rollup / auto-number (G7) and on assignment
    fields (F10: a `form` holder could never fill it); if a field becomes an assignment field
    later, its item's `required` is ignored.
  - `{"t": "heading", "id", "text_fa", "text_en"?}` — section heading, ≤ 80 chars.
- Function-only, RLS on with no policies, no client grants (like every `erp_*` table).
- Changed constraints (re-created in the new migration): `erp_table_access.level` adds `'form'`;
  `erp_changes.entity` adds `'form'`; `erp_changes` gains `form_id uuid null` (no FK needed;
  forms are never hard-deleted).

### 6.1 Access

- `private.erp_can(table, level)` accepts `'view' | 'form' | 'edit'` with the order
  view < form < edit (a row at level L grants every level ≤ L). Admin / test-account / retired
  rules unchanged.
- Grid writes (`app_erp_create_row`, `app_erp_save_row`, `app_erp_delete_rows`,
  `app_erp_use_today_rate`) still need `edit` — unchanged.
- `app_erp_bootstrap` reports each table's `access` as `'view' | 'form' | 'edit'` and adds
  `forms`: the active forms of tables where the caller has `form` (admin: all forms, incl.
  retired) as `{id, table_id, kind, name_fa, name_en, position}`.
- `app_erp_set_access` accepts `form`; Access dialog shows none / view / form / edit with a
  short line under each.
- Building forms (create, edit, reorder, retire) = admin only, `private.erp_can_build()`.
- View as: reads work, writes fail `25006`, as everywhere.

### 6.2 Writes

| Function | Does |
|---|---|
| `app_erp_save_form(p jsonb)` | create (`p.id` optional, client id) or update name / intro / kind / items / position; validates every item against the table's fields (unknown, duplicate, wrong table → `bad_item`). Changing `kind` is allowed. Logs `entity 'form'`, `op 'create'|'update'` (old / new form JSON). Admin. |
| `app_erp_retire_form(p_id, p_active)` | retire / restore; logs `retire` / `restore`. Admin. |
| `app_erp_submit_form(p_form, p_form_version int, p_row uuid null, p_base_version int null, p_schema_version int, p_cells jsonb, p_client_op uuid null)` | see below |
| `app_erp_save_field` | person config `multiple` / `assign` (G11 for switching `multiple`). |

**`app_erp_submit_form` rules**
1. Form active, its table / module not retired, caller has `form` on the table, not a test
   account (else `erp: forbidden` / `not found`).
2. `p_cells` keys must be **input** items of this form (active fields, not lookup / rollup /
   auto-number); anything else → `bad_value` for that field. A caller with `form` but not
   `edit` may not send an **assignment** field (F10) → `erp: forbidden`, detail the field id.
3. **Create form:** `p_row` = the new row's id (client-generated, optional; generated when
   null), `p_base_version` must be null. Every `required` input item must be
   non-empty in `p_cells` (checkbox: must be checked; link: ≥ 1 row; person multiple: ≥ 1).
   Missing → `erp: invalid input`, reason `required`, detail lists the field ids. Then writes
   exactly as `app_erp_create_row` (auto-number, links both sides, log).
4. **Update form:** `p_row` required, a live row of the form's table. Caller must be admin, an
   `edit` holder, or `private.erp_row_mine(p_row, caller)` (else `erp: forbidden`). `p_cells`
   holds only changed cells (as `save_row`). After applying, every `required` input item must be
   non-empty on the row (so an update can't clear a required value, and fills one that was
   empty before only if it's in `p_cells`; a required field still empty and untouched → reason
   `required`). Conflicts exactly as core §7.5 / links rule 3 using `p_base_version`;
   `p_schema_version` as core A2.
5. Every log entry the call writes carries `form_id` (G6) and the call's `client_op`;
   idempotent through `erp_ops` (core A1).
6. Returns the row as `app_erp_row` does (with `computed`).

### 6.3 Reads

| Function | Returns |
|---|---|
| `app_erp_forms(p_table)` | the table's forms (admin: all incl. retired; others with `form`: active only) |
| `app_erp_form(p_form)` | the form + the table's `fields` defs its items use (active only for non-admins) + `linked` defs (links §6.2) for its link / lookup / rollup items + caller's `access` and `schema_version`. Needs `form` (admin: any, incl. retired). |
| `app_erp_form_rows(p_form, p_search, p_offset, p_limit ≤ 50)` | update forms: rows the caller may pick (G4 / F5), `{id, p (primary), auto_no, updated_at}`, searched by primary value, newest-updated first; `{rows, total}` |
| `app_erp_my_rows(p_table uuid null, p_search, p_offset, p_limit ≤ 100)` | rows across tables (or one table) the caller can view where `erp_row_mine` is true: `{rows: [{id, table_id, p, auto_no, updated_at, created: bool, assigned: bool}], total}`. Backend for the deferred "assigned to me" screen (F8); no UI in (g). |
| `app_erp_row_history` | entries carry `form: {id, name_fa, name_en, active}` when `form_id` is set. |

All `stable`, never write or lock; errors as core §7.2.

## 7. Screens (functional, plain Blueprint; UI polish on hold)

Routes under `app/[locale]/(app)/erp/`, fa + en, RTL, mobile-first:

| Route | What |
|---|---|
| `/erp` (home) | each table the caller can see lists its forms (create forms as "New …" buttons, update forms as "Update …"). Nothing else changes. |
| `/erp/t/[tableId]` (grid) | table menu (admin): **Forms** → list of the table's forms with New form, Edit, Retire / Restore, reorder. Row panel: an **Update with form** menu listing update forms the caller may use for that row. |
| `/erp/forms/[formId]/edit` | admin form builder: name fa / en, kind, intro; item list (add field from the table's active fields, add heading, reorder by drag + Alt ↑/↓, remove), per field: label override fa / en, help fa / en, Required (disabled for read-only types); a live **Preview** of the fill page. Save = one `app_erp_save_form` call. |
| `/erp/f/[formId]` | fill page. **Create:** title, intro, items in order (one column on all widths), each input with its label (override or field name), `*` when required, help text under it; editors are the grid's (`PersianDateField` for dates, list combobox, person picker incl. multiple, link picker, currency editor with Use today's rate, money with symbol); read-only items in muted text. Submit → required errors shown on their fields (client pre-check, SQL is the rule). **Update:** first a searchable row list (`app_erp_form_rows`); `?row=<id>` skips it; then the form with current values; only changed fields are sent. |

- **After submit (create):** "Saved" panel with the new row's name / auto-number,
  **Fill again** (empty form) and **View row** (opens the row panel; read-only unless `edit`).
- **After submit (update):** "Saved" with the saved values, **Back to list**, **View row**.
- **Conflict (update):** the core conflict note on the field ("Changed by X — their value …",
  Keep theirs / Use mine).
- **Access dialog:** level `form` added (§6.1).
- **Person field dialog:** switches "Allow several people" and "Counts as assignment".
- Assignment items show read-only on the fill page for `form` holders (F10), editable for
  admin / `edit` holders.
- `form` holders see the grid read-only (no + Row, no cell editing); their way in is the forms.
- View as: fill page read-only (submit hidden, `useViewAs()`).

## 8. Goals, non-goals, anti-goals

**Goals:** F1–F9; an admin builds a create form and an update form on Records; a `form`-level
user fills both on a phone, can't skip a required field, can only update rows they created or
are assigned to, and the row's History shows each change "via form …".

**Non-goals:** public / anonymous forms (F1, never); the "assigned to me" screen (F8, backend
only); row-level **visibility** (§9); default values, show-if logic, per-form row filters, file
uploads (attachments are (e)); form-level access lists (access is the table's `form` level);
notifications on submit; drafts / save-for-later; signatures; printing.

**Anti-goals:**
- A `form` holder able to write any field not on the form, or any row outside F5, by calling
  SQL directly.
- Required checks that live only in the browser.
- Any change to HR tables, old Sales, or the permission catalog (no new catalog key).

## 9. Later: row-level visibility (not built in (g))

When the owner settles permissions (before (h)), reads can be limited with
`private.erp_row_mine` (+ a per-table "sees all rows" level for heads of department). Everything
(g) adds (assignment fields, `created_by`, `app_erp_my_rows`) is shaped for that; no read
function is limited in (g) (G10).

## 10. Testing

- `tests/sql/erp-forms.sql` (on a clone of the branch DB): access matrix for `form` (view-only,
  form, edit, admin, no `erp`, test account, View as); `form` holder refused on grid writes;
  `save_form` item validation (unknown / duplicate / other table / required on read-only types)
  and log entries; retire / restore; submit create with required missing / present per type
  (checkbox, link, person multiple); submit update: own row, assigned row (via an `assign`
  field, single and multiple), unrelated row refused, edit holder any row; keys outside the
  form refused; clearing a required value refused; conflict; `client_op` replay; `form_id` on
  every log entry incl. link other-side entries; retired field / form / table rules;
  `app_erp_form_rows`, `app_erp_my_rows`; history carries `form`; a `form` holder sending an
  assignment field refused (F10), an edit holder allowed; `required` on an assignment item
  refused; `form` holder refused on `app_erp_delete_rows` (F11); form version conflict (G13);
  switching person `multiple` off refused while a rollup condition uses `all_of` (G11).
- `tests/sql/erp-person-multi.sql`: multiple on / off (G11 incl. refusal with count, version
  bumps, log), cell validation (dups, > 50, inactive, test account), filters, sort, search,
  lookup of a multiple person field, type change to text.
- Every new `app_erp_*` function has SQL tests (owner rule).
- Unit (Vitest): form item helpers (`lib/erp/forms.ts`: visible items, required pre-check,
  changed-cells diff), person multi codec / display / history diff.
- e2e `tests/e2e/erp-forms.spec.ts` on `:3502`: admin builds a create form + an update form on
  Records and grants a role `form`; that role's user (phone viewport) submits a new record,
  sees the required error first, then updates a record assigned to them; the row's History
  shows "via form".

## 11. Docs and touch list

- SQL: new `erp_forms`; constraints on `erp_table_access.level`, `erp_changes.entity`;
  `erp_changes.form_id`; `erp_can`, `erp_cell` / `erp_field_config` (person `multiple`,
  `assign`), `erp_query_*` (multi person ops, sort, search), `erp_convert_cell`,
  `erp_computed` (lookup of multi person), `erp_people_of`, `app_erp_bootstrap`,
  `app_erp_set_access`, `app_erp_save_field`, `app_erp_row_history`, the row-write internals
  shared with `app_erp_submit_form`; new `app_erp_save_form`, `app_erp_retire_form`,
  `app_erp_submit_form`, `app_erp_forms`, `app_erp_form`, `app_erp_form_rows`,
  `app_erp_my_rows`, `private.erp_is_assigned`, `private.erp_row_mine`. `supabase/schema.sql`
  patched by the diff method (CLAUDE.md).
- TS: `lib/erp/types.ts`, `cellInput.ts`, `format.ts`, `fieldForm.ts`, `history.ts`, `query.ts`,
  new `lib/erp/forms.ts`; `lib/actions/erp.ts`; grid `PersonEditor`, `CellView`, `FilterMenu`;
  `build/FieldDialog` (person switches), `AccessDialog`, `TableMenu` (Forms); new form builder
  and fill pages; `RowPanel` (Update with form), `RowHistory` (via form); `ErpHome` (forms);
  `messages/{fa,en}.json` (`erp` namespace).
- Demo seed: Records gets an "In charge" person field (`multiple`, `assign`), a create form
  "New inquiry" and an update form "Update stage".
- Docs: REQUIREMENTS FR-102 (g), DATA_MODEL (forms, `form` level, person multiple, assignment),
  PERMISSIONS (`form` level, F5 / G4), TASKS, CHANGELOG, AGENT-LOG, CLAUDE.md gotchas as found.

## 12. Left to the builder

Exact SQL split of the shared row-write internals; JSON shapes beyond §6; indexes for `app_erp_my_rows`; builder page layout details; icons.
Anything that changes what a user sees or who may do what goes back to the owner.
