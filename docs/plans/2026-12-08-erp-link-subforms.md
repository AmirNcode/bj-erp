# ERP tables engine — sub-forms inside a link field (FR-102 g2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On a form, a link field can pick existing rows **and** add new rows of the target table through one of that table's create forms shown inline; Submit creates the new rows and the parent row, and links them, in one transaction.

**Architecture:** A link form item gets `new_form` (a create form of the target table). `app_erp_form` ships that child form as `subforms[<id>]`. The fill page keeps new rows as browser drafts whose client ids sit in the parent link value like picked ids; Submit sends them in a new `p_new` argument of `app_erp_submit_form`, which locks every involved table once, creates each new row through `private.erp_row_create` under its child form's checks, then writes the parent exactly as today. Errors about a new row carry `new_row`. The shared link write names both rows when a single-row link is already taken (`clash_field_id`, `clash_name_fa/en`, `names`); the form, the grid and the row panel show that sentence.

**Tech Stack:** Next.js 16, TS, next-intl fa/en RTL, self-hosted Supabase Postgres 15 + PostgREST, Vitest, psql SQL tests, Playwright.

**Spec:** `docs/specs/2026-12-08-erp-link-subforms-design.md` (S1–S5, A1–A21). Forms spec `2026-12-07-erp-forms-design.md` and links spec `2026-12-07-erp-links-design.md` hold for everything not named here.

**Order:** Task 0 (lead) → Task 1 → Task 2 (SQL, sequential) ‖ Task 3 (TS pure helpers; may run beside Tasks 1–2 once Task 0 is committed) → Task 4 (form UI) ‖ Task 5 (grid + row panel sentence) — both need 0 + 3, their files are disjoint → Task 6 (seed + e2e, needs all) → Task 7 (lead). After each SQL task the lead applies its migration to db `erp` (`/Users/amir/Workspace/bj/.bj-deploy/erp-tables/stack.sh migrate <label>`), patches `supabase/schema.sql` from `pg_dump -s -O` diffs before / after, and commits `schema.sql` beside the task's migration. Before Task 6 the lead rebuilds `:3502` (`stack.sh build`, `docker builder prune -f` after).

## Global Constraints

