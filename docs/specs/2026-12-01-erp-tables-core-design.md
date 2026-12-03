# ERP tables engine — (a) Core: tables, fields, rows, grid (FR-102)

**Date:** 2026-12-01 · **Branch:** `feat/tables-engine` (worktree `../bj-tables`, from `main` @ `85774bb`) ·
**Status:** decisions made by the owner in chat 2026-12-01; awaiting owner approval of this spec.
First of seven sub-projects that build an in-house, Airtable-style tables engine and then rebuild
ERP › Sales on it. **Local only:** nothing from this branch is pushed or deployed until the owner
says the core is ready for Liara (§13).

## 1. Why

The owner wants the client's people to shape their own business data (Sales records, products,
customers; later procurement, finance, QC) without a developer adding columns and screens for
every change. Old Sales shows the cost of the current way: record fields, extra fields, item
columns, customer lists and stage pages each got their own tables, screens and import code
(about 13.4k lines of TypeScript, 25 migrations, 30 `sales_*` tables). One generic engine,
shaped by an admin in the app, replaces that pattern for every ERP module. HR is not part of it.

## 2. The programme (owner, 2026-12-01)

Order agreed in chat. Each sub-project gets its own spec → spec-builder-check → plan →
plan-reviewer → task-implementers → `/wrap-up` (no merge), on this one branch.

| # | Sub-project | Notes |
|---|---|---|
| 1 | **(a) Core** — this spec | tables, fields, rows, change log, grid, ERP access + per-table access, currencies |
| 2 | (b) Links | link field, lookups, rollups, row detail view that opens linked rows |
| 3 | (g) Forms | forms that create rows (moved up: data entry matters most) |
| 4 | (c) Formulas | formula field; shares (b)'s recompute machinery |
| 5 | (d) More views | saved named views, kanban, calendar; per-table xlsx import / export |
| 6 | (e) Attachments + comments | attachment field (reuses `lib/files/store.ts`), row comments, @mentions stored |
| 7 | (h) Sales rebuilt | Sales on the engine; old Sales and its tables removed; then Liara |
| later | Notifications | in-app banners + bell with a red count; @mentions start notifying. Low priority, after the core works. |
| later | Automations | trigger → condition → action, scheduler. **No SMS** for now (owner). |

Open decisions deferred to their sub-project: formula language and where it runs (c), file
storage details (e), scheduler (automations), forms for logged-in users only or public links (g).

## 3. Decisions (owner, 2026-12-01)

