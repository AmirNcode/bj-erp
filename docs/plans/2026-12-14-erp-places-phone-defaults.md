# ERP: phone format, Province / City fields, default values (FR-104) — plan

Spec: `docs/specs/2026-12-14-erp-places-phone-defaults-design.md` (approved). Worktree `/Users/amir/Workspace/bj-places`,
branch `feat/erp-places-phone-defaults` (already holds the sub-form fix). Order: 0 (lead, done) → 1 ∥ 2 → 3 ∥ 4 → 5 (lead).

## Global Constraints

- Task 0 already wrote: types in `lib/erp/types.ts` (`Places`, `Province`, `City`, `CityInput`, `FieldConfig.default`,
  `FieldConfig.province_field_id`, `ErpBootstrap.places`, new reasons), `messages/{fa,en}.json` (`erp.types/typeDesc/errors/settings/build/forms`),
  actions `erpPlaces()` and `saveCity(p)` in `lib/actions/erp.ts`, `lib/supabase/types.ts`, fixture `tests/fixtures/erp-phone-cases.json`
  (`in` typed, `out` stored / shown, `key` comparison digits). Do not edit these files; report a missing copy key.
- Cells: `province` = `iran_provinces.code` (string), `city` = `sales_cities.id` (string). Config `city` = `{province_field_id}`; `province` = `{}`.
- `config.default`: single_select = option id, multi_select = option ids, checkbox = `true`; key absent = none. A saved `config` object is the whole
  truth: sent without `default` (or with null, `''`, `[]`, `false`) = no default. A save without `config` (rename) keeps it.
- New error reasons: `bad_city`, `city_needs_province`, `form_needs_province`, `form_needs_city`, `province_locked`, `city_exists`.
- SQL is add-only and must work with the still-running old app. Every ERP switch over field types (SQL `case` lists, TS `Record<FieldType, …>`)
  must handle the two new types.
- UI: Blueprint (`docs/DESIGN.md`): `data-table`, no `shadow-*`, no `text-[Npx]`, touch targets ≥ 44px on phones (`max-md:h-11`), copy through
  `useTranslations('erp')`, locale `fa`/`en`; View as (`useViewAs()`, or `ctx.canEdit` / `ctx.canBuild`) hides write controls.
- Two implementers share this worktree at the same time. Touch only your own files, never `git add -A`, `stash`, `reset` or `checkout`; commit with
  `git add <files> && git commit -m "…" -- <files>` (retry if `index.lock` exists). Errors in the other task's files are not yours.
- Never commit `.env.local`. Never touch db `postgres` of :3501.

## Review Focus

1. Changing a province clears the city exactly once, logs it, and never leaves a city outside its province.
2. An explicit `null` beats a default; existing rows never change; a sub-form with only untouched defaults is empty.
3. Phone: one rule in SQL and TS (both run the fixture); a formatted re-save of an old number writes no history.
4. Non-builders cannot call `app_erp_places` / `app_erp_save_city`; old Sales' city permissions are unchanged.

## Task 1 — SQL (migrations, schema.sql, tests)

Files: create `supabase/migrations/20261214120000_erp_places_types.sql`, `…120001_erp_places_rows.sql`, `…120002_erp_phone_defaults.sql`
(split as you need, each self-consistent), `tests/sql/erp-places.sql`, `tests/sql/erp-phone-defaults.sql`, `tests/unit/erp-phone-fixture-sync.test.ts`; modify `supabase/schema.sql`
(patch only the hunks of a before / after dump of the clone), and an existing `tests/sql/erp-*.sql` only where this spec changes the expected value:
`erp-field-types-writes.sql` lines 336–337 become `"0912-345-6789"` and `"+98-21-1234-5678"`. Redefine functions from their current body in `supabase/schema.sql` (`create or replace`),
keeping everything else. Every new `private.*` function: `security definer` (unless immutable), `search_path ''`, revoked from public.

