# ERP tables engine — (c) Formulas (FR-102 c) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A new field type **Formula** computes a number, money or date from other fields of the same row (`{Qty} * {Unit price}`, `DAYS({Deadline})`, `WORKDAYS(…)`), live on every read; rollups can sum it and lookups can show it.

**Architecture:** The browser parses the formula text into a tree (`lib/erp/formula.ts`); SQL re-validates the tree, derives `kind` / `currency_field_id` / `reads`, and stores it in `erp_fields.config` with field **ids**. On read, `private.erp_formula_sql` compiles the tree into one SQL expression over `r.cells` / `r.auto_no` (inlining formulas it reads), and `private.erp_computed` evaluates it set-based for the page; rollups / lookups whose target is a formula aggregate the same expression. Nothing is stored in `cells`.

**Tech Stack:** as the core / links / forms plans (Next.js 16, TS, next-intl fa/en RTL, self-hosted Supabase Postgres 15 + PostgREST, Vitest, psql SQL tests, Playwright).

**Spec:** `docs/specs/2026-12-08-erp-formulas-design.md` (O1–O5, F1–F13). Core spec `2026-12-01-erp-tables-core-design.md` and links spec `2026-12-07-erp-links-design.md` hold for everything not named here.

**Order:** Task 0 (lead) → Task 1 → Task 2 (SQL, sequential) ‖ Task 3 (TS parser, may run beside Tasks 1–2: no shared files) → Task 4 (UI, needs 0 + 3) → Task 5 (seed + e2e, needs all) → Task 6 (lead). After each SQL task the lead applies its migration to db `erp` (`/Users/amir/Workspace/bj/.bj-deploy/erp-tables/stack.sh migrate <label>`), patches `supabase/schema.sql` from `pg_dump -s -O` diffs before / after (CLAUDE.md "Patching schema.sql on the ERP branch"), commits migration + `schema.sql` together. Before Task 5 the lead rebuilds `:3502` (`stack.sh build`, app container stopped first, `docker builder prune -f` after).

## Plan-level calls (spec gaps, lead)

- **Error shape:** `private.erp_invalid` has no `detail` slot, so spec §6.2's "`bad_config` + `detail`" becomes **one new `ErpReason` `bad_formula`** with `names = [<code>, …args]`, codes exactly: `unknown_field`, `bad_kind`, `currency_mismatch`, `unknown_function`, `bad_args`, `too_long`, `cycle`, `bad_node` (malformed tree). `field_id` = the formula field when it exists. `ambiguous_field` is a parser-only code (TS; SQL only ever sees ids). Dependent-edit refusals (F11) and read-field refusals (F10) use the existing `in_use` with `names` from `private.erp_field_users`.
- **Formula text** is rebuilt **in the browser** (`formulaText`, Task 3) from the tree + the field defs the page already has (`fields` + `linked`), not as a `text` key from SQL (spec §6.3): same result, no name-escaping code in SQL. History shows field-config entries as today (no formula text in History this round).

## Global Constraints

**Every Global Constraint of `docs/plans/2026-12-01-erp-tables-core.md`, `docs/plans/2026-12-07-erp-links.md` and `docs/plans/2026-12-07-erp-forms.md` applies unchanged** (worktree `/Users/amir/Workspace/bj-tables`, branch `feat/tables-engine`, never push / PR / touch `main`, db `postgres` or Liara; files only the lead edits: `messages/fa.json`, `messages/en.json`, `lib/erp/types.ts`, `lib/supabase/types.ts`, `supabase/schema.sql`; SQL function rules `security definer`, `set search_path to ''`, new `private.erp_*` `revoke all … from public, anon, authenticated`; reads `stable`, never lock; error shapes; View as hides write controls; lock orders). Additions:

- **Before starting:** `git status` clean in the worktree.
- **Migrations** (forward-only; a redefined function is copied in full from its **latest** definition in `supabase/schema.sql` and keeps every behaviour): `supabase/migrations/20261208140000_erp_formula_type.sql` (Task 1: only the `erp_fields_type_check` re-create adding `'formula'`), `20261208140001_erp_formulas_schema.sql` (Task 1), `20261208140002_erp_formulas_reads.sql` (Task 2).
- **Dry runs** (never on db `postgres` or `erp`): `scripts/local-stack.sh clone erpcN`, apply every ERP migration in order (`20261201100000…05`, `20261207120000…04`, `20261207130000…02`, `20261208120000`, then the (c) ones up to yours) with `scripts/local-stack.sh psql x_erpcN < <file>`, then `scripts/local-stack.sh sqltest x_erpcN tests/sql/erp-*.sql`, then `scripts/local-stack.sh drop erpcN`. **Every** existing `erp-*.sql` must still pass. Changed migration after a failed run → drop and re-clone.
- **SQL test files** `tests/sql/erp-formulas-schema.sql` (Task 1), `tests/sql/erp-formulas-reads.sql` (Task 2): header + helpers copied from `tests/sql/erp-links-rows.sql`; own fixture company, `999…` codes, `rollback;` at the end, one statement per assertion, View as (`set local transaction_read_only = on;`) checks last. Fixture through `app_erp_*` as the admin: module M1, table **Items** (primary text "Name", number "Qty" (decimals 0), currency "Cur", money "Unit price" (currency field Cur, `show_rial` true), money "Fee" (same Cur), currency "Cur2", money "Other price" (currency field Cur2), date "Deadline", text "Note", auto-number "No"); table **Records** (primary text "Name") with link Records."Items" → Items (`multiple` true). Currencies: EUR (decimals 2, rate 600000), IRR (decimals 0, rate 1). Company weekend + one `holidays` row inside the test window (insert as the admin, `pg_temp.login('admin')` first). Tests that depend on today pin it with an explicit date argument where the function takes one (`private.erp_workdays(company, from, to)`), never on wall-clock.
- **Formula config shape** (exact keys; SQL derives the last three, ignoring client values): `{ ast, decimals (0–4, default 0), show_rial (bool, default false), kind: 'number'|'money'|'date', currency_field_id?: uuid (money only), reads: uuid[] (direct, distinct, in first-use order) }`.
- **Tree nodes** (exact JSON): `{"n":"12.5"}` (string matching `^[0-9]+(\.[0-9]+)?$`, ≤ 20 chars) · `{"f":"<uuid>"}` · `{"op":"+"|"-"|"*"|"/","a":<node>,"b":<node>}` · `{"neg":<node>}` · `{"fn":"TODAY"|"DAYS"|"WORKDAYS"|"ROUND"|"ABS"|"MIN"|"MAX","args":[<node>…]}` (fn upper-case in the tree). Limits: ≤ 100 nodes, depth ≤ 20, formula-of-formula chain ≤ 5. Unknown keys or shapes → `bad_formula` `bad_node`.
- **Readable input types** (F5): `number`, `money`, `date`, `auto_number`, `formula`. `auto_number` and `number` are kind number; `money` is money(its `currency_field_id`); `date` is date; `formula` is its stored `kind` (+ `currency_field_id`).
- **Kinds + functions:** exactly spec §4.2 / §4.3 (ROUND `n` literal 0–4). Rounding (F12): every money result → `round(x, <row currency entry decimals>, else config.decimals>)`; every number result → `round(x, config.decimals)`; applied once, on the formula's own outer value (inner formulas are inlined with **their** rounding applied, as they display). Empty in → empty out; `nullif(b,0)` on division; outer `|x| ≥ 10^15` → null (F7).
- **Today:** `(now() at time zone 'Asia/Tehran')::date` in SQL; `DAYS(d) = d − today`. `WORKDAYS(d)` = `private.erp_workdays(company, today, d)`.
- **Copy:** every new string fa + en in the `erp` namespace, keys exactly as in Task 4's Copy block (lead writes them in Task 0). Errors through the existing `erpErrorText` (`lib/erp/fieldForm.ts`).
- **Test commands:** unit `npm run test:unit -- <file>`; types `npx tsc --noEmit`; lint `npm run lint`.

## Review Focus

