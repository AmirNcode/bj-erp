# ERP › Sales — Record fields: table editing + bulk import / export (FR-100)

**Date:** 2026-11-30 · **Branch:** `feat/sales-fields-bulk` (worktree `../bj-fields`, from `origin/main` @ `b19511c`) ·
**Status:** decisions made by the owner in chat 2026-11-30; awaiting owner approval of this spec.
Builds on PR #42 (Settings › **Fields** lists the 36 built-in record fields, `lib/sales/builtinFields.ts`,
above the company's own fields) and `2026-11-16-sales-rfp-module-design.md` (custom fields, `sales_field_defs`).

## 1. Why

The owner wants record fields to be quick to manage: edit them all at once in the table, like a
spreadsheet, and move them in and out of Excel. Today each field opens its own dialog, one at a
time, and there is no way to see or prepare the list outside the app.

## 2. Decisions (owner, 2026-11-30)

| # | Topic | Decision |
|---|---|---|
| D1 | Entry | The **Add field** button goes. An **Edit** button turns the Record fields table into edit mode in place. The edit dialog for record fields goes too. |
| D2 | Columns | **Farsi name · English name · Type · Values · Show in records list · Active**, in both view and edit mode. |
| D3 | Values | Shown and editable only for type **List**; typed comma-separated in one cell (same as product columns). |
| D4 | Active | Replaces the **Retired** tag: a checkbox column; active = checked, retired = unchecked. |
| D5 | New fields | Added in edit mode as a new row at the bottom: Farsi + English name, type from a dropdown (List → Values cell appears), Show in records list and Active checkboxes. |
| D6 | Save / Discard | Both above **and** below the table in edit mode. |
| D7 | Built-in fields | Shown, locked (greyed, read-only) in edit mode. |
| D8 | Type change | An existing field's type may change **only while no record holds a value in it** (deleted records count). Otherwise refused. |
| D9 | Import | Excel (`.xlsx`), read in the browser. A file row matching an existing field **updates** it; a new name **adds** a field; fields missing from the file are **left alone** (never deleted, never deactivated). Preview before importing. |
| D10 | Export | Excel with **every** record field: the built-in ones too (marked built-in), so the file shows what exists and serves as the import template. |
| D11 | Built-ins in an import | Rows for built-in fields are **skipped** (counted in the preview as "built-in, skipped"). |
| D12 | Permissions | Two new role switches: **Sales: record fields — edit** (edit mode) and **Sales: record fields — import / export**. Editing record fields no longer comes with *Sales settings*. |
| D13 | Duplicate names (agent default, 2026-11-30) | Farsi and English names share one namespace; only **active** fields clash; existing duplicates never block an unrelated edit (§6). |
| D14 | Concurrent edits (agent default) | Save and import send only changed cells (§6). |
| D15 | Ledger import (owner, 2026-11-30) | The Fields table is the source of truth: the contract ledger import **never creates fields**. An extra column whose header equals (name key) the Farsi or English name of an **active** field fills it; any other extra column is listed as "not in Settings › Fields" and not imported — the uploader continues without it or cancels, adds the field (or fixes the header) and imports again. The full single record import (FR-101) comes after this PR. |

## 3. Goals, non-goals

**Goals:** edit-mode table (D1–D8); Excel export and import (D9–D11); two permissions (D12); every
change logged in the Sales history as today (FR-99).

**Non-goals:** reordering fields (new ones go last; order unchanged); deleting fields (deactivate
instead); renaming or changing built-in fields; item columns (still made on product pages, still
`project_items` / `sales_settings`); changing how record pages show custom fields.

## 4. Data model

No new table. Migration `20261130…_sales_fields_bulk.sql`:

- New SQL function `public.app_sales_save_fields` (§6) and a shared private helper (§6.1).
- `app_sales_save_field` (single-row, still used by the old app / item entity): for `entity = 'rfp'`
  it now needs `sales_fields` instead of `sales_settings`; the `item` rule (`sales_settings` or
  `project_items`) is unchanged; it gains the D8 type-change rule through the helper.
- `app_sales_bootstrap()`: each `rfp` field def gains `used boolean` (some `sales_rfps.custom ? key`
  with a non-null, non-empty value, deleted records included); caps gain `fields` and `fields_io`.
  `lib/sales/types.ts`: `FieldDef.used?: boolean`, `SalesCaps.fields`, `SalesCaps.fields_io`.
- Permission catalog: two new keys (§5).

## 5. Permissions