Places:
- `erp_fields_type_check`: add `province`, `city`.
- `private.erp_places(p_company uuid) returns jsonb` = `{provinces:[{code,name_fa,name_en}] by position, cities:[{id,province_code,name_fa,name_en,active}] by name_fa collate "fa-IR-x-icu"}`.
- `app_erp_bootstrap`: add `places` = that, only when the company has a `province` or `city` field (active or retired: History needs the names), else JSON null.
- `public.app_erp_places()` stable; `public.app_erp_save_city(p jsonb)`: both refuse without `private.erp_can_build()` (`erp: forbidden`, 42501);
  revoke from public / anon, grant to authenticated, as `app_erp_save_currency`.
- Move the body of `app_sales_save_city` after its permission checks into `private.sales_city_save(p_company uuid, p jsonb)`; `app_sales_save_city`
  keeps its checks, errors and return value exactly. `app_erp_save_city` returns `{id, province_code, name_fa, name_en, active}` (the helper returns more), refuses
  a blank Farsi name (`name_required`) and a name over 80 characters (`too_long`) first, and maps the helper's errors: duplicate (23505) → `erp_invalid('city_exists')`, `sales: not found` → `erp: not found` P0002, invalid input → `erp_invalid('bad_value')`.
- A company whose city list was never seeded: creating a Province / City field (in `app_erp_save_field`) and `app_erp_save_city` call
  `private.sales_seed_customer_lists(company)` only when the company has neither a `sales_cities` nor a `sales_contractor_categories` row (the guard
  `private.sales_ensure` uses; do not call `sales_ensure`, it also creates Sales stages and currencies). `app_erp_places` is read-only.
- `private.erp_field_config`: `province` → `{}`; `city` → requires `province_field_id` = an active `province` field of the same table (`bad_value`);
  changing it while a non-deleted row holds this city cell → `erp_invalid('province_locked', p_self, <count>)`.
- Hard-coded type lists to extend: `app_erp_save_field`, `app_erp_change_type` (so a change into them answers `type_unsupported`), the lookup / rollup target
  list and the rollup condition list in `erp_field_config`, and the `case` lists of `erp_query_where` / `erp_query_order`.
- `private.erp_field_users`: an active `city` field uses its province field, so `app_erp_retire_field` and `app_erp_change_type` refuse the province with
  `in_use`. (`app_erp_retire_table` does not call it: nothing to do there.)
- `app_erp_retire_field`, restoring a `city`: its province field must be active and still of type `province`, else `retired`.
- `private.erp_cell`: `province` string with an existing code else `bad_option`; `city` string uuid of a company city that is active or equals `p_old`, else `bad_city`.
- `private.erp_row_create`: on the final cells, every city cell needs its province cell (`city_needs_province`) and must belong to it (`bad_city`), `field_id` = the city field.
- `private.erp_row_save`: after merging, for each `city` field of the table (retired ones too) whose province cell changed in this save and whose key was **not**
  sent: drop the city cell and append it to `v_changed`, so it is logged like any change. No cell conflict is raised for it (the conflict check covers sent keys
  only: leave it so). Then run the create check for city fields that were sent or whose province changed; untouched old cells are never re-checked.
- `private.erp_convert_cell` + `app_erp_change_type`: province → text and city → text give `coalesce(name_fa, name_en)`; nothing converts into them; neither can be primary
  (the existing type lists of `app_erp_set_primary` / `app_erp_change_type` already refuse them).
- `private.erp_query_where`: ops `any_of, none_of, empty, not_empty` (list kind). `erp_query_order`: by `name_fa collate "fa-IR-x-icu"` through a scalar subselect.
  `erp_query_search`: cells whose province / city Farsi or English name contains the text.
- Lookup target: allowed. Rollup: only `count` / `count_filled`; rollup conditions work. Formula: not readable (as today for text).
- `app_erp_save_form`: when `items` or `kind` is sent, over **active** fields on the form: a `create` form with a City item but not its Province item →
  `erp_invalid('form_needs_province', <city field>, null, array[<province name>])`; an `update` form with a Province item but not every active City that follows it →
  `erp_invalid('form_needs_city', <province field>, null, array[<missing city names>])`. Names = `coalesce(name_fa, name_en)`.

