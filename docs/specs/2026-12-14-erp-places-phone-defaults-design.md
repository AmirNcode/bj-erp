# ERP: phone format, Province and City fields, default values (FR-104)

Status: built 2026-12-14 (approved by the owner the same day); plan `docs/plans/2026-12-14-erp-places-phone-defaults.md`. Tier: Large (new field types, migrations).
Branch `feat/erp-places-phone-defaults`, worktree `../bj-places`. Builds on the sub-form fix
(`fix/erp-subform-one-open`); both ship in one PR.

## 1. Why

The owner is building the real tables and forms in the new ERP and is missing three things the old
Sales screens had: readable phone numbers, the province / city lists, and prefilled choices.

## 2. Owner decisions (2026-12-14)

| # | Decision |
|---|---|
| D1 | Phone numbers get dashes after entry: mobile `0912-345-6789`, landline `021-8877-6655`, 10 digits `123-456-7890`. Other lengths stay as typed. Saved numbers also show with dashes; search works with or without them. |
| D2 | Province and City are field types, each a single-choice dropdown. They use the **same list as old Sales**; a rename or Hide shows in both. |
| D3 | A City field follows one Province field of the same table. Changing the province clears the city. |
| D4 | ERP Settings gets a **Cities** tab like the old one (province picker, Add, rename, Hide / Show), for people who can build tables. Cities are added **only there**, never from a form or the grid. |
| D5 | Single list, Multi list and Yes/no fields can have a default value. It applies to forms and to rows added in the table. Existing rows don't change; a person can change or clear it before saving. |

## 3. Approaches

**Province / City**
- **A. Two real field types reading the shared tables (chosen).** One list, live renames, city tied to province.
- B. Copy the names into Single list options. No new types, but ~450 options per field, no province → city
  link, and every copy drifts.
- C. Provinces and Cities as ERP tables with Link fields. Reuses links, but needs a filtered picker that
  does not exist and puts reference data among the owner's tables.

**Defaults**
- **A. The database fills a missing value when a row is created; forms show it prefilled (chosen).** Also covers
  a defaulted field that is not on the form.
- B. Browser only. A field left off the form would stay empty, and each creation path must remember it.

**Phone**
- **A. Format on save and on display (chosen).** No rewrite of saved rows, no false history entries.
- B. A migration that rewrites every saved number. Touches real rows and their versions for a display matter.

## 4. Phone format

One rule, in SQL (`private.erp_phone_format(text)`) and TypeScript (`formatPhone`), both run from one
fixture `tests/fixtures/erp-phone-cases.json`. Input: a number that already passed today's check.

1. Persian / Arabic digits become ASCII; spaces, dashes and brackets are removed to count digits.
2. `+98` or `0098` followed by 10 digits: prefix `+98-`, then the 10 digits as below, without the leading 0
   (`+98-912-345-6789`, `+98-21-8877-6655`).
   Rules 3 and 4 apply only to numbers without a `+`.
3. 11 digits starting `09`: 4-3-4. 11 digits starting `0` otherwise: 3-4-4.
4. 10 digits not starting with `0`: 3-3-4.
5. Anything else (short internal numbers, foreign numbers) is kept exactly as typed.

- `private.erp_tidy` and `tidyText` apply it, so new and edited values are stored with dashes.
- Display (`displayCell`, `CellView`, row panel) formats older stored values. `tel:` links use digits and `+` only.
- While typing nothing moves; dashes appear when the input loses focus.
- A save counts as a change only when the **formatted** old and new values differ, so dashes alone never make a history
  entry, while a spacing fix on a number kept as typed is saved.
- **Search and text filters:** when the typed text has at least 3 digits and nothing but digits, spaces, `+ - ( )`,
  phone cells are compared on digits only, with a leading `+98` / `0098` read as `0`, so `0912…` finds `+98912…`
  (same rule for is / is not). Otherwise as today.

## 5. Province and City

### 5.1 Data

No new table. Both types use `iran_provinces` (31, fixed) and `sales_cities` (company list).

| Type | Cell | Config |
|---|---|---|
| `province` | province code, e.g. `"EA"` | `{}` |
| `city` | `sales_cities.id` as a string | `{"province_field_id": uuid}`, required, an active Province field of the same table |

The two keep their old-Sales table names. When old Sales is removed at go-live these two tables stay.

### 5.2 Rules

- **Province:** the code must exist (`bad_option`).
- **City:** must be an active city of the company (a hidden one is accepted only when it is already the cell's
  value) and must belong to the row's province after the save (`bad_city`). A city without a province is
  refused (`city_needs_province`).
- **Province changed and City not sent in the same save:** the database clears every City cell that follows it, and
  logs each clear as its own change. The check runs on the merged row in `erp_row_create` and `erp_row_save`.
- **Conflicts:** the automatic clear never raises a conflict of its own, even when someone changed the city meanwhile: the
  old city no longer fits the new province, and the row's history keeps it.
- Retiring a Province field followed by an active City field is refused (`in_use`, naming it). Restoring a City field
  needs its Province field active.