1. A formula edit that changes `kind` or currency while a rollup / lookup / formula reads it is refused, and so is a money field currency change while a formula reads that money field — no silent breakage (F11). Test: Task 1 `kind_change_with_dependent`, `money_currency_change_refused`.
2. The Bid total (rollup sum of a money formula) equals the sum of the line totals as displayed, per currency, with Rial only when every row has a rate (F12, core D11). Test: Task 2 `rollup_sum_rounded_lines`, `rollup_money_formula_two_currencies`.
3. No user text reaches SQL: a field id or number literal that tries to inject (`{"n":"1);drop…"}`, a non-uuid `f`) is refused at save, and compiled SQL quotes every id. Test: Task 1 `bad_node_injection`.
4. `WORKDAYS` counts correctly across a weekend + a holiday in both directions and is 0 for today; `DAYS` negative when overdue; empty date → empty. Test: Task 2 `workdays_window`, `days_signs`.
5. Grid writes, form submits and History never treat a formula as a stored cell (key refused, nothing in `cells`); sort / filter on a formula refused. Test: Task 1 `formula_key_refused`; Task 2 `query_refuses_formula`.

---

### Task 0: Shared files (lead)

- [ ] **`lib/erp/types.ts`:** `FieldType` add `'formula'`; `ErpReason` add `'bad_formula'`; add:

```ts
export type FormulaNode =
  | { n: string } | { f: string } | { op: '+' | '-' | '*' | '/'; a: FormulaNode; b: FormulaNode }
  | { neg: FormulaNode } | { fn: FormulaFn; args: FormulaNode[] };
export type FormulaFn = 'TODAY' | 'DAYS' | 'WORKDAYS' | 'ROUND' | 'ABS' | 'MIN' | 'MAX';
export type FormulaKind = 'number' | 'money' | 'date';
// FieldConfig: add `ast?: FormulaNode; kind?: FormulaKind; reads?: string[];` (decimals / show_rial / currency_field_id already exist)
/** computed[formulaFieldId]: number kind → number; date → 'YYYY-MM-DD'; money → { v, c, rial? }. */
export type FormulaMoney = { v: number; c: string | null; rial?: string };
// ComputedValue: add `| FormulaMoney` if not already covered by its union
```

- [ ] **`lib/supabase/types.ts`:** no new functions (only redefined ones).
- [ ] **`messages/{fa,en}.json`:** every key of Task 4's Copy block. `tests/unit/messages-parity.test.ts` green.
- [ ] **`tests/fixtures/erp-formula-cases.json`** — the shared fixture (spec §8): ~25 cases `{ "name", "ast", "expect": { "kind", "currency": "Unit price"|"Other price"|null } | { "error": "<code>" } }` over the Task 1 fixture's field **names** (both test sides map names → ids). Must include: `Qty*Unit price` → money(Cur); `Unit price+Fee` → money; `Unit price+Other price` → `currency_mismatch`; `Unit price*Fee` → `bad_kind`; `Unit price+1` → `bad_kind`; `Deadline-TODAY()` → number; `Deadline+3` → date; `Deadline+Deadline` → `bad_kind`; `-Deadline` → `bad_kind`; `DAYS(Deadline)` / `WORKDAYS(Deadline)` → number; `DAYS(Qty)` → `bad_args`; `ROUND(Unit price,2)` → money; `ROUND(Qty,5)` → `bad_args`; `ROUND(Qty,Qty)` → `bad_args`; `MIN(Qty,2,No)` → number; `MAX(Unit price,Other price)` → `currency_mismatch`; `MIN(Qty)` → `bad_args`; `FOO(1)` → `unknown_function`; `Note*2` → `bad_kind` (text not readable — F5); 101-node tree → `too_long`; depth 21 → `too_long`.
- [ ] `npx tsc --noEmit` (fix exhaustive switches it reports by treating `formula` like `rollup` where a value is needed) + `npm run test:unit` → commit `chore(erp): types, copy and fixture for formulas`.

---

### Task 1: Formula field — save, validate, protect (SQL)

**Files:** Create `supabase/migrations/20261208140000_erp_formula_type.sql`, `supabase/migrations/20261208140001_erp_formulas_schema.sql`, `tests/sql/erp-formulas-schema.sql`.