Phone (immutable, search_path '', revoked from public):
- `private.erp_phone_format(text)`: spec §4 rules 1–5; input already passed `erp_tidy`'s check. After `+98` / `0098`: exactly 10 digits not starting
  with 0; starting 9 → 3-3-4, otherwise 2-4-4. `erp_tidy('phone', …)` returns its result.
- `private.erp_phone_key(text)`: Persian / Arabic digits → ASCII, separators removed, then a leading `+98` / `0098` → `0`, then digits only.
- `erp_row_save`: a phone value equal to `erp_phone_format(<old cell>)` is not a change.
- `erp_query_where` (contains / not_contains / is / is_not) and `erp_query_search`: when the typed text has ≥ 3 digits and only digits (any script), spaces,
  `+ - ( )`, compare `erp_phone_key` of both sides; otherwise as today.

Defaults:
- `erp_field_config`: for single_select / multi_select / checkbox accept `default`: from `p_in` when `p_in` is not null (key absent there = none), else
  from `p_old`. JSON null, `''`, `[]` and `false` = none (key not stored). Ids must be active options of the resulting list (`bad_option`), multi deduplicated; wrong JSON type → `bad_value`.
- `erp_row_create`: for each active field of the table with `config ? 'default'` whose key is absent from `p_cells`, write the default. A sent `null` stays empty.
  This must hold for `app_erp_create_row`, `app_erp_submit_form` and its `p_new` rows; the create log entry holds the defaults.
- `app_erp_change_type` single ↔ multi (today it copies `v_f.config` as is) converts `default` (multi with several ids → dropped); any other type change drops it.

Tests (RED first, on a clone; header style of `tests/sql/erp-field-types-writes.sql`): everything in spec §9 "SQL", plus Review Focus 1–4 and the old Sales path
(`app_sales_save_city` as `sales_settings` holder and as someone without it). `erp-phone-defaults.sql` embeds `tests/fixtures/erp-phone-cases.json` verbatim between its
first pair of `$fx$` markers and checks `out`, `key` and `out` → `out`; `erp-phone-fixture-sync.test.ts` copies `tests/unit/erp-formula-fixture-sync.test.ts` for it.
Run (from the worktree):
- `scripts/local-stack.sh clone fr104`; dump before: `docker exec bj-approvals-finance-db-1 pg_dump -U supabase_admin -s -O -d x_fr104 > <scratch>/before.sql`.
- each migration: `scripts/local-stack.sh psql x_fr104 -1 -f - < supabase/migrations/<file>.sql`; the same dump after; `diff -u` → `patch` those hunks into `supabase/schema.sql`
  (skip any hunk the migrations did not cause).
- `scripts/local-stack.sh sqltest x_fr104 <file>` for the two new files, every `tests/sql/erp-*.sql`, `sales-history.sql`, `sales-customer-registry.sql`. It stops at the first
  failing file, so run the files one by one. Where an existing file fails, run it on a clone without the migrations before calling it pre-existing.
- `npm run test:unit -- tests/unit/erp-phone-fixture-sync.test.ts`. A changed migration needs a fresh clone. At the end: `scripts/local-stack.sh drop fr104` (and any other clone).

## Task 2 — pure TypeScript (`lib/erp/*` except `types.ts`)

Files: create `lib/erp/phone.ts`, `lib/erp/places.ts`, `tests/unit/erp-phone.test.ts`, `tests/unit/erp-places.test.ts`; modify `lib/erp/{cellInput,format,links,history,fieldForm,fieldTypes,query,forms,subforms,prefs}.ts`
as needed and their existing `tests/unit/erp-*.test.ts` (not the `.tsx` files, not `erp-phone-fixture-sync.test.ts`).

