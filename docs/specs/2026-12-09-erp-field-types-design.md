# ERP tables engine — more field types, automatic columns, type picker (FR-102 h)

**Status:** for owner approval (builder check: 9 points, B1–B9 + F3) · **Date:** 2026-12-09 · **Branch:** `feat/tables-engine`
(worktree `../bj-tables`) · **Builds on:** `2026-12-01-erp-tables-core-design.md` ("core"),
`2026-12-07-erp-forms-design.md` ("forms"), `2026-12-07-erp-links-design.md` ("links"),
`2026-12-08-erp-formulas-design.md` ("formulas"). § numbers without a file name refer to this spec.

## 1. Why

The owner wants every field type an Airtable user expects to be addable as a column on any
table (owner, 2026-12-08, from Airtable's "Standard fields" list). This round adds the ones that
need no new storage: four **automatic columns** every table has (who / when created and last
changed), six **formatted types** (Email, URL, Phone number, Percent, Duration, Rating), a
**searchable, grouped type picker** in place of the long native dropdown, and a **Next number**
setting on Autonumber (record numbers can jump, e.g. to 8100, as the company's paper numbering
does). Attachment (Files project), Button (automations) and Barcode are later rounds; the AI
types (Deep match, Generate content, custom agent) are out.

## 2. Owner decisions (chat, 2026-12-08 / 09)

| # | Topic | Decision |
|---|---|---|
| F1 | Automatic columns | Every table has **Created time, Created by, Last modified time, Last modified by**, filled by the system, never typed. Existing tables get them too. |
| F2 | Their visibility | **Hidden in the grid by default**; each person can show them with Hide fields. Forms (as read-only items) and the row panel show them. |
| F3 | "Last modified" | Moves only when **a cell of the row changes because a person did something**: an edit of the row, a link added / removed from the other table (the row's link cell changes; `erp_link_set`), a linked row deleted (its link cell drops that row). **Not** for a builder's column changes that rewrite cells (Change type, the person field's "several people" switch): those keep `updated_at` / `updated_by` as they were (owner, 2026-12-09). A formula / rollup / lookup recalculating is not an edit. No "watch only these fields" option. Rows already stamped by past column changes keep those stamps. |
| F4 | New types | Email, URL, Phone number, Percent, Duration, Rating, as proposed (§4). |
| F5 | Picker | Search box + groups (§6), each type with an icon and a one-line description. |
| F6 | Autonumber Next number | The Autonumber column's settings get **Next number** = the number the next new row gets. Setting it (e.g. 8100, later 9900) makes new rows continue from there; existing rows keep their numbers. When an Autonumber column is first added to a table with rows, the same box sets the start (existing rows numbered from it, oldest first). |
| F7 | Lower than used | Next number must be **above the highest number ever used** in that table, deleted rows included (their numbers stay reserved). Otherwise refused: «Next number must be above 8150, the highest number used so far.» |

### 2.1 Agent calls (builder check, 2026-12-09; owner confirms by approving this spec)

| # | Topic | Call |
|---|---|---|
| B1 | Name clash in the migration (owner, 2026-12-09) | An existing table with an active field already named like an automatic column (fa or en key) gets **no second column**: that field **becomes** the automatic column (keeps its id, name, position, form items and lookups pointing at it; its type changes). Its old cell values are replaced by the system's values; each replaced value is logged in the row's history (old → new, as a type change does) so nothing is lost. If that field is the table's primary field, it is left alone and the automatic column is added with " 2" / « ۲». |
| B2 | Field limit | The four automatic columns do not count toward the 200-fields-per-table limit. |
| B3 | Rollup display | sum / avg / min / max of percent, duration and rating show in the source type's display (12.5 %, 1:30); avg of rating shows one decimal. A rollup's `decimals` applies to the shown percent. |
| B10 | Blocked type change (owner, 2026-12-09) | When values block a change, the dialog says so plainly before anything is saved: how many rows fail, then a list (first 50) of each row's name, its value and why it fails («Ali Rezaei: "ali@" is not a complete email address.»), with a link that opens the row. The Change button stays off until the dry run finds no failures. Applies to every type change, old and new. |
| B4 | Type change tidy-up | The dry run tidies values the way input does (trim, Persian digits → ASCII, `https://` added) before checking, so only values input would refuse fail. percent / duration / rating → text writes the plain display (`12.5%`, `1:30`, `4`), ASCII digits, as numbers do today. |
| B5 | Lowering Rating max | Refused with a count when cells hold a higher rating (as the person "several people" switch is): «3 rows have a rating above 3.» |
| B6 | Percent range | Any number, negative allowed (a discount of −5 %); stored fraction limited like `number`. |
| B7 | Time filters | The existing date operators (is, before, after, on or before, on or after), on the GMT+03:30 day; no new "between"; "empty" not offered on the two time columns (always filled). Created by / Last modified by offer the person operators incl. empty. |
| B8 | Formulas | Email / URL / Phone stay unreadable in formulas this round (formulas read no text). §5.5 reads: percent, duration, rating, the two times. |
| B9 | Primary field | Unchanged this round: only text / number / date / autonumber can be primary. |

## 3. Approaches considered

- **A. Each new kind is a field type (chosen).** The automatic columns are field types backed by
  the row's own columns (`created_at`, `created_by`, `updated_at`, `updated_by`), exactly as
  Autonumber reads `erp_rows.auto_no`. They get sort, filter, search, Lookup, Rollup and formulas
  through the same branches Autonumber already has. The six formatted types store what `text`
  / `number` already store, plus a check and a display.
- B. Automatic columns as fixed "virtual" columns outside `erp_fields`. Rejected: every reader
  (grid, Lookup, formulas, forms, filters) would need a second code path, and they could not be
  renamed, reordered or looked up.
- C. Formatted text as one "Text" type with a format option. Rejected: filters, type changes and
  the picker all key on the type; Airtable users expect separate types.

## 4. The new types

Stored values live in `erp_rows.cells` like today unless marked "row column".

| Type key | Picker name (en / fa) | Stored | Input / check | Display |
|---|---|---|---|---|
| `email` | Email / ایمیل | trimmed text | one address, `local@domain.tld`, ≤ 254 chars | `mailto:` link, LTR |
| `url` | URL / نشانی وب | text | `http://` or `https://` only, ≤ 2000 chars; typed without a scheme → `https://` is added; any other scheme refused | link, opens in a new tab (`noopener noreferrer`), LTR, shows host + path |
| `phone` | Phone number / شماره تلفن | text, Persian / Arabic digits → ASCII | digits, spaces, `-`, `(`, `)`, one leading `+`; 4–20 digits | `tel:` link, LTR |
| `percent` | Percent / درصد | number, the **fraction** (12.5 % → `0.125`) | typed as the percent (`12.5`, `12.5%`); config `decimals` 0–2 (default 0) | `12.5%` (fa: Persian digits, `٪`) |
| `duration` | Duration / مدت | integer **minutes** | `h:mm` (`1:30`), or a whole number = hours (`2` → 2:00); 0 … 9999:59 | `1:30` |
| `rating` | Rating / امتیاز | integer 1 … max, empty = none | stars; config `max` 3–10 (default 5); pressing the current star clears it | stars (filled / empty), keyboard: arrows + numbers |
| `created_at` | Created time / زمان ایجاد | row column `created_at` | read-only | `YYYY-MM-DD hh:mm:ss`, GMT+03:30 in the **Jalali** calendar (e.g. `1405-09-18 14:30:05`; owner, 2026-12-09); stored as `timestamptz` (Gregorian) like every date |
| `created_by` | Created by / ایجادکننده | row column `created_by` | read-only | person name (as `person`) |
| `updated_at` | Last modified time / زمان آخرین تغییر | row column `updated_at` | read-only | as `created_at` |
| `updated_by` | Last modified by / آخرین تغییردهنده | row column `updated_by` | read-only | as `created_by` |

Errors are readable sentences naming the field and what is wrong (e.g. «"Website" must start
with http:// or https://.»), through the usual `bad_value` path.

## 5. Behaviour per area

1. **Automatic columns on every table.** A migration adds the four fields to every existing
   table (positions after the current last field, names from §4); `app_erp_save_table` adds
   them to every new table. One of each per table: they cannot be added a second time, retired,
   or have their type changed; they can be renamed and reordered. Not the primary field.
2. **Grid default hidden (F2).** `GridPrefs` gains `shown: string[]`: an automatic column is
   visible only when its id is in `shown`; Hide fields lists them with the others and toggles
   them in `shown`. `show_all` adds them all. Other fields keep using `hidden`.
3. **Read-only everywhere.** Like Autonumber: never in `p_cells` (`bad_value`), never editable
   in the grid / row panel; on forms they may be placed as read-only items (forms `READ_ONLY`).
4. **Filters / sort / search.** Times: the date operators (on, before, after, between, empty)
   on the GMT+03:30 calendar day. People: the `person` operators. Email / URL / Phone: the text
   operators. Percent / Duration / Rating: the number operators (Percent compares the shown
   percent: "> 10" means > 10 %). All sortable. Quick search covers Email / URL / Phone. Operators
   per B7.
5. **Formulas.** `percent` reads as its fraction, `duration` as minutes, `rating` as a number,
   `created_at` / `updated_at` as dates (the GMT+03:30 day). Email / URL / Phone are not readable
   (B8). Formulas' `READABLE_TYPES` and the SQL evaluator get the same cases.
6. **Lookup / Rollup.** Lookups show any of the new types in their own display. Rollup `sum` /
   `avg` / `min` / `max` accept percent, duration, rating; `min` / `max` accept the two times.
7. **Type changes (core §7.4, dry run as today).** text ↔ email / url / phone (values must pass
   the new check); email / url / phone → text; number ↔ percent (number 12.5 → 12.5 %, i.e.
   ÷ 100; back ×100); duration / rating / percent → text (display text); number → rating only
   for whole numbers within 1 … max. Automatic columns: none.
8. **Change history.** Cells of the new types log as today. Automatic columns write no log
   entries of their own (they are the row's own bookkeeping).
9. **Autonumber Next number (F6, F7).** `erp_tables.auto_seq` already holds the last number
   given. The Autonumber field's settings show Next number = `auto_seq + 1`; saving N sets
   `auto_seq = N - 1` after the check N > max(`auto_no`) over all the table's rows, deleted
   included, under the table lock (`for no key update`). Saved through `app_erp_save_field`
   (config key `next_number`, not stored in config; logged as a field change "Next number
   8100"). On creation with existing rows, the start number S numbers them S, S+1, … oldest
   first and sets `auto_seq` to the last. N: whole number 1 … 999 999 999.

## 6. The type picker

Replaces the native `<select>` in the field dialog (new field only; an existing field's type
stays as today: shown as text, changed through Change type).

```
Field type
┌──────────────────────────────────────────────┐
│ 🔍 Search field types                        │
├──────────────────────────────────────────────┤
│ Text                                         │
│   A  Single line text   Short text, one line │
│   ¶  Long text          Paragraphs and notes │
│   @  Email              An email address     │
│   🔗 URL                A web link           │
│   ☎  Phone number       A phone number       │
│ Numbers                                      │
│   #  Number · Currency · Percent · Duration  │
│      Rating · Autonumber                     │
│ Choices        Single select · Multiple …    │
│ People and dates   Person · Date             │
│ Connections and calculations                 │
│      Link · Lookup · Rollup · Formula        │
│ Automatic  Created time · Created by · …     │
└──────────────────────────────────────────────┘
```

- A button showing the chosen type opens a listbox panel (combobox pattern, as `CustomerCombo` /
  link pickers already do: `role="combobox"` + `aria-expanded`, Escape closes the panel, not the
  dialog). Typing filters by name and description in both languages; arrows move, Enter picks.
- Each row: icon (lucide), name, one-line description (fa + en). Groups as in F5 / the sketch.
- Disabled rows stay listed with the reason under them: Autonumber when the table has one, the
  automatic types always (they already exist on every table: «Every table already has this
  column.»).
- Phone: the panel opens as a full-width sheet under the field (no floating popover), same
  search and groups.

## 7. Permissions and access

No new permission. Field and table changes need what they need today (builder). Interim access
holds: anyone with ERP read access sees all ERP data, including the automatic columns' names.

## 8. Tests

- `tests/sql/erp-field-types.sql`: each new type's check (good / bad values), save refusal of
  automatic columns in `p_cells`, filters / sort / search on each, formulas reading them, rollups,
  type changes incl. dry-run failures, automatic columns on existing + new tables (one each, not
  retirable), Next number (raise, refuse ≤ max incl. deleted rows, start on creation, concurrent
  row create waits on the lock).
- Every existing `tests/sql/erp-*.sql` still passes (type check constraint grows).
- Unit: `lib/erp/cellInput.ts` parsing (email, url scheme add, phone digits, percent, duration,
  rating), `format.ts` display, picker filtering.
- e2e on `:3502`: add an Email and a Rating column through the picker, type values, see a refusal
  sentence; show Created by through Hide fields; set Next number and create a row.

## 9. Builder's choices left open

Icons, exact description wording (fa + en), the panel's look within `docs/DESIGN.md`, the
email check's exact pattern, how stars render on a phone.
