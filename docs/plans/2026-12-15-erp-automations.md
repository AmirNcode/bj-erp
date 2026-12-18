# ERP automations, assigned work, form access (FR-105) — plan

**Goal:** the owner sets up rules such as "Status = Bid creates the sales" in the app; people see what waits for them; a form can be limited to roles.

**Spec:** `docs/specs/2026-12-15-erp-automations-design.md` (approved). § and A/D numbers below point to it; read it with your task.

**Architecture:** rules run inside the save, in Postgres: the three save functions call `erp_auto_begin` (locks, old values) before the write and `erp_automate` (plan, confirm, write)
after it. The browser only repeats a save with the token it was given. Assigned work is a table kept by a trigger on `erp_rows`, read by one stable function.

**Worktree / branch:** `/Users/amir/Workspace/bj-automations`, `feat/erp-automations`, from `main` (lead creates it after the owner approves this plan; copy `.env.local`, clone `node_modules` with `cp -Rc`,
and commit this plan and the spec to the branch first: both are untracked on `main`, so a new worktree would not have them).

**Order:** 0 (lead) → 1 → 2 → 3a → 3b → 4 (SQL, one after another: they share `schema.sql` and redefine the same functions). 5 runs beside the SQL tasks. 6 ∥ 7 ∥ 8 ∥ 9 after 5 (they mock the actions, so they do not wait for SQL). 10 (lead) last.

## Global Constraints

- Task 0 writes every shared file: `lib/erp/types.ts`, `lib/supabase/types.ts`, `lib/actions/erp.ts`, `messages/{fa,en}.json`. Nobody else edits them; report a missing copy key or type.
- After Task 0 `npx tsc --noEmit` fails until Tasks 5 and 6 land. Tasks 5–9 are done when it reports no error in their own files.
- Live data is real. Migrations only add; no table, column or row is dropped. A CHECK may be replaced by a wider one (`erp_fields_type_check`, `erp_changes_entity_check`). The only functions dropped are the old signatures of `app_erp_create_row`, `app_erp_save_row`, `app_erp_submit_form`, re-created in the same file with
  the same grants (pattern: `supabase/migrations/20261208150001_erp_subforms_submit.sql:49`). The old app must keep working against the new schema: it calls by argument name without `p_confirm`.
- No new permission catalog key. Builder checks are `private.erp_can_build()`.
- Every new table: RLS on, `revoke all … from public, anon, authenticated`. Every new `private.*` function: `security definer` (unless immutable), `set search_path to ''`, revoked from public, anon,
  authenticated. Every new `public.app_erp_*`: revoked from public and anon, granted to authenticated.
- Redefine functions from their **current** body in `supabase/schema.sql`, never from an older migration. Read functions are `stable` and never write or lock (View as runs them read-only).
- Conflicts and the confirmation use `PT409`; never raise `40001` or `40P01`.
- A new reader of `erp_fields` types must handle `names`.
- UI: `docs/DESIGN.md` (Blueprint): `data-table` on every table, no `shadow-*`, no `text-[Npx]`, `max-md:h-11` touch targets, `Button pending`, copy through `useTranslations('erp')`.
  Names through `erpLabel(x, locale)`. Under View as (`useViewAs()`, `ctx.canEdit`, `ctx.canBuild`) no write control and no write call. `newId()`, never `crypto.randomUUID()`.
- Several implementers share the worktree. Touch only your files; never `git add -A`, `stash`, `reset`, `checkout`. Commit with `git add <files> && git commit -m "…" -- <files>` (retry if `index.lock` exists).
- The Docker VM has 2 GB: one clone at a time, no app build while a SQL task runs. Never touch db `postgres` of `:3501`. Never commit `.env.local`.

### SQL task rules (Tasks 1–4)

Test first; header style and `pg_temp.login` helpers as in `tests/sql/erp-forms-submit.sql`. From the worktree:

- `scripts/local-stack.sh clone fr105`; dump before with `docker exec bj-approvals-finance-db-1 pg_dump -U supabase_admin -s -O -d x_fr105 > <scratch>/before.sql`.
- Earlier tasks' migrations first, then yours: `scripts/local-stack.sh psql x_fr105 -1 -f - < supabase/migrations/<file>.sql`. Dump after, `diff -u`, `patch` only your hunks into `supabase/schema.sql`.
- `scripts/local-stack.sh sqltest x_fr105 <file>`, one file at a time (it stops at the first failure): your new files and every `tests/sql/erp-*.sql`. A file that fails must also be run on a clone without your
  migration before you call it pre-existing. A changed migration needs a fresh clone. End with `scripts/local-stack.sh drop fr105`.
- The clone of `:3501` holds no ERP tables or rows: every test builds its own fixture, and "for every row" means every fixture row. Live rows are checked in Task 10.
- An existing `erp-*.sql` file that asserts an exact JSON shape may be updated for a key your task adds, nothing else; name each such edit in your report.
- Done = every listed assertion exists and passes, `schema.sql` patched, one commit per migration.

## Review Focus

1. A repeated request (same `client_op`), two people saving Bid at once, or a retry after a lost answer creates one set of sales.
2. No path creates rows for an `ask` rule without the right token: grid, row panel, new row, create form, update form, sub-form row.
3. A refused, failed or cancelled save leaves nothing: no status, sale, run, history line or `erp_ops` result.
4. Nobody gains access: a rule's row is not "mine" (A14), a caller who can't see the target table learns only the new entries' names, a limited form is closed on every function.
5. Created names stay locked against a stale browser tab, not only in the editor; after the release the owner's tables, forms and rows are the same as before.