- `phone.ts`: `formatPhone(s: string): string`, `phoneHref(s: string): string` (`tel:` + digits and a leading `+`). Test runs the fixture (`in` → `out`, and `out` → `out`).
  `tidyText('phone', …)` returns the formatted value; `displayCell` formats older values. Same rules as SQL: spec §4; after `+98` / `0098` exactly 10 digits not
  starting with 0, starting 9 → 3-3-4, otherwise 2-4-4. `erp-field-types.test.ts` lines 36–37 now expect `0912-345-6789` and `+98-21-1234-5678`.
- `places.ts`: `placeOptions(field: ErpField, places: Places | null, province?: string | null): ListOption[]` (province: all; city: cities of `province`, or of every province when `province`
  is undefined, none when null; `color: 'gray'`, hidden cities `active: false`, sorted by Farsi name for cities, list order for provinces; a province's `id` is its code;
  with `province` undefined, for filters, a city's names read `City — Province` so equal names differ);
  `placeName(type, id, places, locale): string` ('' when unknown; English falls back to Farsi);
  `cityFieldsOf(fields: ErpField[], provinceFieldId: string): ErpField[]` (active only).
- `displayCell`'s ctx (and `links.ts`' ctx) gains **required** `places: Places | null`, so `tsc` lists every caller for Tasks 3 and 4. Province / city show `placeName`.
- `parse` / cell input for both types: the id string, empty → null. Filter ops for both: `any_of, none_of, empty, not_empty`.
- `fieldTypes.ts`: both in the `choices` group after `checkbox`; icons `Map` (import it as `MapIcon`) for province and `MapPin` for city, from lucide; keywords `Province استان`, `City شهر`.
- `fieldForm.ts`: `TARGETS.province = ['text']`, `TARGETS.city = ['text']`; `validateFieldForm`: a city without an active Province field in `config.province_field_id` → `config: 'bad_value'`;
  a `default` naming an inactive or unknown option → `config: 'bad_option'` (`''`, `[]`, `false` = none, fine). `links.ts`: both are lookup targets; rollup only count / count_filled.
- `forms.ts`: `defaultValues(form: ErpForm, canAssign: boolean): FormValues` (active input items with a `config.default`);
  `createCells(form, values, canAssign)` = `changedCells(form, {}, values, canAssign)` plus, for every defaulted input item that is empty in `values`, an explicit `null`.
- `subforms.ts`: `addDraft` takes the child form's defaults as the draft's starting `values` (new last argument `initial: FormValues = {}`);
  `draftHasEntries(d, sub?: ErpForm)` ignores values equal to the child form's defaults and keys absent from `d.values` — a default the person
  **cleared** (key present, empty value) counts as an entry;
  `newRowsPayload` uses `createCells`.
- Tests: each rule above, including a cleared default → `null`, untouched default → sent as its value, sub-form with only defaults → no entries.

Run `npm run test:unit -- tests/unit/erp-` (all green except, until Task 1 commits, `erp-phone-fixture-sync.test.ts`). `tsc` errors may remain only in `app/[locale]/(app)/erp/**` (missing `places`); list them in the report.

## Task 3 — grid, row panel, filters, Settings › Cities

Files: `app/[locale]/(app)/erp/_components/{grid,row}/**`, `_components/TableView.tsx`, `_components/ErpSettingsTabs.tsx`, `erp/settings/page.tsx`, create `_components/CitiesEditor.tsx`,
`_components/CityDialog.tsx`, `tests/unit/erp-city-editor.test.tsx`, `tests/unit/erp-place-cells.test.tsx`. Not `forms/**` or `build/**` (Task 4, running at the same time).
From `lib/erp` (done): `formatPhone`, `phoneHref` (`phone.ts`); `placeOptions(field, places, province?)`, `placeName(type, id, places, locale)`, `cityFieldsOf(fields, provinceFieldId)` (`places.ts`).

- **First, and commit it at once (Task 4 imports it):** `grid/pickers.tsx`. `OptionPicker` gains optional `searchable` (the existing `search` prop of `Picker`, label `erp.common.search`; matches
  both names through `erpNameKey`; query cleared on close) and a way to leave out the colour dot. Export
  `PlacePicker({ field: ErpField, places: Places | null, province: string | null, value: string | null, onChange: (v: string | null) => void, label: string, locale, invalid?, describedBy? })`:
  searchable, no dot, options from `placeOptions`, hidden cities left out except the current value; picking the chosen one again clears it. A City whose `province` is null is `aria-disabled`
  (not `disabled`: the grid must keep focus and Escape) and shows `errors.city_needs_province`.
