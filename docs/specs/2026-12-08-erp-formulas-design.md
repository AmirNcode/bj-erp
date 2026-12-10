# ERP tables engine — (c) Formulas (FR-102 c)

**Status:** approved by the owner 2026-12-08 · **Date:** 2026-12-08 · **Branch:** `feat/tables-engine`
(worktree `../bj-tables`) · **Builds on:** `2026-12-01-erp-tables-core-design.md` ("core spec") and
`2026-12-07-erp-links-design.md` ("links spec"; its C-numbers are cited as links C3 etc.).

## 1. Why

BJ's sales team works out two things by hand today:

- **Line totals** of a bid: quantity × unit price per item, then the record's total.
- **Deadline days**: how many days are left until a bid's deadline (or how late it is).

A **Formula** field computes a value from other fields of the same row, so nobody types it and it
is never stale. Line totals feed a rollup (links §4.3) so the Sales record shows the bid's total.

The whiteboard workflow (2026-12-08) also needs, later and **not in this spec**: an **Items** field
(many items inside one Sales record, admin-made item template; §9), a status automation
(Inquiry "Bid" → new Sales row), and **Specs** templates per product kind. Formulas are designed so
the same formula works inside an Items template later.

## 2. Owner decisions (chat, 2026-12-08)

| # | Topic | Decision |
|---|---|---|
| O1 | Uses | **Line totals** and **deadline days** only. No margins, no cost (prices are set in the Sales table by sales / finance; Catalog holds product details only). |
| O2 | Approach | **A small formula language** the admin types, e.g. `{Qty} * {Unit price}`, `DAYS({Deadline})` (not menu presets, not a full spreadsheet language). |
| O3 | Days | `DAYS` = calendar days; `WORKDAYS` = working days from BJ's weekend + holidays. |
| O4 | Agent calls | Owner: "go ahead with your calls" — the calls in §3 marked (O4). |
| O5 | Order after (c) | Items field → automation (status → create linked row) → Specs templates → (d) views … |

## 3. Agent calls

| # | Topic | Call |
|---|---|---|
| F1 | Where it runs | Formulas are **computed on read** in SQL, like lookups / rollups (links C3): never stored, always live (deadline days change daily with no edit), read functions stay `stable` (View as safe). (O4) |
| F2 | Sort / filter / search | **None** on formula fields this round (links L5 parity). Comes with (d) views, when stored values are decided. (O4) |
| F3 | Money | `number × money` stays **in that row's currency**. Adding / subtracting money fields is allowed only when they use the **same currency field**; anything else is refused when the formula is saved. (O4) |
| F4 | Overdue | Days are **negative** once the date has passed (−3 = three days late). An empty date gives an empty value. (O4) |
| F5 | Inputs | A formula reads fields of **its own row**: number, money, date, auto-number, and **other formulas**. Not text, lists, person, checkbox, currency, link, lookup or rollup (not needed for O1; lookups / rollups as inputs are a later step). |
| F6 | Outputs | Rollups may summarise a formula; lookups may show a formula. This is how a record's total reaches Sales. |
| F7 | Empty / bad values | Any empty input → empty result (no "empty = 0"). Division by zero → empty. A result with \|value\| ≥ 10^15 → empty. Never an error on read. |
| F8 | Language words | Function names are English and case-insensitive (`days` = `DAYS`). `×` and `÷` are accepted as `*` and `/`; Persian / Arabic digits and `٫` are accepted in numbers; `،` is accepted as the argument comma. Inside `{…}`, a `}` or `{` in a field name is written `\}` / `\{` (the text rebuild escapes them). |
| F9 | Storage of the formula | The app parses the text; SQL **re-validates** the parsed tree and stores it with **field ids**, so renaming a field never breaks a formula. The editor shows the text rebuilt with today's names. |
| F10 | Type changes | No type change to or from `formula`. A field read by an active formula **cannot change type or be retired** while that formula is active (`in_use`, like links C5). |
| F11 | Edits with dependents | A formula edit that changes its `kind` or `currency_field_id` is refused (`in_use`, names the dependents) while an active formula, rollup or lookup reads it; edits that keep both are allowed. A money field's `currency_field_id` cannot change while an active formula reads that money field (`in_use`). No dependent is ever re-derived silently. (spec check) |
| F12 | Rounding | Results are **rounded in SQL**, so what people see is what rollups add: money → the row's currency entry decimals (no entry → the formula's `decimals`, default 0, as core A4); number → the formula's `decimals`. A Bid total = the sum of the line totals as shown (invoice rule). (spec check) |
| F13 | Hiding later | `reads` (§5) is kept per formula so per-field price hiding before (h) can hide a formula whose inputs are hidden; nothing hidden this round (links L4). (spec check) |

