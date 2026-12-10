# ERP tables engine — (b) Links, lookups, rollups, linked-row view (FR-102 b)

**Status:** approved by the owner 2026-12-07 (with L4 simplified and L7 added) · **Date:** 2026-12-07 · **Branch:** `feat/tables-engine`
(worktree `../bj-tables`) · **Builds on:** `2026-12-01-erp-tables-core-design.md` ("core spec";
§ numbers below without a file name refer to it).

## 1. Why

Tables need to point at each other. First use: a Sales **Records** row names its customer from
the **Customers** table and shows that customer's details (city, phone, rank) without copying
them. Later: Records → Products, Procurement → Suppliers, QC → Products. The table it points at
may be in the same module or another one.

## 2. Owner decisions (chat, 2026-12-07)

| # | Topic | Decision |
|---|---|---|
| L1 | Model | Airtable model: a **Link** field picks rows of another table; a **Lookup** field shows one field of the linked rows; a **Rollup** field summarises the linked rows. Lookup / rollup need a link field in the same table. |
| L2 | One or many | Each link field has an **"Allow several rows"** switch. On by default on the field the admin creates (owner, 2026-12-07; was off). |
| L3 | Two-way | Creating a link field also creates its **reverse field** in the other table (Customers gets "Records" listing the records that point at it). |
| L4 | Permissions | **Kept simple for now:** anyone with **ERP access** (`erp` read) sees everything linked: linked row names, lookups, rollups, and the full panel of any linked row, whatever the per-table access lists say. The per-table **edit** level from the core still decides who may change a table's rows. Tighter rules come after the functionality is done (and before (h), §9). |
| L5 | Sort / filter | Lookup and rollup columns **show values only** this round: no sort, no filter, not in search. |
| L6 | Scope | All of (b): link, lookup, rollup (with conditions), linked-row view. |
| L7 | Delete warning | Deleting rows that other rows link to shows a warning **before** the confirm: for each row being deleted, the tables and rows that link to it (and the lookup / rollup fields that read through those links), then asks to confirm. |

## 3. Agent calls (owner confirms by approving this spec)

| # | Topic | Call |
|---|---|---|
| C1 | Link storage | Links live in **one edge table** `erp_links`, not in `erp_rows.cells`. A link field and its reverse field read the same edges from opposite ends, so the two sides can never disagree. |
| C2 | Edit on the other side | Editing a link changes the reverse field on the other rows too. Each of those rows gets its **version bumped** and a normal History entry (reverse field, old → new). §7.5 conflict detection then keeps working unchanged on both sides. |
| C3 | Computed on read | Lookup and rollup values are **computed when rows are read**, for the page being read (≤ 100 rows), never stored. They are always live, need no recompute job, and read functions stay `stable` (View as safe). Sorting or filtering on them later (with (c) formulas or (d) views) will need stored values; that is a later decision. |
| C4 | Deleting a row | Deleting a row **removes its links**. Each row that pointed at it, or that it pointed at, gets a History entry on the link field (old list → new list) and a version bump. |
| C5 | Type changes | Link, lookup and rollup fields have **no type changes**, to or from. A field that a lookup or rollup reads **cannot change type** while that lookup / rollup is active. |
| C6 | Self links | A table cannot link to itself this round (parent / child rows come later if needed). Two tables may have several link pairs between them. |
| C7 | Chains | A lookup / rollup reads an (a) type field only: not a link, lookup or rollup field (no lookup of a lookup this round). |
| C8 | Picking rows | Anyone with ERP access can search any table's rows by their primary field in the link picker (for editing and for the "has any of" filter). Saving a link needs **edit** on the table holding the field being saved. Any ERP user can open a linked row's panel; it is editable only with edit on that row's table. |
| C9 | Who may change the other side | Symmetric, as in Airtable: editing a link field needs edit on **its own** table only. Saving it changes the reverse field on rows of the other table even if the caller cannot edit (or view) that table; deleting a row removes its edges on the other side the same way. Example: a Customers editor can add a Record to a customer's "Records" field, which sets that Record's customer. |
| C10 | Big reverse lists | The 1 000 cap applies to the **owner side** (the field the admin created) only; the reverse side has no cap (a customer may have thousands of records over the years). Log entries on reverse rows store only `{added: [ids], removed: [ids]}`, not the full list. A reverse cell in `computed` carries the first 50 rows + `total`; the row panel pages through the rest ("Show all N"). |
| C11 | Soft-deleted edges | Edges are never hard-deleted: unlinking or deleting a row sets `erp_links.deleted_at / deleted_by` (core §9 "soft delete only"). Re-linking the same pair creates a new edge. |