| Key | Label (en / fa) | Level | Needs | Grants |
|---|---|---|---|---|
| `sales_fields` | Sales: record fields — edit / فروش: فیلدهای پرونده — ویرایش | edit | `sales` | Edit mode of the Record fields table; `app_sales_save_fields` / `app_sales_save_field` for `rfp`. |
| `sales_fields_io` | Sales: record fields — import / export / فروش: فیلدهای پرونده — ورود / خروج گروهی | edit | `sales_fields` | The Import and Export buttons; `app_sales_save_fields(…, p_import := true)`. |

- Added like every catalog item: `private.permission_keys` / `permission_allows` (edit list) /
  `permission_deps` + `lib/permissions/catalog.ts` (Sales section, after `sales_settings`) +
  `messages/{en,fa}.json` labels. Catalog count **38 → 40** in the five places CLAUDE.md lists;
  `tests/sql/sales.sql` also counts the keys needing `sales` (+1: `sales_fields`; `sales_fields_io`
  needs `sales_fields`).
- **Migration grants** so nobody loses what they have today: every role holding `sales_settings`
  at edit gets `sales_fields` at edit. `sales_fields_io` is granted to no role (admin assigns it).
- **Settings page access:** the Sales › Settings tab and page open with `sales_settings` **or**
  `sales_fields` **or** `sales_fields_io`. Sections a holder of only `sales_fields*` sees: **Fields**
  only, and the page opens on it; the page skips `listSalesRecordNumbers()` for them (ledger import
  only). Settings › Names and Products keep `caps.settings` unchanged. The Fields table is visible
  (read-only) to anyone who opens Settings.
- Export data is the field list the bootstrap already sends every Sales user (no secrets);
  `sales_fields_io` gates the button, not the data.
- View as: Edit, Import and Save are disabled (`useViewAs()`), like other Sales writes.

## 6. SQL surface (`security definer`, `search_path ''`, JSON in/out)

`public.app_sales_save_fields(p_rows jsonb, p_import boolean default false) returns jsonb`

- `p_rows`: array of `{ id: uuid|null, label_fa, label_en, type, options: text[], show_in_list, active }`
  (rfp only; an `id` must be an `rfp` def of the caller's company). Missing keys on an existing
  row = keep (import sends only filled cells).
- Permission: `sales_fields` edit; with `p_import` also `sales_fields_io` edit. Else `sales: not allowed`.
- Locks the company's `rfp` defs (`for update`) first, then validates **every** row before writing
  anything. Any error → returns `{ ok: false, errors: [{ index, code }] }`, writes nothing.
  Codes: `name_required` (both names empty), `name_taken`, `type_invalid`, `values_required`
  (List with no values), `type_in_use` (D8), `not_found`.
  **`name_taken` (D13):** names are one namespace across languages — a row's Farsi or English
  name equal (trimmed, case-insensitive, `private.sales_name_key`) to **either** name of another
  **active** rfp field, stored or in the batch. Checked only for a row that is new, changes a
  name, or is switched on (inactive → active), so existing duplicates in live data never block an
  unrelated edit. Inactive fields never clash. The migration renames nothing.
  A name equal to a **built-in** label is allowed (live data has a custom "Company").
- **Changed keys only (D14):** the table and the import send, per existing row, only the keys
  whose value differs from what the screen loaded; the function keeps every key it is not sent,
  so a colleague's change to another cell survives.
- No error → applies each row through the helper, logs each changed row (§6.1), returns
  `{ ok: true, added, updated, unchanged }`.
- Type change on an existing row: refused with `type_in_use` when `used` (§4); allowed otherwise.
  Changing away from List clears `options`.
- Goes in the `logs` list of `tests/sql/sales-history.sql`.

### 6.1 Helper

`private.sales_field_apply(v_company, p_id, p jsonb, p_via text) returns uuid`: today's
`app_sales_save_field` body (key making, label fallback, insert/update, `sales_log` with
`changes`), plus the D8 rule and an optional `via` (`'table'` / `'import'`) in the log body.
`app_sales_save_field` and `app_sales_save_fields` both call it. Keep the current log shape so
the Activity page and History lists show these entries unchanged.

## 7. Table (Settings › Fields › Record fields)

**View mode** (everyone who opens Settings): columns per D2. Built-in rows: names from
`sales.field.<key>` in fa and en, type, `—` values, list Yes/No, Active always ✓ (disabled), a
**Built-in** tag. Company rows: values as `a, b, c`. Headers sort (as today); no row click
(the dialog is gone). Header buttons right of "Record fields": **Export** (`fields_io`),
**Import** (`fields_io`), **Edit** (`fields`).

**Edit mode:**
- Sorting is off; rows in saved order (built-ins first, greyed, nothing editable).
- Company rows: two text inputs (`maxLength` 80, English `dir="ltr"`), type `Select` (disabled
  with a hint "Records already use this field" when `used`), Values input (List only),
  two checkboxes.
- One **empty row** always sits at the bottom; typing in it turns it into a new field and adds
  another empty row. A new row has a remove (×) button; existing rows cannot be removed.
  Untouched empty rows are ignored on Save.
- **Save** and **Discard** above and below the table (`pending` on Save). Save sends only new
  and changed rows in one `app_sales_save_fields` call. Errors come back per row: the row is
  outlined red with the message under it; nothing is saved. Success: back to view mode.
- **Discard** (and leaving: other Settings section, page navigation, `beforeunload`) asks to
  confirm when something changed.
- Values split on `,` and `،`, trimmed, empties dropped, duplicates removed (case-insensitive),
  each ≤ 80 chars.
- The table may scroll sideways in edit mode on narrow screens (`overflow-x-auto`).
- The price warning (`settings.fieldPriceWarning`) shows above the table in edit mode.

## 8. Export / import (Excel, `lib/sales/xlsx.ts`)

**Columns** (export = template, headers in the UI language; import accepts either language's
headers): `Key · Farsi name · English name · Type · Values · Show in records list · Active · Built-in`.
- Export: built-ins first (Key = the built-in key, e.g. `buyer`; Built-in = Yes), then company
  fields (Key = `x_…`). Type, Yes/No cells in the UI language. File `record-fields-<date>.xlsx`.
- Import parsing (`lib/sales/fieldImport.ts`, pure): Type accepts en or fa names; Yes/No cells
  accept `yes/no/بله/خیر/1/0/true/false`; blank cell on an existing field = keep.
- Matching per row: Built-in = Yes, or Key is a built-in key → **skipped**. Key `x_…` → that field
  (unknown key → row error). No key → the row's names against both names of every field (same
  compare as `name_taken`), active fields first, inactive only if no active one matches → that
  field. Row error when its names hit two different fields, or two fields at the same level.
  No match → **new** (Show default No, Active default Yes, blank Type = Text; an unknown Type
  is a row error).