## 4. The language

### 4.1 Grammar

```
expr    := term (('+' | '-') term)*
term    := unary (('*' | '/') unary)*
unary   := '-' unary | primary
primary := number | fieldref | call | '(' expr ')'
fieldref:= '{' field name '}'          -- name fa or en of an active field of this table
call    := NAME '(' [expr (',' expr)*] ')'
number  := digits ['.' digits]
```

Field names are matched like the rest of the engine (trimmed, case-insensitive, `private.erp_name_key`
rules); a name that matches two fields is an error that names both. Max 500 characters of text,
max 100 nodes, max depth 20.

### 4.2 Value kinds

Every node has a kind: **number**, **money(c)** (`c` = the money's currency field id), **date**.

| Expression | Result | Notes |
|---|---|---|
| number ± × ÷ number | number | |
| money(c) ± money(c) | money(c) | same currency field only, else refused (F3) |
| money(c) × number, number × money(c), money(c) ÷ number | money(c) | |
| money ÷ money, money × money, money ± number | refused | |
| date − date | number | days between |
| date ± number | date | adds days |
| anything else with a date (date + date, date × …) | refused | |
| `-x` | same kind as x | not on a date |

### 4.3 Functions

| Function | Result | Meaning |
|---|---|---|
| `TODAY()` | date | today in Tehran (`now() at time zone 'Asia/Tehran'`) |
| `DAYS(d)` | number | `d − TODAY()` in calendar days (F4) |
| `WORKDAYS(d)` | number | working days from tomorrow up to `d` (both ends counted: `d` itself counts if it is a working day); if `d` is before today, minus the working days from `d` up to yesterday; `d` = today → 0. Working day = `private.is_working_day(company, day)` (company weekend + holidays). Range limited to ±3 660 days, else empty. |
| `ROUND(x, n)` | kind of x | `n` = a whole number literal 0–4; money / number only |
| `ABS(x)` | kind of x | money / number only |
| `MIN(a, b, …)`, `MAX(a, b, …)` | common kind | 2–10 args of one kind (money: same currency field); empty args are skipped; all empty → empty |

Unknown function, wrong number of arguments or wrong kinds → refused at save, with the function's
name in the message.

### 4.4 Results shown

- **number**: the formula's `decimals` (0–4, default 0), rounded in SQL (F12).
- **money(c)**: decimals and symbol of the row's currency entry, Rial value when the formula's
  `show_rial` is on — exactly like a money field (core D9–D11, A4); the amount is rounded in SQL (F12).
- **date**: a date like any date field (Jalali in the UI).

## 5. Storage

`erp_fields.type` gains `formula` (the `erp_fields_type_check` constraint is re-created in its own
migration step). `config`:

```
{ "ast": <node>,                    -- validated tree, field refs by id
  "kind": "number" | "money" | "date",
  "currency_field_id": uuid,        -- only when kind = money (derived from the tree)
  "reads": [field ids],             -- every field the tree reads, direct only (derived)
  "decimals": 0..4,                 -- number kind; money kind: used only when the row has no currency entry
  "show_rial": bool }               -- money kind only
```

Node shapes: `{"n": "12.5"}` (number literal as a string), `{"f": "<field id>"}`,
`{"op": "+"|"-"|"*"|"/", "a": node, "b": node}`, `{"neg": node}`,
`{"fn": "DAYS"|…, "args": [node, …]}`. `kind`, `currency_field_id` and `reads` are computed by SQL
from the tree on save; values the client sends for them are ignored.

Nothing is written to `erp_rows.cells` for a formula field; a formula key in `p_cells` of a row
save / create / form submit is refused (`bad_value`), as for lookups.

Cycles: a formula may read another formula; saving a formula that would read itself through any
chain is refused (`cycle`). Chain depth (formula → formula → …) max 5.

## 6. SQL surface (new and changed)

### 6.1 Compiling

`private.erp_formula_sql(p_field uuid, p_alias text) returns text` — turns a formula's tree into
one SQL expression over the row alias (`r.cells`, `r.auto_no`), inlining other formulas it reads.
Every field id is quoted with `%L`; no user text ever reaches the SQL. Number nodes are cast from
the stored string after a regex check at save. Division uses `nullif(b, 0)`; the outer expression
returns `null` past 10^15 (F7). `TODAY()` is `(now() at time zone 'Asia/Tehran')::date`.
`WORKDAYS` calls a new `private.erp_workdays(p_company uuid, p_to date) returns int` (`stable`).

Money results compile to the amount only; the currency comes from the row's currency field cell
(`r.cells -> currency_field_id`), so display and Rial follow core D10 / A4.

### 6.2 Writes

| Function | Change |
|---|---|
| `app_erp_save_field` | type `formula`: `erp_field_config('formula', …)` validates the tree (node shapes, field ids active in this table and of an allowed type F5, kinds §4.2, function args §4.3, limits §4.1), derives `kind` / `currency_field_id` / `reads`, checks cycles. Config edits (new formula text) are always allowed (no stored data). Refuses kind / currency changes with dependents (F11). Logged in `erp_changes` like any field edit (`erp_field_json`, tree with ids); history rebuilds the text with today's names when read. |
| `app_erp_retire_field` | refuses to retire a field in the `reads` of an active formula (`in_use`, names the formulas); restoring a formula whose read field is retired → `retired`. Retiring a formula read by an active formula / rollup / lookup → `in_use`. |
| money field config edit | `currency_field_id` change refused while an active formula reads the field (F11). |
| `app_erp_change_type` | refuses `formula` on either side and any field in an active formula's `reads` (`in_use`); dry run reports the same. |
| currency field retire | already refused while a money field points at it (core A4); also refused while a money formula's `currency_field_id` points at it. |
| `app_erp_create_row` / `app_erp_save_row` / `app_erp_submit_form` | formula keys refused (`bad_value`). |

Errors use the existing `erp:` reasons (`bad_config` with a `detail` key for the message:
`unknown_field`, `ambiguous_field`, `bad_kind`, `currency_mismatch`, `unknown_function`,
`bad_args`, `too_long`, `cycle`).

### 6.3 Reads

| Function | Change |
|---|---|
| `private.erp_computed` | also loops formula fields: one set-based query per formula over the page rows (`select r.id, <compiled> from erp_rows r where r.id = any($1)`), into `computed[field_id]`. Money adds `c` (row's currency id) and `rial` when `show_rial`, same shape as a money lookup item (links §6.2, minus `row`). |
| rollup | a rollup's target may be a formula (F6): the aggregate runs over the compiled expression instead of `r.cells -> id`. Money-kind formulas sum per currency entry like money fields (core D11). `fn` allowed per kind as for number / money / date targets. |
| lookup | target may be a formula; items carry the computed value, money with `c` / `rial`. |
| `app_erp_table` | formula fields come with `config` plus a `text` key: the formula rebuilt with today's names in the caller's locale (fa names, en when the UI is English and the field has one). `linked` gains the defs of formulas that remote lookups / rollups read **and the whole chain** they read (formulas up to depth 5 plus their input fields), so the browser can rebuild text and preview. |
| `erp_query_check` | refuses formula fields in sort / filter (`bad_query`), F2; saved prefs naming them are dropped on read. |

All reads stay `stable`; `erp_workdays` and `erp_formula_sql` are `stable`.

## 7. Screens

- **Field dialog:** type **Formula** in the Type list. Fields: a monospace text box for the formula
  with field-name suggestions after `{` (fields this formula may read, fa + en names), a short help
  line listing the functions, a **live check** (parsed in the browser with `lib/erp/formula.ts`,
  same rules as SQL, message under the box) and a **result preview** for the first rows of the
  current page (computed in the browser from the rows already loaded; marked "preview"; `TODAY` / `DAYS` use the browser's Tehran date). A formula using `WORKDAYS` shows "computed after save" instead (the browser has no holiday calendar). Number
  results: Decimals. Money results: "Show Rial value". Save sends the parsed tree.
- **Grid / phone list / row panel:** read-only, in the computed style of lookups / rollups (muted,
  small "computed" icon in the header, links §7). Negative days show with a minus sign in the
  locale's digits. Formula columns have no sort / filter entries.
- **Forms:** formula fields can be added only as **read-only** items (like lookups,
  `READ_ONLY` in `lib/erp/forms.ts`); the form shows the value after save.
- **Column menu:** "Change type" absent for formulas and for fields an active formula reads (tooltip
  names the formulas).
- **History (row):** nothing (no stored value). Field changes show in the table's schema history
  only as other field edits do.
- Copy in `erp` namespace, fa + en.

## 8. Testing

- `lib/erp/formula.ts` unit tests: parser (precedence, unary minus, ×/÷, Persian digits, `{}` names
  in fa / en, `\}` escapes, `،` comma, case-insensitive functions, errors with positions), kinds table §4.2 row by row,
  function arg rules, limits; a **shared fixture** of formulas + expected kinds / errors asserted
  both in Vitest and in `tests/sql/erp-formulas.sql` (TS and SQL must agree).
- `tests/sql/erp-formulas.sql`: save / validate each refusal reason; computed values for every
  operator and function incl. empty inputs, ÷0, 10^15 cap, money in two currencies on two rows,
  Rial value; `DAYS` / `WORKDAYS` around a weekend + a holiday, past / today / future; formula of a
  formula; cycle refused; rollup sum of a money formula across currencies; lookup of a formula;
  `in_use` on retire / change type / kind-changing edit / money currency change (F11); rounding of money and number results before a rollup sums them (F12); row save with a formula key refused; View as (read-only) read.
  Added to the `tests/sql/sales-history.sql`-style function lists if the ERP test lists them.
- e2e (`tests/e2e/erp-formulas.spec.ts` against `:3502`): build an Items-like table (Qty, Unit price
  money, Line total = `{Qty} * {Unit price}`), a rollup on Records summing it, a `DAYS({Deadline})`
  column; check values in the grid and after a row edit.
- Demo seed: on the branch stack, a "Sales items" table linked to Records with the Line total
  formula, a "Bid total" rollup on Records, and "Days left" on Records.

## 9. Not in (c)

Sort / filter / search on formulas; formulas reading lookups / rollups / text / lists / person;
text results, `IF`, comparisons; margins and cost (O1); stored formula values; formula fields inside
an **Items** field (next sub-project: an Items field = many items per record from an admin template —
stored as hidden rows so links, lookups, history and formulas work unchanged; its formulas reuse
this compiler); automations; Specs templates.

## 10. Docs and touch list

`supabase/migrations/2026120814xxxx_erp_formulas_*.sql` (type check in its own step; compiler +
config; reads); `supabase/schema.sql` patched from `pg_dump -s -O` diffs; `lib/erp/formula.ts`
(parser, kinds, text rebuild), `lib/erp/types.ts`, `lib/erp/{format,query,links,forms,cellInput,fieldForm}.ts`
(`formula` beside `lookup` / `rollup`); `build/FieldDialog.tsx` + new `build/FormulaConfig.tsx`;
`build/RollupConfig.tsx` / `LookupConfig.tsx` (formula targets); grid / row views; `messages/{fa,en}.json`;
seed script; docs REQUIREMENTS (FR-102 c), DATA_MODEL, CHANGELOG, TASKS, CLAUDE.md gotchas as found.

## 11. Left to the builder

Exact migration split; how the browser preview reuses the grid's loaded rows; the suggestion list
UI; error message wording (fa + en) within the `detail` codes of §6.2.