## 4. Field types

Three new values in `erp_fields.type` (text + CHECK; the CHECK is re-created in a **new**
migration file): `link`, `lookup`, `rollup`. None can be the primary field (§7.2
`app_erp_set_primary` allow-list is unchanged), none takes a typed value in a cell other than
`link`.

| Type | `config` | What the cell shows | Editable |
|---|---|---|---|
| `link` | `{target_table_id, reverse_field_id, multiple: bool}` | names (primary field value) of the linked rows, as chips | yes (picker) |
| `lookup` | `{link_field_id, target_field_id}` | the target field's values of every linked row, in link order | no |
| `rollup` | `{link_field_id, fn, target_field_id?, condition?, decimals?}` | one summary value | no |

### 4.1 Link

- **Pair.** `app_erp_save_field` with `type: 'link'` and `{target_table_id, multiple}` creates
  two `erp_fields` rows in one transaction: the field (in the host table) and the reverse field
  (in the target table, `multiple: true`, named after the host table: `name_fa` = host table
  `name_fa`, `name_en` = host `name_en`; if that name is taken among the target's active fields,
  add " 2", " 3"…). Each has the other's id in `reverse_field_id`. The admin can rename either
  side and set **multiple** on either side later.
- **Target:** any active table of the company except the host itself (C6), any module.
- **Multiple off** = at most one linked row in this field's cell. It is checked on every write
  from either side (a link added from the Customers side to a Record that already has a
  customer is refused, `bad_value` reason `link_single`). Switching multiple off is refused
  while any cell holds 2+ rows (reason `link_single`, with the count); the admin sees how many.
- **Cap:** 1 000 linked rows per **owner-side** cell (reason `too_many_links`); none on the reverse side (C10).
- **Order:** owner side keeps the order rows were picked (drag to reorder in the row panel; the
  grid editor appends). The reverse side is ordered by link time and has **no drag**; a row added
  from the reverse side is appended at the end of that row's owner-side list.
- **Retiring** a link field retires its reverse field too (two `field` log entries); restoring
  restores both. Refused while an **active** lookup or rollup in either table reads through
  either side (reason `in_use`, with the field names, like A4). Edges are kept while retired.
- Creating a pair counts toward the 200-field cap of **both** tables; if either is full the
  pair is refused (`too_many_fields`).
- Both tables' `schema_version` is bumped when a pair is created, retired or restored; those
  writes lock both `erp_tables` rows `for update` in uuid order.

### 4.2 Lookup

- `link_field_id` = an active link field of the same table; `target_field_id` = an active field
  of that link's target table, of an (a) type (C7). Auto-number and the target's primary field
  are allowed.
- Value: an array, one entry per linked row (rows whose target cell is empty are left out).
  Multi list entries stay arrays. Display joins them with "، " (fa) / ", " (en), options as
  coloured chips, people as names, money with its own row's currency symbol.
- Retiring the looked-up field is refused while an active lookup reads it (`in_use`).

### 4.3 Rollup

- `fn` and the result per target type:

| `fn` | Target types | Result |
|---|---|---|
| `count` | none (`target_field_id` absent) | number of linked rows (after the condition) |
| `count_filled` | any (a) type | number of linked rows whose target cell is not empty |
| `sum`, `avg` | number, money | number (`avg` of money: not allowed) |
| `min`, `max` | number, money, date, auto-number | same type as the target (`min`/`max` of money: not allowed) |