- **Preview** (in a dialog): counts — new, updated, unchanged, built-in skipped, errors — and the
  rows with errors (row number + message). Import is disabled while any row has an error (fix the
  file and choose it again). Import calls `app_sales_save_fields(rows, true)`; DB errors map back
  to file rows.
- Limits: `.xlsx` only, ≤ 5 MB, ≤ 500 rows.

## 9. Testing

- **SQL** `tests/sql/sales-fields-bulk.sql`: permissions (settings-only refused; `sales_fields`
  ok; import flag needs `sales_fields_io`); all-or-nothing (one bad row → nothing written);
  `name_taken` within batch and vs existing; `values_required`; `type_in_use` with a value on a
  deleted record; type change allowed when unused; built-in label allowed; one log row per
  changed field, none for unchanged; migration grant (`sales_settings` role → `sales_fields`).
- Catalog count updates (38 → 40) in the five files; `sales-history.sql` lists.
- **Unit:** `fieldImport` (headers fa/en, matching order, built-in skip, blank = keep, errors),
  value splitting, edit-mode diff (only changed rows sent).
- **e2e** (own `999…` users): Edit → change a name, add a List field with values → Save → view
  mode shows them; Discard confirm; export → import the same file → preview "0 new, N unchanged".

## 10. Docs

FR-100 in `REQUIREMENTS.md`; `PERMISSIONS.md` (two keys, Settings access); `DATA_MODEL.md`
(`used`, type rule); `CHANGELOG.md`; CLAUDE.md Gotchas: catalog count 40, record-field edits need
`sales_fields` (not `sales_settings`).

## 11. Left to the builder

- Migration order: add both keys to `permission_keys` / `permission_allows` / `permission_deps`
  **before** the grant insert (the catalog CHECK refuses unknown keys). Redefine
  `app_sales_bootstrap` from its current text in `supabase/schema.sql`, not an older migration.

- Whether record saves that write `custom` values should read the field def `for share` so a
  concurrent type change cannot slip between (small race; acceptable if documented).
- Exact Farsi strings beyond the permission labels (follow existing `settings.*` tone).
