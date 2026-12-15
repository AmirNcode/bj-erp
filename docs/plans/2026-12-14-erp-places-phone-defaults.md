# ERP: phone format, Province / City fields, default values (FR-104) — plan

Spec: `docs/specs/2026-12-14-erp-places-phone-defaults-design.md` (approved). Worktree `/Users/amir/Workspace/bj-places`,
branch `feat/erp-places-phone-defaults` (already holds the sub-form fix). Order: 0 (lead, done) → 1 ∥ 2 → 3 ∥ 4 → 5 (lead).

## Global Constraints

- Task 0 already wrote: types in `lib/erp/types.ts` (`Places`, `Province`, `City`, `CityInput`, `FieldConfig.default`,
  `FieldConfig.province_field_id`, `ErpBootstrap.places`, new reasons), `messages/{fa,en}.json` (`erp.types/typeDesc/errors/settings/build/forms`),
  actions `erpPlaces()` and `saveCity(p)` in `lib/actions/erp.ts`, `lib/supabase/types.ts`, fixture `tests/fixtures/erp-phone-cases.json`
  (`in` typed, `out` stored / shown, `key` comparison digits). Do not edit these files; report a missing copy key.
- Cells: `province` = `iran_provinces.code` (string), `city` = `sales_cities.id` (string). Config `city` = `{province_field_id}`; `province` = `{}`.
- `config.default`: single_select = option id, multi_select = option ids, checkbox = `true`; key absent = none.
- New error reasons: `bad_city`, `city_needs_province`, `form_needs_province`, `form_needs_city`, `province_locked`, `city_exists`.
- SQL is add-only and must work with the still-running old app. Every ERP switch over field types (SQL `case` lists, TS `Record<FieldType, …>`)
  must handle the two new types.
- UI: Blueprint (`docs/DESIGN.md`): `data-table`, no `shadow-*`, no `text-[Npx]`, touch targets ≥ 44px on phones (`max-md:h-11`), copy through
  `useTranslations('erp')`, locale `fa`/`en`; View as (`useViewAs()`, or `ctx.canEdit` / `ctx.canBuild`) hides write controls.
- Never commit `.env.local`. Never touch db `postgres` of :3501.

## Review Focus

1. Changing a province clears the city exactly once, logs it, and never leaves a city outside its province.
2. An explicit `null` beats a default; existing rows never change; a sub-form with only untouched defaults is empty.
3. Phone: one rule in SQL and TS (both run the fixture); a formatted re-save of an old number writes no history.
4. Non-builders cannot call `app_erp_places` / `app_erp_save_city`; old Sales' city permissions are unchanged.

## Task 1 — SQL (migrations, schema.sql, tests)

Files: create `supabase/migrations/20261214120000_erp_places_types.sql`, `…120001_erp_places_rows.sql`, `…120002_erp_phone_defaults.sql`
(split as you need, each self-consistent), `tests/sql/erp-places.sql`, `tests/sql/erp-phone-defaults.sql`; modify `supabase/schema.sql`
(patch only the hunks of a before / after dump of the clone), and an existing `tests/sql/erp-*.sql` / `sales-history.sql` only where a
hard-coded list must grow. Redefine functions from their current body in `supabase/schema.sql` (`create or replace`), keeping everything else.

Places:
- `erp_fields_type_check`: add `province`, `city`.
- `private.erp_places(p_company uuid) returns jsonb` = `{provinces:[{code,name_fa,name_en}] by position, cities:[{id,province_code,name_fa,name_en,active}] by name_fa collate "fa-IR-x-icu"}`.
- `app_erp_bootstrap`: add `places` = that, only when the company has a `province` or `city` field, else JSON null.
- `public.app_erp_places()` stable; `public.app_erp_save_city(p jsonb)`: both refuse without `private.erp_can_build()` (`erp: forbidden`, 42501);
  revoke from public / anon, grant to authenticated, as `app_erp_save_currency`.
- Move the body of `app_sales_save_city` after its permission checks into `private.sales_city_save(p_company uuid, p jsonb)`; `app_sales_save_city`
  keeps its checks, errors and return value exactly. `app_erp_save_city` returns `{id, province_code, name_fa, name_en, active}` and maps the helper's errors:
  duplicate (23505) → `erp_invalid('city_exists')`, `sales: not found` → `erp: not found` P0002, invalid input → `erp_invalid('bad_value')`.