Each is pinned by a named test: 1 and 3 in Task 3b, 2 in Tasks 3b, 6 and 7, 4 in Tasks 1 and 3b, 5 in Tasks 2 and 10.

## Task 0 — lead: shared files

`lib/erp/types.ts`:

```ts
FieldType += 'names';  CellValue += NameItem[];  ComputedValue += NameStatus;
export type NameItem = { id: string; text: string };
/** computed[namesFieldId]: rows each name created; a name without rows is absent. Locked = any entry. */
export type NameStatus = Record<string, { row: string; table_id: string; deleted: boolean }[]>;
export type AutoTrigger = { field_id: string; values: string[] | boolean };
export type AutoSource = { t: 'field'; field_id: string } | { t: 'fixed'; value: CellValue } | { t: 'actor' } | { t: 'today' } | { t: 'name' };
export type AutoFill = { field_id: string; from: AutoSource[] };
export type AutoAction = { target_table_id?: string; link_field_id?: string; names_field_id?: string | null; fills: AutoFill[] };
export type Automation = { id: string; table_id: string; kind: 'create' | 'fill'; name_fa: string | null; name_en: string; trigger: AutoTrigger;
  action: AutoAction; ask: boolean; active: boolean; version: number; position: number; warnings: { k: 'inactive_person'; names: string[] }[] };
export type AutomationInput = Partial<Pick<Automation, 'id' | 'name_fa' | 'ask' | 'position'>> & Pick<Automation, 'table_id' | 'kind' | 'name_en' | 'trigger' | 'action'> & { client_op?: string };
type Named = { name_fa: string | null; name_en: string };
export type AutoNote = { k: 'no_option' | 'inactive_person'; field: Named; value: string };
export type ConfirmEntry = { rule: Named; why: 'reached' | 'names'; source: { table: Named; auto_no: number | null; title: string };
  trigger: { field: Named; value: Named | boolean }; target: Named; names: string[]; notes: AutoNote[] };
export type ConfirmPlan = { token: string; creates: ConfirmEntry[] };
export type CreatedRow = NewRowResult & { title: string };
export type SavedRow = ErpRow & { created?: CreatedRow[] };          // SubmitResult extends it
ErpRow += { by_rule?: true };                                        // made by a rule: created_by is not "mine" (A14)
ErpFormDef += { access?: { restricted: boolean; roles: string[] } }; // builder only
ErpTable += { work?: TableWork | null };
export type TableWork = { finished: { field_id: string; options: string[] } | null; reminders: { field_id: string; days: number }[] };
export type WorkRow = { id: string; table_id: string; title: string; new: boolean;
  due: { field_id: string; date: string; state: 'overdue' | 'due_soon' } | null };
export type WorkList = { rows: WorkRow[]; totals: { new: number; due_soon: number; overdue: number; all: number } };
HistoryEntry += { automation?: { id: string; active: boolean } & Named };
ErpError.code += 'confirm';  ErpError += { plan?: ConfirmPlan; cause?: ErpError; cause_field?: Named };
```

New `ErpReason`s: `too_many_names, name_twice, name_used, automation, row_needs_name, rule_trigger, rule_link, rule_link_single, rule_fill, rule_money, rule_chain, rule_default, too_many_rules, bad_work`.

`lib/actions/erp.ts` (all start with `requireCaller()`):

```ts
createRow(table, cells, id?, o?: { clientOp?: string; confirm?: string | null }): Promise<ErpResult<SavedRow>>
saveRow(id, baseVersion, schemaVersion, cells, o?: { clientOp?: string; confirm?: string | null }): Promise<ErpResult<SavedRow>>
submitForm(a & { confirm?: string | null }): Promise<ErpResult<SubmitResult>>
listAutomations(tableId): Promise<ErpResult<Automation[]>>      saveAutomation(p: AutomationInput): Promise<ErpResult<Automation>>
retireAutomation(id, active): Promise<ErpResult<null>>          setFormAccess(formId, restricted, roles: string[]): Promise<ErpResult<null>>
saveTableWork(tableId, work: TableWork): Promise<ErpResult<null>>
erpWork(offset: number, limit: number): Promise<ErpResult<WorkList>>    erpSeen(rowId: string): Promise<ErpResult<null>>
```

`lib/supabase/types.ts`: the matching RPCs. Copy (fa + en): `erp.types.names`, `erp.typeDesc.names`, the new reasons in `erp.errors`, `erp.names.*` (editor and lock), `erp.auto.*` (rule list, rule form, confirmation from §5.4,
created message, "by automation {name}"), `erp.work.*` (list, tile, settings, states), `erp.forms.who*`. `errors.automation` = `"{rule}" could not run: {cause}`. Every Farsi line is a draft the owner corrects on the test stack.
Counts in copy take two arguments: `n` = the number already formatted with `formatNumber`, `count` = the number itself (plural choice in English; pass both). `errors.name_twice` / `name_used` / `rule_chain` take `names`, `rule_fill` / `rule_money` / `rule_default` take `field`.
`errors.row_needs_name` = "Give this row a name first." `erp.work.settings` = "Assigned work" / «کارهای محول‌شده».

`app/[locale]/(app)/erp/_components/forms/FormFields.tsx`: only add `export` to `function FieldInput` (Tasks 7 and 8 run side by side and Task 8 imports it; Task 7 owns the file afterwards).

