# Sales record fields: table editing + Excel import / export (FR-100) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Settings › Fields › Record fields becomes an in-place editable table (Edit / Save / Discard, new rows at the bottom, Active column, Values for List), with Excel export (built-ins included) and import (add + update, built-ins skipped), behind two new role permissions.

**Architecture:** One forward-only migration: two catalog keys + grant, a private helper `private.sales_field_apply` (today's single-field save body + the type-in-use rule), a new all-or-nothing `public.app_sales_save_fields(p_rows, p_import)`, `app_sales_save_field` rfp gate moved to `sales_fields`, bootstrap adds `used` per rfp field and caps `fields` / `fields_io`. UI: a new `RecordFieldsTable` client component replaces `FieldsEditor` + `FieldDialog` in `SettingsView.tsx`; a new `FieldsIo` component (Export button + Import dialog); pure helpers in `lib/sales/fieldEdit.ts` + `lib/sales/fieldImport.ts`; Excel through `lib/sales/xlsx.ts`.

**Tech Stack:** Next.js 16 App Router, TypeScript, next-intl (fa default RTL + en), self-hosted Supabase (function-only Sales API, `security definer`), Vitest, psql SQL tests, Playwright.

**Spec:** `docs/specs/2026-11-30-sales-record-fields-bulk-design.md` (D1–D14). Each task below restates the rules it needs.

**Order:** Task 0 (lead) → Tasks 1 and 2 (independent, may run in parallel) → Task 3 → Task 4 → Task 5 → Tasks 6–7 (lead).

## Global Constraints

- Read `CLAUDE.md` first; every gotcha applies. Worktree `/Users/amir/Workspace/bj-fields`, branch `feat/sales-fields-bulk`. Before `npm run build` in the worktree: `cp -Rc ../bj/node_modules node_modules` and `cp ../bj/.env.local .env.local` (if missing).
- Migration only in `supabase/migrations/20261130100000_sales_fields_bulk.sql`; frozen once any DB applied it. Dry-run on the clone `x_fields` (Task 0), never on db `postgres` of `bj-approvals-finance-db-1`. Re-clone (`scripts/local-stack.sh drop fields && scripts/local-stack.sh clone fields`) if the migration must change after being applied to `x_fields`.
- Every SQL function: `security definer`, `set search_path to ''`, schema-qualified names; `revoke all on function … from public, anon, authenticated` for new `private.*`; `revoke all … from public, anon` + `grant execute … to authenticated` for new `public.app_*` (pattern: `app_sales_activity` in `20261127100000_sales_history.sql`). Writes re-raise `check_violation / not_null_violation / invalid_text_representation / string_data_right_truncation` as `sales: invalid input` (errcode `22023`).
- Redefine `app_sales_bootstrap` and `app_sales_save_field` with `create or replace` from their **current** text in `supabase/schema.sql` (they carry FR-98/FR-99 changes); keep every existing key and behaviour not named in Task 1.
- Permission keys: `sales_fields` (edit only, needs `sales`), `sales_fields_io` (edit only, needs `sales_fields`).
- Field types are `text | number | date | select | yes_no` (`select` is shown as "List").
- UI: Blueprint (`docs/DESIGN.md`): `className="data-table"`, `TH` / `TD` / `SortTh` from `./SortTh`, no `shadow-*`, no `text-[Npx]`, no `rounded-[Npx]`, Save buttons `pending={…}`, `useTranslations('sales')`, inputs from `@/components/ui/input`, `Select` / `Tag` / `ConfirmDialog` / `ModalContent` / `useRun` / `useSalesFormat` from `./parts`; every write control disabled under View as (`useViewAs()` from `../../_components/ViewAsContext`, non-null = viewing).
- All copy fa + en, Farsi first. **`messages/*.json`, `lib/sales/types.ts` and `lib/supabase/types.ts` are written by the lead in Task 0 only**; Tasks 1–5 never edit them (if a key is missing, stop and report it).
- Do not commit; the lead commits after reviewing each task's diff.

## Review Focus

1. A role with `sales_settings` but not `sales_fields` (created after the migration) calls `app_sales_save_fields` or `app_sales_save_field` for an rfp field → `sales: not allowed`; the same role's item-column save still works. Test: Task 1 `gates`.
2. A batch of 3 rows where row 3 has a List with no values → returns `{ok:false, errors:[{index:2, code:'values_required'}]}` and rows 1–2 are **not** written. Test: Task 1 `atomic`.
3. Two existing active fields both named "Inquiry Type" (live-data shape): toggling Show on one of them saves; renaming a third field to "inquiry type" fails `name_taken`; switching on a retired "Company" while an active "Company" exists fails `name_taken`. Test: Task 1 `names`.
4. A field whose only value sits on a soft-deleted record → type change refused `type_in_use`; an unused field's type change to List with values succeeds. Test: Task 1 `type_rule`.
5. Export → import of the unchanged file → preview "0 new · 0 updated · N unchanged · 36 built-in skipped · 0 errors" and Import is disabled. Test: Task 2 unit `roundtrip` + Task 5 e2e.

---

### Task 0: Clone DB + shared files (lead)

**Clone:**
- [ ] `scripts/local-stack.sh status` (disk < 80 %, else `docker builder prune -f`), then `scripts/local-stack.sh clone fields` → db `x_fields`.
- [ ] Baseline schema (same flags as `scripts/dump-schema.sh`): `mkdir -p /private/tmp/claude-501/fr100 && docker exec bj-approvals-finance-db-1 pg_dump -U supabase_admin -d x_fields --schema-only --no-owner --schema=public --schema=private > /private/tmp/claude-501/fr100/before.sql`.
- [ ] Prove the clone: `scripts/local-stack.sh sqltest x_fields tests/sql/sales.sql` → PASS.

**`lib/sales/types.ts`:**
- `FieldDef` gains `used?: boolean` (doc: "rfp only: some record, deleted ones included, holds a non-empty value; the type is then fixed (FR-100)").
- `SalesCaps` gains `/** FR-100: edit the Record fields table (sales_fields). */ fields: boolean;` and `/** FR-100: export / import record fields (sales_fields_io). */ fields_io: boolean;`.
- New exports:
  ```ts
  export type FieldRowInput = { id: string | null; label_fa?: string; label_en?: string; type?: FieldType; options?: string[]; show_in_list?: boolean; active?: boolean };
  export type FieldSaveCode = 'name_required' | 'name_taken' | 'type_invalid' | 'values_required' | 'type_in_use' | 'not_found';
  export type FieldSaveError = { index: number; code: FieldSaveCode };
  export type FieldSaveResult = { ok: true; added: number; updated: number; unchanged: number } | { ok: false; errors: FieldSaveError[] };
  ```
- `tests/unit/sales-stage-pages.test.ts`: its `caps()` fixture gains `fields: false, fields_io: false`.

**`lib/supabase/types.ts`** (next to `app_sales_save_field`): `app_sales_save_fields: { Args: { p_rows: Json; p_import?: boolean }; Returns: Json }`.

**Messages** (both files, same keys; parity is unit-tested by `tests/unit/messages-parity.test.ts`). Under `sales.settings`:

| key | en | fa |
|---|---|---|
| `edit` | Edit | ویرایش |
| `discard` | Discard | کنار گذاشتن تغییرات |
| `discardTitle` | Discard your changes? | تغییرات کنار گذاشته شود؟ |
| `discardBody` | The changes you made in the table will be lost. | تغییراتی که در جدول داده‌اید ذخیره نمی‌شوند. |
| `unsaved` | The record fields have unsaved changes. Leave without saving? | تغییرات فیلدهای پرونده ذخیره نشده است. بدون ذخیره خارج می‌شوید؟ |
| `removeRow` | Remove row | حذف ردیف |
| `valuesHint` | Comma-separated | با ویرگول جدا کنید |
| `active` | Active | فعال |
| `usedHint` | Records already use this field, so its type is fixed. | پرونده‌ها از این فیلد استفاده کرده‌اند، پس نوع آن ثابت است. |
| `saved` | Saved: {added} added, {updated} changed. | ذخیره شد: {added} فیلد تازه، {updated} فیلد تغییر کرد. |
| `err.name_required` | Enter a name. | نام را وارد کنید. |
| `err.name_taken` | Another active field already has this name. | فیلد فعال دیگری همین نام را دارد. |
| `err.type_invalid` | Pick a type. | نوع را انتخاب کنید. |
| `err.values_required` | A List field needs at least one value. | فیلد فهرستی دست‌کم یک مقدار لازم دارد. |
| `err.type_in_use` | Records already use this field; its type cannot change. | پرونده‌ها از این فیلد استفاده کرده‌اند؛ نوع آن تغییر نمی‌کند. |
| `err.not_found` | This field no longer exists. Reload the page. | این فیلد دیگر وجود ندارد. صفحه را دوباره بارگذاری کنید. |
| `fieldsIntro` (replace) | Every field a record has. Built-in fields are part of the app and cannot be changed. Press Edit to change the company's own fields, or add one in the last row; a field no longer needed is switched off (Active), never deleted, and its values are kept. Item columns are made on each product's page. | همهٔ فیلدهای پرونده. فیلدهای ثابت بخشی از برنامه‌اند و تغییر نمی‌کنند. برای تغییر فیلدهای خود شرکت یا افزودن فیلد در ردیف آخر، «ویرایش» را بزنید؛ فیلدی که دیگر لازم نیست غیرفعال می‌شود، حذف نمی‌شود و مقادیرش می‌مانند. ستون‌های اقلام در صفحهٔ هر محصول ساخته می‌شوند. |

Under `sales.settings.fieldsIo`:

| key | en | fa |
|---|---|---|
| `export` | Export | خروجی اکسل |
| `import` | Import | ورود از اکسل |
| `title` | Import record fields | ورود فیلدهای پرونده |
| `intro` | Use an exported file as the template. A row with a field's key or name updates that field; a new name adds a field. Fields missing from the file stay as they are. Built-in fields are skipped. An empty cell keeps the current value. | از فایل خروجی به‌عنوان الگو استفاده کنید. ردیفی که کلید یا نام یک فیلد را دارد آن فیلد را به‌روز می‌کند و نام تازه فیلد تازه می‌سازد. فیلدهایی که در فایل نیستند دست نمی‌خورند. فیلدهای ثابت نادیده گرفته می‌شوند. خانهٔ خالی مقدار فعلی را نگه می‌دارد. |
| `choose` | Choose Excel file | انتخاب فایل اکسل |
| `col.key` | Key | کلید |
| `col.label_fa` | Farsi name | نام فارسی |
| `col.label_en` | English name | نام انگلیسی |
| `col.type` | Type | نوع |
| `col.values` | Values | مقادیر |
| `col.show_in_list` | Show in records list | نمایش در فهرست پرونده‌ها |
| `col.active` | Active | فعال |
| `col.builtin` | Built-in | ثابت |
| `count.new` | {n} new | {n} تازه |
| `count.update` | {n} updated | {n} به‌روزرسانی |
| `count.unchanged` | {n} unchanged | {n} بدون تغییر |
| `count.builtin` | {n} built-in, skipped | {n} فیلد ثابت، نادیده گرفته شد |
| `count.error` | {n} with errors | {n} دارای خطا |
| `rowError` | Row {row}: {message} | ردیف {row}: {message} |
| `err.unknownKey` | No field has this key. | هیچ فیلدی این کلید را ندارد. |
| `err.ambiguous` | The names match two different fields. | نام‌ها با دو فیلد متفاوت جور درمی‌آیند. |
| `err.badType` | Unknown type. | نوع ناشناخته است. |
| `err.badYesNo` | Write Yes or No. | بله یا خیر بنویسید. |
| `err.noName` | Enter a Farsi or English name. | نام فارسی یا انگلیسی را بنویسید. |
| `err.duplicateInFile` | This field appears more than once in the file. | این فیلد بیش از یک بار در فایل آمده است. |
| `err.typeInUse` | Records already use this field; its type cannot change. | پرونده‌ها از این فیلد استفاده کرده‌اند؛ نوع آن تغییر نمی‌کند. |
| `err.valuesRequired` | A List field needs at least one value. | فیلد فهرستی دست‌کم یک مقدار لازم دارد. |
| `err.noHeader` | The first row must be the column headers of an exported file. | ردیف اول باید سرستون‌های فایل خروجی باشد. |
| `err.tooManyRows` | The file has more than 500 rows. | فایل بیش از ۵۰۰ ردیف دارد. |
| `err.notXlsx` | Choose an .xlsx file. | یک فایل xlsx انتخاب کنید. |
| `err.tooLarge` | The file is larger than 5 MB. | حجم فایل بیش از ۵ مگابایت است. |
| `run` | Import | ورود |
| `done` | Imported: {added} added, {updated} changed. | وارد شد: {added} فیلد تازه، {updated} فیلد تغییر کرد. |
| `nothing` | Nothing to import. | چیزی برای ورود نیست. |

Under `sales.import` (ledger import, spec D15):

| key | en | fa |
|---|---|---|
| `unknownTitle` (replace) | Columns not in Settings › Fields | ستون‌هایی که در فیلدهای تنظیمات نیستند |
| `unknownHint` (replace) | These columns are not imported. To keep one, cancel, add the field in Settings › Fields (or fix the header to match an existing field), then import again. Or press Import to continue without them. | این ستون‌ها وارد نمی‌شوند. برای نگه داشتن یکی، کار را لغو کنید، فیلد را در تنظیمات › فیلدها بسازید (یا سرستون را با فیلد موجود یکی کنید) و دوباره وارد کنید. یا «ورود» را بزنید تا بدون آن‌ها ادامه دهد. |
| `matchedTitle` (new) | Filled into existing fields | در فیلدهای موجود ثبت می‌شود |

Under `permissions.items` (after `sales_settings`):
- `sales_fields`: label "Sales: record fields — edit" / "فروش: فیلدهای پرونده — ویرایش"; description "Edit the Record fields table in Sales › Settings: rename, add, switch off and change the type of the company's own fields." / "ویرایش جدول فیلدهای پرونده در تنظیمات فروش: تغییر نام، افزودن، غیرفعال کردن و تغییر نوع فیلدهای خود شرکت."
- `sales_fields_io`: label "Sales: record fields — import / export" / "فروش: فیلدهای پرونده — ورود / خروج گروهی"; description "Export the record fields to Excel and import them back (adds and updates fields)." / "خروجی اکسل فیلدهای پرونده و ورود آن‌ها از اکسل (افزودن و به‌روزرسانی فیلدها)."
- `sales_settings.description` → "Change stages and numbering; import the contract ledger and remove imports." / "تغییر مرحله‌ها و شماره‌گذاری؛ ورود دفتر قراردادها و حذف ورودها."

Old keys (`settings.addField`, `editField`, `noFields`, `fieldDialogHint`, `typeFixed`, `optionsHint`, `fieldActive`, `fieldName`) stay until Task 6 (the old `SettingsView` uses them until Task 4 lands).

- [ ] `npx vitest run tests/unit/messages-parity.test.ts tests/unit/sales-stage-pages.test.ts` → PASS; `npx tsc --noEmit` clean.

---

### Task 1: Migration + SQL tests + permission catalog

**Files:**
- Create: `supabase/migrations/20261130100000_sales_fields_bulk.sql`, `tests/sql/sales-fields-bulk.sql`
- Modify: `supabase/schema.sql` (hunks from the clone diff only), `lib/permissions/catalog.ts`, `tests/unit/permissions-catalog.test.ts`, `tests/sql/fr55-roles-permissions.sql`, `tests/sql/request-edit.sql`, `tests/sql/sales.sql`, `tests/sql/sales-customer-registry.sql`, `tests/sql/sales-history.sql`

**Test-file edits (catalog 38 → 40):**
- `tests/unit/permissions-catalog.test.ts`: `toHaveLength(38)` → `40` (two places: `ALL_KEYS` and `fullPerms()`); in `describe('section layout')` the sales items become `['sales', 'sales_prices', 'sales_bonds', 'sales_decide', 'sales_reports', 'sales_activity', 'sales_settings', 'sales_fields', 'sales_fields_io', 'project_items', 'sales_customers', 'sales_customers_import']`; the loop `for (const k of items('sales').slice(1, -1))` must skip `sales_fields_io` (e.g. `.filter((k) => k !== 'sales_fields_io')`) and a new line asserts `DEPENDENCIES` contains `{ key: 'sales_fields_io', keyLevel: 'read', needs: 'sales_fields' }`; also `SHAPES.sales_fields` and `SHAPES.sales_fields_io` are `'E'`.
- `tests/sql/fr55-roles-permissions.sql` line ~148: `'38:3'` → `'40:3'` (the filtered count of `absences/finance/personal_info_own/special_leave` stays 3).
- `tests/sql/request-edit.sql` line ~214: `'38 permission keys'` / `'38'` → 40.
- `tests/sql/sales-customer-registry.sql` line ~135: 38 → 40.
- `tests/sql/sales.sql` line ~103: 38 → 40; line ~110: `'eight keys depend on sales …'`, `'8'` → `'nine keys depend on sales (… FR-100: + sales_fields)'`, `'9'` (`sales_fields_io` needs `sales_fields`, not `sales`). **D15 fixture change:** the ledger import block (line ~325, `p_fields = ["Region"]`) relied on the import *creating* field `x_region`, which line ~341 then reads. Just before that import, create it as superuser: `insert into public.sales_field_defs (company_id, entity, key, label_fa, label_en, type, position) values (pg_temp.fx('company'), 'rfp', 'x_region', 'Region', 'Region', 'text', 1);` (comment: "FR-100 D15: the ledger import no longer creates fields"); every expected value stays the same.
- `tests/sql/sales-history.sql`: line ~80 role `ShEdit` becomes `values(v_role,'sales','edit'),(v_role,'sales_settings','edit'),(v_role,'sales_fields','edit')` (s1 saves an rfp field at line ~253; the migration grant only reaches roles that exist when it runs); add `'app_sales_save_fields'` to the `logs` list (alphabetical, after `'app_sales_save_field'`).

**Catalog (`lib/permissions/catalog.ts`):** both keys in the `PermKey` union (after `'sales_settings'`); the `sales` section items list as in the unit test above; `SHAPES`: `sales_fields: 'E', sales_fields_io: 'E'`; `DEPENDENCIES`: `{ key: 'sales_fields', keyLevel: 'read', needs: 'sales' }`, `{ key: 'sales_fields_io', keyLevel: 'read', needs: 'sales_fields' }`; update the header comment count (40, migration 20261130100000).

**Migration, in this order:**

1. Catalog functions (`create or replace`, copy each current body from `supabase/schema.sql`): `private.permission_keys()` gets `'sales_fields','sales_fields_io'` right after `'sales_settings'`; `private.permission_allows` edit-only list (`then p_level = 'edit'`) gets both; `private.permission_deps()` gets `('sales_fields','read','sales'), ('sales_fields_io','read','sales_fields')` (edit-only keys use `key_level 'read'`, like `sales_decide`). These must come before step 2 (the `role_permissions_catalog` CHECK refuses unknown keys).
2. Grant (pattern from `20261126100000_sales_customer_registry.sql`; the column is `permission`, not `key`):
   ```sql
   insert into public.role_permissions (role_id, permission, level)
   select rp.role_id, 'sales_fields', 'edit' from public.role_permissions rp
    where rp.permission = 'sales_settings' and rp.level = 'edit'
      and not exists (select 1 from public.role_permissions x
                       where x.role_id = rp.role_id and x.permission = 'sales_fields');
   ```
   `sales_fields_io` is granted to no role.
3. `private.sales_field_lock(p_company uuid) returns void` (sql): `select pg_advisory_xact_lock(hashtext('sales-fields:' || p_company::text));` (same shape as `private.sales_customer_lock`). Serialises field saves per company so two batches cannot both pass the name check. It never touches `sales_rfps` rows, so no lock-order issue.
4. `private.sales_field_used(p_company uuid, p_key text) returns boolean` (sql, stable): `exists (select 1 from public.sales_rfps where company_id = p_company and custom ? p_key and nullif(btrim(custom->>p_key), '') is not null)` — deleted records included (no `deleted_at` filter, on purpose; comment it).
5. `private.sales_field_apply(p_company uuid, p_id uuid, p jsonb, p_via text default null) returns uuid` (plpgsql): today's whole `app_sales_save_field` body with `v_company` replaced by `p_company` and **without** the permission check (callers check), plus:
   - Type on an existing row: `if p_id is not null and p ? 'type' and p->>'type' is distinct from d.type and d.entity = 'rfp' then` — `if private.sales_field_used(p_company, d.key) then raise exception 'sales: type in use' using errcode = '22023'; end if; d.type := p->>'type';`. Item columns keep today's rule (type ignored on an existing row). The `update` statement now also sets `type = d.type`.
   - After the type is settled: `if d.type <> 'select' then d.options := '{}'; end if;`.
   - Log body: `jsonb_build_object(…today's keys…) || case when p_via is not null then jsonb_build_object('via', p_via) else '{}'::jsonb end`. Keep `entity 'settings'`, `action 'field'` and every existing key so Activity / History render it unchanged.
   - Exception block re-raises the four errcodes in Global Constraints as `sales: invalid input`.
6. `public.app_sales_save_field(p_id uuid, p jsonb) returns uuid` (`create or replace`, same signature, ACL kept): `v_company := private.sales_company()`; `perform private.sales_field_lock(v_company)`; entity = stored `entity` of `p_id` (company-scoped; not found → `sales: not found`, `P0002`) or `p->>'entity'` for a new row; allowed when `(entity = 'rfp' and private.sales_can('sales_fields')) or (entity = 'item' and (private.sales_can('sales_settings') or private.sales_can('project_items')))`, else `sales: not allowed` (`42501`); then `return private.sales_field_apply(v_company, p_id, p);`. (An invalid / missing entity on a new row still fails in the helper with `sales: invalid input`.)
7. `public.app_sales_save_fields(p_rows jsonb, p_import boolean default false) returns jsonb` (volatile):
   1. `v_company := private.sales_company()`; unless `private.sales_can('sales_fields')` and (`not p_import` or `private.sales_can('sales_fields_io')`) → `raise exception 'sales: not allowed' using errcode = '42501'`. `jsonb_typeof(p_rows) <> 'array'`, more than 500 elements, an element that is not an object, or the same `id` twice → `sales: invalid input` (`22023`).
   2. `perform private.sales_field_lock(v_company);`
   3. Each element `i` (0-based) is reduced to the keys `id, label_fa, label_en, type, options, show_in_list, active` (others dropped, so a caller cannot send `entity`, `key` or `position`). Validate **every** row into `v_errors` (`[{index, code}]`, a row may get several codes) before writing anything. "Merged" = sent value, else the stored value (new rows: defaults `type 'text'`, `options '{}'`, `show_in_list false`, `active true`); merged labels get today's fallback (`fa := coalesce(nullif(btrim(fa),''), nullif(btrim(en),''))`, `en := coalesce(nullif(btrim(en),''), fa)`).
      - `id` given but no `rfp` def of `v_company` with it → `not_found` (skip the other checks for that row).
      - both merged labels empty → `name_required`.
      - merged type not one of the five → `type_invalid`.
      - merged type `select` and merged options (trimmed, empties dropped) empty → `values_required`.
      - existing row sends a `type` different from stored and `private.sales_field_used(v_company, key)` → `type_in_use`.
      - `name_taken`: checked only when the row is new, sends a label that differs from the stored one, or sends `active: true` for a stored inactive def; and only when the merged row is active. Clash = `private.sales_name_key` of either merged name of this row equals `private.sales_name_key` of either name of **another** active rfp field, where the "other fields" are the stored rfp defs of the company with this batch's merged values applied, plus the batch's new rows. Inactive fields never clash; a name equal to a built-in label is allowed; existing duplicates never block a row that does not trigger the check.
   4. Any error → `return jsonb_build_object('ok', false, 'errors', v_errors)` (nothing written).
   5. Else per row: `v_via := case when p_import then 'import' else 'table' end`; new (`id` null) → `perform private.sales_field_apply(v_company, null, row || '{"entity":"rfp"}', v_via)`, `added += 1`; existing → snapshot `to_jsonb(def) - 'company_id'` before, apply with `private.sales_field_apply(v_company, id, row, v_via)`, snapshot after; equal → `unchanged += 1`, else `updated += 1` (the helper logs only real changes). Return `jsonb_build_object('ok', true, 'added', …, 'updated', …, 'unchanged', …)`.
   6. Exception block as in Global Constraints.
8. `public.app_sales_bootstrap()` (`create or replace` from the current text): caps gain `'fields', private.sales_can('sales_fields', 'edit')` and `'fields_io', private.sales_can('sales_fields_io', 'edit')`. Compute the used keys once (one scan, not one per field): `declare v_used text[];` … `select coalesce(array_agg(distinct e.key), '{}') into v_used from public.sales_rfps r, jsonb_each_text(r.custom) e where r.company_id = v_company and nullif(btrim(e.value), '') is not null;` (deleted records included — same rule as `sales_field_used`). The `fields` element becomes `(to_jsonb(d) - 'company_id') || case when d.entity = 'rfp' then jsonb_build_object('used', d.key = any (v_used)) else '{}'::jsonb end`. It stays `stable` and writes / locks nothing.
9. Grants: `revoke all on function private.sales_field_lock(uuid), private.sales_field_used(uuid, text), private.sales_field_apply(uuid, uuid, jsonb, text) from public, anon, authenticated;` `revoke all on function public.app_sales_save_fields(jsonb, boolean) from public, anon; grant execute on function public.app_sales_save_fields(jsonb, boolean) to authenticated;`.

10. `public.app_sales_import(…)` (`create or replace` from the **current** text in `schema.sql`, same signature and ACL; spec D15): in the "Extra columns the importer asked to keep" loop, look up `v_key` from an **active** rfp def whose `private.sales_name_key(label_en)` **or** `private.sales_name_key(label_fa)` equals `private.sales_name_key(v_header)` (first by `position` if several); when none is found, `continue` — the whole `insert into public.sales_field_defs … sales_log(… 'field' …)` branch is removed. Nothing else in the function changes.

Not handled (spec §11, accepted): a record save writing a `custom` value can race a type change; Task 7 documents it in `DATA_MODEL.md`.

- [ ] **Step 1: Write `tests/sql/sales-fields-bulk.sql`.** Fixture header (helpers `pg_temp.fx/login/as_scalar/as_json/expect/assert/msg`, `begin;` + `drop index public.user_roles_one_admin;`, company, department, admin) copied from `tests/sql/sales-customer-registry.sql`; `999…` personnel numbers. Users and custom roles: `set` (sales edit + sales_settings edit), `fld` (sales edit + sales_fields edit), `io` (sales edit + sales_fields edit + sales_fields_io edit), `rd` (sales read). Ends with `rollback;`. Blocks, one assertion statement each (CLAUDE.md: never `call() and (select …)` in one expression):
  - `catalog`: `count(*) from private.permission_keys()` = 40; `permission_allows('sales_fields','edit')` and not `('sales_fields','read')`, same for `sales_fields_io`; both `permission_deps()` rows present.
  - `grant` (the fixture's `set` role holds `sales_settings` without `sales_fields` on purpose, so exclude the fixture company): `select count(*) from public.role_permissions a join public.roles r on r.id = a.role_id where r.company_id <> pg_temp.fx('company') and a.permission = 'sales_settings' and a.level = 'edit' and not exists (select 1 from public.role_permissions b where b.role_id = a.role_id and b.permission = 'sales_fields' and b.level = 'edit')` = `0` (on the clone this checks the migration grant against real roles).
  - `gates`: `set` → `app_sales_save_fields('[{"id":null,"label_fa":"الف","label_en":"Alpha","type":"text"}]')` → `sales: not allowed`; `set` → `app_sales_save_field(null,'{"entity":"rfp","label_en":"Region"}')` → `sales: not allowed`; `set` → `app_sales_save_field(null,'{"entity":"item","label_en":"Body","label_fa":"بدنه"}')` → ok; `fld` → `app_sales_save_fields(…, true)` → `sales: not allowed`; `fld` without import → `ok:true`; `io` with import → `ok:true`; `rd` → `sales: not allowed`.
  - `atomic` (Review Focus 2): `fld` sends `[{new A text},{new B text},{new C, type select, options []}]` → result `{"ok": false, "errors": [{"code": "values_required", "index": 2}]}`; next statement: no rfp def named A or B exists.
  - `names` (Review Focus 3): as superuser insert two active rfp defs with keys `x_inq1`, `x_inq2` both labelled "Inquiry Type", an inactive "Company" (`x_company_old`) and an active "Company" (`x_company`), plus an active "Third" (`x_third`). `fld`: `[{id:x_inq1, show_in_list:true}]` → ok; `[{id:x_third, label_en:"inquiry type"}]` → `name_taken` at index 0; `[{id:x_company_old, active:true}]` → `name_taken`; a batch of two new rows both named "Dup" → `name_taken` for both; a new row named "Buyer" (a built-in label) → ok.
  - `type_rule` (Review Focus 4): insert a record (as superuser, columns as in the `sales_rfps` insert of `tests/sql/sales-customers.sql` line ~73, with a `record_no` in the 9xxxxx range) with `custom = '{"x_used":"v"}'`, an rfp def `x_used` (text), then set the record's `deleted_at = now()`; `fld`: `[{id:x_used, type:"date"}]` → `type_in_use`; an unused text def `x_free`: `[{id:x_free, type:"select", options:["a","b"]}]` → ok, and its stored type/options are `select` / `{a,b}`; then `[{id:x_free, type:"text"}]` → ok and options are `{}`.
  - `log`: `fld` sends 1 new row, 1 changed row, 1 row whose sent keys equal the stored values → result `added 1, updated 1, unchanged 1`; exactly 2 new `sales_audit` rows (`entity = 'settings'`, `action = 'field'`) with `body->>'via' = 'table'`; `io` import of one changed row → its audit row has `via = 'import'`.
  - `bootstrap`: `fld` → `caps.fields = true`, `caps.fields_io = false`; `io` → both true; `set` → `caps.fields = false`; `x_used` has `"used": true`, `x_free` `false`; an item def has no `used` key.
  - `single_save_type`: `fld` → `app_sales_save_field(<x_used id>, '{"type":"date"}')` → message `sales: type in use`.
  - `ledger_no_create` (D15): as `set`, call `app_sales_import` with one row (copy the minimal call of `tests/sql/sales.sql`'s ledger import block) whose `custom` has `{"Region": "North", "third": "v"}` and `p_fields = ["Region", "third"]`, where no field is named Region and an **active** def `x_third` is labelled "Third" → the number of rfp defs is unchanged; the record's `custom` has `x_third = 'v'` and no Region value; no `sales_audit` row with `action = 'field'` was written. Repeat with `x_third` inactive → its value is not written either.
- [ ] **Step 2:** `scripts/local-stack.sh sqltest x_fields tests/sql/sales-fields-bulk.sql` → FAIL (before the migration).
- [ ] **Step 3:** Write the migration (order above).
- [ ] **Step 4:** Apply: `scripts/local-stack.sh psql x_fields -1 < supabase/migrations/20261130100000_sales_fields_bulk.sql`. Then `scripts/local-stack.sh sqltest x_fields tests/sql/sales-fields-bulk.sql tests/sql/sales*.sql tests/sql/fr55-roles-permissions.sql tests/sql/request-edit.sql` → all PASS. A wrong migration → re-clone (Global Constraints), never edit it on a DB that applied it and keep going.
- [ ] **Step 5:** Patch `supabase/schema.sql`: `docker exec bj-approvals-finance-db-1 pg_dump -U supabase_admin -d x_fields --schema-only --no-owner --schema=public --schema=private > /private/tmp/claude-501/fr100/after.sql`; `diff -u /private/tmp/claude-501/fr100/before.sql /private/tmp/claude-501/fr100/after.sql`; apply only those hunks to `supabase/schema.sql` (skip CHECK re-parenthesizing and anon-grant hunks — CLAUDE.md "Local postgres has anon/ACL drift"). Never run `npm run schema:dump`.
- [ ] **Step 6:** `npx vitest run tests/unit/permissions-catalog.test.ts` → PASS (it compares `catalog.ts` with `schema.sql`).

---

### Task 2: Server action + pure helpers + unit tests

**Files:**
- Create: `lib/sales/fieldEdit.ts`, `lib/sales/fieldImport.ts`, `tests/unit/sales-field-edit.test.ts`, `tests/unit/sales-field-import.test.ts`
- Modify: `lib/actions/sales.ts`

**Inputs (from Task 0, already in the tree):** `FieldDef.used?`, `SalesCaps.fields / fields_io`, `FieldRowInput`, `FieldSaveError`, `FieldSaveResult` in `lib/sales/types.ts`; `app_sales_save_fields` in `lib/supabase/types.ts`.

**`lib/actions/sales.ts`** (next to `saveSalesField`):
```ts
export async function saveSalesFields(rows: FieldRowInput[], viaImport = false):
  Promise<{ ok: true; data: FieldSaveResult } | DbErrorResult> {
  const c = await requireCaller();
  if (!c.ok) return c;
  const { data, error } = await c.supabase.rpc('app_sales_save_fields', { p_rows: json(rows), p_import: viaImport });
  if (error) return dbErr(error.message);
  const result = data as FieldSaveResult;
  if (result.ok) invalidateAppCache();
  return { ok: true, data: result };
}
```
(Match the real return type of neighbouring actions; `DbErrorResult` is imported from `@/lib/errors/db-error` already.)

**`lib/sales/fieldEdit.ts`** — reuse `parseFieldOptions(text, 'comma')` / `formatFieldOptions(options, 'comma')` from `lib/sales/fieldOptions.ts` (split on `,` and `،`, trim, drop empties and case-insensitive repeats, cut to 80); do not write a second splitter.
- `export type DraftRow = { id: string | null; tempId: string; key: string | null; label_fa: string; label_en: string; type: FieldType; values: string; show_in_list: boolean; active: boolean; used: boolean }`.
- `draftFromDef(d: FieldDef): DraftRow` (`values = formatFieldOptions(d.options, 'comma')`, `used = !!d.used`, `tempId = d.id`).
- `emptyDraft(): DraftRow` (id/key null, `tempId` unique e.g. `new-${counter}`, type `text`, show false, active true, used false).
- `isBlank(r: DraftRow): boolean` — new row with both names and values empty (whitespace counts as empty).
- `changedRows(drafts: DraftRow[], defs: FieldDef[]): { rows: FieldRowInput[]; index: number[] }`:
  - existing row (`id` set): only keys that differ from the def — `label_fa` / `label_en` compared trimmed; `type`; `show_in_list`; `active`; `options` only when the **Values text** differs from `formatFieldOptions(def.options, 'comma')` (so an untouched cell never re-splits stored values that contain a comma), then sent as `parseFieldOptions(values, 'comma')`; when the type changes to `select`, `options` is always sent. Skip the row when nothing differs.
  - new non-blank row: `{ id: null, label_fa, label_en, type, show_in_list, active }` + `options` when `type === 'select'`.
  - `index[i]` = the position in `drafts` of `rows[i]` (maps DB error indexes back to rows).

**`lib/sales/fieldImport.ts`** (pure, no React):
- `export const FIELD_COLUMNS = ['key','label_fa','label_en','type','values','show_in_list','active','builtin'] as const; export type FieldColumn = (typeof FIELD_COLUMNS)[number]; export type Lang = 'fa' | 'en';`
- `export type FieldIoLabels = { builtin: Record<string, { fa: string; en: string }>; headers: Record<Lang, Record<FieldColumn, string>>; types: Record<Lang, Record<FieldType, string>> };` — built on the server (Task 4) from `sales.field.<key>`, `sales.settings.fieldsIo.col.<c>` and `sales.fieldType.<t>` in both languages.
- `YES_NO: Record<Lang, { yes: string; no: string }>` = `{ fa: { yes: 'بله', no: 'خیر' }, en: { yes: 'Yes', no: 'No' } }`; accepted cells (trimmed, case-insensitive): `yes/no/بله/خیر/1/0/true/false`.
- `exportRows(defs: FieldDef[], labels: FieldIoLabels, lang: Lang): Cell[][]` — row 1 = `labels.headers[lang]` in `FIELD_COLUMNS` order; then one row per `BUILTIN_RECORD_FIELDS` entry (`lib/sales/builtinFields.ts`, 36 rows): key, `labels.builtin[key].fa`, `.en`, `labels.types[lang][type]`, `''`, yes/no from `list`, yes, yes; then rfp defs by `position`: key, label_fa, label_en, type name, `formatFieldOptions(options, 'comma')` (only for `select`, else `''`), show yes/no, active yes/no, no.
- `export type FieldImportItem = { row: number; kind: 'new' | 'update' | 'unchanged' | 'builtin' | 'error'; input?: FieldRowInput; error?: FieldImportError }` (`row` = 1-based sheet row number); `export type FieldImportError = 'unknownKey' | 'ambiguous' | 'badType' | 'badYesNo' | 'noName' | 'duplicateInFile' | 'typeInUse' | 'valuesRequired' | 'noHeader' | 'tooManyRows'` (each is a key under `sales.settings.fieldsIo.err`).
- `parseFieldSheet(rows: Cell[][], defs: FieldDef[], labels: FieldIoLabels): { items: FieldImportItem[]; counts: Record<FieldImportItem['kind'], number>; fileError?: 'noHeader' | 'tooManyRows' }`:
  - Header = first row; each cell matched (trimmed, case-insensitive) against either language's headers; at least one name column must be found, else `fileError 'noHeader'`. More than 500 data rows → `fileError 'tooManyRows'`. Fully empty rows are skipped.
  - Built-in: `builtin` cell is yes, or `key` is a `BUILTIN_RECORD_FIELDS` key → `builtin`.
  - Key `x_…` → that rfp def, unknown → `unknownKey`. No key → compare `fieldNameKey(cell)` of the row's two names with both names of every rfp def. Export `fieldNameKey(s: string): string` from this file as the exact twin of SQL `private.sales_name_key`: Arabic `ي`/`ك` → `ی`/`ک`, drop U+200C, trim, collapse whitespace runs to one space, lower-case. Do **not** reuse `nameKey` from `lib/sales/inquiry.ts` (it strips punctuation, so it matches more than the SQL `name_taken` rule); active defs first, inactive only if no active one matches; names hitting two different defs at the same level → `ambiguous`. No match → new. No names at all → `noName`.
  - Cells: `readXlsx` gives `string | number | null`; read each as `String(cell ?? '').trim()` (Yes/No may arrive as the number 1 / 0). Values are read only when the merged type is `select` (ignored otherwise). Type accepts either language's type name (case-insensitive), unknown → `badType`; Yes/No cells per `YES_NO`, else `badYesNo`. **Blank cell = key absent** for an existing def. New row defaults: type `text` when blank, show `false`, active `true`.
  - Existing def: keep only keys whose value differs (labels trimmed; Values cell unchanged when its trimmed text equals `formatFieldOptions(def.options, 'comma')`, else `parseFieldOptions(cell, 'comma')` compared to `def.options`); none → `unchanged`, else `update` with `input = { id: def.id, …changed keys }`. A changed type on a def with `used` → `typeInUse`. Merged type `select` with no values → `valuesRequired` (new rows too).
  - The same def matched by two rows, or two new rows with the same name key → `duplicateInFile` on every such row.
- [ ] **Step 1: Write the two unit test files.** `sales-field-edit.test.ts`: `parseFieldOptions('a, b،c,,A', 'comma')` → `['a','b','c']` (documents the reuse); `changedRows`: untouched drafts → `{rows: [], index: []}`; one checkbox flipped → `[{ id, show_in_list: true }]`; a def with options `['1,000 bar','x']` untouched → no row; a blank new row ignored; a new List row → all keys + `options`; `index` maps to draft positions when an unchanged row sits between two changed ones. `sales-field-import.test.ts`: `fieldNameKey('  Inquiry   Type ')` = `fieldNameKey('inquiry type')`, `fieldNameKey('كيف')` = `fieldNameKey('کیف')`, `fieldNameKey('Inquiry-Type')` ≠ `fieldNameKey('Inquiry Type')`; (build `FieldIoLabels` by hand from the copy in Task 0 / `messages/*.json`): fa headers parse; en headers parse; built-in by key and by the Built-in flag → `builtin`; unknown `x_nope` → `unknownKey`; a name matching an active and an inactive def → the active one; names hitting two active defs → `ambiguous`; blank type on a new row → `text`; blank cell on an existing def → key absent; the same new name twice → `duplicateInFile` on both; a type change on a `used` def → `typeInUse`; header row missing → `fileError 'noHeader'`; `roundtrip`: `exportRows(defs, labels, 'fa')` → `parseFieldSheet` → counts `{ new: 0, update: 0, unchanged: defs.length, builtin: 36, error: 0 }` (same for `'en'`).
- [ ] **Step 2:** `npx vitest run tests/unit/sales-field-edit.test.ts tests/unit/sales-field-import.test.ts` → FAIL (modules missing).
- [ ] **Step 3:** Implement; re-run → PASS; `npx tsc --noEmit` clean; `npx eslint lib/sales/fieldEdit.ts lib/sales/fieldImport.ts lib/actions/sales.ts` clean.

---

### Task 3: Export button + Import dialog (UI)

**Files:**
- Create: `app/[locale]/(app)/sales/_components/FieldsIo.tsx`

**Inputs:** `exportRows`, `parseFieldSheet`, `FieldIoLabels`, `FieldImportItem` from `@/lib/sales/fieldImport` (Task 2); `saveSalesFields` from `@/lib/actions/sales` (Task 2); `readXlsx`, `writeXlsx`, `Cell` from `@/lib/sales/xlsx`; messages under `sales.settings.fieldsIo.*` (Task 0).

**Produces (Task 4 renders it):** `export function FieldsIo({ boot, labels }: { boot: Bootstrap; labels: FieldIoLabels })` — renders the **Export** button (`data-testid="sales-fields-export"`) and the **Import** button (`data-testid="sales-fields-import"`), both `size="sm" variant="outline"`; the import button is disabled under View as (export stays enabled: it only reads). Renders nothing unless `boot.caps.fields_io`.

**Behaviour:**
- Export: `exportRows(boot.fields.filter((d) => d.entity === 'rfp'), labels, locale === 'fa' ? 'fa' : 'en')` → `writeXlsx('Record fields', rows)` → download `record-fields-<YYYY-MM-DD>.xlsx` (Gregorian date of today in the filename) with the Blob / anchor pattern of `CustomerImport.tsx` (`downloadTemplate`).
- Import dialog (`Dialog` + `ModalContent` from `./parts`, layout like `CustomerImport.tsx`; `data-testid="sales-fields-import-dialog"`): title `fieldsIo.title`, intro `fieldsIo.intro`, hidden `<input type="file" accept=".xlsx">` behind a `fieldsIo.choose` button (`data-testid="sales-fields-import-file"` on the input). Name not ending in `.xlsx` → `fieldsIo.err.notXlsx`; size > 5 MB → `fieldsIo.err.tooLarge`; else `readXlsx(bytes)[0].rows` → `parseFieldSheet(rows, rfpDefs, labels)`. `fileError` → its message only. Otherwise a counts line (`fieldsIo.count.*` with `{n}`, `data-testid="sales-fields-import-counts"`, one `<span data-testid="sales-fields-import-count-<kind>">` per kind) and a list of error rows (`fieldsIo.rowError` with `{row}` and the translated `fieldsIo.err.<code>`).
- **Import** button (`fieldsIo.run`, `pending`, `data-testid="sales-fields-import-run"`) disabled when any row has an error, when there is nothing `new` or `update` (show `fieldsIo.nothing`), or under View as. On press: `inputs = items.filter(new|update).map(i => i.input)` with a parallel array of sheet row numbers → `saveSalesFields(inputs, true)`. Action `ok:false` → the error message as other Sales dialogs show it; `data.ok === false` → map each `{index, code}` to its sheet row and show `fieldsIo.rowError` with `settings.err.<code>`; success → close, `router.refresh()`, show `fieldsIo.done` with `{added}` / `{updated}` (toast or line, as `CustomerImport.tsx` does).
**Ledger import columns (spec D15; file `app/[locale]/(app)/sales/_components/ImportPanel.tsx`, add it to this task's files):** the `keep` state and the checkbox list go. After `parseLedger`, split `parsed.unknown` with `fieldNameKey` (Task 2) against the Farsi and English names of the **active** rfp defs in `boot.fields`: `matched` headers are sent as the `keep` argument of `importSalesLedger` automatically and listed under `import.matchedTitle` (header → field name in the page language); `unmatched` headers are listed (plain list, `text-warning`, `data-testid="sales-import-unmatched"`) under `import.unknownTitle` with `import.unknownHint`. The Import button stays as it is (= continue without them); choosing another file / leaving = cancel.

- [ ] Check on a temporary page (CLAUDE.md "UI check without a login": `app/[locale]/zz-fields-io/page.tsx` wrapping `FieldsIo` in `NextIntlClientProvider` with fake `boot` / `labels`), en and fa: export downloads; a hand-made file with one new, one changed and one built-in row shows the right counts. Delete the page and `rm -rf .next/dev/types` before `tsc`.
- [ ] `npx tsc --noEmit`, `npx eslint 'app/[locale]/(app)/sales/_components/FieldsIo.tsx'` → clean.

---

### Task 4: Record fields table + Settings access (UI)

**Files:**
- Create: `app/[locale]/(app)/sales/_components/RecordFieldsTable.tsx`
- Modify: `app/[locale]/(app)/sales/_components/SettingsView.tsx`, `app/[locale]/(app)/sales/settings/page.tsx`, `app/[locale]/(app)/sales/layout.tsx`

**Inputs:** `draftFromDef`, `emptyDraft`, `isBlank`, `changedRows`, `DraftRow` from `@/lib/sales/fieldEdit`; `FieldIoLabels`, `FIELD_COLUMNS` from `@/lib/sales/fieldImport`; `saveSalesFields` from `@/lib/actions/sales` (Task 2); `FieldsIo` from `./FieldsIo` (Task 3: `<FieldsIo boot={boot} labels={labels} />`, renders nothing without `caps.fields_io`); `BUILTIN_RECORD_FIELDS` from `@/lib/sales/builtinFields`; messages from Task 0 (`settings.edit`, `discard`, `discardTitle`, `discardBody`, `unsaved`, `removeRow`, `valuesHint`, `active`, `usedHint`, `saved`, `err.*`, plus existing `settings.labelFa`, `labelEn`, `fieldType`, `options`, `showInList`, `builtIn`, `fieldsIntro`, `fieldsOf.rfp`, `fieldPriceWarning`, `fieldType.*`, `save`, `cancel`).

**Access (spec §5):**
- `layout.tsx`: `<SalesTabs … settings={boot.caps.settings || boot.caps.fields || boot.caps.fields_io} …/>` (`SalesTabs.tsx` unchanged).
- `settings/page.tsx`: `notFound()` unless `caps.settings || caps.fields || caps.fields_io`; call `listSalesRecordNumbers()` only when `caps.settings` (else pass `{ app: [], ledger: [], inquiry: [] }`). Build `labels: FieldIoLabels` on the server: for each of `'fa'` and `'en'`, `getTranslations({ locale, namespace: 'sales' })` (from `next-intl/server`; the `locale` option makes `i18n/request.ts` load that language) → `builtin[key][lang] = t(\`field.${key}\`)` for every `BUILTIN_RECORD_FIELDS` key, `headers[lang][c] = t(\`settings.fieldsIo.col.${c}\`)`, `types[lang][ty] = t(\`fieldType.${ty}\`)`. Pass `labels` to `SettingsView`. Never import a messages file in a client component.
- `SettingsView.tsx`: props gain `labels: FieldIoLabels`. Sections shown: all six with `caps.settings`, else only `fields`; initial section `caps.settings ? 'stages' : 'fields'`. Remove `FieldsEditor`, `FieldDialog`, `FIELD_TYPES`, `FieldSortKey`, `FieldRow` and now-unused imports (`saveSalesField`, `formatFieldOptions`, `parseFieldOptions`, `FieldDef`, `FieldType`, `Textarea` only if unused). Section `fields` renders `<RecordFieldsTable boot={boot} labels={labels} onDirtyChange={setFieldsDirty} />`. Switching section while `fieldsDirty` asks `ConfirmDialog` (`settings.unsaved`, confirm `settings.discard`, cancel `cancel`) before switching.

**Table (spec §7):** keep the intro paragraph (`settings.fieldsIntro`) and the `<h3>` "Record fields" (`settings.fieldsOf.rfp`); the header's other side holds `<FieldsIo/>` (view mode only) and **Edit** (`data-testid="sales-fields-edit"`, shown when `caps.fields`, disabled under View as). The Add field button and the edit dialog are gone. Table: `className="data-table w-full text-sm"`, `data-testid="sales-fields-rfp"`, wrapper `overflow-x-auto border-b border-border`.
- **View mode** columns: Farsi name · English name · Type · Values · Show in records list · Active (headers `settings.labelFa`, `labelEn`, `fieldType`, `options`, `showInList`, `active`). `SortTh` sorting on all six as today (`testId` `sales-fsort-<col>`; booleans sort "yes" first; no sort = built-ins in `BUILTIN_RECORD_FIELDS` order, then rfp defs by `position`). Built-in rows (`data-testid="sales-field-builtin-<key>"`): names `labels.builtin[key].fa` / `.en`, type `t(\`fieldType.${type}\`)`, values `—`, list Yes/No, Active a disabled checked checkbox, a `Tag` `settings.builtIn` after the Farsi name. Company rows (`data-testid="sales-field-<key>"`): `label_fa`, `label_en` (`dir="ltr"`), type, values `a, b, c` for `select` else `—`, list Yes/No, Active a disabled checkbox; inactive rows `text-muted-foreground`. No row click.
- **Edit mode** (Edit pressed): sorting off (plain `TH` headers), rows in saved order; drafts = `boot.fields.filter(rfp).sort(position).map(draftFromDef)` + one `emptyDraft()`. Built-in rows greyed (`text-muted-foreground`), text only. Company and new rows: `Input` Farsi name (`maxLength={80}`), `Input` English name (`maxLength={80}`, `dir="ltr"`), type `Select` (five types; disabled with `title` + small hint `settings.usedHint` when `used`), Values `Input` only when type is `select` (`placeholder` `settings.valuesHint`), two checkboxes. Typing into the last (empty) row appends a new `emptyDraft()`; a new row that is not the last has a remove button (`X` icon, `aria-label` `settings.removeRow`, `data-testid="sales-field-remove-<n>"`); existing rows cannot be removed. The price warning `settings.fieldPriceWarning` shows above the table.
- Save / Discard bars above and below the table (`data-testid` `sales-fields-save-top`, `sales-fields-save-bottom`, `sales-fields-discard-top`, `sales-fields-discard-bottom`); Save has `pending`, both disabled under View as. Save → `changedRows(drafts, rfpDefs)` → no rows: back to view mode; else `saveSalesFields(rows)`. `useRun()` from `./parts` (signature `run(action: () => Promise<{ok:true}|{ok:false;error:string}>, onDone?)`: toasts `error`, calls `onDone` and `router.refresh()` on ok) fits if the action wrapper returns `{ ok: true }` only when `data.ok` and stores `data.errors` in state otherwise (returning `{ ok: false, error: '' }` would toast an empty message — handle that case without `run`, or keep your own `pending`). Action `ok:false` → `toast.error(error)` like `useRun`; `data.ok === false` → for each error, draft `index[e.index]` gets a red outline (`outline outline-1 outline-destructive` on the row) and `t(\`settings.err.${code}\`)` in a full-width row under it (`data-testid="sales-field-error-<n>"`); nothing is saved. `data.ok` → `router.refresh()`, view mode.
- Discard (and section switch via `onDirtyChange`, and `beforeunload` while dirty) asks to confirm with `ConfirmDialog` (`settings.discardTitle` / `settings.discardBody`) when anything differs (`changedRows(...).rows.length > 0`). Client-side link navigation (Sales tabs) is not intercepted (App Router has no hook for it); `beforeunload` covers reload / close.
- Rows keep their test ids in edit mode (`sales-field-<key>` for company rows, `sales-field-builtin-<key>`, `sales-field-new-<n>` for new rows), so a test can scope inputs to a row. Test ids for inputs: `sales-field-input-<label_fa|label_en|type|values|list|active>-<n>`, where `<n>` = the row's index in the drafts array (company rows first, new rows after; built-ins not counted). New rows: `data-testid="sales-field-new-<n>"`.
- [ ] Build it; check on a temporary page (CLAUDE.md "UI check without a login": `app/[locale]/zz-fields/page.tsx` wrapping `SettingsView` in `NextIntlClientProvider` with a fake boot (`caps.fields` and `caps.fields_io` true, a few rfp defs, one `used`) and fake `labels`) in en and fa: view, sort, edit, add a row, List values, remove a new row, discard confirm. Delete the page and `rm -rf .next/dev/types` before `tsc`.
- [ ] `npx tsc --noEmit`, `npx eslint` on the four touched files → clean.

---

### Task 5: e2e

**Files:** Create `tests/e2e/sales-record-fields.spec.ts`; modify `tests/e2e/_sales.ts` (`SalesPerm` union gains `'sales_fields' | 'sales_fields_io'`). Pattern: `tests/e2e/sales-products.spec.ts` (throwaway `999…` user via `createEmployee`, role via `createSalesRole(page, name, ['sales', 'sales_fields', 'sales_fields_io'])`, role deleted in `finally` with `deleteRoleIfPresent`).

The local DB holds the real company: fields cannot be deleted, so the spec only edits fields it created (names carry a `tag = Date.now() % 100000`) and switches them off (Active unchecked) at the end. Never rename an existing field.

Test ids (from Tasks 3 and 4): Settings section tab `sales-settings-fields`; table `sales-fields-rfp`; Edit `sales-fields-edit`; Save `sales-fields-save-top|bottom`; Discard `sales-fields-discard-top|bottom`; confirm button of `ConfirmDialog` `sales-confirm`; inputs `sales-field-input-<label_fa|label_en|type|values|list|active>-<n>` (`<n>` = index among company + new rows, built-ins excluded); rows `sales-field-<key>` in view and edit mode (a field labelled `E2E Field <tag>` in English gets key `x_e2e_field_<tag>`; scope its inputs with `row.locator('[data-testid^="sales-field-input-label_en-"]')`), new rows `sales-field-new-<n>`; Export `sales-fields-export`; Import `sales-fields-import`, file input `sales-fields-import-file`, counts `sales-fields-import-count-<new|update|unchanged|builtin|error>`, run `sales-fields-import-run`.

- [ ] As the throwaway user: `/sales/settings` → Fields → Edit → in the last (empty) row type Farsi + English `E2E Field <tag>`, type List, values `a, b` → Save → view mode shows the row with values `a, b`. Edit → change its English name to `E2E Field <tag> 2` → Save → shown. Edit → change it again → Discard → confirm → the old name is still shown.
- [ ] Export (`page.waitForEvent('download')`) → Import → set the downloaded file on `sales-fields-import-file` → counts: new 0, updated 0, built-in 36, errors 0 → `sales-fields-import-run` disabled.
- [ ] Cleanup: Edit → uncheck Active on the spec's field → Save; delete the role.
- [ ] Run against the local stack only if the lead says so (CLAUDE.md e2e rules); otherwise `npx playwright test --list tests/e2e/sales-record-fields.spec.ts` must list it, and `npx tsc --noEmit` is clean.

---

### Task 6: Whole-app checks + local stack (lead)

- [ ] Remove message keys no longer used (check each with `grep -rn` in `app/` and `lib/` first): `sales.settings.addField`, `editField`, `noFields`, `fieldDialogHint`, `typeFixed`, `optionsHint`, `fieldActive`, `fieldName` (keep `retired`: stages use it).
- [ ] `npx tsc --noEmit`, `npm run lint`, `npm run test:unit`, `npm run build` in the worktree.
- [ ] `scripts/local-stack.sh use ../bj-fields` + `deploy fields-bulk`; sign in on `:3501`, try Edit, Save, Export, Import with real data (live data has duplicate names — Review Focus 3); check the Roles page shows both switches and that a role holding `sales_settings` got `sales_fields`.
- [ ] `scripts/local-stack.sh drop fields`.

### Task 7: Docs, PR (lead)

- [ ] `docs/REQUIREMENTS.md` FR-100; `docs/PERMISSIONS.md` (two keys, Settings access, record field edits moved off `sales_settings`); `docs/DATA_MODEL.md` (`used`, type rule, `app_sales_save_fields`, the accepted record-save / type-change race); `docs/CHANGELOG.md`; `docs/TASKS.md`; CLAUDE.md Gotchas: catalog count 40 (update the "38 since FR-99" line), "Record field edits need `sales_fields`, imports `sales_fields_io`; `private.sales_field_apply` is the one write path (behind `private.sales_field_lock`)"; AGENT-LOG entry.
- [ ] `/wrap-up` (stops before merge unless the owner says merge).

## Open questions for the lead

All settled (2026-11-30):
1. **Ledger import making fields** — owner: never; Task 1 step 10 + Task 3 (spec D15). The full single record import (similar-name merge, aliases, blocking bad values) is FR-101, after this PR.
2. **Leaving with unsaved edits** — lead accepted: confirm on section switch, Discard and `beforeunload` only.
3. **List values containing a comma** — lead accepted: untouched cells are never re-split; an edited cell is split.