| # | Topic | Decision |
|---|---|---|
| D1 | Storage | **One rows table with JSONB cells** keyed by field id (not real tables per user table). All access through SQL functions, JSON in / JSON out, like Sales today. |
| D2 | Old Sales | **Stays untouched** until (h). The engine is built beside it; nothing in (a) drops or changes a `sales_*` table. |
| D3 | Where | Local only on `feat/tables-engine`; merged and deployed when the core is ready, at which point old Sales is removed. Owner may push bug fixes to `main` meanwhile (merge `main` into the branch as needed). |
| D4 | Permissions | Kept simple: a role switch **ERP access** opens the ERP section; each table lists roles with **view** or **edit**. **No per-column hiding** for now (on the rebuilt Sales, anyone with a table sees its prices; fine with test data). Building is **admin only** for now. |
| D5 | Modules | Tables are grouped in **modules** (Sales now; Procurement, QC later). Admins create modules and tables. |
| D6 | Field types in (a) | text, long text, number, **money**, **currency**, date (Jalali UI, Gregorian `DATE`), single list, multi list, yes/no, person, auto-number. Link / lookup / rollup in (b), formula in (c), attachment in (e). |
| D7 | Currencies | A **built-in, company-wide list** (not a user-built table): name fa/en, ISO code, symbol, decimals, **general rate** (Rials per 1 unit), active. Several entries may share an ISO code ("EUR — free market", "EUR — agreed with customer"). Used entries are retired, never deleted. |
| D8 | Currency field | A cell picks one currency entry and may hold a typed **deal rate**. A table may have several currency fields. |
| D9 | Money field | A plain amount, tied to **one currency field** of the same table; shows that row's symbol and decimals. |
| D10 | Rial value | Effective rate = deal rate if typed, else the entry's general rate. Rial value = amount × effective rate. With no deal rate the Rial value **follows** the general rate (changes when it changes). The currency cell has a **"Use today's rate"** button that copies the general rate in as the deal rate. |
| D11 | Mixed currencies | Sums never add different entries together: one subtotal per entry; cross-currency totals use Rial values. (Used by rollups in (b) and reports later; (a) has no totals.) |
| D12 | Primary field | Every table has one; it is the row's name in links and pickers. |
| D13 | Columns | Add, rename, reorder, **retire** (hidden, data kept, can come back). No hard delete. Type change only when every value converts (§7.4). |
| D14 | Concurrent edits | Each save sends the row's `version`; edits to *other* cells merge; an edit to a cell someone else changed since is refused, showing their value. |
| D15 | Big tables | Server pages, sorts and filters, 100 rows at a time. |
| D16 | Grid state | Sort, filter and hidden columns are remembered per person per table (named shared views come in (d)). |
| D17 | Phone | A list of rows (primary field + two more); tap opens the row panel. |
| D18 | Change log | Append-only, one entry per cell change **and** per schema change (table / field / currency), with a sequence number for replay. Row panel has a **History** tab (who, when, old → new). |
| D19 | Local DB | The branch gets its own database cloned from `:3501` (CLAUDE.md "Separate DB for a long-lived branch"). |

### 3.1 Agent calls (2026-12-01, after the builder check; owner to confirm by approving the spec)

| # | Topic | Call |
|---|---|---|
| A1 | Idempotency | A separate `erp_ops(company_id, client_op, fn, result jsonb, at)`, PK `(company_id, client_op)`. A write with a `client_op` already there returns the stored `result` and does nothing. `erp_changes.client_op` is a plain (non-unique) column for tracing. |
| A2 | Versions on bulk rewrites | A type change and `use_today_rate` bump `version` of every row whose cell they change and log each cell with that new `row_version`, so a stale save hits `erp: conflict` normally. Saves also send `p_schema_version`; if a field in `p_cells` was retired or changed type after it, the save is refused as `erp: conflict` with reason `schema` (the grid reloads the table). |
| A3 | Currency list start | `erp_currencies` starts **empty**; the admin adds entries in ERP › Settings (the seed script adds a few on the branch stack). Nothing is copied from `sales_currencies`: (h) starts Sales data clean, so no old-code mapping is needed. |
| A4 | Money without a usable currency | The amount is still accepted and kept as typed. Display decimals = the row's currency entry; with no entry (empty, retired entry still shows its own decimals) the money field's own `decimals` (config, default 0). Rial value blank when no entry or no rate. Changing a row's currency never re-rounds stored amounts (display rounds). A currency field cannot be retired while an active money field points at it (refused with the money field names); currency fields have no type changes. |
| A5 | Auto-number | Counter `erp_tables.auto_seq`. At most **one** auto-number field per table, retired ones included (restoring it continues the counter). Adding it to a table with rows backfills existing rows in `created_at`, `id` order, logged as one field entry (`op 'create'`, `new: {backfilled: n}`), no per-row entries. |
| A6 | Person picker | `app_erp_people` lists active profiles of the company **except test accounts** (`private.is_test_account`); a person cell may keep pointing at someone who later turns inactive (greyed). `private.erp_can` already returns no for a test-account caller. |
| A7 | Retired fields | Non-admin readers get retired fields only as `{id, name_fa, name_en, type, active:false}` (for History labels); the grid and row panel never show them. History shows their past changes labelled "(retired)". |
| A8 | `erp` and the admin | Admin holds every key, so during the branch the admin's ERP tab goes to `/erp` (ERP home shows "Sales (current)" → `/sales`). The manage-group ERP tab follows the same rule. No `permission_deps` entry for `erp`. |
| A9 | History scope | Row History = this row's `erp_changes` entries only (cell edits, incl. those made by type changes and Use today's rate, create, delete). Field renames / retires are not repeated per row; field names show with today's name. |