- `CellView`, `ConflictNote`, `LinkPicker`, `PhoneList` and the filter panel read `useErpBoot().places` inside; **their props do not change** (Task 4's files call the first three).
  `TableCtx` gains `places: Places | null`, set in `TableView` from `boot.places`, for the `ctx`-based `displayCell` / link / history calls (`linkedCtx` spreads it).
- `CellView`: province / city show the name as plain text. `TextLink` for a phone formats the value first (`formatPhone`), then tests it, shows it and links with `phoneHref`; without that every
  older number loses its link, because `tidyText` now returns the dashed form. `RowFields` uses the same `TextLink`.
- `cellDraft.ts` `initDraft`: a phone starts as `formatPhone(value)`. `CellEditor`: a phone equal to `formatPhone(<old cell>)` is not saved, and after a commit the input shows the formatted value.
- `CellEditor`: both types edit with `PlacePicker` (commit on pick, like a single list); the city's province = the row's cell at `config.province_field_id`.
- `useRowSave`: saving a province also clears the cities that follow (`cityFieldsOf`) in the optimistic row, and a failed save restores them. On success the server row replaces the local one.
  Saving a city while its row's province is still saving waits for that save, then uses the version of the row it returned, so it never conflicts with the automatic clear.
- Filter menu: both types use the multi `OptionPicker`, `searchable`, with `placeOptions(field, places)` (its city names already carry the province).
- Row history and link lists show names.
- Settings: tab `cities` (after currencies) → `CitiesEditor({ tabs, places })`; `settings/page.tsx` loads `erpPlaces()` on the server for that tab only (`notFound()` when it fails). Page pattern of
  `CurrenciesEditor`; behaviour model `sales/_components/CustomerListsEditor.tsx`: province select (first province by default), Add city, count line, `citiesNote`, `data-table` (Farsi name, English
  name, status, Hide / Show), list on phones. The Farsi name is a button (`editCityFor`) that opens the rename dialog. Hide / Show sends id + **both** names + `active` (the save overwrites the names).
  `CityDialog` = Farsi name (required), English name; errors under the field (`city_exists`, `name_required`, `too_long`). Update the list from the returned city, then `router.refresh()`. View as: no write controls.
- Tests: `erp-place-cells.test.tsx`: `PlacePicker` (hidden city left out, hidden current value kept, no province), `TextLink` with an old undashed number, and `useRowSave` through `renderHook` (province
  clears the city, a failed save restores it, a city picked meanwhile goes out with the returned version). `erp-city-editor.test.tsx`: add, duplicate error, hide, View as.
- Check: `npx tsc --noEmit` shows no error in your files, eslint on them, `npm run test:unit -- tests/unit/erp-city-editor.test.tsx tests/unit/erp-place-cells.test.tsx tests/unit/erp-row-save.test.ts`.

- `PlacePicker` labels a hidden current city with `grid.hiddenOption` ("{name} (hidden)"), not the retired wording.

## Task 4 — field dialog, change type, form builder, form fill

Files: `app/[locale]/(app)/erp/_components/{build,forms}/**`, `tests/unit/erp-subform-fill.test.tsx`, create `tests/unit/erp-form-defaults.test.tsx`, `tests/e2e/erp-places.spec.ts`. Not `grid/**` or `row/**`
(Task 3, running at the same time).
From `lib/erp` (done): `formatPhone` (`phone.ts`); `placeOptions(field, places, province?)`, `placeName(type, id, places, locale)`, `cityFieldsOf(fields, provinceFieldId)` (`places.ts`);
`defaultValues(form, canAssign)`, `createCells(form, values, canAssign)` (`forms.ts`); `addDraft(…, initial)`, `draftHasEntries(d, sub)` (`subforms.ts`).
From Task 3, its first commit: `PlacePicker({ field: ErpField, places: Places | null, province: string | null, value: string | null, onChange: (v: string | null) => void, label: string, locale, invalid?, describedBy? })`
in `../grid/pickers` (a City with `province` null explains itself). Do `build/**` first; `forms/**` needs it. Read places from `useErpBoot().places` everywhere, not from `ctx`; the props of
`CellView`, `ConflictNote` and `LinkPicker` stay as they are.

- `FieldDialog`: City shows a **Province field** select (active Province fields of the table; preselected when there is one; `provinceFieldHint`), or `needProvinceField` + a `createProvinceField` button that creates
  `{ type: 'province', name_fa: 'استان', name_en: 'Province' }`, modelled on `CurrencyFieldPicker` in the same file. None chosen → `errors.required` under it; `province_locked` shows under it too.
  Single / multi list: **Default value** under the options (active, named options, `noDefault`; multi = several). New options already carry the id they are saved with, so they can be picked at once.
  Retiring or deleting the default option removes it from the default and shows `defaultDropped`. Yes/no: checkbox `tickedByDefault`. `defaultHint` under each.
  `config()` for these three types always holds `default`; none = `''`, `[]` or `false` (and Yes/no now returns a config).
- After a Province / City field is created (also by the button) and `boot.places` is null, call `router.refresh()` so the bootstrap brings the lists.
- `ChangeTypeDialog`, `FormulaConfig` pass `places` to `displayCell` / `formulaDisplay`. `ConditionEditor`: both types use the multi `OptionPicker` with `placeOptions(field, places)` (its city names already
  carry the province); add `searchable` once Task 3's commit has it.
- `FormBuilder`: `form_needs_province` / `form_needs_city` show through `erpErrorText(t, r, fields, locale)` (today it passes neither, so `{field}` would read "This field"); the preview's `values` are `defaultValues(preview, true)`.
- `FormFill` / `FormFields` / `SubformPanel`: create forms and sub-forms start with `defaultValues`; submit uses `createCells` for create forms, `changedCells` for update forms; "Submit another" starts from the defaults
  again; `isBlankDraft` uses `draftHasEntries(d, sub)`. `reloadForm` on a create form (and its kept drafts) puts the kept entries **over** the new form's defaults; a kept `null` stays cleared.
  Province and City use `PlacePicker`; changing a province sets the cities that follow it in the same form or sub-form to `null`. The city's province = the form's value when the Province item is on the form,
  else the loaded row's cell (`detail.row.cells[province_field_id]`) with help text `forms.cityOf` (`placeName` of that code) / `forms.cityNoProvince`.
- Phone inputs show dashes on blur: wrap the phone `TextEditor` of `FieldInput` in an element whose `onBlur` sets the draft to `formatPhone(draft)` when it parses. (`TextEditor` has no `onBlur`, `useBlurFormat` is for numbers only.)
  Nothing moves while typing.
- Unit tests (`places` in the fake bootstrap; `null` in `erp-subform-fill.test.tsx`): prefilled default submitted as shown; cleared default sent as `null`; untouched default-only sub-form ignored on Submit and refused by Done;
  province change clears the city; update form with City alone filters by the row's province; phone gets dashes on blur.
- e2e `erp-places.spec.ts` (model: `erp-field-types.spec.ts`): builder adds Province, City, a defaulted list and a phone; a form row saves with the default and a dashed phone; changing the province in the grid clears the city; Settings › Cities adds and hides a city. Do not run it; the lead does.
- Check: `npx tsc --noEmit` shows no error in your files, eslint on them, `npm run test:unit -- tests/unit/erp-form-defaults.test.tsx tests/unit/erp-subform-fill.test.tsx`.

## Task 5 — lead

Full Vitest, `tsc`, lint, `npm run build`, audit gate, `npm run test:deploy`; migrations + SQL tests on a restore of the newest live backup; docs; PR; review; `:3501`; e2e; merge.