- A company whose city list was never seeded: creating a Province / City field and `app_erp_save_city` call `private.sales_ensure(company)` only when
  the company has no `sales_cities` row. `app_erp_places` is read-only.
- `private.erp_field_config`: `province` → `{}`; `city` → requires `province_field_id` = an active `province` field of the same table (`bad_value`);
  changing it while a non-deleted row holds this city cell → `erp_invalid('province_locked', p_self, <count>)`.
- `app_erp_save_field` type list: add both. `private.erp_field_users`: an active `city` field uses its province field — so Retire and Change type of the
  province are refused `in_use`. Check every caller of `erp_field_users`: retiring a whole table with its own pair must still work.
  Restoring a `city` whose province field is retired → `retired`.
- `private.erp_cell`: `province` string with an existing code else `bad_option`; `city` string uuid of a company city that is active or equals `p_old`, else `bad_city`.
- `private.erp_row_create`: on the final cells, every city cell needs its province cell (`city_needs_province`) and must belong to it (`bad_city`), `field_id` = the city field.
- `private.erp_row_save`: after merging, for each `city` field of the table (retired ones too) whose province cell changed in this save and whose key was **not**
  sent: drop the city cell and append it to `v_changed`, so it is logged like any change. No cell conflict is raised for it. Then run the create check for
  city fields that were sent or whose province changed; untouched old cells are never re-checked.
- `private.erp_convert_cell` + `app_erp_change_type`: province → text and city → text give `coalesce(name_fa, name_en)`; nothing converts into them; neither can be primary.
- `private.erp_query_where`: ops `any_of, none_of, empty, not_empty` (list kind). `erp_query_order`: by `name_fa collate "fa-IR-x-icu"` through a scalar subselect.
  `erp_query_search`: cells whose province / city Farsi or English name contains the text.
- Lookup target: allowed. Rollup: only `count` / `count_filled`; rollup conditions work. Formula: not readable (as today for text).
- `app_erp_save_form`: when `items` or `kind` is sent, over **active** fields on the form: a `create` form with a City item but not its Province item →
  `erp_invalid('form_needs_province', <city field>, null, array[<province name>])`; an `update` form with a Province item but not every active City that follows it →
  `erp_invalid('form_needs_city', <province field>, null, array[<missing city names>])`. Names = `coalesce(name_fa, name_en)`.

Phone (immutable, search_path '', revoked from public):
- `private.erp_phone_format(text)`: spec §4 rules 1–5; input already passed `erp_tidy`'s check. `erp_tidy('phone', …)` returns its result.
- `private.erp_phone_key(text)`: Persian / Arabic digits → ASCII, leading `+98` / `0098` → `0`, then digits only.
- `erp_row_save`: a phone value equal to `erp_phone_format(<old cell>)` is not a change.
- `erp_query_where` (contains / not_contains / is / is_not) and `erp_query_search`: when the typed text has ≥ 3 digits and only digits (any script), spaces,
  `+ - ( )`, compare `erp_phone_key` of both sides; otherwise as today.

Defaults:
- `erp_field_config`: for single_select / multi_select / checkbox accept `default` (from `p_in` when given, else `p_old`); JSON null, `[]` and `false` = none (key absent);
  ids must be active options (`bad_option`), multi deduplicated; wrong JSON type → `bad_value`.
- `erp_row_create`: for each active field of the table with `config ? 'default'` whose key is absent from `p_cells`, write the default. A sent `null` stays empty.
  This must hold for `app_erp_create_row`, `app_erp_submit_form` and its `p_new` rows; the create log entry holds the defaults.
- `app_erp_change_type` single ↔ multi converts `default` (multi with several ids → dropped); any other type change drops it.

Tests (RED first, on a clone; header style of `tests/sql/erp-field-types-writes.sql`): everything in spec §9 "SQL", with the phone fixture cases inlined, plus Review Focus 1–4
and the old Sales path (`app_sales_save_city` as `sales_settings` holder and as someone without it).
Run: `scripts/local-stack.sh clone fr104`, apply the migrations, `sqltest x_fr104` with the new files, every `tests/sql/erp-*.sql`, `sales-history.sql`,
`sales-customer-registry.sql`. Where an existing file fails, run it on a clone without the migrations before calling it pre-existing. Drop the clones at the end.