## 4. Goals, non-goals, anti-goals

**Goals:** D1–D19; an admin can, in the browser, create a Sales module with Records / Products /
Customers tables, give them fields of every (a) type, grant a test role access, and that role's
users can add, edit, sort, filter and delete rows with full history.

**Non-goals (this sub-project):** links, lookups, rollups, formulas, attachments, comments,
forms, saved views, kanban, calendar, xlsx import / export, notifications, automations, SMS;
per-column permissions; a builder role other than admin; required fields and unique values
(forms in (g) take "required"); restoring deleted rows or retired tables from the UI (data is
kept); totals / summary bar; date-time (date only); multi-person cells; anything in HR.

**Anti-goals (a failure even if it works):**
- Any change to HR tables, RLS, functions or screens, or to old Sales behaviour.
- Schema changes at runtime (`CREATE` / `ALTER` from user clicks) — only the migration ledger
  changes the database schema.
- Business rules that live only in Next.js server code: every check and every write lives in SQL
  functions any future client (desktop app, scheduler) can call.
- A user-built filter or sort reaching SQL as raw text (§7.3).

## 5. Data model

Migration `20261201100000_erp_core.sql` (new tables only; the one shared-table change is the
catalog key in §6). All ids `uuid`, **generatable by the client** (a create call may pass its
own id). Text + CHECK, no new enums. No client grants on any `erp_*` table (function-only, like
Sales); RLS enabled with no policies.

```
erp_modules     id, company_id, name_fa, name_en, position, created_*, updated_*, retired_at
erp_tables      id, company_id, module_id → erp_modules, name_fa, name_en, primary_field_id,
                position, schema_version int, created_*, updated_*, retired_at
erp_fields      id, company_id, table_id → erp_tables, type, name_fa, name_en, config jsonb,
                position, active bool, created_*, updated_*
erp_rows        id, company_id, table_id → erp_tables, cells jsonb ('{}'), version int (1),
                auto_no bigint (null unless the table has an auto-number field), created_by/at,
                updated_by/at, deleted_by/at
erp_table_access table_id, role_id → roles, level ('view'|'edit'); PK (table_id, role_id)
erp_currencies  id, company_id, iso_code, name_fa, name_en, symbol, decimals (0–4),
                general_rate numeric (> 0, null = no rate), rate_updated_at/by, active, position,
                created_*, updated_*
erp_grid_prefs  user_id, table_id, prefs jsonb (sort, filter, hidden, column widths), updated_at;
                PK (user_id, table_id)
erp_changes     seq bigserial PK, id uuid, company_id, actor, at timestamptz, client_op uuid null,
                entity ('module'|'table'|'field'|'row'|'currency'|'access'), entity_id,
                table_id null, row_id null, field_id null, op ('create'|'update'|'retire'|
                'restore'|'delete'|'type'), row_version int null, old jsonb, new jsonb
```

- Names: `name_fa` required (1–80 chars), `name_en` optional (falls back to `name_fa` in the
  English UI). Field names are unique per table among **active** fields (fa and en share one
  namespace, compared with `private.sales_name_key`-style folding; builder may write an
  `erp_name_key` twin rather than reuse the Sales one).
- Limits: 200 fields per table (active + retired), text 10 000 chars, long text 100 000,
  500 options per list, number / money |value| < 10^15 (stays exact in a JS double).
- `erp_changes` is append-only (no update / delete grants, a trigger refuses both).
  Idempotency lives in `erp_ops` (A1); `erp_tables` also has `auto_seq bigint` (A5); `money`
  config also has `decimals` (A4).
- Indexes: `erp_rows (table_id) where deleted_at is null`; `erp_changes (row_id, field_id, seq)`,
  `(company_id, seq)`; others to the builder. Expression indexes on cells only when a real table
  needs them.

### 5.1 Cell values (inside `erp_rows.cells`, key = field id)