**Interfaces — Produces:**
- `private.erp_formula_check(p_table uuid, p_self uuid, p_ast jsonb) returns jsonb` → `{kind, currency_field_id|null, reads}`; raises `bad_formula` codes / `cycle` (p_self null on create).
- `private.erp_formula_sql(p_field uuid, p_alias text) returns text` (stable) — the rounded outer expression (Global Constraints), `null`-safe; recursion through read formulas with their own rounding.
- `private.erp_workdays(p_company uuid, p_from date, p_to date) returns int` (stable) — `p_to > p_from`: count of `private.is_working_day` days in `(p_from, p_to]`; `p_to < p_from`: minus the count in `[p_to, p_from)`; equal → 0; `|p_to − p_from| > 3660` → null.
- `private.erp_field_users(p_ids uuid[])` redefined: also lists active formulas whose `config.reads` contains an id.

- [ ] **Step 1: Write failing tests** in `tests/sql/erp-formulas-schema.sql` (one `expect`/`try` each): `fixture_cases` (every case of `tests/fixtures/erp-formula-cases.json`, inlined as a `values` list with names mapped to the fixture ids, gives the expected `kind` / currency field or `bad_formula` code); `save_derives` (client `kind`/`reads` ignored, derived ones stored, `reads` = direct ids in order); `formula_reads_formula` (chain ok, kind inherited); `cycle` (A reads B, edit B to read A → `cycle`); `chain_depth_6` → `too_long`; `bad_node_injection` (`{"n":"1);select 1"}`, `{"f":"not-a-uuid"}`, extra key) → `bad_node`; `other_table_field` / `retired_field` → `unknown_field`; `decimals_5` → `bad_value`; `retire_read_field` → `in_use` naming the formula; `restore_formula_read_retired` → `retired`; `change_type_read_field` / `change_type_to_formula` / `from_formula` → `in_use` / `type_unsupported` (match the reason `app_erp_change_type` already gives for lookup/rollup); `kind_change_with_dependent` (rollup sums formula; edit formula to a date kind → `in_use`; same-kind edit ok); `currency_change_with_dependent`; `money_currency_change_refused` (money field read by a formula, change its `currency_field_id` → `in_use`); `retire_currency_used_by_formula` → existing currency-in-use refusal; `formula_key_refused` (create row, save row, form submit with a formula key → `bad_value`); `logged` (one `erp_changes` field entry per save with the tree in `new`); `workdays_*` (`erp_workdays` across weekend + holiday both ways, equal → 0, > 3660 → null); `compiled_quotes` (`erp_formula_sql` output contains each read id only inside `'…'` literals); View as: `app_erp_save_field` → `25006`.
- [ ] **Step 2:** dry run (Global Constraints) → the new file FAILS (function missing).
- [ ] **Step 3: Implement.** `20261208140000`: drop + re-add `erp_fields_type_check` with `'formula'`. `20261208140001`: the three new functions above; `erp_field_config` branch `p_type = 'formula'` (validates `decimals` 0–4, `show_rial` bool, calls `erp_formula_check`, returns the config shape; on edit of an existing formula with active dependents (`erp_field_users(array[p_self])` non-empty) refuses a changed `kind` or `currency_field_id` → `in_use`); `money` branch refuses a `currency_field_id` change while an active formula's `reads` holds `p_self`; `app_erp_retire_field` / `app_erp_change_type` / currency retire / row create-save + form submit refusals per spec §6.2 (formula handled wherever `'lookup','rollup'` already are). Cycle check walks `reads` of formula fields (stop at depth 5).
- [ ] **Step 4:** dry run → `erp-formulas-schema.sql` and every other `erp-*.sql` PASS.
- [ ] **Step 5:** commit `feat(erp): formula field save, validation and protection (SQL)` (migration + test; lead adds `schema.sql`).

---

### Task 2: Formula values on read (SQL)

**Files:** Create `supabase/migrations/20261208140002_erp_formulas_reads.sql`, `tests/sql/erp-formulas-reads.sql`.

**Interfaces — Consumes:** Task 1's `erp_formula_sql`, `erp_workdays`. **Produces:** `computed[field_id]` per row for formula fields: number kind → JSON number (`trim_scale`d); date → `"YYYY-MM-DD"`; money → `{"v": number, "c": "<currency id>"|null}` plus `"rial": "<text>"` when `show_rial` and a rate exists. Rollup / lookup over a formula target return the links-spec shapes (lookup item `v` as above for its kind; money rollup `{subtotals, rial, missing_rate}`).