## Task 2 — pure TypeScript (`lib/erp/*` except `types.ts`)

Files: create `lib/erp/phone.ts`, `lib/erp/places.ts`, `tests/unit/erp-phone.test.ts`, `tests/unit/erp-places.test.ts`; modify `lib/erp/{cellInput,format,links,history,fieldForm,fieldTypes,query,forms,subforms,prefs}.ts`
as needed and their `tests/unit/erp-*.test.ts`.

- `phone.ts`: `formatPhone(s: string): string`, `phoneHref(s: string): string` (`tel:` + digits and a leading `+`). Test runs the fixture (`in` → `out`, and `out` → `out`).
  `tidyText('phone', …)` returns the formatted value; `displayCell` formats older values.
- `places.ts`: `placeOptions(field: ErpField, places: Places | null, province?: string | null): ListOption[]` (province: all; city: cities of `province`, or of every province when `province`
  is undefined, none when null; `color: 'gray'`, hidden cities `active: false`, sorted by Farsi name for cities, list order for provinces; a province's `id` is its code);
  `placeName(type, id, places, locale): string` ('' when unknown; English falls back to Farsi);
  `cityFieldsOf(fields: ErpField[], provinceFieldId: string): ErpField[]` (active only).
- `displayCell`'s ctx (and `links.ts`' ctx) gains **required** `places: Places | null`, so `tsc` lists every caller for Tasks 3 and 4. Province / city show `placeName`.
- `parse` / cell input for both types: the id string, empty → null. Filter ops for both: `any_of, none_of, empty, not_empty`.
- `fieldTypes.ts`: both in the `choices` group after `checkbox`; icons `Map` (province) and `MapPin` (city) from lucide; keywords `Province استان`, `City شهر`.
- `fieldForm.ts`: `TARGETS.province = ['text']`, `TARGETS.city = ['text']`; `validateFieldForm`: a city without an active Province field in `config.province_field_id` → `config: 'bad_value'`;
  a `default` naming an inactive or unknown option → `config: 'bad_option'`. `links.ts`: both are lookup targets; rollup only count / count_filled.
- `forms.ts`: `defaultValues(form: ErpForm, canAssign: boolean): FormValues` (active input items with a `config.default`);
  `createCells(form, values, canAssign)` = `changedCells(form, {}, values, canAssign)` plus, for every defaulted input item that is empty in `values`, an explicit `null`.
- `subforms.ts`: `addDraft` takes the child form's defaults as the draft's starting `values` (new last argument `initial: FormValues = {}`);
  `draftHasEntries(d, sub?: ErpForm)` ignores values equal to the child form's defaults — a default the person **cleared** counts as an entry;
  `newRowsPayload` uses `createCells`.
- Tests: each rule above, including a cleared default → `null`, untouched default → sent as its value, sub-form with only defaults → no entries.

Run `npm run test:unit -- tests/unit/erp-` (all green). `tsc` errors may remain only in `app/[locale]/(app)/erp/**` (missing `places`); list them in the report.

## Task 3 — grid, row panel, filters, Settings › Cities

Files: `app/[locale]/(app)/erp/_components/{grid,row}/**`, `TableView.tsx`, `ErpSettingsTabs.tsx`, `settings/page.tsx`, create `_components/CitiesEditor.tsx`, `_components/CityDialog.tsx`,
`tests/unit/erp-city-editor.test.tsx`. Not `forms/**` or `build/**` (Task 4, running at the same time).

- `TableCtx` gains `places: Places | null` from `boot.places`; pass it to every `displayCell` / link ctx. `CellView` gets it from `useErpBoot()` or a prop, whichever needs fewer edits.
- `CellView`: province / city show the name as plain text; phone shows `formatPhone` and links with `phoneHref` (also `RowFields`).
- `pickers.tsx`: `OptionPicker` gains optional `searchable` (uses the existing `search` prop of `Picker`; matches both names through `erpNameKey`), no colour dot for places.
  Export `PlacePicker({ field, places, province, value: string | null, onChange, label, locale, invalid, describedBy })`: options from `placeOptions`, hidden cities left out except the current value;
  a City whose `province` is null is disabled and shows `errors.city_needs_province`. Task 4 imports it from `grid/pickers`.