**Where and what you may touch.** Worktree `/Users/amir/Workspace/bj-tables`, branch `feat/tables-engine`. Never push, open a PR, touch `main`, the `:3501` db `postgres`, db `erp` (except through the app's rpc in Task 6: the demo seed and the e2e) or Liara. HR and old Sales code are off limits. Files only the lead edits (Task 0 / Task 7): `messages/fa.json`, `messages/en.json`, `lib/erp/types.ts`, `lib/erp/errors.ts`, `tests/unit/erp-errors.test.ts`, `lib/actions/erp.ts`, `lib/supabase/types.ts`, `supabase/schema.sql`. Before starting: `git status` shows no uncommitted changes to your task's files. Stage only your own paths (`git add <paths>`, never `git add -A`).

**SQL function rules.** Every function `security definer`, `set search_path to ''`, fully qualified names. New `private.erp_*` functions: `revoke all on function … from public, anon, authenticated;`. Reads are `stable` and never lock or write. A redefined function is copied **in full from its latest definition in `supabase/schema.sql`** and keeps every behaviour; change only what the task names. Errors via `private.erp_invalid(p_reason, p_field, p_count, p_names)` (`22023 'erp: invalid input'`, detail `jsonb_strip_nulls({reason, field_id, count, names})`), except where a step needs extra detail keys (then `raise exception 'erp: invalid input' using errcode = '22023', detail = jsonb_strip_nulls(<jsonb>)::text` with the same keys plus the new ones). Regex-check every string before casting to uuid (`^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$` on `lower(x)`). Note: `private.erp_lock_tables(p_update, p_share)` takes `for update` (not `for no key update`) on `p_update`; Task 2 therefore writes its own lock loop.

**Migrations** (forward-only): `supabase/migrations/20261208150000_erp_subforms_schema.sql` (Task 1), `20261208150001_erp_subforms_submit.sql` (Task 2). Task 2 **drops** `public.app_erp_submit_form(uuid, integer, integer, jsonb, uuid, integer, uuid)` and creates the 8-argument one, then `revoke all on function public.app_erp_submit_form(uuid, integer, integer, jsonb, uuid, integer, uuid, jsonb) from public, anon;` and `grant execute on function public.app_erp_submit_form(uuid, integer, integer, jsonb, uuid, integer, uuid, jsonb) to authenticated;` (pattern of `20261207130002_erp_forms_submit.sql` line 356; spec A21: no ERP code is live yet). A function changed with `create or replace` keeps its grants.

**Dry runs** (never on db `postgres` or `erp`): `scripts/local-stack.sh clone erpsN` (creates `x_erpsN`, a copy of `:3501` db `postgres`, which has no ERP migration), apply every ERP migration in filename order (`ls supabase/migrations/*erp* | sort`: all of `20261201100000` through `20261208140003`, then this plan's up to yours) with `scripts/local-stack.sh psql x_erpsN < <file>`, then `scripts/local-stack.sh sqltest x_erpsN tests/sql/erp-*.sql`, then `scripts/local-stack.sh drop erpsN`. **Every** existing `erp-*.sql` must still pass. The existing submit calls are positional with 7 arguments (`tests/sql/erp-forms-submit.sql` line 182, `tests/sql/erp-formulas-schema.sql` lines 1791 / 1795); they resolve to the 8-argument function through the `p_new` default: do **not** edit those files. If you change your migration after a failed run, drop and re-clone (applying it froze the clone's copy).

**SQL test files** `tests/sql/erp-subforms-schema.sql` (Task 1), `tests/sql/erp-subforms-submit.sql` (Task 2): header and helpers copied from `tests/sql/erp-forms-submit.sql` (its `begin;`, `drop index public.user_roles_one_admin;`, `pg_temp.*` helpers incl. `det`, `as_json`, `mkf`, `mkform`, company / admin / role fixture at its line ~238), own fixture company, `999…` codes, `rollback;` at the end, one statement per assertion, View as checks last after `set local transaction_read_only = on;`. Fixture through `app_erp_*` as the admin:
- Tables **Customers** (primary text "Name") and **Contacts** (primary text "Name", text "Mobile", person "Owner" with `assign: true`).
- Link Customers."Contact person" → Contacts (`multiple` true; created on Customers, so it is the **owner** side). Its reverse on Contacts (auto-named after the table) is renamed "Current company" and switched to `multiple` false (`app_erp_save_field` on the reverse id with `{"name_fa", "name_en", "config": {"multiple": false}}`).
- Link Contacts."Previous company" → Customers (owner on Contacts, `multiple` true); its reverse on Customers is renamed "Former contacts".
- Forms, in this order: "New contact" (create, Contacts: Name required, Mobile, Owner, Current company); "Add customer" (create, Customers: Name required, Contact person required with `new_form` = New contact); "Update customer" (update, Customers: Name, Contact person with `new_form` = New contact); "Add customer B" (create, Customers: Name, Former contacts with `new_form` = New contact); then re-save New contact adding a "Previous company" item with `new_form` = Add customer (a nested setting, A4).
- Users: admin; `form_user` with a role at `form` on both tables (not `edit`); `cust_only` with `form` on Customers and `view` on Contacts.

**Detail keys.** Added to the error detail JSON: `new_row` (uuid, the new row the error is about), `clash_field_id` (uuid), `clash_name_fa` (text), `clash_name_en` (text or absent). `parseErpError` copies them (Task 0). A refused new row: `field_id` is the child-form field (or the parent link field, or null), `new_row` its id. The clash names exist because the clash field belongs to the **other** table, whose fields the client does not hold (`linked` carries only primary / lookup-target fields).

**Row title** (spec §5.2): `private.erp_row_title(p_row uuid) returns text` (Task 1) = the primary cell as text when it is a JSON string or number (`#>> '{}'`), else `'#' || auto_no` when the row has an auto-number value, else `'—'`. Used only for refusal names.

**UI rules.** Blueprint (`docs/DESIGN.md`): no `shadow-*`, no `rounded-[Npx]`, `rounded-full` only for circles, never `text-[Npx]`, light only. Client components read copy with `useTranslations('erp')`. View as (`useViewAs()`) hides every write control. Touch targets ≥ 44px on phones (`max-md:h-11`). UI polish is on hold (owner): functional, plain. Dialogs: `Dialog` from `@/components/ui/dialog` with `ModalContent` from `app/[locale]/(app)/erp/_components/ErpModal.tsx` (pattern: `NameDialog.tsx`). New client ids: `newId()` from `lib/erp/uuid.ts`.

**Copy:** every new string fa + en in the `erp` namespace, keys exactly as in Task 0 (lead writes them). Errors through `erpErrorText`; every error is a sentence naming what is wrong.

**Test commands:** unit `npm run test:unit -- <file>`; types `npx tsc --noEmit`; lint `npm run lint`.

## Review Focus

1. A refused parent (required missing, conflict, `link_single`) leaves **no** new row behind, and a refused new row leaves no parent. Test: Task 2 `parent_required_rolls_back`, `child_required_rolls_back`.
2. A Submit retried after a lost response (same `client_op`) creates nothing twice and returns `new_rows`. Test: Task 2 `replay_returns_new_rows`.
3. A `cust_only` user (form on Customers, view on Contacts) can't create contacts by crafting `p_new`, and doesn't see "+ New contact". Test: Task 1 `subforms_absent_without_access`; Task 2 `new_row_forbidden_without_form`.
4. A crafted `p_new` can't create orphans or cross-links: a new row not referenced, referenced twice, referenced from a field without that `new_form`, or a child cell linking to another new row → refused. Test: Task 2 `orphan_refused`, `double_ref_refused`, `wrong_field_refused`, `child_links_new_refused`.
5. Picking a contact who already has a Current company gives the sentence with both names and the field name from the grid, the row panel **and** the form (both sides of `erp_link_set`). Test: Task 1 `link_single_names_owner_side`, `link_single_names_reverse_side`; Task 3 `linkTakenText`; Task 6 e2e (form only). The grid / row panel wiring (Task 5) has no automated test: review its diff.
6. `app_erp_form` never recurses (New contact › Previous company points back at Add customer). Test: Task 1 `subforms_no_recursion`.

---

### Task 0: Shared files (lead)

- [ ] **`lib/erp/types.ts`:** `ErpReason` adds `'too_many_new'`; `FormItem` field variant adds `new_form?: string`; `ErpForm` adds `subforms?: Record<string, ErpForm>`; `ErpError` adds `new_row?: string; clash_field_id?: string; clash_name_fa?: string; clash_name_en?: string`; add
  `export type NewRowInput = { id: string; form: string; form_version: number; field: string; cells: Record<string, CellValue | LinkDelta | null> };`
  `export type NewRowResult = { id: string; table_id: string; p: CellValue | null; auto_no: number | null };`
  `export type SubmitResult = ErpRow & { new_rows?: NewRowResult[] };`
- [ ] **`lib/erp/errors.ts` `parseErpError`:** copy `new_row`, `clash_field_id`, `clash_name_fa`, `clash_name_en` when they are strings; cases in `tests/unit/erp-errors.test.ts` (all four present; `clash_name_en: null` → key absent).
- [ ] **`lib/supabase/types.ts`:** `app_erp_submit_form` Args add `p_new?: Json | null`; Returns stays `Json`.
- [ ] **`lib/actions/erp.ts` `submitForm`:** add `newRows?: NewRowInput[]` → `p_new: a.newRows && a.newRows.length ? json(a.newRows) : null`; return type `ErpResult<SubmitResult>`.
- [ ] **Copy (`messages/fa.json` + `en.json`, `erp` namespace)** — en shown, fa written by the lead:
  - `forms.newRowsUse` "New rows use form" · `forms.newRowsNone` "None" · `forms.newRowsStale` "{name} (no longer usable)" · `forms.addNew` "+ {name}" · `forms.newChip` "New: {name}" · `forms.newUnnamed` "New row" · `forms.newDone` "Done" · `forms.newRemove` "Remove" · `forms.newEdit` "Edit {name}" · `forms.newCap` "You can add up to 20 new rows in one form." · `forms.newDiscardTitle` "Discard the new row?" · `forms.newDiscardBody` "«{name}» has entries that will be lost." · `forms.newDiscard` "Discard" · `forms.checkNewRow` "Check the new row «{name}»." · `forms.alsoAdded` "Also added: {names}"
  - `errors.link_taken` "«{row}» already has «{holder}» in {field}. An editor must change it there first."
  - `errors.too_many_new` "A form can add up to 20 new rows at once."
- [ ] Run `npx tsc --noEmit` (clean), `npm run test:unit -- tests/unit/erp-errors.test.ts` (pass); commit `feat(erp): sub-form types, copy and error keys`.

### Task 1: SQL — `new_form` on items, `subforms` read, named link refusal

**Files:** Create `supabase/migrations/20261208150000_erp_subforms_schema.sql`, `tests/sql/erp-subforms-schema.sql`.

**Interfaces:**
- Produces: `private.erp_row_title(p_row uuid) → text`; `private.erp_form_items` keeping a validated `new_form`; `private.erp_form_read(p_form uuid) → jsonb` (today's `app_erp_form` body); `app_erp_form` returning `subforms`; `erp_link_set` refusal detail `{reason:'link_single', field_id, clash_field_id, clash_name_fa, clash_name_en, names:[row, holder]}`.

- [ ] **Step 1: Write the failing tests** in `tests/sql/erp-subforms-schema.sql` (fixture per Global Constraints; each a named `pg_temp.expect` / `assert`):
  - `save_new_form_ok`: Add customer saved with `new_form` = New contact; `app_erp_form(Add customer)` item for Contact person keeps `new_form`; `app_erp_save_form` result `items` keep it too.
  - `new_form_null_stripped`: an item with `"new_form": null` saves without the key.
  - `new_form_not_link` (`new_form` on the Name item) / `new_form_update_form` (`new_form` = an **update** form on Contacts, made for this step) / `new_form_other_table` (`new_form` = Add customer, a Customers form) / `new_form_bad_uuid` (`"x"`) / `new_form_not_string` (`5`) / `new_form_unknown` (random uuid) / `new_form_other_company` (as the superuser insert a second `public.companies` row and `update public.erp_forms set company_id = <it>` on a throwaway create form of Contacts, then save with that id) → each `bad_item` with `field_id` = the item's field.
  - `new_form_retired_child_kept`: retire New contact (`app_erp_retire_form`), re-save Add customer unchanged → ok, `new_form` kept; restore New contact.
  - `subforms_present`: as `form_user`, `app_erp_form(Add customer) -> 'subforms'` has exactly one key, New contact's id; its `items` hold no item with `field_id` = Current company (A6) and no item with a `new_form` key (A4: the nested Previous company item is there **without** `new_form`); its `fields` include Name and Mobile; its `version` = New contact's version; it has no `subforms` key.
  - `subforms_no_recursion`: as admin, `app_erp_form(New contact)` succeeds (no recursion although Add customer points back at New contact); `subforms` has exactly Add customer's id; that entry keeps its Contact person item **without** `new_form` (A4; nothing is hidden, because Previous company's reverse, Former contacts, is not on Add customer) and has no `subforms` key.
  - `subforms_back_link_by_parent`: `app_erp_form(Add customer B) -> 'subforms' -> <New contact>` has no Previous company item (its parent link Former contacts' reverse) but **does** keep Current company.
  - `subforms_absent_without_access`: as `cust_only`, `app_erp_form(Add customer)` has `subforms` = `{}`.
  - `subforms_absent_when_retired`: New contact retired → `subforms` = `{}` (admin too); restored → present again; `new_form` kept on the parent item throughout. Same for the Contacts table retired (`app_erp_retire_table`) and restored.
  - `link_single_names_owner_side`: contact C1 linked to customer A (Contact person of A = [C1]); as admin `app_erp_save_row` on customer B adding C1 to Contact person → `22023`, detail `reason` `link_single`, `field_id` = Contact person, `clash_field_id` = Current company, `clash_name_en` = 'Current company', `names` = `['<C1 name>', '<A name>']`.
  - `link_single_names_reverse_side`: set Customers."Contact person" `multiple` false for this step (A holds only C1). As admin `app_erp_save_row` on contact C2 setting its Current company to `{"added":[A],"removed":[]}` → `link_single`, `field_id` = Current company, `clash_field_id` = Contact person, `names` = `['<A name>', '<C1 name>']` (the picked row, then the row already holding it). Set `multiple` back to true.
  - `link_single_own_cell_unchanged`: two ids in Current company (single) of one contact → detail has `reason` `link_single`, no `clash_field_id`, no `names`.
  - `row_title`: text primary → that text; number primary (a throwaway table whose primary is switched to a number field with `app_erp_set_primary`, row value 12) → `'12'`; a row with an empty primary in a table with an auto-number field → `'#' || <its auto_no>`; empty primary, no auto-number → `'—'`.
  - View as (last): `set local transaction_read_only = on;` then `app_erp_form(Add customer)` as `form_user` returns `subforms`.
- [ ] **Step 2: Dry run fails** on the new steps (clone, apply up to `20261208140003`, run the file).
- [ ] **Step 3: Implement the migration:**
  - `private.erp_row_title(p_row uuid) returns text`, `language sql stable` (rule in Global Constraints; primary = `erp_tables.primary_field_id` of the row's table). Revoke from public, anon, authenticated.
  - **`private.erp_form_items(p_table uuid, p_items jsonb)`** (the item normaliser `app_erp_save_form` calls; it rebuilds each item from a whitelist, so the key must be added **here**, not in `app_erp_save_form`): in the `v_t = 'field'` branch, after the `required` key: if `it ? 'new_form'` and `jsonb_typeof(it -> 'new_form') <> 'null'`: it must be a string matching the uuid regex; `v_f.type = 'link'`; a row `o` in `public.erp_forms` with `o.id = <it>`, `o.company_id = private.erp_company()`, `o.kind = 'create'`, `o.table_id = (v_f.config ->> 'target_table_id')::uuid` must exist (active or not, A1 / spec §4) — else `private.erp_invalid('bad_item', v_fid)`; then `v_n := v_n || jsonb_build_object('new_form', <uuid>)`. Absent / null = no key. Stays `stable`. `app_erp_save_form` is **not** redefined.
  - **`private.erp_form_read(p_form uuid) returns jsonb`**, `plpgsql stable`: today's `public.app_erp_form` body copied unchanged (access checks included). Revoke from public, anon, authenticated.
  - **`public.app_erp_form(p_form uuid)`** (`create or replace`, stays `stable`): `v_out := private.erp_form_read(p_form);` then `return v_out || jsonb_build_object('subforms', <obj>)`, **never calling `app_erp_form` again** (a child form may point back at the parent: recursion). `<obj>` (empty → `'{}'`) has one key per distinct child form id `c` such that some field item `it` of the parent form has `it ->> 'new_form' = c`, the item's field is an **active** link field of the parent table, and the child form `cf` is in the company, `active`, `kind = 'create'`, `cf.table_id` = that field's `target_table_id`, its table and module not retired, and `private.erp_can(cf.table_id, 'form')`. Value = `private.erp_form_read(c)` with `items` replaced by its items minus every item whose `field_id` is in R, each remaining item `- 'new_form'` (A4), where R = the `reverse_field_id` of **every** parent link item whose `new_form` = `c` (A6; lead call 1).
  - **`private.erp_link_set`** (full copy): the two "already linked elsewhere" checks inside `foreach v_x in array v_add` raise `'erp: invalid input'` `22023` with detail `jsonb_strip_nulls(jsonb_build_object('reason','link_single','field_id',p_field.id,'clash_field_id',v_opp.id,'clash_name_fa',v_opp.name_fa,'clash_name_en',v_opp.name_en,'names',jsonb_build_array(private.erp_row_title(v_x), private.erp_row_title(<holder>))))::text`, where the holder is read with the same `where` as the existing check: non-owner branch (`l.from_row = v_x`) → that edge's `to_row`; owner branch (`l.to_row = v_x and l.from_row <> p_row`) → that edge's `from_row` (`limit 1`, `order by l.created_at`). The final-state check (`cardinality(v_new) > 1` → `erp_invalid('link_single', p_field.id)`) is unchanged.
- [ ] **Step 4: Dry run passes** (this file + every `erp-*.sql`); drop the clone.
- [ ] **Step 5: Commit** `feat(erp): new_form items, subforms read, named link_single refusal` (migration + test only).

### Task 2: SQL — `app_erp_submit_form` with `p_new`

**Files:** Create `supabase/migrations/20261208150001_erp_subforms_submit.sql`, `tests/sql/erp-subforms-submit.sql`.

**Interfaces:**
- Consumes: Task 1 (`new_form` kept on items by `erp_form_items`, `erp_row_title`, named `link_single` detail).
- Produces: `public.app_erp_submit_form(p_form uuid, p_form_version int, p_schema_version int, p_cells jsonb, p_row uuid default null, p_base_version int default null, p_client_op uuid default null, p_new jsonb default null) → jsonb` (= today's result `|| {new_rows: [{id, table_id, p, auto_no}]}`, `[]` when none); `private.erp_form_cells(p_form public.erp_forms, p_cells jsonb, p_edit boolean) → jsonb` (today's forms rule 2 check: `p_cells` must be an object, then the `for v_key …` loop unchanged; returns the cells minus retired keys; raises as today); `private.erp_detail_add(p_detail text, p_add jsonb) → text` (immutable: `(p_detail::jsonb || p_add)::text` when `p_detail` parses as a JSON object, else `p_add::text`; the cast inside its own `begin … exception when others` block).

- [ ] **Step 1: Write the failing tests** (`form_user` unless stated; fixture per Global Constraints; new-row ids from `gen_random_uuid()` kept in `sl_fx`; a step that retires, re-saves or re-configures something restores it before the next step; refused calls run through `pg_temp.det`, so their writes roll back and "nothing created" is a count of `erp_rows` by id after the call):
  - `create_with_new`: Add customer with Contact person = [C1 existing, N1, N2 new] (owner side: an array); result `new_rows` = N1, N2 with `p` = their names and `table_id` = Contacts; the customer's Contact person = [C1, N1, N2] in that order; N1's Current company = the customer; N1 / N2 `created_by` = form_user.
  - `create_with_new_reverse_side`: Add customer B with Former contacts = `{"added":[N],"removed":[]}` → N created; N's Previous company = [the customer].
  - `log_form_ids`: N1's `create` entry in `erp_changes` has `form_id` = New contact; the customer's entries and the reverse-side `update` entries on N1 carry Add customer (A9).
  - `update_with_new`: Update customer adds N3 via `{"added":[N3],"removed":[]}` → created and linked.
  - `orphan_refused` (N not in any cell) / `double_ref_refused` (Contact person = `[N, N]`) / `wrong_field_refused` (N listed under Contact person but its entry says `field` = Name, an item without `new_form`) / `removed_ref_refused` (N in `removed` on Update customer) → `bad_value`, `new_row` = that id; nothing created.
  - `dup_ids_refused`: two entries with the same `id`, and an entry whose `id` = `p_row` → `bad_value`, `new_row`.
  - `too_many_new`: 21 entries → `invalid`, reason `too_many_new`; 20 (all listed in Contact person, each with a Name) → ok.
  - `new_id_exists`: N.id = an existing row id → `bad_value`, `new_row`.
  - `bad_shape`: `p_new` not an array / an entry missing a key / an extra key / `cells` not an object / `form_version` a string → `bad_value`.
  - `new_row_forbidden_without_form`: as `cust_only` → `forbidden`, `new_row`; nothing created.
  - `child_assign_forbidden`: `form_user` (no edit on Contacts) sends Owner in N's cells → `forbidden`, `new_row` = N.
  - `back_link_refused`: N's cells include Current company → `bad_value`, `field_id` = Current company, `new_row` = N.
  - `child_links_new_refused`: N2's cells set Previous company to `[N1]` (N1 another new row of the same call) → `bad_value`, `new_row` = N2.
  - `child_required_rolls_back`: N1 without Name → `invalid`, `required`, `names` = [Name field id], `new_row` = N1; no customer, no contact.
  - `child_required_back_link_ok`: Current company marked required on New contact (re-save the form; then re-read its version) → an Add customer submit with N1 succeeds (the parent link fills it). Then re-save New contact as before (other steps add contacts through Add customer B, which does not fill Current company).
  - `parent_required_rolls_back`: customer Name missing → `required` without `new_row`; N1 not created.
  - `child_form_version`: stale `form_version` → `conflict` (PT409), reason `form`, detail `form_id` = New contact, `new_row`.
  - `child_form_retired`: New contact retired → `invalid`, `bad_value`, `field_id` = Contact person, `new_row` (spec §5.1).
  - `link_taken_from_form`: picking C1 (already at customer A) on Add customer → `link_single`, `clash_field_id` = Current company, `names` = [C1, A]; no customer created.
  - `replay_returns_new_rows`: same call twice with one `client_op` → second result equals the first (incl. `new_rows`); one customer, one N1 in `erp_rows`.
  - `no_new_rows_shape`: a plain submit without `p_new` returns `new_rows` = `[]` and its replay too.
  - `lock_order` (static; a two-session deadlock test is not possible in one psql file and row locks don't show in `pg_locks`): in `pg_proc.prosrc` of the 8-argument submit, `strpos(src, 'for no key update') > 0` and it comes before `strpos(src, 'private.erp_row_create')`.
  - View as (last): `set local transaction_read_only = on;` a submit with one new row → SQLSTATE `25006`.
- [ ] **Step 2: Dry run fails** on the new steps.
- [ ] **Step 3: Implement the migration.** Create `private.erp_detail_add` and `private.erp_form_cells` (revoke both from public, anon, authenticated); drop the 7-arg function; create the 8-arg submit (grants per Global Constraints):
  1. Company, form load (`for share`), `erp_can(form)`, `client_op` replay (`erp_op_get`) → return; retired / version / shape checks as today; `v_edit`; `v_cells := private.erp_form_cells(v_f, p_cells, v_edit)`.
  2. **Parse `p_new`:** null or `[]` → no new rows. Not an array → `bad_value`; more than 20 entries → `erp_invalid('too_many_new')`. Each entry: an object with exactly the keys `id, form, form_version, field, cells`; `id`, `form`, `field` strings matching the uuid regex; `form_version` a JSON number; `cells` an object — else `bad_value`. Ids distinct among entries and `<> p_row` — else `bad_value` with `new_row`.
  3. **Per entry, in array order**, inside `begin … exception when others then get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text, v_det = pg_exception_detail; raise exception using errcode = v_state, message = v_msg, detail = private.erp_detail_add(v_det, jsonb_build_object('new_row', <id>)); end;`:
     - the parent form has a field item with `field_id` = `field` and `new_form` = `form`, and that field is an active link field of `v_f.table_id` — else `bad_value`, field = `field`;
     - child form `cf` (`for share`, same company): `active`, `kind = 'create'`, `cf.table_id` = the parent field's `target_table_id`, its table and module not retired — else `bad_value`, field = `field` (spec §5.1);
     - `form_version` = `cf.version` — else `raise exception 'erp: conflict' using errcode = 'PT409', detail = jsonb_build_object('reason','form','conflicts','[]'::jsonb,'form_id',cf.id)::text`;
     - `private.erp_can(cf.table_id, 'form')` — else `forbidden` (42501);
     - `id` not in `public.erp_rows` — else `bad_value`;
     - `v_c := private.erp_form_cells(cf, cells, private.erp_can(cf.table_id, 'edit'))`;
     - `v_c` has no key = the parent field's `reverse_field_id` — else `bad_value`, field = that key (A6);
     - no link-type key of `v_c` lists a `p_new` id (array elements, or `added` / `removed` elements) — else `bad_value`, field = that key (A4).
     Keep `(id, cf, v_c)` for later steps.
  4. **References (A5):** over every key of `v_cells` whose field is a link, collect the ids of the array, or of `added` and `removed` for an object. Each `p_new` id must occur exactly once, only in `added` / the array, and only under its own `field` — else `bad_value`, field = its `field`, `new_row` = its id (explicit raise, Global Constraints).
  5. **Locks (A19), only when there are new rows:** one loop over the distinct union, `order by` uuid, all `where t.id = <id> and t.company_id = v_co`: `v_f.table_id` and every `cf.table_id` → `select … from public.erp_tables … for no key update`; every other id (the `target_table_id` of each link key of `v_cells` and of each `v_c`) → `for share`. (The inner `erp_row_create` / `erp_row_save` then re-take locks the transaction already holds.)
  6. **Create new rows**, in order: `perform set_config('erp.form_id', cf.id::text, true)`; `private.erp_row_create(cf.table_id, id, v_c, null)` inside the same re-raise wrapper as step 3.
  7. `perform set_config('erp.form_id', p_form::text, true)`; parent create / save exactly as today (with `p_client_op`), incl. both `erp_row_mine` checks.
  8. **Required:** parent `erp_form_missing(v_f, v_id)` (today, no `new_row`); then per entry `v_miss := private.erp_form_missing(cf, id)` → when not null, `raise exception 'erp: invalid input' using errcode = '22023', detail = jsonb_build_object('reason','required','names',to_jsonb(v_miss),'new_row',id)::text`.
  9. `v_out := v_out || jsonb_build_object('new_rows', <array of {id, table_id: cf.table_id, p: r.cells -> <cf table primary_field_id>, auto_no: r.auto_no} read from public.erp_rows, in p_new order>)` (`[]` when none); when `p_client_op` is not null `update public.erp_ops set result = v_out where company_id = v_co and client_op = p_client_op and actor = auth.uid()` (A20); `set_config('erp.form_id', '', true)`; return.
- [ ] **Step 4: Dry run passes** (both new files + every `erp-*.sql`); drop the clone.
- [ ] **Step 5: Commit** `feat(erp): submit forms with new linked rows in one transaction`.

### Task 3: TS — pure sub-form helpers and the named refusal sentence

**Files:** Create `lib/erp/subforms.ts`, `tests/unit/erp-subforms.test.ts`; Modify `lib/erp/fieldForm.ts`.

**Interfaces:**
- Consumes: Task 0 types (`ErpForm.subforms`, `FormItem.new_form`, `ErpError` keys, `NewRowInput`); `changedCells`, `missingRequired`, `FormValues` from `lib/erp/forms.ts`.
- Produces in `lib/erp/subforms.ts` (named `NewRowDraft`, not `Draft`: `FormFields.tsx` already imports a `Draft` from `grid/cellDraft`):
  - `export type NewRowDraft = { id: string; fieldId: string; formId: string; values: FormValues };`
  - `export const MAX_NEW_ROWS = 20;`
  - `addDraft(values: FormValues, drafts: NewRowDraft[], field: ErpField, formId: string, newId: string): { values: FormValues; drafts: NewRowDraft[] }` — appends `newId` to `values[field.id]` and a draft with empty `values`; single link (`field.config.multiple !== true`) sets the value to `[newId]` and drops any other draft of that field (A12); at `MAX_NEW_ROWS` drafts returns the inputs unchanged.
  - `removeDraft(values, drafts, id): { values; drafts }` — drops the id from its field's value and the draft.
  - `mergePick(value: string[], draftIds: string[], picked: string[], multiple: boolean): string[]` — `picked` = the picker's result ids (it never sees draft ids). Multiple: entries of `value` that are draft ids or in `picked`, in their order, then the `picked` ids not yet there. Single: `picked.length ? [picked[0]] : value.filter((x) => draftIds.includes(x))`.
  - `dropUnlinkedDrafts(drafts: NewRowDraft[], fieldId: string, value: string[]): NewRowDraft[]` — drafts of that field whose id is no longer in `value` are removed.
  - `draftHasEntries(d: NewRowDraft): boolean` — any value not `isEmptyValue`.
  - `draftMissing(sub: ErpForm, d: NewRowDraft): string[]` (= `missingRequired(sub, d.values)`).
  - `newRowsPayload(form: ErpForm, values: FormValues, drafts: NewRowDraft[], build: boolean): NewRowInput[]` — only drafts whose id is still in `values[d.fieldId]` and whose `form.subforms?.[d.formId]` exists; `cells = changedCells(sub, {}, d.values, build || sub.table.access === 'edit')`; `form_version = sub.version`; `form = d.formId`; `field = d.fieldId`.
  - `draftLabel(sub: ErpForm, d: NewRowDraft): string` — the primary field's value (`sub.table.primary_field_id`) when a non-empty string (trimmed) or a number, else `''` (caller falls back to `forms.newUnnamed`).
  - `errorTarget(e: ErpError): { newRow: string | null; fieldId: string | null }`.
- Produces in `lib/erp/fieldForm.ts`:
  - `linkTakenText(t: T, e: { reason?: string; names?: string[]; clash_field_id?: string; clash_name_fa?: string; clash_name_en?: string }, locale: string): string | null` — when `reason === 'link_single'`, `names` has 2 entries and `clash_name_fa` is set: `t('errors.link_taken', { row: names[0], holder: names[1], field: locale === 'en' ? clash_name_en || clash_name_fa : clash_name_fa })`; else `null`.
  - `erpErrorText`'s `e` parameter type widens to also accept `clash_field_id?`, `clash_name_fa?`, `clash_name_en?`; its first line becomes `const taken = linkTakenText(t, e, locale); if (taken) return taken;` (falls back to today's text otherwise).
- [ ] **Step 1: Write failing tests** `tests/unit/erp-subforms.test.ts`: add to a multiple link appends; single link replaces the picked id and an earlier draft; the 21st add is a no-op; remove drops id + draft; `mergePick` multiple keeps drafts and appends picks, single with a pick drops the draft id, single with an empty pick keeps the draft; `dropUnlinkedDrafts`; payload skips drafts not in values, uses `sub.version`, and strips an `assign` person key when `build` false and `sub.table.access` `'form'` (kept when `'edit'`); `draftLabel` text / number / empty; `errorTarget` with / without `new_row`; `linkTakenText` fa and en field names, null without names, null for another reason; `erpErrorText` returns the `link_taken` sentence for a named `link_single` and today's `errors.link_single` text without names.
- [ ] **Step 2: Run** `npm run test:unit -- tests/unit/erp-subforms.test.ts` → FAIL.
- [ ] **Step 3: Implement** `lib/erp/subforms.ts` and the `fieldForm.ts` changes.
- [ ] **Step 4: Run** `npm run test:unit -- tests/unit/erp-subforms.test.ts tests/unit/erp-field-form.test.ts` → PASS; `npx tsc --noEmit` clean.
- [ ] **Step 5: Commit** `feat(erp): sub-form draft and payload helpers, named link refusal text`.

### Task 4: Form UI — builder select, inline sub-form, submit wiring

**Files:** Modify `app/[locale]/(app)/erp/_components/forms/FormBuilder.tsx`, `FormFields.tsx`, `FormFill.tsx`; Create `app/[locale]/(app)/erp/_components/forms/SubformPanel.tsx`.

**Interfaces:**
- Consumes: Task 3 helpers (`lib/erp/subforms.ts`, `erpErrorText` / `linkTakenText`); `submitForm({… newRows})` returning `SubmitResult`; `useErpBoot().forms` (bootstrap `ErpFormSummary[]`: `id, table_id, kind, name_fa, name_en, active`; the builder is admin-only, so it lists every form).
- Produces: `SubformPanel({ sub, draft, canAssign, people, onPeople, errors, onChange(fieldId, value, parseError), onDone(), onRemove() })` — a bordered block (`border border-border rounded-md p-3`, full width) titled with the child form's name, rendering `FormFields` with `form = { ...sub, subforms: undefined }` (A4: no nested sub-forms), `values = draft.values`, then **Remove** (`forms.newRemove`) and **Done** (`forms.newDone`) buttons. `SubformPanel` imports `FormFields` and `FormFields` imports `SubformPanel`: fine, both are used only at render.

- [ ] **Builder (`FormBuilder.tsx`):** import `useErpBoot` from `../ErpBootContext`. A field item whose field is a link shows a native `<select>` labelled `forms.newRowsUse`: option `forms.newRowsNone` (value `''`) + `boot.forms` filtered `kind === 'create' && active && table_id === field.config.target_table_id` (name by locale); if `item.new_form` is set but not in that list, one more option with that value, text `forms.newRowsStale` (name from `boot.forms`, else the id) so the admin can see and clear it. Change → `patch(i, { new_form: v || undefined })`. In `save()`, the `clean` item builder must carry it: `...(it.new_form ? { new_form: it.new_form } : {})` (today it whitelists keys and would drop it). On `bad_item` with that field id the existing item error shows.
- [ ] **FormFields:** `FormFieldsProps` adds `drafts?: NewRowDraft[]`, `onDrafts?: (drafts: NewRowDraft[], values: FormValues) => void`, `draftErrors?: Record<string, Record<string, string>>` (draft id → field id → message), `openDraft?: string | null`, `onOpenDraft?: (id: string | null) => void`. Pass the item (`it.new_form`) into `LinkInput`. In `LinkInput`:
  - **Preview** (`preview` true): when `it.new_form` is set, show a disabled button `forms.addNew` with the name from `form.subforms?.[it.new_form]` or else `boot.forms` (the item may not be saved yet).
  - **Fill** (not disabled, `form.subforms?.[it.new_form]` exists, `onDrafts` given): chips list `value` in order; an id that is a draft of this field shows `forms.newChip` with `draftLabel` (or `forms.newUnnamed`), an edit button (`aria-label` `forms.newEdit`, opens it via `onOpenDraft`) and × (`links.remove`; if `draftHasEntries`, first a dialog `forms.newDiscardTitle` / `forms.newDiscardBody` / `forms.newDiscard`, then `removeDraft`). A second button `forms.addNew` with the child form's name runs `addDraft(…, newId())` and opens the new draft; at `MAX_NEW_ROWS` drafts (across all fields) the button is hidden and `forms.newCap` shows. One open draft at a time, rendered with `SubformPanel` under the field. **Done** runs `draftMissing` plus the draft's parse errors → messages on its fields (`draftErrors`), else collapses (`onOpenDraft(null)`). **Remove** = × behaviour.
  - **Picker:** `LinkPicker` gets `selected` = `value` minus this field's draft ids. `onDone` → `next = mergePick(value, draftIds, r.ids, multiple)`; if a single link drops a draft that `draftHasEntries`, ask the discard dialog first; then `onDrafts(dropUnlinkedDrafts(drafts, field.id, next), { …values, [field.id]: next })`.
  - Without a usable sub-form the item renders exactly as today.
- [ ] **FormFill:** state `drafts: NewRowDraft[]`, `openDraft: string | null`, `draftErrors`, and a ref of draft parse errors (`${draftId}:${fieldId}`). Pass them to `FormFields`; child `canAssign` = `boot.caps.build || sub.table.access === 'edit'`.
  - `submit`: after the parent checks, block while any linked draft has `draftMissing` or a parse error (open the first, set its `draftErrors`, focus it); send `newRows: newRowsPayload(form, vals, drafts, boot.caps.build)`.
  - `fail(r)`: **first** `const { newRow } = errorTarget(r)`; if `newRow` matches a draft and the error is not `conflict` / `form`: open that draft; put the message on its field (`required` → `errors.required` on each of `r.names`; else `erpErrorText(t, r, undefined, locale)` on `r.field_id`, or the parent alert when the field is not in the child form); and under the parent link field `forms.checkNewRow` (name = `draftLabel` or `forms.newUnnamed`). Otherwise the existing branches run, with `erpErrorText(t, r, undefined, locale)` everywhere so a named `link_single` shows `errors.link_taken` under the parent field. `conflict` / `form` (parent **or** child form changed) → today's banner; `reloadForm` gets fresh `subforms`, keeps drafts whose `form.subforms[d.formId]` still exists (their values filtered to its visible items) and drops the others with their ids from `values`.
  - **Ids on retry:** draft ids are **kept** after any refusal (the call rolled back, so they are unused; regenerating them would break the `new_row` → draft mapping). The parent row id / op rules for `attempt.current` stay exactly as today.
  - **Saved panel:** when `r.data.new_rows?.length`, a line `forms.alsoAdded` with `names` = each new row's label (`linkRefLabel({ id, p, auto_no }, primary, ctx)` from `lib/erp/links.ts`, `primary` = the field `table.primary_field_id` in `form.linked[table_id]`) followed by ` (<table name>)`, joined with `، ` (fa) / `, ` (en). "Fill again" clears drafts, `openDraft` and `draftErrors`.
- [ ] **Checks:** `npx tsc --noEmit`, `npm run lint`, `npm run test:unit` all pass. Not checked by eye here (Task 6 e2e covers the flow).
- [ ] **Commit** `feat(erp): add new linked rows inline on forms`.

### Task 5: Grid and row panel — the named `link_single` sentence

**Files:** Modify `app/[locale]/(app)/erp/_components/grid/useRowSave.ts`, `app/[locale]/(app)/erp/_components/grid/useGridEditing.tsx`, `app/[locale]/(app)/erp/_components/row/RowFields.tsx`.

**Interfaces:**
- Consumes: Task 3 `linkTakenText` (`lib/erp/fieldForm.ts`); Task 0 `ErpError` clash keys.
- Today `useRowSave` keeps only the reason per cell (`errors: Record<key, SaveError>`) and both views print `t('errors.' + reason)`; the spec (A13) wants the grid to show the named sentence too.

- [ ] **`useRowSave`:** add `const locale = useLocale()` and state `texts: Readonly<Record<string, string>>` (same `${rowId}:${fieldId}` keys). Where the hook sets `errors[key] = reason` for an `invalid` result, also set `texts[key] = linkTakenText(t, r, locale)` when that is not null. Clear `texts[key]` everywhere `errors[key]` is cleared (`without(…)` calls in `save`, `dismiss`). Return `texts` beside `errors`.
- [ ] **`useGridEditing.tsx`** (cell error line, ~line 144) and **`RowFields.tsx`** (link list error `lerr`, ~line 91, and field error `err`, ~line 129): show `rs.texts[key]` when present, else today's text.
- [ ] **Checks:** `npx tsc --noEmit`, `npm run lint`, `npm run test:unit` pass.
- [ ] **Commit** `feat(erp): grid and row panel name both rows when a single link is taken`.

### Task 6: Demo seed + e2e

**Files:** Modify `scripts/seed-erp-demo.mjs`; Create `tests/e2e/erp-subforms.spec.ts`.

**Read first:** `scripts/seed-erp-demo.mjs` (`TABLES`, `uid`, `op`, `ensureField`, `seedRows`, the forms block at the end: it only checks Records forms), `tests/e2e/erp-forms.spec.ts` (admin session, own module / tables through `app_erp_*`, throwaway role and `999…` users, `M()` copy matcher, cleanup in `afterAll`: `app_cleanup_e2e_users`, `deleteRoleIfPresent`, retire the module).

- [ ] **Seed (idempotent, fixed `uid(...)` ids, runs only through the app's rpc as the script does today):** table Contacts (fa مخاطبان / en Contacts; Name primary, Mobile text, Title single_select Purchasing / Engineering / Management). Link Contacts."Current company" → Customers (`ensureField` with `reverse_id`, `multiple` false) and Contacts."Previous company" → Customers (`multiple` false). **Customers already has an active text field "Contact person" / «شخص تماس» (`customers.contact`)**, so the reverses are renamed (a separate idempotent `app_erp_save_field` on the reverse id when its name differs) to "Contact people" / «اشخاص تماس» (`multiple` stays true) and "Former contacts" / «مخاطبان پیشین» — see open question 2. Create forms on Contacts "New contact" (Name required, Mobile, Title) and on Customers "Add customer" (Name required, City, Contact people with `new_form` = New contact); the forms check reads `app_erp_forms` of each table. Two contacts, one linked to the first demo customer (through Current company). fa names with en names, as the existing seed.
- [ ] **e2e** `tests/e2e/erp-subforms.spec.ts` (pattern of `tests/e2e/erp-forms.spec.ts`; does **not** depend on the demo seed): `beforeAll` as admin through `app_erp_*`: own module, tables "E2E Customers" / "E2E Contacts", link E2E Contacts."Current company" → E2E Customers (`multiple` false; reverse on Customers renamed "Contact people", so the parent link is the **reverse** side as in the seed), forms "E2E New contact" (Name required, Mobile) and "E2E Add customer" (Name required, Contact people with `new_form`), customer A with contact C-taken linked, a free contact C-free; a throwaway role with `form` on both tables and one `999…` user. Steps (user, phone viewport): open E2E Add customer; "+ E2E New contact", Done on the empty draft shows the required error (`M('errors.required')`); fill Name; pick C-free; submit → Saved shows `M('forms.alsoAdded', …)` with the new name; through `app_erp_row` (admin) the customer's Contact people = C-free + the new contact, and the new contact's Current company = the customer. Second fill: pick C-taken → the `errors.link_taken` sentence naming C-taken, customer A and "Current company"; through `app_erp_rows` the contact count of E2E Contacts is unchanged. `afterAll` cleans up like `erp-forms.spec.ts`.
- [ ] Run against `:3502` (lead rebuilt it): `E2E_BASE_URL=<APP_ORIGIN> NEXT_PUBLIC_SUPABASE_ANON_KEY= npx playwright test tests/e2e/erp-subforms.spec.ts tests/e2e/erp-forms.spec.ts --workers=1` → PASS, then `npm run cleanup:e2e`. Run the seed twice (`npm run seed:erp`): the second run prints `created 0`. Commit `test(erp): sub-form demo seed and e2e`.

### Task 7: Lead wrap

- [ ] schema.sql patched per migration (done after Tasks 1 / 2); docs: REQUIREMENTS FR-102 (g2), DATA_MODEL (forms items `new_form`, submit `p_new`, detail keys `new_row` / `clash_*`), CHANGELOG, TASKS (A16 duplicate check, grid "+ Add new" later, A18 names vs row-level visibility, the reduced A19 lock test), CLAUDE.md gotcha (submit is 8-arg with `p_new`; `new_row` / `clash_*` detail keys; `app_erp_form` builds `subforms` through `private.erp_form_read`, never itself), AGENT-LOG. Then `/wrap-up` with review, no merge, no push.

## Lead calls (2026-12-08, after plan review)

1. **Same child form under two link items of one parent form:** accept the union (all those back-links hidden). Rare; an admin who needs a required back-link on each side makes two child forms. Noted in TASKS.
2. **Seed name:** keep "Contact people" / «اشخاص تماس»; the demo's old text field `customers.contact` stays (the owner may be testing with it).