- [ ] **Step 1: Write failing tests** in `tests/sql/erp-formulas-reads.sql`: `line_total` (Qty 3 × Unit price 33.335 EUR → `{"v":100.01,"c":EUR}` and `rial` = 100.01×600000); `empty_input` (Qty empty → key absent); `div_zero` (`Qty/0` → absent); `cap_1e15` → absent; `number_decimals` (`Qty/3`, decimals 2 → 0.33 for Qty 1); `days_signs` (`DAYS(Deadline)` with deadlines yesterday / today / tomorrow computed from SQL's Tehran today → −1 / 0 / 1; empty → absent); `workdays_window` (`WORKDAYS(Deadline)` over the fixture weekend + holiday matches `erp_workdays`); `date_plus` (`Deadline+3` → date string); `formula_of_formula` (uses inner rounding); `rollup_sum_rounded_lines` (Records rollup `sum` of Line total over 3 items of 33.335×1 EUR → 100.02, not 100.005); `rollup_money_formula_two_currencies` (subtotals per currency, Rial only when all rows have a rate, `missing_rate` otherwise); `rollup_min_date_formula`; `lookup_formula` (Records lookup of Line total: items `{row, v, c, rial}`); `linked_defs_chain` (`app_erp_table(Records)` `linked` holds Line total **and** the formula / fields it reads); `query_refuses_formula` (sort / filter on a formula → `bad_query`; saved prefs naming it dropped on read); `rows_and_row` (`app_erp_rows` and `app_erp_row` both carry the values); `view_as_read` (all of the above under `transaction_read_only`).
- [ ] **Step 2:** dry run → FAIL.
- [ ] **Step 3: Implement.** Redefine `private.erp_computed`: add `'formula'` to the field loop; for a formula, one query `select r.id::text, <erp_formula_sql(f.id,'r')> from public.erp_rows r where r.id = any($1) and r.company_id = <co> and r.deleted_at is null`, shaped per kind (money adds `c` from `r.cells #>> '{<currency_field_id>,c}'` and `rial` via the same rate expression the rollup branch builds). In the lookup / rollup branches, a formula target uses `erp_formula_sql(v_tf.id,'r')` as the value expression and its `kind` / `currency_field_id` / `show_rial` in place of the field type / config (money formula behaves like a money field, number like number, date like date). `erp_field_config`'s lookup / rollup target list accepts `formula` with the fn-by-kind rules of the existing types (redefine it here only if Task 1 did not already). `private.erp_linked_defs` adds read formulas transitively (depth ≤ 5) and their input fields. `private.erp_query_check` refuses `formula` like `lookup`; prefs readers drop it.
- [ ] **Step 4:** dry run → all `erp-*.sql` PASS.
- [ ] **Step 5:** commit `feat(erp): formula values, rollups and lookups over formulas (SQL)`.

---

### Task 3: Parser, checker, text, preview (TS)

**Files:** Create `lib/erp/formula.ts`, `tests/unit/erp-formula.test.ts`.

**Interfaces — Produces** (pure, no Next imports):
- `parseFormula(text: string, fields: ErpField[], locale: 'fa'|'en'): { ok: true; ast: FormulaNode } | { ok: false; code: 'syntax'|'unknown_field'|'ambiguous_field'|'unknown_function'|'too_long'; at: number; names?: string[] }` — grammar spec §4.1; `×`/`÷`; Persian/Arabic digits + `٫`; `،` as comma; `\{` `\}` escapes; names matched on fa and en with `erp_name_key` rules (trim, case-insensitive; reuse the existing TS key helper used for field names); functions case-insensitive; `at` = character index.
- `checkFormula(ast: FormulaNode, fields: ErpField[], self?: string): { ok: true; kind: FormulaKind; currencyFieldId: string|null; reads: string[] } | { ok: false; code: string; names?: string[] }` — same codes as SQL (`bad_formula` list), same rules (§4.2, §4.3, limits, cycle via `fields[].config.reads`).
- `formulaText(ast: FormulaNode, fields: ErpField[], locale: 'fa'|'en'): string` — canonical text (`*` `/`, functions upper-case, names in `{}` with escapes, minimal parentheses); `parseFormula(formulaText(x)) ≡ x`.
- `asValueField(f: ErpField): ErpField` — a formula field viewed as a `number` / `money` / `date` field with the same id and display config, so `displayCell` / `lookupDisplay` / `rollupDisplay` work unchanged.
- `previewFormula(ast: FormulaNode, row: ErpRow, fields: ErpField[], currencies: ErpCurrency[], today: string): number | string | null | 'workdays'` — browser preview (spec §7); returns `'workdays'` when the tree uses WORKDAYS.

- [ ] **Step 1: Write failing tests:** `fixture` (every case of `tests/fixtures/erp-formula-cases.json` through `checkFormula` matches); `parse_precedence` (`1+2*3`, `(1+2)*3`, `-2*3`, `--1`); `parse_farsi` (`{تعداد} × {قیمت واحد}`, `۱۲٫۵`, `ROUND({Qty}، 2)`); `parse_escape` (field named `a}b`); `parse_errors` (unclosed `{` with `at`, `ambiguous_field` names both, `round(` case); `text_roundtrip` (20 trees); `preview_*` (line total rounding to row currency decimals, empty in → null, ÷0 → null, `DAYS` with fixed `today`, WORKDAYS → `'workdays'`).
- [ ] **Step 2:** `npm run test:unit -- tests/unit/erp-formula.test.ts` → FAIL.
- [ ] **Step 3:** implement (recursive-descent parser; no `eval`, no regex-based evaluation).
- [ ] **Step 4:** PASS; `npx tsc --noEmit` clean.
- [ ] **Step 5:** commit `feat(erp): formula parser, checker and preview`.

---

### Task 4: Formula in the UI

**Files:** Create `app/[locale]/(app)/erp/_components/build/FormulaConfig.tsx`. Modify `build/FieldDialog.tsx`, `build/RollupConfig.tsx`, `build/LookupConfig.tsx`, `build/ColumnMenu.tsx`, `build/ConditionEditor.tsx` (excludes formulas through `isComputed`), `grid/CellView.tsx`, `grid/PhoneList.tsx`, `grid/Grid.tsx` (computed header hint), `grid/useGridEditing.tsx`, `row/RowFields.tsx`, `forms/FormBuilder.tsx` (`SYSTEM_TYPES`), `lib/erp/{links,forms,query,format,cellInput,fieldForm}.ts`; tests `tests/unit/erp-links.test.ts`, `erp-forms.test.ts`, `erp-query.test.ts`, `erp-field-form.test.ts`.

**Interfaces — Consumes:** Task 3 exports; Task 0 types; `computed` shapes of Task 2.

- [ ] **Step 1: Failing unit tests:** `isComputed('formula')` true; `sortable`/`filterable('formula')` false; forms: formula addable only read-only, never required, refused in submitted keys; `fieldForm` builds `{type:'formula', config:{ast, decimals, show_rial}}` from the dialog input and maps a `bad_formula` error with `names[0]` to its copy key; `computedText` / formula display: money `{v,c,rial}` → amount with symbol + Rial line, number with decimals and locale digits (`−۳` in fa), date Jalali.
- [ ] **Step 2:** FAIL. **Step 3: Implement:**
  - `FieldDialog`: type `formula` in the type list (after `rollup`); renders `FormulaConfig`: monospace `Textarea` (`dir="ltr"`), suggestions popover after `{` listing readable fields (types of Global Constraints, fa + en names), help line with the functions, live message from `parseFormula` → `checkFormula` (`aria-invalid` + `aria-describedby`), preview of the first 3 loaded rows via `previewFormula` (labelled "preview"; WORKDAYS → `formulas.afterSave`), Decimals select (number kind, 0–4), "Show Rial value" checkbox (money kind). Editing shows `formulaText(config.ast)`. Save disabled while the check fails.
  - Display everywhere through `asValueField` (Cell, phone list, row panel, lookups / rollups whose target is a formula — `RollupConfig` / `LookupConfig` accept formula targets with fn-by-kind rules, using `asValueField(target).type`).
  - `ColumnMenu`: no "Change type" for formulas and for fields an active formula reads (tooltip lists them: compute from `fields[].config.reads`).
- Copy (`erp.formulas.*`): `type` "Formula" / «فرمول», `label` "Formula" / «فرمول», `help` "Use {field name}, + − × ÷ and TODAY(), DAYS(date), WORKDAYS(date), ROUND(x, n), ABS(x), MIN(…), MAX(…)." / «از {نام فیلد}، + − × ÷ و TODAY()، DAYS(تاریخ)، WORKDAYS(تاریخ)، ROUND(x، n)، ABS(x)، MIN(…)، MAX(…) استفاده کنید.», `preview` "Preview" / «پیش‌نمایش», `afterSave` "Computed after save" / «پس از ذخیره محاسبه می‌شود», `ok` "Result: {kind}" / «نتیجه: {kind}», `kind_number` "number" / «عدد», `kind_money` "amount" / «مبلغ», `kind_date` "date" / «تاریخ», `usedBy` "Used by formulas: {names}" / «در فرمول‌ها به کار رفته: {names}»; `erp.errors.bad_formula` "The formula has a problem." / «فرمول ایراد دارد.» and `erp.formulas.err_<code>` for `syntax` "Check the formula near character {at}." / «نزدیک نویسهٔ {at} را بررسی کنید.», `unknown_field` "No field named {name}." / «فیلدی با نام {name} نیست.», `ambiguous_field` "Two fields are named {name}; rename one." / «دو فیلد نام {name} دارند؛ یکی را تغییر نام دهید.», `bad_kind` "These values can't be combined (e.g. a date plus a date, or an amount plus a number)." / «این مقادیر با هم ترکیب نمی‌شوند (مثلاً تاریخ با تاریخ، یا مبلغ با عدد).», `currency_mismatch` "Amounts in different currency fields can't be added." / «مبلغ‌های دو فیلد ارز مختلف جمع نمی‌شوند.», `unknown_function` "Unknown function {name}." / «تابع {name} شناخته نیست.», `bad_args` "Check the values given to {name}." / «مقادیر داده‌شده به {name} را بررسی کنید.», `too_long` "The formula is too long." / «فرمول خیلی طولانی است.», `cycle` "A formula can't use itself." / «فرمول نمی‌تواند از خودش استفاده کند.», `bad_node` "The formula could not be read. Type it again." / «فرمول خوانده نشد. دوباره بنویسید.».
- [ ] **Step 4:** unit PASS, `npx tsc --noEmit`, `npm run lint` clean.
- [ ] **Step 5:** commit `feat(erp): formula field in the builder, grid, row panel and forms`.

---

### Task 5: Demo seed + e2e

**Files:** Modify `scripts/seed-erp-demo.mjs`; create `tests/e2e/erp-formulas.spec.ts`.

- [ ] Seed (idempotent like the rest of the script): table **Sales items** (module of Records): primary text "Item", number "Qty", currency "Currency", money "Unit price", formula "Line total" = `{Qty} * {Unit price}` (`show_rial` true); link Records."Items" → Sales items; rollup Records."Bid total" = sum of Line total; date Records."Deadline" if absent; formulas Records."Days left" = `DAYS({Deadline})` and "Working days left" = `WORKDAYS({Deadline})`; a few item rows on two records.
- [ ] e2e against `:3502` (admin session as `tests/e2e/erp-core.spec.ts`): creates its own throwaway module / tables, builds a formula through the dialog (typing, suggestion pick, live error for `{Qty}+{Deadline}`, fix, save), checks a grid value, edits Qty and sees Line total + rollup change, checks a `DAYS` value; retires what it made.
- [ ] Run seed on `erp` and the spec → PASS; commit `test(erp): formulas demo seed and e2e`.

---

### Task 6: Lead wrap-up

- [ ] Rebuild `:3502`, run the seed, eyeball fa / en once; docs: `REQUIREMENTS.md` FR-102 c, `DATA_MODEL.md` (formula config), `CHANGELOG.md`, `TASKS.md` (next: Items field → automation → Specs templates; review leftovers), CLAUDE.md gotchas as found; `AGENT-LOG.md` entry. Then `/wrap-up` with review, **no merge, no push unless the owner says**.