- `CellEditor`: both types edit with `PlacePicker`; the city's province = the row's cell at `config.province_field_id`.
- `useRowSave`: after a saved province, the server row (city cleared) replaces the local one and its version is used for the next save, so picking the city right after does not conflict.
  Add a unit test to `tests/unit/erp-row-save.test.ts` if the logic is there; optimistic display also clears the cities that follow (`cityFieldsOf`).
- Filter menu: both use the multi option picker with `placeOptions` (cities of all provinces; label `City — Province` so equal names differ), searchable.
- Row history and link lists show names.
- Settings: tab `cities` (after currencies) → `CitiesEditor({ tabs, places })`; `settings/page.tsx` loads `erpPlaces()` on the server for that tab. Same page pattern as `CurrenciesEditor`:
  province select (first province by default), Add city, count line, `citiesNote`, `data-table` (Farsi name, English name, status, Edit, Hide / Show), list on phones. `CityDialog` = Farsi name (required), English name;
  errors under the field (`city_exists`, `name_required`). Update the list from the returned city, then `router.refresh()`. View as: no write controls.
- Check: `npx tsc --noEmit` clean for your files, eslint, `npm run test:unit -- tests/unit/erp-`.

## Task 4 — field dialog, change type, form builder, form fill

Files: `app/[locale]/(app)/erp/_components/{build,forms}/**`, `tests/unit/erp-subform-fill.test.tsx`, create `tests/unit/erp-form-defaults.test.tsx`, `tests/e2e/erp-places.spec.ts`. Not `grid/**` or `row/**`.
Until Task 3 commits `PlacePicker`, code against the signature in this plan: `PlacePicker({ field, places, province, value: string | null, onChange, label, locale, invalid, describedBy })` from `../grid/pickers`.

- `FieldDialog`: City shows a **Province field** select (active Province fields of the table; preselected when there is one), with `needProvinceField` + a button that creates one (as `CurrencyFieldSelect` does);
  `province_locked` shows under it. Single / multi list: **Default value** under the options (active options, `noDefault`; multi = several); new options need a client id before they can be picked.
  Retiring the default option removes it from the default and shows `defaultDropped`. Yes/no: checkbox `tickedByDefault`. `defaultHint` under each. `config()` always sends the current default (omitted = none).
- After a Province / City field is created and `boot.places` is null, call `router.refresh()` so the bootstrap brings the lists.
- `ChangeTypeDialog`, `ConditionEditor`, `useBuilderUi`, `FormulaConfig`, `LookupConfig`, `RollupConfig`: pass `places`, handle both types (`ConditionEditor`: multi picker over `placeOptions`).
- `FormBuilder`: shows `form_needs_province` / `form_needs_city` through `erpErrorText`; its preview shows the defaults.
- `FormFill` / `FormFields` / `SubformPanel`: create forms and sub-forms start with `defaultValues`; submit uses `createCells` for create forms; "Submit another" starts from the defaults again; `isBlankDraft` uses
  `draftHasEntries(d, sub)`. Province and City use `PlacePicker`; changing a province clears the cities that follow it in the same form or sub-form. The city's province = the form's value when the Province item is on the form,
  else the loaded row's cell (`detail.row.cells[province_field_id]`) with help text `forms.cityOf` / `forms.cityNoProvince`. Phone inputs format on blur (look at `grid/editors/useBlurFormat.ts`; pass a formatter, do not edit the file).
- Unit tests: prefilled default submitted as shown; cleared default sent as `null`; untouched default-only sub-form ignored on Submit and refused by Done; province change clears the city; update form with City alone filters by the row's province.
- e2e `erp-places.spec.ts` (model: `erp-field-types.spec.ts`): builder adds Province, City, a defaulted list and a phone; a form row saves with the default and a dashed phone; changing the province in the grid clears the city; Settings › Cities adds and hides a city. Do not run it; the lead does.
- Check: as Task 3.

## Task 5 — lead

Full Vitest, `tsc`, lint, `npm run build`, audit gate, `npm run test:deploy`; migrations + SQL tests on a restore of the newest live backup; docs; PR; review; `:3501`; e2e; merge.