Commit.

## Task 1 — SQL: who can use a form (§7)

Files: create `supabase/migrations/20261215120000_erp_form_access.sql`, `tests/sql/erp-form-access.sql`; modify `supabase/schema.sql`.

- `erp_forms.restricted boolean not null default false`; `erp_form_access(form_id → erp_forms on delete cascade, role_id → roles on delete cascade, primary key both)`.
- `private.erp_can_form(p_form uuid) returns boolean`: true for `erp_can_build()` or `erp_can(table,'edit')`; otherwise `erp_can(table,'form')` and (not restricted, or one of the caller's `user_roles` is listed).
  It does not look at `active`; callers keep their own active checks.
- Replace the form-level `erp_can(<form's table>, 'form')` checks with it in: `app_erp_bootstrap` (`forms`), `app_erp_forms` (filter each form; the table check stays), `private.erp_form_read`, `app_erp_form_rows`,
  `app_erp_submit_form` (the form, and each child form), and the sub-form list in `app_erp_form` (a child the caller can't use is left out, so the client shows the plain picker).
- `app_erp_set_form_access(p_form uuid, p_restricted boolean, p_roles uuid[])`: builder only; locks the form row `for update` and no table (submit locks form, then tables); roles of the caller's company, no repeats (`bad_value`); does not change `erp_forms.version`; logs entity `access`, entity_id = form, only on a
  real change. `private.erp_form_json` gains `access: {restricted, roles}`; strip it from what a non-builder receives (`app_erp_forms`, `app_erp_form`).

Tests: unrestricted = as today; restricted + listed role can list, open, pick rows and submit; restricted + other role gets `erp: forbidden` (42501) from `app_erp_form`, `app_erp_form_rows`, `app_erp_submit_form`, and the form is
absent from bootstrap and `app_erp_forms`; a child form the caller can't use is absent from `subforms` and refused in `p_new`; Edit holder and admin always pass; deleting the last role leaves it closed; version unchanged; a non-builder
call to `app_erp_set_form_access` is refused and no non-builder answer holds `access`.

## Task 2 — SQL: the Name list field type (§4, A6)

Files: create `supabase/migrations/20261215120001_erp_names_type.sql`, `tests/sql/erp-names.sql`; modify `supabase/schema.sql`.

- `erp_fields_type_check` + `names`. Extend the hard-coded type lists that must accept it: `app_erp_save_field`, `app_erp_change_type` (answers `type_unsupported` both ways), `erp_query_where` (`empty`, `not_empty` only),
  `erp_query_search` (a cell whose names contain the text by `erp_name_key`). Lists that must keep refusing it: lookup / rollup targets and rollup conditions in `erp_field_config`, formula reads, `app_erp_set_primary`, sort. `erp_field_config` returns `{}`.
- `private.erp_cell`: array of objects with exactly `id` (uuid) and `text`; ids stored lower-case; text through the same trimming as `text`; blank → `bad_value`; over 200 → `too_long`; over 20 items → `too_many_names`; two equal by `erp_name_key` → `name_twice` with the name;
  repeated ids → `bad_value`. An empty array = no value (key absent), so `erp_form_missing` and "empty" work unchanged.
- `erp_automation_runs` is created here (Task 3b fills it), because the lock needs it: `id, company_id, automation_id, source_row, names_field_id, name_id, target_table_id, created_row, at, actor`; no foreign key on `automation_id` yet (Task 3a adds it);
  `create unique index … (source_row, names_field_id, name_id, target_table_id) nulls not distinct where names_field_id is not null` and `… (automation_id, source_row) where names_field_id is null` (Postgres is 15.8).
- `erp_row_save`: for a changed `names` cell, each old name with a run for (row, field, name): its text changed → `name_used` with that name; dropped while any of its created rows is not deleted → `name_used`; dropped when all are deleted → allowed.
- `erp_computed`: for each `names` field, per row, the `NameStatus` object (runs with `name_id` null are left out); key absent when no name has a run. It then reaches every reader (rows, row, save results).

Tests: 0 / 1 / 20 / 21 names, blank, 200 / 201 characters, Persian and Arabic letter variants of one name → `name_twice`; filter, search; not primary, not sortable, not a lookup target, no type change; required on a form refuses `[]`; with a hand-inserted run:
edit refused, drop refused, drop allowed after the created row is deleted, a save of another name beside a locked one works; `computed` shape exactly as `NameStatus`.

## Task 3a — SQL: rules, their checks and guards (§5.1, §5.2, §5.5)

Files: create `supabase/migrations/20261215120002_erp_automations_schema.sql`, `tests/sql/erp-automations-schema.sql`; modify `supabase/schema.sql`.

- `erp_automations` (§5.1), jsonb shapes = `AutoTrigger` / `AutoAction`; FK from `erp_automation_runs.automation_id`. `erp_rows.automation_id uuid null`; `erp_changes.automation_id uuid null`; entity check + `automation`.
- `private.erp_automation_check(p_id uuid) returns void` validates one stored rule against the fields as they are now. Reasons, each with `field_id` where there is one:

| Check | Reason |
|---|---|
| trigger field active, single_select or checkbox, on the rule's table; at least one option and every chosen option active; checkbox value true or false | `rule_trigger` |
| target table and module live; `link_field_id` an active link on the target whose other end is an active field of the source table; not itself filled | `rule_link` |
| with a name list: the source-side link field allows several | `rule_link_single` |
| `names_field_id` an active `names` field of the source table | `rule_trigger` |
| each target field active, writable, filled once, and not a name list; source and target types as §5.2; several sources only into a person field with `multiple`; a person or link field with `multiple` can't go into a single one; a copied link whose other end allows one row only is refused when the rule has a name list; `{t:'name'}` only in a create rule; fixed passes `private.erp_cell(field, value, value)` (the third argument lets a person who turned inactive or a hidden city pass; check separately that each person belongs to the company), is not empty (yes/no may be `false`) and is never used for link fields; a City fill needs its Province filled by the same rule | `rule_fill` |
| money needs its currency (§5.2) | `rule_money` |
| A17, both directions, against every other active rule **and itself**: a rule may not write a trigger value into a watched field, and may not copy into a watched field at all; a fixed value that triggers nothing is fine | `rule_chain` + `names` = the other rules |
| A18: the trigger field's default is not a trigger value of an active create rule | `rule_default` |

- `app_erp_save_automation(p jsonb)` (builder; `erp_op_get/put`; lock the modules of the source and target tables `for share`, then both tables with `erp_lock_tables(update)` (module before table, as `app_erp_save_table` does; this is what makes the retire guards below race-free); names per the ERP name rules, unique per table → `name_taken`; ≤ 20 rules per table → `too_many_rules`; a create rule with a text primary field in the
  target and no fill for it gets `{t:'name'}` added; version + 1 on a content change; logs entity `automation`; an inactive rule is saved without A17 / A18), `app_erp_retire_automation(p_id uuid, p_active boolean)` (same locks; turning on runs the check),
  `app_erp_automations(p_table uuid)` (builder; by position; with `warnings`).
- Guards (§5.5): `private.erp_field_users` also returns `<table> › <rule>` for active rules that use the field as trigger, name list, link (either end), fill target or source. `app_erp_save_field`, when the config changes, runs `erp_automation_check` on every active rule using that
  field before and after the write. A rule that passed before and fails after refuses the save: `rule_default` passes through, anything else becomes `in_use` with the rule's name. A rule that already failed (a currency switched off since) blocks nothing. That covers retired options, a changed currency field, "several" switched off, and defaults. `app_erp_retire_table` / `app_erp_retire_module`: `in_use` when an active rule of a table that
  stays live creates rows in a table being retired, checked after the table / module row is locked.

Tests (`erp-automations-schema.sql`): each row of the check table refused with its reason and accepted when right; A17 from both sides, with a copy, a trigger value and a harmless fixed value; A18 from both sides; each `in_use` guard names the rule and lets go once the rule is off; a fixed person who turned inactive gives
a warning, not a refusal, and does not block an unrelated field edit; a non-builder is refused on all three functions; under a read-only transaction `app_erp_automations` reads and the two writers fail with 25006.

## Task 3b — SQL: running the rules (§5.3, §5.4, §5.6, A14)

Files: create `supabase/migrations/20261215120003_erp_automations_run.sql`, `tests/sql/erp-automations-run.sql`, `tests/sql/erp-automations-race.sh`; modify `supabase/schema.sql` and `tests/sql/erp-subforms-submit.sql` (its two static checks name the old 8-argument `app_erp_submit_form`; add `,text`.
They also require exactly two `private.erp_op_get` calls in its body, and `for no key update` before the second call and before `private.erp_row_create`: keep both true).

- `private.erp_auto_begin(p_saves jsonb, p_update uuid[] default '{}', p_share uuid[] default '{}') returns jsonb`. `p_saves` = `[{row, table_id, new: boolean, cells}]`.
  Rules that can matter = active rules of those tables whose trigger field or name list is a key of `cells`. None → returns null and locks nothing (the normal path).
  Otherwise lock once, uuid order, with its own loop like step 5 of `app_erp_submit_form` (`erp_lock_tables` takes the stronger `for update`): `p_update`, source tables and create targets `for no key update`; `p_share`, targets of the request's link fields and of link fills `for share`. **This must come before the row write:** `erp_row_save` takes its table `for share`, and raising that to
  `no key update` later would deadlock two people saving Bid. Then read the rules again; if one now needs a table outside the locked set, raise `erp: conflict` `{"reason":"busy","conflicts":[]}`. Return `{rules: [{id, version}], old: {<row>: cells | null}, sent: {<row>: cells}}` (not null once anything was locked, even if no rule is left).
  - Every writer of `erp_rows.cells` holds at least `share` on the row's table first (`erp_row_create`, `erp_row_save`, `app_erp_delete_rows`, and the builder functions with `for update`), and `share` conflicts with `no key update`. So old cells read **after** the lock are the state before this save. The function must be
    `volatile` and read them in a separate statement after the lock: a `stable` function or a single statement would see the older snapshot. `erp_link_set` changes rows of `share`-locked tables, but only their version, never `cells`.
  - Two sessions running rules on overlapping tables queue on these locks. One deadlock stays possible: a rule run locks rows of `share`-locked link targets (a customer, say) in several batches, against a save or delete from another table touching the same rows. Postgres breaks it and it must surface as `busy`
    (the browser retries once). So this function and `erp_automate` catch `deadlock_detected` and raise `erp: conflict` `PT409` `busy`, as `erp_row_save` does.
- `private.erp_automate(p_ctx jsonb, p_rows uuid[], p_confirm text) returns jsonb` (the `created` array, `[]` when nothing ran): steps 1–4 of §5.3 over `p_rows` with the rules in `p_ctx` only. It takes no `client_op` on purpose, see Writes.
  - Which rules fire for which row is decided once, before any fill runs.
  - "Reached": new row → the value is in `sent`, matches, and is not the field's own default (create forms always send defaults, so a sent default is not "typed in", A1); existing row → at a trigger value now and not before; for a `fill` rule also when it moved from one chosen value to another. Checkbox `false` = key absent or false, and a new row never reaches `false`.
  - Names to create: reached → every name without a run for this source, list and target; already there → names whose id is not in the old cell and has no run. D5 only on reaching, with an empty list and no unnamed run; its text is the row's own name, else `#<auto_no>`, else `row_needs_name` (raised as itself, not wrapped, and without `field_id`, so every screen shows it).
  - A text primary field of the target without a fill gets `{t:'name'}` here too: the owner may have changed the primary field since the rule was saved.
  - Values: an empty source sends an explicit `null`, so the target's default does not step in. Unmatched option or inactive person → value left out + an `AutoNote`. Link to the source: id list on the owner side, `{added, removed: []}` on the other.
  - Order: run the `fill` rules, build the create plan from the re-read source rows, then confirm, then create. A refused confirmation rolls the fills back with everything else.
  - Token = `md5` of the plan's `jsonb::text`: per entry rule id, version, source row, target table, name ids, names, cells to write, notes. No generated row ids. If any entry's rule has `ask` and `p_confirm` is distinct from the token: raise `erp: confirm`, `PT409`, detail = `ConfirmPlan`, listing every entry (those of rules without `ask` too).
  - Writes: `erp.automation_id` set to the rule, then `private.erp_row_save` for fills (current version, current schema version, null `client_op`) and `private.erp_row_create` for rows, **also with a null `client_op`**: given the request's own, it would find the source row's stored answer, return that and create nothing. Insert the run; setting cleared after each rule. `erp_row_create` stores `erp.automation_id` on the row.
    Nothing here calls `erp_automate` again (A2).
  - Errors inside a rule: any `PT409` (`busy`, `erp: confirm`) and `row_needs_name` pass through; everything else → `erp: invalid input` with `{reason:'automation', names:[<rule>], cause:<inner detail>, cause_field:{name_fa,name_en}}`. `names` and `conflicts` are cut from `cause` when the caller can't view the target table: they can hold titles of its rows.
- `erp_log` writes `automation_id` from the setting and, when it is set, no `form_id`.
- The three save functions with `p_confirm text default null` last (drop the old signature first, so each keeps one overload; `app_erp_use_today_rate` calls `app_erp_save_row` with four positional arguments and keeps working). For a new row set `p_id` / `p_row` to `coalesce(…, gen_random_uuid())` before `erp_auto_begin`, which needs the id. Steps: access check → `erp_op_get` (stored answer → return it, no rule runs) → `erp_auto_begin` → `erp_op_get` again → the write → on forms, required checks → `erp_automate` → when `created` is not empty or a fill ran, answer =
  `erp_row_out` of the re-read row, plus `new_rows` on forms, plus `created` (`CreatedRow`, `title` from `erp_row_title`) → replace the `erp_ops` result, as step 9 of `app_erp_submit_form` does. In `app_erp_submit_form`, when `erp_auto_begin` returned a context it has already locked step 5's
  sets (pass them in `p_update` / `p_share`); `p_rows` = the parent and the new sub-form rows.
- A14: `private.erp_row_mine` and `created` in `app_erp_my_rows` need `automation_id is null`; `erp_row_json` adds `by_rule: true` when it is set. `app_erp_row_history` returns `automation`.

### Tests

`erp-automations-run.sql`, with an Inquiries / Sales / Offers fixture shaped like §8:
- No token → `erp: confirm`; status, sales, runs, `erp_changes`, `erp_ops` counts and the tables' `auto_seq` unchanged (only the `seq` sequence may skip); the detail names the inquiry by number. Right token → saved; wrong or stale token (a copied cell changed in between) → a new plan and a new token.
- 0 names → one sale with the inquiry's name, then with `#no`, then `row_needs_name`; 1, 3 and 20 names; the sale holds Inquiry no., customer, deadline, both people, and links back; created rows' defaults apply only to unfilled fields.
- Same `client_op` again, with the token and without it → the same answer, the same number of sales; also after a refused confirmation and then a confirmed one. Leaving and returning to Bid → nothing new. A new name at Bid → exactly one more, with `why: 'names'`. One unnamed sale, then two names → two more (A7). The list emptied at Bid → nothing created (A5). Names typed while the rule was off wait for the next reach. A rule replaced by a new one into the same table → nothing twice.
- Unlinked sale → not created again. Deleted sale → name removable, not created again.
- Every source and field type of §5.2: text types and auto-number into text, number, date, both lists (by either language's name), yes/no, money with its currency, Province with City, a copied link on either side, several person sources merged without repeats; a trigger with two values; a yes/no trigger on true and on false.
- A sale born with a default that is a fill rule's trigger value fires nothing (A2); a create form that sends such a default fires nothing (A1). Offers copy Inquiry no. on from the sale (A21).
- Two stages creating in one Tasks table without a list → one each. Fill: date, actor, repeat overwrites, Bid → No bid with both chosen refreshes them (while a create rule with two chosen values creates nothing more), History keeps the old value and carries `automation`, not `form`.
- All save paths: grid save, new row typed with Bid, create form, update form, sub-form row, and a form with two source rows → one confirmation with two entries; each without a token is refused.
- Caller with no access to Sales causes it; `created_by` = caller; `erp_row_mine` false; true once assigned. Unmatched option, inactive person → notes. A rule that breaks at run time → `automation` with rule name and cause, nothing kept. `ask = false` → no confirmation; a fill rule alone never asks. A saved `today` rate (`app_erp_use_today_rate`) still works. One overload of each save function; under a read-only transaction a save fails with 25006.
- A table without rules: the result and lock behaviour of the existing `erp-*.sql` files unchanged.

`erp-automations-race.sh <db>` (a real two-session test; commits only inside the throwaway clone): session A saves Bid with its token and sleeps 2 s before commit, session B saves Bid on the same row meanwhile, then the same with two different rows, then the same `client_op` twice at once; expects the right number of sales, no
deadlock and no hang. Last, B changes the link from another table to the customer that A's rule copies: each session succeeds or gets `PT409` `busy`, never `40P01`, and no half-saved row. Print `PASS` / `FAIL`; refuse any db not named `x_*`.

## Task 4 — SQL: assigned work (§6)

Files: create `supabase/migrations/20261215120004_erp_assigned_work.sql`, `tests/sql/erp-assigned-work.sql`; modify `supabase/schema.sql`.

- `erp_assignments` (§6.1; FK to `erp_rows` and `profiles` on delete cascade; index on `user_id`). Trigger on `erp_rows` after insert, or update of `cells` / `deleted_at`: compare the wanted set (same rule as `private.erp_is_assigned`, joined to `profiles`: an old cell may hold an id without a profile, and the foreign key must not break a save or the migration) with the stored one and insert or delete only the difference, so builder rewrites of
  cells never make a line "new" again. `assigned_by = auth.uid()`.
- `private.erp_assign_rebuild(p_table uuid)`: same comparison, set-based, added lines get `seen_at = now()` (A13). Called at the end of `app_erp_save_field` when a person field's `assign` or `multiple` changed, and of `app_erp_retire_field` / `app_erp_change_type` for a person field. The migration fills existing rows the same way.
- `erp_tables.work jsonb null`; `app_erp_save_table_work(p_table uuid, p jsonb)` (builder; shape `TableWork`; `finished` = active single list + active options; ≤ 3 reminders, active date fields, no repeats, days 0–60; else `bad_work`; logs entity `table`). `erp_table_json` adds `work`. `erp_field_users` and the option check in
  `app_erp_save_field` also protect what `work` uses. Its entry in `names` is `<table> › #work`; `erpErrorText` (Task 5) puts the words in the reader's language.
- `app_erp_seen(p_row uuid)`: sets the caller's own `seen_at`; no line → does nothing; needs `erp_can(table,'view')`.
- `app_erp_work(p_offset int default 0, p_limit int default 20)` stable, limit 1–100, returns `WorkList` (§6.3); `erp: forbidden` without `private.erp_reader()` (test accounts included). `new` = `seen_at is null and assigned_by is distinct from user_id`. Today = `(now() at time zone 'Asia/Tehran')::date`, taken in one
  `private.erp_due_state(p_date date, p_days int, p_today date)` (immutable) so tests can pass a day. Access is checked once per table, not per row.

Tests: lines follow add, remove, re-add, several people, delete row; equal to `erp_is_assigned` for every fixture row; lines deleted by hand and rebuilt come back as seen (the migration's own fill runs the same function); a person id without a profile is skipped; person multiple ↔ single and other builder rewrites leave `seen_at` alone; `assign` switched on → all seen; a rule's sale assigns its people, new for them but not for the person who set Bid; own assignment not new;
seen clears it for the caller only; finished rows leave list and totals; a person who loses table access loses the rows; due states for day −1, 0, `days`, `days + 1` and the earliest of two reminders; order as §6.3; under View as `app_erp_work` reads and `app_erp_seen` fails with 25006; guards on retired fields and options.

## Task 5 — pure TypeScript and the shared pieces (beside Tasks 1–4)

Files: modify `lib/erp/{cellInput,columnMove,errors,fieldForm,fieldTypes,format,forms,history,links,prefs,query}.ts` as needed and their `tests/unit/erp-*.test.ts`; create `lib/erp/{names,confirm,automationForm,work}.ts`, `app/[locale]/(app)/erp/_components/AutomationConfirm.tsx`,
`_components/grid/editors/NamesEditor.tsx`, `tests/unit/{erp-names,erp-confirm,erp-automation-form,erp-work}.test.ts`, `tests/unit/{erp-names-editor,erp-automation-confirm}.test.tsx`; modify `app/[locale]/(app)/erp/layout.tsx` (provider only).

- `names` in every `Record<FieldType, …>`: group `choices`, icon `ListPlus`, keywords `Name list فهرست نام‌ها`; filter ops `empty, not_empty`; not sortable; `TARGETS.names = []`; not a lookup / rollup / formula target. `displayCell` = the texts joined (`، ` in fa, `, ` in en); history the same.
- `names.ts`: `parseNames(items: NameItem[]): { ok: true; value: NameItem[] | null } | { ok: false; reason: ErpReason; index: number }` (trims, drops blank boxes, `too_many_names`, `too_long`, `name_twice`; empty → null); `nameLock(status: NameStatus | undefined, id: string): 'open' | 'created' | 'deleted'`.
- `errors.ts`: message `erp: confirm` → `{ code: 'confirm', plan }`; parse `cause` (recursively) and `cause_field`. `erpErrorText`: reason `automation` → `errors.automation` with the rule name and the cause's own sentence, its field named from `cause_field`. A `names` entry ending in ` › #work` → ` › ` + `t('work.settings')`.
- `confirm.ts`: `runWithConfirm<T>(run: (confirm: string | null) => Promise<ErpResult<T>>, ask: (plan: ConfirmPlan) => Promise<boolean>): Promise<ErpResult<T> | { ok: false; code: 'cancelled' }>`: asks again when the answer is a new plan; a thrown request error is passed on, not turned into a cancel. `confirmCopy(t, plan, locale): { title: string; groups: { line: string; names: string[]; notes: string[] }[]; footer: string; button: string }`:
  groups per source row; title names the table when all entries share one, else "Create {n} entries?"; line = `<table> #<auto_no>` or the row's title (§5.4); `why: 'names'` has its own line.
- `AutomationConfirm.tsx`: `AutomationConfirmProvider` (in the ERP layout, inside `ErpBootstrapProvider`), `useAutomationConfirm(): (plan: ConfirmPlan) => Promise<boolean>` (without a provider: resolves `false`), `useCreatedToast(): (created: CreatedRow[] | undefined) => void` (links `/erp/t/<table>?row=<id>` only for tables in `boot.tables`).
  The dialog uses `ModalContent`; focus starts on Cancel; Escape and outside press = Cancel; a second plan while open replaces the first; works opened over the row panel.
- `NamesEditor({ value, status, onChange, label, locale, invalid, describedBy, autoFocus }: { value: NameItem[]; status?: NameStatus; onChange: (v: NameItem[]) => void; … })`: one box per name; Enter adds the next box; Add at 20 is disabled with the reason; created = read-only with lock and reason; deleted = marked, removable, not editable.
- `forms.ts`: `isEmptyValue([])` already true for names; `rowValues`, `changedCells`, `createCells` carry `NameItem[]`.
- `automationForm.ts`: `compatibleSources(target: ErpField, sourceFields: ErpField[]): ErpField[]`, `emptyAutomation(tableId: string, kind: 'create' | 'fill'): AutomationInput`, `validateAutomation(a: AutomationInput, source: ErpField[], target: ErpField[] | null): Partial<Record<string, ErpReason>>` (keys `name_en`, `trigger`, `target`, `link`, `names`, `fill.<field_id>`), same
  rules as Task 3a's check table (read it there) except A17 / A18, which only the server knows.
- `work.ts`: `workSummary(t, totals, locale): string` (zero parts left out; all zero → "No new items"), `validateWork(w: TableWork, fields: ErpField[]): ErpReason | null`.

Tests: every rule above, fa and en; `runWithConfirm`: confirmed, cancelled, changed plan → asked twice and the second token sent; the dialog: focus on Cancel, Enter at once cancels, Escape cancels, notes shown. Run `npm run test:unit -- tests/unit/erp-`.

## Task 6 — grid and row panel

Files: `app/[locale]/(app)/erp/_components/{grid,row}/**` except `editors/NamesEditor.tsx`, `_components/TableView.tsx`, `tests/unit/erp-place-cells.test.tsx`; create `tests/unit/erp-row-confirm.test.tsx`.

- `useRowSave`: one `clientOp = newId()` per save, kept through the busy retry and the confirmation; save through `runWithConfirm`. **`confirm` is also PT409: handle it before the conflict branches.** The cell shows the new value and stays pending while the dialog is open; Cancel puts the old value back with no error text, outcome `'cancelled'`
  (new member of `SaveOutcome`). On success call the created toast; when a created row belongs to this table, refetch. `addRow` (`useGridEditing.tsx`, keeps its `newId()` row id for every attempt) and the checkbox path go through the same helper. No retry silently confirms.
- `CellEditor` (grid popover and panel): `names` edits with `NamesEditor`, status from `row.computed[field.id]`; saves on close or Done, not per key; Escape discards. Backspace / Delete in the grid does not clear a list that has a locked name.
- `CellView`: chips; a created name links to its row when its table is in `boot.tables`, with a lock icon and a label for screen readers; deleted names are struck through. `PhoneList` shows the same text.
- `RowPanel`: after a row loads and not under View as, `erpSeen(row.id)` once per row (its result is ignored); `mine` also needs `!row.by_rule`. `RowHistory`: `t('auto.by', { name })` where `viaForm` is shown.

Tests (mock all used actions, `erpSeen` included): confirm → second call has the same `clientOp` and the token; cancel → old value, no error, one call; a real conflict still shows `ConflictNote`; locked name survives Delete; seen is not called under View as.

## Task 7 — forms

Files: `app/[locale]/(app)/erp/_components/forms/**`, `tests/unit/{erp-form-defaults,erp-subform-fill}.test.tsx`; create `tests/unit/erp-form-confirm.test.tsx`.

- `FieldInput` in `forms/FormFields.tsx` is already exported (Task 0) and Task 8 imports it: keep its props as they are.
- `FieldInput` handles `names` with `NamesEditor`; its value counts as empty when no box has text.
- `FormFill`: submit through `runWithConfirm`. **The new `rowId` / `op` made after a failed attempt must not happen on `confirm` or `cancelled`:** the same `attempt.current` goes out again. Cancel keeps the form open with everything typed, sub-form drafts included, and no error. `fail()` shows an `invalid` error whose `field_id` is not a visible item as the alert, not on a field nobody sees. The saved screen lists `created` beside `new_rows`.
- An update form that has loaded its row calls `erpSeen` (not under View as). A form the caller may not use already answers 404 in `f/[formId]/page.tsx`; a `forbidden` on submit shows as the form's alert. Nothing to add for either.
- `FormBuilder`: **Who can use this form** (§7): everyone with Form access, or only chosen roles; roles from `erpAccess(tableId)` with ERP and level `form`, plus any already chosen; a chosen role that no longer has Form access is marked. Save sends `saveForm` first, then `setFormAccess` when it changed; nothing chosen while limited → a warning that only Edit holders can use it.

Tests: confirm, cancel (same `clientOp` and `rowId` after a second Submit, typed values kept), created list shown, names input submitted as `NameItem[]`, access saved only when changed.

## Task 8 — builder: automations, assigned work, field dialog

Files: `app/[locale]/(app)/erp/_components/build/**`, create there `AutomationsList.tsx`, `AutomationDialog.tsx`, `FillRows.tsx`, `TableWorkDialog.tsx`; create `tests/unit/erp-automation-dialog.test.tsx`.

- `TableMenu`: actions `automations` and `work` after `forms`; `useBuilderUi` opens them.
- `AutomationsList` (pattern `FormsList`): name, "When {field} is {values}", what it does, On / Off, warnings; New, Edit, Turn on / off. Empty state says what a rule does in one sentence.
- `AutomationDialog`: names; trigger field (single lists and yes/no only) and values; Create rows / Fill in fields; target table; link field (only links between the two tables; preselected when there is one; none → a sentence telling the owner to add a link field first); name list (optional); **Ask before creating**; `FillRows`.
  `FillRows`: one line per target field: source kind, then the source field, or the target field's own editor (the `FieldInput` component exported by `../forms/FormFields`, not the type of the same name in `lib/erp/types.ts`) for a fixed value; "add another source" only for a person field with several people. Only compatible choices are offered. Target fields come from `erpTable(targetTableId)`.
  Server errors show beside the line they are about, through `erpErrorText`.
- `TableWorkDialog`: finished field and options, up to 3 reminders (date field, days, default 3).
- `FieldDialog`: `names` has no options. `rule_default` and `in_use` show under the option list or default.

Tests: building "Bid → Sales" of §8 sends exactly the expected `AutomationInput` (trigger, names, Inquiry no. from the auto-number, a fixed person, Follow-up from a field); incompatible sources are not offered; a server `rule_chain` shows the other rule's name; under View as nothing is offered.

## Task 9 — "Assigned to me" and the Home tile

Files: `app/[locale]/(app)/erp/page.tsx`, `_components/ErpHome.tsx`, create `_components/AssignedWork.tsx`, `app/[locale]/(app)/home/ErpWorkCard.tsx`, `tests/unit/erp-assigned-work.test.tsx`; modify `app/[locale]/(app)/home/page.tsx`.

- `page.tsx` loads `erpWork(0, 20)` and passes it on. `AssignedWork`: `data-table` above the modules (§6.3), name links to `/erp/t/<table>?row=<id>`, dates with `formatJalali`, states as words and not colour alone, Load more, hidden when empty, a list on phones.
- `ErpWorkCard` is a **server** component in its own `Suspense` (pattern `SalesDeadlinesCard`): the root layout strips the `erp` messages from the browser, so it uses `getTranslations('erp.work')`. Rendered when `can(perms, 'erp', 'read')` and the call succeeds (a test account gets `forbidden` → nothing). Text from `workSummary`; the whole card links to `/erp`.

Tests: list rows, order kept as served, badges, empty → not rendered, Load more appends; summary wording is in Task 5.

## Task 10 — lead

1. Review each diff as it lands; `tsc`, lint, full Vitest, `npm run build`, `node scripts/audit-gate.mjs`, `npm run test:deploy`.
2. Release dry run on a restore of the newest live backup (`~/Backups/bj-erp`), through `bj_apply_migrations`. Before and after: per ERP table the row count and `md5` of rows, cells, fields, forms, links and access, `restricted` and the new columns left out: identical. `erp_assignments` equals `erp_is_assigned` for every live row, every line seen. Then every `tests/sql/erp-*.sql` and the race script.
3. `tests/e2e/erp-automations.spec.ts` (model `erp-forms.spec.ts`): §8 end to end — New Inquiry limited to the BDM role, two names, Cancel in the grid and in a form, confirm, the sales with the inquiry number, a third name later, a locked name, Technical offer revision 0, then tile and list for the assigned person. The `:3502` stack is
   down; run on `:3501` after `scripts/local-stack.sh use <worktree>` and `deploy fr105`, with `ERP_ENV_FILE=<main>/.bj-deploy/approvals-finance/.env ERP_BASE_URL=http://127.0.0.1:3501`. It uses its own module and `999…` users and removes them. Rerun the seven existing `erp-*.spec.ts` (they read the admin's email from db `erp`; the new spec reads it from `postgres`, the DB behind `:3501`).
4. Look at the dialog, rule form, Assigned to me and tile in fa and en, phone and desktop.
5. Docs per §11 (in CLAUDE.md also the line that says `app_erp_submit_form` has 8 args with `p_new` last), `/wrap-up` with review. Stop before merge for the owner's test on `:3501`.

## For the owner to confirm with this plan

1. **Moving between two chosen values** (spec silent). With "Status = Bid or No bid → decision date and decided by", changing Bid to No bid runs a **Fill in fields** rule again, so the date and person
   are those of the latest decision. A **Create rows** rule does not run again. Built this way in Task 3b unless the owner says otherwise.