- A create form holding a City item must also hold its Province item (`form_needs_province` when saving the form).
  An update form may hold City alone: its list is filtered by the row's province, named in the help line.
  An update form may not hold Province without the City fields that follow it (`form_needs_city`), so nobody clears a
  city they can't see. A form saved before the City field existed keeps working and the clear shows in History.
- Changing the type of a Province field that a City follows is refused like retiring it.
- Several Province / City pairs in one table are allowed. Changing which province a City follows is allowed only
  while no row holds a city in it (`province_locked` with the count).

### 5.3 Elsewhere in the engine

- **Filter:** any of, none of, empty, not empty. **Sort:** by the name in Farsi order, as single lists do by their order.
  **Quick search:** matches Farsi and English names.
- **Lookup:** allowed. **Rollup:** count and count filled only. **Formula:** not readable.
- **Change type:** Province → Text, City → Text (the Farsi name, or the English one when absent). No conversion
  into the two types in this round.
- Neither can be a table's primary field. Neither gets a default value.

### 5.4 Reads

`app_erp_bootstrap` gains `places: {provinces: [{code, name_fa, name_en}], cities: [{id, province_code, name_fa, name_en, active}]}`
when the company has at least one Province or City field, else `null`. All renderers already read
the bootstrap (as they do currencies). Hidden cities are included so old cells keep their name; pickers leave them out.
After the first such field is added the app reloads the bootstrap.

### 5.5 Settings › Cities

`/erp/settings?tab=cities`, builders only, same page pattern as Currencies: province select, Add, count line, table
(Farsi name, English name, Hide / Show); the name opens rename. Farsi name required, English optional, as today.

- `app_erp_places()` (builder) and `app_erp_save_city(p jsonb)` (builder, `erp_can_build`).
- The body of `app_sales_save_city` moves into `private.sales_city_save`, used by both, so locks, duplicate check and
  the history entry (`sales_audit`) stay one path. The two public functions differ only in who may call them.
- Old Sales is unchanged: its customer form and customer import can still add cities, which then appear here too. "Only
  there" (D4) is about the new ERP's screens.
- City edits are logged in `sales_audit`. When old Sales is removed, that table and the city helpers stay or move with the cities.
- Hiding a city also hides it in the old customer form; the tab says so in one line.

## 6. Default values

- Config key `default`: an option id (single list), an array of option ids (multi list), `true` (Yes/no). Absent = none.
  For Yes/no the setting is "Ticked by default"; unticked is today's behaviour.
- Field dialog: a **Default value** input under the options, listing active options, with "No default".
- A default naming an unknown or hidden option is refused (`bad_option`). Hiding an option that is the default
  removes it from the default in the same save, and the dialog shows that before saving.
- **Row creation (`erp_row_create`):** for each active field with a default whose key is **absent** from the
  sent cells, the default is written. An explicit `null` means "left empty on purpose" and wins.
  In the grid, + Row saves the row at once as today, so the defaults are saved with it and can then be edited.
  This covers the grid's + Row, forms, sub-forms, and fields that are not on the form.
- **Create forms** start with the defaults shown and always send each defaulted field on the form: its value, or `null`
  when cleared. So what the person saw is what is saved. Update forms never apply defaults.
- **Sub-forms** start with their defaults too. One holding only untouched defaults counts as empty (ignored on
  Submit, refused by Done).
- The form builder's preview shows the defaults. A per-form default is not part of this.
- Change type drops `default` unless single ↔ multi list, where it is converted.
- A default changed while a form is open: the open form keeps the value it showed (it is sent). A default **added**
  meanwhile is filled by the database, since the old page does not send that key. Accepted; create submits do not
  compare `schema_version` today and this does not change.

## 7. Access and safety

No new permission key. Settings and field changes need `erp_can_build` (admin); reads follow table access. New functions:
`security definer`, `search_path ''`, revoked from `public` / `anon`. Province and city names are not private.
View as stays read-only.

## 8. Not in this round

Adding a city from a form; editing provinces; defaults for other types; per-form defaults; converting text to
Province / City; importing old Sales customers.

## 9. Testing

- SQL (on a clone): phone fixture; search and filter by digits; city / province rules of 5.2, including the automatic
  clear, its history entry and the conflict; form validation; retire / restore; `save_city` as builder, non-builder
  and Sales user; defaults on grid row, form, sub-form, off-form field, explicit `null`, hidden option.
- Existing `tests/sql/erp-*.sql`, `sales-history.sql` and `sales-customer-registry.sql` still pass.
- Unit: phone fixture, pickers (hidden city, province change), create-form payload with defaults, empty sub-form with defaults.
- e2e: build a table with Province, City, a defaulted list; fill it on a phone in Farsi; check the grid and Settings › Cities.

## 10. Delivery

Migrations, add-only, so the running app keeps working until the swap: (1) type check constraint + field config +
places reads and city save; (2) cell, row, query and type-change functions; (3) phone rule and defaults. One PR, dry-run on a
restore of the newest live backup before the merge.