| Type | `config` | Cell JSON | Notes |
|---|---|---|---|
| `text` | — | string | trimmed; empty → key removed |
| `long_text` | — | string | line breaks kept |
| `number` | `{decimals 0–4}` | number | rounded to `decimals` on write |
| `money` | `{currency_field_id, show_rial bool}` | number | decimals from the row's currency entry |
| `currency` | — | `{"c": currency_id, "r": number\|null}` | `r` = deal rate (Rials per unit) |
| `date` | — | `"YYYY-MM-DD"` (Gregorian) | Jalali only in the UI |
| `single_select` | `{options:[{id, name_fa, name_en, color, active}]}` | option id | option ids are short random strings; renaming an option rewrites no cell |
| `multi_select` | same | array of option ids, no duplicates | order kept |
| `checkbox` | — | `true` | unchecked → key removed |
| `person` | — | profile id | any active profile of the company; inactive people keep showing, greyed |
| `auto_number` | `{}` | — (lives in `erp_rows.auto_no`) | one per table; assigned on create from a per-table counter, never reused or renumbered |

Empty = key absent (never `null`), so "is empty" filters and merges have one meaning. Retired
options stay in cells and show greyed; they are not offered in pickers.

## 6. Permissions

One new catalog key (additive change to the shared permission catalog; owner approved additive
shared-table changes in principle — **this exact key needs the owner's yes with this spec**):

| Key | Label (en / fa) | Shape | Section |
|---|---|---|---|
| `erp` | ERP: access / ای‌آر‌پی: دسترسی | R | new section `erp` in the role editor |

- Wiring per CLAUDE.md "New permission grant = a catalog item": `private.permission_keys` /
  `permission_allows` / `permission_deps` + `lib/permissions/catalog.ts`; the catalog count goes
  40 → 41 in the five places that assert it, the admin token-hook count 39 → 40.
- **Table access** = `private.erp_can(table_id, 'view'|'edit')`: admin → yes; test account
  (`private.is_test_account`) → no; otherwise `has_perm(uid, 'erp', 'read')` **and** an
  `erp_table_access` row for one of the caller's roles (`user_roles.role_id`) at that level or
  higher (`edit` implies `view`).
- **Building** (modules, tables, fields, access, currencies) = admin only:
  `private.erp_can_build()` so a builder key can replace it later in one place.
- A new table starts with no access rows (admin-only) until the admin grants roles.
- **Person field / pickers** list names only (id, full name fa/en, active) of the company's
  profiles, through an ERP read function that requires `erp` read; no other profile data.
- View as: read functions are `stable` and work read-only; write functions fail with `25006` as
  in Sales; the UI uses `useViewAs()` to hide edit controls.

## 7. SQL surface

All `public.app_erp_*`, `security definer`, `search_path ''`, JSON in / out, starting with the
caller's company and permission check. Reads are `stable` and never write or lock. Every write
appends to `erp_changes` in the same transaction.

**Locks:** schema writes take the `erp_tables` row `for update`; row writes take it `for share`
first (so a schema change and a row write never interleave), then the `erp_rows` row
`for update`. Currency writes lock the `erp_currencies` row. Never an HR lock.

### 7.1 Reads

| Function | Returns |
|---|---|
| `app_erp_bootstrap()` | caps (`build`, per-table `view`/`edit`), modules, tables (caller can see), currencies, the caller's locale-independent ids |
| `app_erp_table(p_table)` | table + fields (active and retired) + caller's grid prefs + access level |
| `app_erp_rows(p_table, p_query jsonb)` | `{rows, total}`; `p_query` = `{sort:[{field, dir}], filter:{mode:'and'\|'or', conds:[…]}, search, offset, limit≤100}` |
| `app_erp_row(p_row)` | one row (for the panel) |
| `app_erp_row_history(p_row, p_before_seq, p_limit)` | change entries for the row, newest first, with actor names |
| `app_erp_people(p_search)` | id + names for person pickers |
| `app_erp_access(p_table)` | roles + levels (admin) |

Rows come back as `{id, version, auto_no, cells, created_*, updated_*}`. For money fields with
`show_rial`, the row also carries `rial: {field_id: string}` computed in SQL (numeric, sent as
a string), using D10.

### 7.2 Writes

| Function | Does |
|---|---|
| `app_erp_save_module(p jsonb)` / `app_erp_retire_module(p_id, p_retired)` | admin |
| `app_erp_save_table(p jsonb)` | create (with its primary text field "Name"/«نام») or rename / move; admin |
| `app_erp_retire_table(p_id, p_retired)` | admin |
| `app_erp_save_field(p jsonb)` | create / rename / config / reorder; admin; §7.4 for type changes |
| `app_erp_retire_field(p_id, p_active)` | admin; the primary field cannot be retired |
| `app_erp_set_primary(p_table, p_field)` | primary may be text, number, date, auto-number |
| `app_erp_change_type(p_field, p_type, p_config, p_dry_run)` | §7.4 |
| `app_erp_set_access(p_table, p_rows jsonb)` | replaces the access list; admin |
| `app_erp_save_currency(p jsonb)` / `app_erp_retire_currency(p_id, p_active)` | admin; a used entry cannot change `iso_code` |
| `app_erp_create_row(p_table, p_id uuid null, p_cells jsonb, p_client_op uuid null)` | needs `edit`; assigns `auto_no` |
| `app_erp_save_row(p_row, p_base_version, p_cells jsonb, p_client_op uuid null)` | needs `edit`; `p_cells` holds **only changed cells** (`null` = clear); §7.5 |
| `app_erp_delete_rows(p_ids uuid[])` | soft delete; needs `edit` |
| `app_erp_use_today_rate(p_row, p_field)` | copies the entry's general rate into the cell's `r`; logged as a normal cell change |
| `app_erp_save_grid_prefs(p_table, p jsonb)` | caller's own prefs; needs `view` |

Errors: `erp: not found` (P0002), `erp: forbidden` (42501), `erp: invalid input` with a stable
reason code in `detail` (field id + reason), `erp: conflict` (§7.5). CHECK failures are caught
and re-raised as `erp: invalid input` (never echo the row).

### 7.3 Filters and sort (no raw SQL from users)

The query JSON is validated against the table's fields: unknown field ids, ops or value shapes
are refused. SQL is built only with `format()` and `%L` for values; field ids are validated
uuids, never identifiers. Ops per type:

- text / long text: contains, does not contain, is, is not, is empty, is not empty
- number / money: =, ≠, <, ≤, >, ≥, is empty, is not empty (money compares the amount)
- date: is, before, after, on or before, on or after, is empty, is not empty (absolute dates;
  relative "today / within N days" may come with (d))
- single list: is any of, is none of, is empty, is not empty
- multi list: has any of, has all of, has none of, is empty, is not empty
- checkbox: is checked, is not checked
- person: is any of, is none of, is me, is empty, is not empty
- currency: is any of (entries), is empty
- auto-number: as number

Sort: up to 3 keys; text sorts by a stable collation (builder: `fa-IR` ICU if available,
otherwise `C` with a note), lists by option order, person by name, money by amount, empty last.
Tie-break `auto_no`, then `created_at`, then `id`. `search` = case-folded contains over text,
long text, list option names, person names and the auto-number.

### 7.4 Type changes

`p_dry_run = true` returns `{convertible: n, failing: [{row_id, value}], …}` (first 50 failures);
the real call is refused if any value fails. Allowed:

| From → to | Rule |
|---|---|
| any (except currency) → text | display text of the value: option name (fa), person name (fa), date as Gregorian `YYYY-MM-DD`, numbers plain, checkbox → "✓" |
| text ↔ long text | as is (long → text fails over 10 000 chars or with line breaks) |
| text → number / date | must parse (Persian / Arabic digits accepted; dates ISO or Jalali `1404/09/10`) |
| text → single list | distinct values become options |
| single ↔ multi list | single → one-item array; multi → single fails when a cell has 2+ |
| number ↔ money | money needs `currency_field_id` in the new config |

Everything else is refused. The change is logged once (`entity 'field', op 'type'`) plus one
`row` entry per changed cell (old → new) so it can be replayed and undone by hand.

### 7.5 Concurrent edits

`app_erp_save_row` locks the row, then for each field in `p_cells` checks `erp_changes` for an
entry on (row, field) with `row_version > p_base_version`. Any hit → nothing is saved; raise
`erp: conflict` with `detail` = `[{field_id, value, actor_name, at}]` (current values). Otherwise
apply, `version += 1`, log one entry per changed cell (cells whose new value equals the old are
skipped), return the new row. The grid shows the conflict inline on the cell ("Changed by X —
their value: …", buttons **Keep theirs** / **Use mine** (re-sends with the new version)).

## 8. Screens

Routes under `app/[locale]/(app)/erp/` (new `erp` message namespace, loaded by `erp/layout.tsx`
like Sales; no `erp` read → `notFound()`). Blueprint (`docs/DESIGN.md`): `data-table`, tabs from
`lib/ui/tabs.ts`, `FormSection` + `FIELD_W`, `Button pending`, light only, no `text-[Npx]`.

| Route | What |
|---|---|
| `/erp` | ERP home: modules, each with its tables (cards / list). Admin: **New module**, **New table**. If the caller also has `sales`, a "Sales (current)" link to old `/sales`. |
| `/erp/t/[tableId]` | the grid (`data-wide`); header: table name, **+ Field** (admin), **Sort**, **Filter**, **Hide**, search, **+ Row** (edit); admin menu: rename, access, retire table, retired fields |
| `/erp/settings` | admin: **Currencies** (name fa/en, ISO, symbol, decimals, general rate + "updated on", active) and **Modules** |

- **Nav:** the existing ERP tab shows with `sales` **or** `erp`; it goes to `/erp` when the caller
  has `erp`, else `/sales` (old behaviour unchanged for everyone without `erp`). Add `/erp` to
  `lib/nav/sectionFor.ts` and `MobileTopBar` `SECTIONS`.
- **Grid:** header cells show the field name and a type icon; admin header menu: rename, edit
  options / config, change type (with the dry-run result), set as primary, hide in my view,
  retire. *Owner feedback 2026-12-02:* columns move by **dragging the header** (mouse; touch after
  a 0.4 s press) or **Alt + ←/→** on the header's `…` button (builders only, shared order, primary
  stays first); **double-click a header** opens the field's settings; width only by dragging the
  header's end edge (no width items in any menu); a 1px line at every column's end; every header
  sits at the start side (number cells stay at the end). Cells edit in place (Enter / double-click opens, Enter or blur saves, Escape cancels,
  Tab moves right); each save is one call, optimistic, rolled back with a toast on error.
  Dates use `PersianDateField`; lists a combobox (rules from CLAUDE.md "Escape in a Sales dialog");
  person a searchable picker; currency cell shows the entry, its rate source ("general" / typed)
  and the **Use today's rate** button in its editor. Money with `show_rial` shows the Rial value
  under the amount in muted text. Footer: "1–100 of N", previous / next.
- **Row panel:** side sheet opened from a row's expand button (or a phone row tap): every active
  field as a form, Save per field like the grid, **History** tab (actor, Jalali time, field,
  old → new; schema events affecting the row shown as one line), **Delete row** (confirm).
- **Phone (< md):** list of rows (primary + first two visible fields), sort / filter / search in
  a sheet, tap → row panel, **+ Row** floating at the bottom. No grid editing on phones.
- **Access dialog** (admin): roles list with none / view / edit; note "ERP access must also be
  on for the role".
- **Empty states**: no modules (admin: create one; others: "nothing shared with you yet"), no
  rows, no results for the filter.

All strings fa + en; RTL by default; numbers formatted with the locale; dates Jalali in the UI.

## 9. Offline-sync readiness

Nothing offline is built. What (a) does so a desktop app can later read and edit offline, then
sync:

- **Ids:** every module, table, field, row, currency and option id can be generated by the
  client; create calls accept them.
- **Versions:** `erp_rows.version` per row, `erp_tables.schema_version` per table (bumped on any
  field change), `updated_at` everywhere.
- **Replayable log:** `erp_changes` holds every schema and data change in order (`seq`), with old
  and new values; a client can rebuild state or pull changes after a known `seq`. (A
  `app_erp_changes_since(p_seq)` reader is left for the sync phase.)
- **Idempotent writes:** `client_op` makes a replayed write harmless.
- **Cell-level merge:** D14 / §7.5 already merges by cell; offline sync uses the same rule
  (same cell changed on both sides = a conflict for a person to resolve).
- **Soft delete only:** rows, fields, tables and currencies are retired / marked deleted, so a
  late offline edit to a deleted row is detectable rather than lost.
- **Logic location:** validation, conversion and access rules live in SQL functions; the TS side
  only has pure helpers (cell codecs, filter-JSON builder, Jalali display) in `lib/erp/*` with no
  Next.js imports, so a desktop client can reuse them.
- **No server-only time:** dates are plain Gregorian dates; nothing depends on the server's clock
  except `created_at` / `updated_at` / log `at`.

## 10. Local stack for the branch (D19)

Per CLAUDE.md "Separate DB for a long-lived branch": clone db `postgres` of `bj-approvals-finance-db-1`
into a new database (e.g. `erp`), run a second GoTrue + PostgREST + gateway on it, and dump
`schema.sql` from that database with `pg_dump -d erp` (not `npm run schema:dump`). The clone holds
the real roster (local only, never committed). `:3501` keeps main's schema. A seed script
`scripts/seed-erp-demo.mjs` creates a Sales module with Records / Products / Customers shaped
tables, a few currencies and ~200 rows, for manual and e2e testing on that stack only.

## 11. Testing

- `tests/sql/erp-core.sql` (run on a clone): access matrix (admin, `erp` + view, `erp` + edit,
  no `erp`, test account, View as read-only); every cell type's validation; empty = key absent;
  auto-number never reused; concurrent-edit merge and conflict; `client_op` idempotency; change
  log entries for each write; type-change matrix incl. dry run; filter/sort JSON rejection of
  unknown fields / ops; currency rate rules (D10) and `use_today_rate`; `erp_changes` refuses
  update / delete; no write touches an HR table.
- Unit (Vitest): `lib/erp/*` cell codecs, display formatting (money + Rial, Jalali), filter JSON
  builder, conflict merge on the client.
- e2e `tests/e2e/erp-core.spec.ts` on the branch stack: admin creates module → table → one field
  of each type → grants a role; that role's user adds, edits, sorts, filters, deletes a row; a
  second session makes a conflict.
- Catalog count tests updated (§6).

## 12. Docs

`docs/REQUIREMENTS.md` FR-102; `docs/DATA_MODEL.md` (ERP engine section); `docs/PERMISSIONS.md`
(`erp`, table access); `docs/DESIGN.md` (`data-wide` list gains the ERP grid); `CLAUDE.md`
gotchas as found; `docs/TASKS.md` (programme rows of §2, notifications + automations as later);
`docs/AGENT-LOG.md`; CLAUDE.md's `data-wide` line gains the ERP grid (`erp/t/[tableId]`).

**Merge hazard:** the catalog count (§6) is asserted in five places; each merge of `main` into
this branch must re-check those counts and the `fr55` token-hook count.

## 13. Going live (not part of this spec's build)

When the owner says the core is ready: a backup per `docs/DEPLOY-LIARA.md`, the exact list of
tables a migration drops shown to the owner (none in (a)), then merge. Old Sales is removed in
(h), not here.

## 14. Left to the builder

Exact column lists / constraints beyond §5; index choice; JSON shapes of bootstrap and errors
beyond §7; icons; option colours palette (Blueprint tokens); how the grid component is split;
collation detail (§7.3); seed contents. Anything here that would change behaviour a user sees
goes back to the owner.