- **Money sums** follow D11: never one figure across currencies. The result is a list of
  subtotals `[{c: currency_id, amount}]`, one per currency entry used, plus a **Rial total**
  (sum of each row's Rial value, D10) when the target money field has `show_rial`. The Rial total
  is blank if any summed amount has no usable rate (no entry or no rate), with a "missing rate"
  hint. Amounts whose row has no currency are summed in an "unknown currency" subtotal.
- `decimals` (0–4, default the target's, `avg` default 2) rounds the display of number results.
- **Condition (optional):** only linked rows matching a filter are counted — e.g. "Total of won
  records" = `sum` of Contract value where Stage is any of [Won]. `condition` uses the core filter
  JSON (§7.3 shape and ops), validated against the **target** table's fields, built by the same
  `erp_query_where`. Max 10 conditions. "Is me" is refused in rollup conditions (the result must
  not depend on who looks). A field used in a condition counts as "read" by the rollup
  (retire / type change refused while in use). A condition on a list option that is later retired
  keeps working.
- Retiring the target field is refused while an active rollup reads it (`in_use`).

## 5. Storage

```
erp_links  id uuid PK, company_id, field_id → erp_fields (the "owner" side: the field the admin created),
           from_row → erp_rows (row of the owner side's table), to_row → erp_rows (row of the
           target table), position int, created_at, created_by,
           deleted_at null, deleted_by null
           unique (field_id, from_row, to_row) where deleted_at is null
```

- One edge per (pair, from, to). The reverse field reads `where field_id = <its reverse_field_id>
  and to_row = <row>`; ordering on the reverse side is by `created_at, from_row` (no manual order).
  The owner side is marked in config: `config.owner = true` on the field the admin created.
- Indexes (all `where deleted_at is null`): `(field_id, from_row, position)`, `(field_id, to_row)`,
  `(to_row)`.
- Function-only, RLS on with no policies, no client grants (like every `erp_*` table).
- A trigger is **not** used; every write goes through the functions in §6.

## 6. SQL surface (new and changed)

### 6.1 Writes

| Function | Change |
|---|---|
| `app_erp_save_field` | `link` / `lookup` / `rollup` creation and config edits (§4); `erp_field_config` validates each config. A lookup / rollup may change its link / target / fn / condition later (no stored data, so always allowed). |
| `app_erp_retire_field` | pair retire / restore and the `in_use` rules (§4). Restoring a lookup / rollup whose link or target is retired is refused (`retired`). |
| `app_erp_change_type` | refuses `link` / `lookup` / `rollup` on either side, and a target in use (C5), reason `in_use`. Dry run reports the same. |
| `app_erp_create_row` / `app_erp_save_row` | accept a link field key in `p_cells` with value = array of row ids (full new list, in order; `[]` / `null` = clear) **or** a delta `{added, removed}` (always used from the reverse side, whose cell holds only 50 rows). Lookup / rollup keys are refused (`bad_value`). Link values are never written to `cells`. |
| `app_erp_delete_rows` | also soft-deletes the deleted rows' edges and logs the other side (C4, C9, C11). |

**Link write rules** (inside `save_row` / `create_row`, after the core checks):
1. Every **added** id must be a live (not deleted) row of the target table, and the target
   table / module must not be retired (`retired`); ids already linked may stay or be removed even
   when their table is retired. Single / cap checks (§4.1).
2. **Delta.** The saved list is compared with the row's current edges: rows added, rows removed,
   order changed. Only added / removed rows are "other rows" below; a pure reorder touches the
   host row only.
3. **Locks:** host table `for share` (core) → target table `for share` → the host row **and**
   every other row, all `for update` in **one uuid order** (the host row sorted in with the rest,
   not first). A deadlock that still happens (`40P01`) is re-raised as `erp: conflict` with reason
   `busy`; the client retries once, then shows the conflict note.
   Conflicts: the field being saved conflicts as §7.5 on its own row, both from the host
   side and from the reverse side (a Customers panel saving its "Records" list after someone
   linked a record from the Records side gets `erp: conflict`, because that edit logged an entry
   on (customer, reverse field) with a newer version). The *other* rows never conflict: the save
   applies only its add / remove delta to them, so concurrent edits to different rows merge.
4. **Log:** one `row` entry on the saved row (field = the saved field; owner side: old / new =
   full id arrays; reverse side: `{added, removed}`, C10) plus one `row` entry per other row
   (field = the opposite field, same rule for its shape), each with its row's bumped
   `row_version`. Same `client_op`.

### 6.2 Reads

| Function | Change |
|---|---|
| `app_erp_table(p_table)` | also returns `linked`: for every link / lookup / rollup field, the target table's id + names, its primary field def, and the defs (id, type, names, config) of the target fields that lookups / rollups / conditions read. Sent to anyone who can view the host table (L4). |
| `app_erp_row(p_row)` | callable by **any ERP reader** for a row of any table (L4); adds `table: {id, name_fa, name_en}`, `fields` (that table's active fields) and `can_edit` so the stacked panel can render a table the caller has not loaded. |
| `app_erp_rows` / `app_erp_row` | each row gains `computed: {field_id: value}` for link, lookup and rollup fields; the response's `people` list (names) also covers people shown through lookups. Computed **set-based for the page** (one query per link field over all page rows), not per row in `erp_row_json`. |
| `app_erp_link_options(p_field, p_search, p_offset, p_limit≤50)` | new. Rows of the link's target table for the picker: `{id, p: primary value}`, searched by the primary field, needs ERP access only (C8, L4). Excludes deleted rows; marks rows already linked. |
| `app_erp_row_links(p_ids uuid[])` | new, `stable`, ≤ 500 ids, needs `view` on their table. For each id: `[{field_id, field_name_fa/en, table_id, table_name_fa/en, total, rows: [{id, p}] (first 5), via: [{field_id, name_fa, name_en, type: 'lookup'|'rollup'}]}]` — the link fields **on the other side** that point at it, with active lookups / rollups reading through them. Empty array = no links. |
| `app_erp_row_history` | callable by any ERP reader (L4); link entries come back with the row ids' current primary values (`"(deleted)"` for deleted rows). |

**`computed` shapes:**

| Type | Value |
|---|---|
| link | `{rows: [{id, p}], total}` (reverse side: first 50 rows, C10) — `p` = the linked row's primary cell (raw; client formats by the primary def in `linked`); `auto_no` when the primary is auto-number |
| lookup | `[{row: id, v}]` — `v` in the target cell's own shape (§5.1); money adds `c` (that row's currency id) and `rial` when `show_rial`; person `v` = profile id (names in `people`) |
| rollup | number / date string; money `{subtotals: [{c, amount}], rial: string \| null, missing_rate: bool}` |

Empty = key absent, like cells.

### 6.3 Filters, sort, search, prefs

- Link field filter ops: **is empty**, **is not empty**, **has any of** (row ids, chosen with the
  link picker). No sort on link fields.
- Lookup / rollup: no filter, no sort, not in search (L5); `erp_query_check` refuses them
  (`bad_query`). Grid prefs may hide them; a saved sort / filter naming them is dropped on read.
- Search (§7.3) does not look at linked names this round.

### 6.4 Conversions

The §7.4 "any → text" rule never applies to the new types (C5): `app_erp_change_type` refuses
them before `erp_convert_cell` runs.

## 7. Screens

All in the existing grid and row panel (Blueprint, fa + en, RTL).

- **Field dialog (+ Field / field settings):** types Link, Lookup, Rollup added to the Type
  list after Person (before Auto-number).
  - *Link:* "Links to" — tables grouped by module (host table left out); "Allow several rows";
    a note "Also adds a field «<host table>» to «<target table>»".
  - *Lookup:* "Through" — link fields of this table; "Show" — fields of the linked table (C7
    types only).
  - *Rollup:* "Through"; "Summary" (Count, Count filled, Sum, Average, Min, Max); "Of" — fields
    allowed for that summary; "Only rows where" — the existing filter builder pointed at the
    target table; decimals for number results.
  - In-use refusals show the blocking field names (as A4 does today).
- **Grid cells:**
  - Link: chips with the linked rows' names (overflow "+3"); double-click / Enter opens a
    searchable picker (`app_erp_link_options`), single or multi as configured, Escape rules from
    CLAUDE.md ("Escape in a Sales dialog"). Clicking a chip opens the **linked-row view**.
  - Lookup / rollup: read-only text in the column's muted style with a small "computed" icon in
    the header; money subtotals stacked ("€ 1,200 · $ 300"), Rial total under them when shown.
- **Linked-row view:** clicking a linked row (grid chip or row panel) opens that row's panel
  **on top of** the current one (same side sheet, a **Back** button returns; stack depth up to 5,
  then the oldest is dropped). Editable when the caller has edit on that table, otherwise
  read-only (L4). The panel's header names the table ("Customers · Acme Co.") and has
  **Open table** when the caller's bootstrap lists that table.
- **Delete warning (L7):** **Delete row(s)** first calls `app_erp_row_links(ids)`. With no
  links the existing confirm shows. Otherwise the dialog title is "Delete 2 rows? Other tables
  use them", and the body lists, per deleted row: "«Acme Co.» is linked from Records › Customer:
  R-101, R-102 and 5 more" (first 5 names per table field), plus "Shown in: Records › Customer
  city (lookup), Records › Won total (rollup)". A line explains the links will be removed from
  those rows and the change shows in their History. Confirm button "Delete anyway"
  (`destructive`). More than 20 rows linked in total: the list is cut with "and N more links".
- **Row panel:** link fields as chip lists with **Add** (picker), remove (×) and drag to reorder;
  lookup / rollup fields read-only. History shows link changes as "added X / removed Y" with
  names.
- **Phone:** the same panel stack; link pickers full-screen.
- **Retired / deleted:** a deleted linked row never shows (C4 soft-deletes the edge). A linked row
  in a retired table or module shows greyed, opens read-only, can be removed but not added;
  lookups and rollups through it keep computing. When the host table is retired, its reverse
  field in the active table stays visible and works the same way.

## 8. Not in (b)

Sort / filter / search on lookup or rollup; lookups of lookups / rollups / links; self links;
formulas ((c)); linking from forms ((g)); per-column hiding (D4 still holds); materialised
computed values; bulk link import ((d) import / export); notifications.

## 9. Before (h): Sales private data

L4 / C8 expose values across tables to anyone who can view the host table. On test data that is
fine (core D4). Before (h) moves real Sales data, the owner must settle how this meets two
current rules (CLAUDE.md): Sales prices / guarantees only for `sales_prices` / `sales_bonds`
holders, and customer private fields only for `sales_customers` holders. Likely answer: per-field
hiding, which also covers lookups and rollups of those fields.

## 10. Testing

- `tests/sql/erp-links.sql` (on a clone of the branch DB): pair creation in two modules and the
  reverse name collision; single vs multiple from both sides (incl. switching multiple off with
  2+ rows); cap; edges and History entries on both sides with bumped versions; host-side
  conflict; delete row removes edges and logs both sides; retire / restore pair and every
  `in_use` refusal (link, looked-up field, rollup target, condition field); type change refusals;
  lookup values per (a) type incl. money currency and person; rollup every fn incl. money
  subtotals, Rial total and missing rate, condition; L4 (an ERP user with no access row for Customers gets names, lookups, rollups, `linked` defs,
  `app_erp_row` on a Customers row with `can_edit = false`, and `app_erp_link_options`; a save on
  Customers is still refused); a Customers-only editor adds a Record from the reverse side (C9);
  reverse cap absent, `{added, removed}` log shape, first-50 + total (C10); soft-deleted edges
  (C11); `app_erp_row_links` per L7 (link fields, totals, first 5, lookups / rollups via);
  retired target table refuses new links; View as
  read-only; filter ops on link fields; lookup / rollup refused in sort / filter.
- Unit (Vitest): `lib/erp` link cell codec, rollup display (money subtotals, missing rate),
  lookup display per type, panel stack (push / back / depth cap).
- e2e `tests/e2e/erp-links.spec.ts` on the branch stack: admin adds a link Records → Customers,
  a lookup (city) and a rollup (count + sum with a condition); a user with Records edit but no
  Customers access picks a customer, sees the lookup / rollup, opens the customer read-only; deleting that customer shows the L7 warning naming the record.

## 11. Docs and touch list

- New migration(s) `supabase/migrations/2026120x…_erp_links*.sql` (type CHECK re-created; never
  edit the (a) migrations); `supabase/schema.sql` patched by the diff method (CLAUDE.md).
- SQL: `erp_fields_type_check`, `erp_links`, `erp_field_config`, `erp_cell` (refuses the three
  as plain cells), `app_erp_save_field`, `app_erp_retire_field`, `app_erp_change_type`,
  `app_erp_create_row`, `app_erp_save_row`, `app_erp_delete_rows`, `app_erp_table`, `app_erp_rows`,
  `app_erp_row`, `app_erp_row_history`, `erp_query_check` / `erp_query_where`, new
  `app_erp_link_options` and `app_erp_row_links`; `DeleteRowsDialog` gains the link warning.
- TS: `lib/erp/types.ts`, `cellInput.ts`, `format.ts`, `fieldForm.ts`, `history.ts`, `query.ts`;
  `lib/actions/erp`; grid `CellView`, `CellEditor` (+ link picker editor), `FilterMenu`,
  `SortMenu`, `HideMenu`; `build/FieldDialog`, `RetiredFields`, `ChangeTypeDialog`; row panel
  (`RowPanel` stack, `RowFields`, `RowHistory`); `messages/{fa,en}.json` (`erp` namespace).
- No permission catalog change (no new key). `docs/DATA_MODEL.md`, `docs/REQUIREMENTS.md` FR-102,
  `docs/TASKS.md`, `docs/AGENT-LOG.md`, CLAUDE.md gotchas as found.
- Demo seed: Records → Customers link, a lookup and a rollup in `scripts/seed-erp-demo.mjs`.

## 12. Left to the builder

Exact SQL of the set-based computing; index fine-tuning; picker page size; icons; how the
panel stack is held in React state; chip overflow count by width. Anything that changes what a
user sees goes back to the owner.
