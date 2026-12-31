# ERP rates, "show only when", optional view names — implementation plan (FR-107)

> **For agentic workers:** implement task by task. Steps use checkbox (`- [ ]`) syntax. The lead commits; workers never do.

**Goal:** Market and percent exchange rates in Settings, conditional fields on ERP forms, and view names that may be left empty.

**Architecture:** Three independent parts, each one forward-only migration plus its screens. All rules live in Postgres
functions behind the existing `app_erp_*` API; the browser mirrors only what it must draw. Market prices are fetched by
Postgres itself (pg_cron + pg_net), and written into the existing `general_rate`, so no reader changes.

**Tech stack:** Postgres 15.8 (pg_cron 1.6, pg_net 0.14.0), Next.js App Router, TypeScript, next-intl, Vitest, Playwright.

**Authorized by the owner (2026-12-31):** build, commits and pushes of this branch, optional Sonnet workers, the PR, a Codex
review, and the merge that deploys. Not authorized: SQL on a server, signing in to production, deleting data. A session that
resumes this plan asks again before pushing or merging.

**Spec:** `docs/specs/2026-12-31-erp-rates-form-rules-view-names-design.md` (approved 2026-12-31). "§" below means the spec.
The spec holds the behaviour; this plan holds files, names, order and tests. Read the cited sections with each task.

## Global constraints

- Worktree `/Users/amir/Workspace/bj-erp-rates`, branch `feat/erp-rates-form-rules`. Synthetic data only; never `:3501`'s data, never production.
- New migration files only: `20261231120000_erp_rates.sql`, `20261231120001_erp_form_show_when.sql`, `20261231120002_erp_view_names.sql`. The app version now live must keep working after each.
- A redefined function starts from its current text in `supabase/schema.sql`, never from an old migration.
- Every new `private.*` function: `security definer` where it reads tables, `set search_path to ''`, `revoke all … from public, anon, authenticated`. Every new `app_erp_*`: revoke from `public, anon`, grant execute to `authenticated`.
- Farsi first: every string in `messages/fa.json` and `messages/en.json`. Dates Jalali, digits by locale, times Tehran.
- UI follows `docs/DESIGN.md` and `docs/ERP-UI.md`: `data-table`, no `shadow-*`, no `text-[Npx]`, touch targets ≥ 44 px on phones, fields ≥ 16 px on touch.
- No `crypto.randomUUID()` in browser code (`newId()`); never raise SQLSTATE `40001`.
- No test calls the network. No secret, real name or company figure in code, tests, docs or the PR (public repo).

## Review focus

Inputs most likely to hurt a person, each pinned to a task's test:

1. The code that writes prices runs only through pg_net in production. Reading replies and applying them must be tested without skipping (Task 1: `erp_fx_store` tests always run; the tick tests fail, not skip, when `net._http_response` exists).
2. A form opened before the update and submitted after it: an old tab must never clear, hide or resend a value silently (Task 3: "no nulls sent" is refused; Task 7: banner, not a hidden error).
3. Tick Bond, type an amount, untick, answer **No**, then submit: the tick and the amount must both still be there (Task 6).
4. A market reading that is ten times too small or large (Toman read as Rial) while a percent row follows the dollar: neither row moves (Task 1).
5. Two builders' tabs, or one tab opened before the deploy, saving the same form: a rule must not disappear (Tasks 3 and 8).

## Files

| File | Responsibility | Task |
|---|---|---|
| `lib/erp/types.ts`, `lib/supabase/types.ts`, `lib/actions/erp.ts`, `messages/*.json`, `components/…/ui/ConfirmDialog.tsx` | shared contracts | 0 |
| `tests/fixtures/erp-form-visibility-cases.json` | one definition of "shown" | 0 |
| `supabase/migrations/20261231120000_erp_rates.sql`, `tests/sql/erp-rates.sql` | rates | 1 |
| `lib/erp/currencyForm.ts`, `settings/CurrencyDialog.tsx`, `CurrenciesEditor.tsx`, new `MarketRateLine.tsx` | Settings screens | 2 |
| `supabase/migrations/20261231120001_erp_form_show_when.sql`, `tests/sql/erp-form-show-when.sql` | conditional fields | 3 |
| `supabase/migrations/20261231120002_erp_view_names.sql`, `tests/sql/erp-ui-views.sql` | view names | 4 |
| `lib/erp/views.ts`, `views/ViewList.tsx`, `views/ViewDialog.tsx`, `TableView.tsx` | view names | 5 |
| `lib/erp/forms.ts`, `lib/erp/subforms.ts`, new `lib/erp/formClear.ts` | pure visibility and clearing logic | 6 |
| `forms/FormFill.tsx`, `FormFields.tsx`, `SubformPanel.tsx`, `grid/editors/CurrencyEditor.tsx`, `ErpBootContext.tsx` | filling forms, fresh rates | 7 |
| `forms/FormBuilder.tsx` | building rules | 8 |
| `tests/sql/erp-rates-forms-race.sh` | races | 9 |
| `tests/e2e/erp-form-rules.spec.ts` | browser | 10 |

(Paths without a folder are under `app/[locale]/(app)/erp/_components/`; the implementer confirms the exact folder with `git ls-files`.)

**Order and people.** 0 first (lead). Then the lead does 1, 3, 4 in that order (one schema file, prices and locks), while
Sonnet workers take 2 and 5 (disjoint files). Then 6, 7 and 8, one after the other: 8 draws its preview with files 7 owns.
9–11 lead. Never two workers on one file; never two builds or sandboxes at once.

**SQL tests** run on a scratch database made from the local schema plus this branch's migrations, `seed.sql` and the
bootstrap admin, as `scripts/erp-e2e.mjs` builds it (name `x_fr107_*`, dropped at the end). Baseline today: all 27 `tests/sql/erp-*.sql` pass.

---

### Task 0: Shared contracts (lead)

**Produces** (`lib/erp/types.ts`):

```ts
export type RateSource = 'manual' | 'market' | 'percent';
// ErpCurrency gains: rate_source: RateSource; rate_base_id: string | null; rate_percent: string | null; rate_waiting: boolean
// CurrencyInput gains: rate_source?: RateSource; rate_base_id?: string | null; rate_percent?: string | null
export type FxReason = 'no_source' | 'needs_both' | 'disagree' | 'jump' | 'error';
export type FxStatus = { market: boolean; job: boolean; busy: boolean; rial: string | null; ok_at: string | null;
  tried_at: string | null; nobitex: string | null; wallex: string | null; reason: FxReason | null };
export type RateMap = Record<string, string | null>;
export type ShowWhen = { field_id: string; values: true | string[] };
// FormItem 'field' variant gains: show_when?: ShowWhen
// FormInput gains: base_version?: number
// ErpReason gains: 'rate_range' | 'rate_base' | 'rate_followed' | 'rate_market_usd' | 'fx_busy' | 'fx_no_job'
// ErpError.reason gains: 'visibility'
```

Actions: `erpRates(): ErpResult<RateMap>` (`app_erp_rates`), `fxStatus(): ErpResult<FxStatus>` (`app_erp_fx_status`),
`fxRefresh(): ErpResult<FxStatus>` (`app_erp_fx_refresh`). `ConfirmDialog` gains `cancelLabel?: string`.

- [ ] Add the types, the three rows in `lib/supabase/types.ts`, the actions and `cancelLabel`.
- [ ] Add all strings for the three parts to both catalogs (namespaces `erp.settings`, `erp.errors`, `erp.forms`, `erp.formsUi`, `erp.views`). Owner's wording for the question (§5.2): "Unticking {field} will clear {names}. Continue?"; buttons Yes / No.
- [ ] Write the fixture: `[{ name, items, fields, cells, shown: string[] }]`, covering: no rule; box ticked, unticked, absent; list value in, out, absent; a retired option still chosen by an old record beside an active one; and each broken rule of §5.1 (controller retired, missing, changed type, not on the form, with its own rule; no chosen option active; item field now an assignment person, link, province). `shown` lists active item fields in item order.
- [ ] Give the typed currency fixtures in `tests/unit/` (`erp-format.test.ts` and any other `tsc` reports) the four new properties, and every `vi.mock('@/lib/actions/erp')` that mounts a form a resolved `erpRates`.
- [ ] `npx tsc --noEmit` and the messages parity unit test pass. Commit with Task 1.

### Task 1: Rates in the database (lead) — §4.1–4.5

**Produces:** the §4.1 columns and `private.erp_fx`; the functions §4 names; plus these, which the spec leaves open:

| Function | Contract |
|---|---|
| `private.erp_rate_from(p_base numeric, p_percent numeric) → numeric` | immutable, §4.2 rounding, null base → null; does not range-check |
| `private.erp_rates_follow(p_base uuid, p_actor uuid) → void` | `p_actor` set: a follower that does not fit raises `rate_range` with its name. `p_actor` null (market): it gets no rate. Followers always get `rate_updated_by = null` |
| `private.erp_fx_store(p_nobitex text, p_wallex text) → void` | parse, combine, store, publish: everything of a reading except pg_net. Called by the tick inside its exception block |
| `private.erp_fx_publish(p_rial numeric) → void` | writes active Market rows of all companies in uuid order, history, followers |
| `private.erp_fx_send() → void` | the send step of §4.4 with its own exception handling; used by tick and refresh |
| `private.erp_fx_job() → boolean` | the job exists in `cron.job` and is active; false where pg_cron is absent |

Decisions: `rate_waiting` is computed in `erp_currency_json`: an active Market row whose rate is not `erp_fx.rial`. A
switch with no usable reading leaves rate, author and time as they were. Percent missing or out of range answers `bad_value`. `names` in refusals follow the language rule the existing `currency_in_use` refusal uses.
`app_erp_fx_refresh` checks in this order: `fx_no_job` (no running job, or no active Market row in the company), `fx_busy`.

- A change of `rate_source` in a save clears whatever the new source cannot hold (base, percent), whether or not the keys were sent.
- The tick alone ends a request and stamps `tried_at`, before and outside the block that publishes; a failed publish or send rolls back only its own work. `due` is cleared outside the send's rolled-back work, so a failed send also waits 30 minutes.
- The lock is taken with `pg_try_advisory_xact_lock` in the tick (busy → skip this turn), and waited for in saves and refresh.

- [ ] Write `tests/sql/erp-rates.sql` (fixture style of `erp-core-schema.sql`, two companies). Assertions:
  - Parsing: `'{"stats":{"usdt-rls":{"isClosed":false,"latest":"2343800"}}}'` → 2343800; closed, missing, `"0"`, `"n/a"`, HTML, null → null. Wallex 234170, 234100, 260000 Toman → 2341700; two trades → mean of both × 10; another symbol or price `abc` skipped; none left → null; `1e15` → null.
  - Combine: (2343800, 2340500, 2320000) → 2342150; same with null previous → 2342150; (2343800, null, null) → `needs_both`; (2343800, 2600000, null) → `disagree`; (2343800, 234050, 2320000) → 2343800; (null, 2340500, 2320000) → 2340500; (null, 2600000, 2320000) → `jump`; (2600000, 2610000, 2320000) → 2605000; (3100000, 3110000, 2320000) → `jump`; (null, null, x) → `no_source`; exact limits pass: apart 2 % (1000000, 1020000), one source 10 % (1100000 from 1000000), average 25 % (1250000 from 1000000); a tie takes Nobitex.
  - Percent: 1000000 at −30 → 700000; 3 at 25 → 3.75; 80 at 25 → 100; base null → null; rounding: 100 at 0.5 → 101, 1 at 0.005 → 1.0001, 1234567 at 12.5 → 1388888. Base change by hand updates the follower, with one history line each and the actor on both.
  - Refusals: base retired, other company, itself, percent row → `rate_base`; followed row → percent, or retired → `rate_followed` with the name; Market with ISO EUR, or ISO changed on a Market row → `rate_market_usd`; percent −100, 1000.0001, 1.23456, `NaN` → `bad_value`; follower that rounds to 0 or reaches 10¹⁵ → `rate_range` and nothing saved.
  - A save without the new keys, `general_rate` sent, on a Market row and on a percent row keeps source, base, percent and rate (old app). Percent → Market with and without a usable reading; → Manual. A retired percent row is editable, keeps its rate, and recomputes on restore; restore with a retired base → `rate_base`.
  - `erp_fx_store` (always runs, no pg_net): accepted reading writes both companies' Market rows and their followers, history has each row's company and a null actor, `rate_updated_by` cleared; same reading again → no new history; a reading equal to a typed rate clears the typed author and stamps the time, still no history; refused reading changes no rate and stores the reason; ten-times-too-small on both sources → `jump`, dollar and follower unchanged; previous older than 7 days is ignored; follower that does not fit gets null while others update.
  - Switch to Market with a 35-hour reading applies it; with a 37-hour one keeps the rate, `rate_waiting` true, `due` true.
  - Tick, with rows written to `net._http_response` by the test: one reply → waits; both → collected; one after 2 minutes → counted as missing; status 500 or `timed_out` → missing; publishing made to fail **on the last row in uuid order** (a temporary trigger) → every rate, history count, `rial` and `ok_at` as before, request cleared, `tried_at` set, `reason = 'error'`, and the next tick sends nothing. Nothing sent without a Market row; sent when `due`; not sent within 30 minutes of an attempt; sent after the 17:30 UTC slot; a send whose second request fails → neither is queued, `tried_at`, `error`, `due` false, and the next tick sends nothing. The section starts with: if `net._http_response` is missing, raise a notice and skip; else run.
  - Refresh and status: staff `42501`; without the job `fx_no_job`; with `erp_fx_job` replaced by `true` inside the test, one request is queued and a second call is `fx_busy`; also `fx_busy` 29 s after a finished attempt, allowed after 31 s; an inactive job and a company without a Market row → `fx_no_job`, nothing queued; a reader gets `app_erp_rates` for the own company only.
  - `authenticated` cannot execute any new `private.*` function or read `private.erp_fx`.
- [ ] Run it: fails on the first missing function.
- [ ] Write the migration. Cron block as in `20261103140001_sms_notifications.sql` (only `if exists … pg_cron`). `create extension if not exists pg_net` is already done there.
- [ ] Run the new test and `erp-core-schema.sql`, `erp-core-rows.sql`, `sales.sql`-family untouched: all pass.
- [ ] Update `supabase/schema.sql` by patching only the changed hunks. Commit: `feat(erp): market and percent exchange rates in the database`.

### Task 2: Settings › Currencies (worker) — §4.6

**Consumes:** Task 0 types, actions, strings.
**Produces:** `parsePercent(s: string): string | null` (Persian digits, `+`, trailing `%` or `٪`, comma or `٫` as decimal sign; null when invalid or out of range) and `percentPreview(base: string | null, percent: string): string | null` in `lib/erp/currencyForm.ts`; `CurrencyForm` gains `rate_source`, `rate_base_id`, `rate_percent`; `MarketRateLine` component `{ canEdit: boolean; onDone: () => void }`.

- [ ] Extend `tests/unit/erp-currency-form.test.ts`: `parsePercent('-30')` → `'-30'`; `'+۲۵٪'` → `'25'`; `'12,5 %'` → `'12.5'`; `'-100'`, `'1000.1'`, `'1.23456'`, `''`, `'abc'` → null. `percentPreview('1000000','-30')` → `'700000'`; `('3','25')` → `'3.75'`; `('80','25')` → `'100'`; `('100','0.5')` → `'101'`; `('1','0.005')` → `'1.0001'`; `(null,'5')` → null (whole-number arithmetic, no floats). `toCurrencyInput`: manual sends the rate and null base and percent; market sends neither a rate nor a base; percent sends base and percent only. Validation: percent without base, or with a bad percent, marks that field.
- [ ] New `tests/unit/erp-currencies-settings.test.tsx`: a Market row shows the tag *Market* and a percent row "EUR free market −30 %"; a waiting row says it waits; Market is offered only when the ISO box holds USD; the base picker leaves out percent rows, retired rows and the row itself; the status line shows each `FxReason` as a sentence, is amber past 36 hours, and its button is off when `job` is false or under View as; after a press the status is asked again every 5 s and stops at `busy: false` or after 3 minutes, and on unmount (fake timers). A refused save shows `rate_base`, `rate_followed` (with the names), `rate_range` and `rate_market_usd` as a sentence in the dialog whatever the source is; a refused retirement names the followers. The dialog shows the market reading beside *Market*. On a phone the status line wraps, its button ≥ 44 px.
- [ ] Run (fail), implement, run (pass), `npx tsc --noEmit`, lint the changed files.
- [ ] On open the page compares `erpRates()` with its list and calls `router.refresh()` when they differ.

### Task 3: Conditional fields in the database (lead) — §5.1, §5.3, §5.4

**Produces:**

| Function | Contract |
|---|---|
| `private.erp_form_shown(p_items jsonb, p_fields jsonb, p_cells jsonb) → text[]` | immutable; active item fields shown, in item order. `p_fields` = `[{id,type,active,config}]` |
| `private.erp_form_check_shown(p_form erp_forms, p_row uuid, p_base_version int, p_schema_version int, p_cells jsonb) → void` | raises the first matching row of the §5.3 table; `p_row` null for every create, by the form's kind (a create already has a made-up id by then) |
| `private.erp_form_has_rules(p_items jsonb) → boolean` | any item with `show_when` |

How it fits `app_erp_submit_form` (`v_ruled` = the parent form or a sent sub-form holds a rule):

1. Both lock branches (`v_n > 0`, and the loop when `v_ctx is null and v_n > 0`) become `v_n > 0 or v_ruled`.
2. The "id already exists" check before the locks goes away. `erp_row_create` refuses the same id with the same answer, after the replay lookup; on a form with rules the check also runs right after that lookup, before the visibility rules.
3. After the second `erp_op_get`, only when `v_ruled`: for an update, the "row exists" and `erp_row_mine` checks first (so a refusal never tells a stranger what a row holds); `erp_form_cells` again on every original payload, a different result → conflict `schema`; then `erp_form_check_shown` for the parent and each new row.
4. `erp_form_check_shown` on an update also refuses, as conflict `schema`, a sent field with a rule whose **assignment setting changed after `p_schema_version`** (from `erp_changes`): an editor may write assignments, so `erp_form_cells` alone would let a confirmed clearing remove one.
5. A sent controller that someone else changed is left to `erp_row_save`, so two people who untick at once get the cell conflict, not `bad_value`.
6. `app_erp_save_form` checks `base_version` whenever it is sent; it is required only when `items` is sent and the stored form holds a rule. Reordering sends `{id, position}` and stays allowed.

- [ ] Write `tests/sql/erp-form-show-when.sql`: the shared fixture pasted between `$fx$` markers, each case compared with `erp_form_shown`; item checks of §5.1 each refused with `bad_item` and the field; accepted rule returned by `app_erp_form`; each row of the §5.3 table with its answer, on an update, a create and a sub-form row (`new_row` present); an old tab's submit without the `null`s → conflict `visibility`, stored values unchanged; clearing with `null`s saves, history shows it, a "cleared" automation runs once; a value hidden before stays untouched; required and hidden is not asked for; a hidden default sent as `null` stores nothing; a broken rule (six kinds) behaves as no rule; a field turned into an assignment after the page loaded is never cleared, by an editor or a form-only person, each with the old schema version; a form-only person gets `forbidden`, not `visibility`, for a row that is not theirs; a kept automation copy follows a clearing; a sent controller that someone else changed stays a cell conflict; a create and a parent-only update on a form with rules take the table lock (`pg_locks`); same `client_op` twice returns the first result and one row; `app_erp_save_form` with a wrong `base_version`, and without one on a form that holds a rule → conflict `form`; without one on a form with no rule → saved; `{id, position}` on a form with a rule → saved.
- [ ] Run (fails), write the migration, run (passes) together with `erp-forms-submit.sql`, `erp-subforms-submit.sql`, `erp-forms-schema.sql`, `erp-form-access.sql`, `erp-automations-run.sql`, `erp-rules-*.sql`.
- [ ] Forms without rules keep today's lock behaviour and error order: the submit tests above pass unchanged.
- [ ] Fixture sync unit test `tests/unit/erp-form-visibility-fixture-sync.test.ts` (as `erp-phone-fixture-sync.test.ts`).
- [ ] Patch `schema.sql`. Commit: `feat(erp): show a form field only when another one is set`.

### Task 4: View names in the database (lead) — §6

- [ ] Change `tests/sql/erp-ui-views.sql`: "empty name refused" becomes: blank and absent names save, `name_en` is `''` on the wire and null in the table, `name_fa` null; renaming to empty clears; a save with only `config` keeps both names; a name over 80 is still refused. Two sessions (in Task 9's script): one clears a name while the other saves a layout → the name stays cleared.
- [ ] Run (fails), migration, run (passes), patch `schema.sql`. Commit: `feat(erp): view names are optional`.

### Task 5: View names on screen (worker) — §6

**Produces** (`lib/erp/views.ts`): `viewLabels(views: ErpView[], locale: 'fa' | 'en', kindText: Record<ViewKind, string>): Map<string, string>`; `sortViews` by position, then id.

- [ ] Unit tests: three unnamed grouped views → "Grouped", "Grouped 2", "Grouped 3"; Farsi → the catalog's `kindGroup` text + " ۲"; deleting the first of three renumbers the rest; a shared view named "Grouped 2" makes the unnamed ones "Grouped", "Grouped 3"; shared labels are the same with and without the person's own views; own views count on from the shared ones; only a Farsi name on the English page shows the Farsi name; `config.kind` absent → Grid; equal positions sort by id whatever the names. Component test: searching finds a view by its label and by either stored name; the dialog saves with both names empty and shows the hint; the rename and delete dialogs and the phone bar show the made-up label.
- [ ] Run (fail), implement, run (pass). `grep -n "erpLabel" ` on the view files returns no view label.

### Task 6: Visibility and clearing logic (lead) — §5.1, §5.2

**Produces:**

```ts
// lib/erp/forms.ts
shownItems(form: ErpForm, values: FormValues): FormItem[]     // visibleItems minus hidden ones
hiddenIds(form: ErpForm, values: FormValues): Set<string>     // fields on the form hidden by a working rule
// lib/erp/formClear.ts — pure. One FillState per form on the page: the parent, and each new row of a sub-form.
type FillState = {
  before: FormValues;                 // rowValues(form, row); {} on a create
  values: FormValues;
  invalid: ReadonlySet<string>;       // fields whose typed text does not parse
  touched: ReadonlySet<string>;       // fields the person changed, even back to the default
  cleared: ReadonlySet<string>;       // nulls that came from hiding
};
startFill(form, before: FormValues | null, canAssign: boolean, initial?: FormValues): FillState   // null = create: defaults, hidden ones null + cleared
clearNames(form, s, id: string, value: CellValue | null): string[]        // fields to ask about, [] = no question
applyChange(form, s, id: string, value: CellValue | null, canAssign): FillState   // the change with its clears / restores
rebase(form, s, fresh: FormValues | null): { state: FillState; dropped: string[] }   // null = create (a sub-form's new row)
submitClears(form, s): string[]                                           // fields to ask about at Submit
applyClears(form, s, ids: string[]): FillState                            // the accepted ones, before the payload is built
```

`NewRowDraft` gains `touched?: string[]`, `cleared?: string[]`; `draftHasEntries` ignores `cleared` and counts a default the person removed.

- [ ] Unit tests `tests/unit/erp-form-clear.test.ts` + the fixture in `tests/unit/erp-forms.test.ts`: untick with a stored amount → asks, then sends `null`; untick with nothing → no question; an untouched default on a new record → no question; typed text that does not parse → asks; tick, type, untick → asks, then nothing to send; untick and tick again on an update → stored values back, nothing to send; a hidden default on a new record → `null` in the payload; money label field leaves with a cleared currency; rebase drops clears, and `submitClears` names the field again when the fresh row holds 500; own edits to a field the fresh row hides are returned in `dropped`; a sub-form with only hide-made `null`s stays blank (`draftHasEntries` false); required and hidden is not missing; a default changed away and back counts as chosen and is asked about; an item that starts hidden gets its default when it first appears; an update whose hidden field holds a grid value sends nothing for it, and shows it on tick; two drafts of one form with different controllers keep separate states; accepted submit clears are in the payload after a rebase.
- [ ] Run (fail), implement, run (pass). Commit.

### Task 7: Filling a form, and fresh rates (lead) — §4.5 last item, §4.7, §5.2, §5.3 "On the page"

**Consumes:** Task 6. **Produces:** `FormFields` / `FieldInput` prop `rateBox?: boolean` (default true; false = picker only); `FormFields` prop `ruleTags?: boolean` (the builder's preview: every field drawn, a tag under conditional ones); `useRefreshRates(): () => Promise<RateMap | null>` in `ErpBootContext.tsx`, whose result also replaces the rates in `useErpBoot().currencies` until the next server load.

- Every way a fresh row arrives (Reload, "Keep theirs", "Use mine") goes through `rebase`. "Use mine" then asks `submitClears` again; No stops there without sending, Yes runs `applyClears` and sends.
- A field cleared by hiding is drawn afresh when it returns, so half-typed text cannot linger; its error leaves with it, on the parent and in sub-forms.
- One helper decides on the banner before any existing error routing: it finds the form or draft (`new_row`), collects every id in `field_id`, `conflicts[].field_id` and `names`, and answers yes when one is hidden, or for reason `visibility`, or for a `forbidden` naming a field.
- "Use today's rate" remembers the currency and an edit counter; an answer that arrives after either changed is thrown away. No answer → a sentence, and the typed rate stays.

- [ ] Component tests: `tests/unit/erp-form-show-when.test.tsx` — No, Escape and close keep the tick and the amount; Yes clears and Submit sends `null`; fields appear on tick; a `visibility` conflict, and a `required` or `bad_value` error about a hidden field, show the banner with Reload and no message elsewhere; Reload keeps visible edits; "What changed" lists cleared fields; the same question inside a sub-form; the list wording ("Changing Status will clear …") and a form's own label in the names; "Use mine" after a Yes for 100 and a fresh 500: asks again, No sends nothing, Yes sends `null`; Reload names the dropped edits; text that does not parse, then hidden, does not block Submit; a hidden id in `conflicts`, in `names` and under `new_row` each shows the banner. `tests/unit/erp-form-rate.test.tsx` — no rate box on a form, "Today's rate" and "No rate yet" hints, `{c, r: null}` sent, an existing deal rate kept until the currency changes; New record still has the box, and **Use today's rate** copies the refreshed rate; a late answer after the currency or the rate changed is dropped; a failed refresh keeps the rate; Fill rows and an automation's fixed value keep the box.
- [ ] Run (fail), implement, run with `erp-form-defaults`, `erp-form-confirm`, `erp-subform-fill`: pass. Commit.

### Task 8: Form builder (worker) — §5.4

**Consumes:** Task 0 types, `hiddenIds` rules from Task 6, the preview props from Task 7 (done before this task starts).

- [ ] Component test `tests/unit/erp-form-builder-rules.test.tsx`: the picker lists only allowed controllers; excluded field types have no picker; the closed row shows "When Bond is ticked"; removing Bond asks, then removes the rules that use it; Save sends `show_when` and `base_version` equal to the loaded version, and after a save the new version; conflict `form` shows the reload message, and pressing Reload loads the newer rules and version into the open builder, whose next save succeeds; "Always" removes one rule; a broken rule is marked; the preview shows every field with its tag.
- [ ] Run (fail), implement, run (pass), tsc, lint.

### Task 9: Races (lead)

- [ ] `tests/sql/erp-rates-forms-race.sh <x_db>`, in the pattern of `erp-automations-race.sh` but through `docker exec … psql` on a synthetic scratch database, committing a fixture company: while a submit waits on the table lock, another session (a) fills the hidden amount, (b) changes the controller, (c) adds a default, (d) makes a field an assignment → a refusal, never a lost value; the same submit sent twice at once, with a sub-form row and an automation that asks, the first committing between the second's first replay lookup and its checks (the script wraps `private.erp_form_cells` in the scratch database to wait there) → one row, one child, one run, same result; a switch to Market during a tick → the row ends with the new reading or waiting, never stale and not waiting; two refreshes → one `fx_busy`; one currency create sent twice → one currency. Each race runs on its own throwaway database copy; `erp_fx_job` is replaced there by `true`, and the refresh race is skipped with a notice where pg_net is missing. Under one minute in total.

### Task 10: Whole-app checks (lead)

- [ ] `npx tsc --noEmit`, `npm run lint`, `npm run test:unit`, all `tests/sql/erp-*.sql`, `sales*.sql`, `request-edit.sql`, then `tests/sql/erp-rates-forms-race.sh` and `erp-automations-race.sh`'s checks on throwaway copies, `node scripts/audit-gate.mjs`, `npm run test:deploy`.
- [ ] `tests/e2e/erp-form-rules.spec.ts`: build a table with Bond, amount, expiration; form with rules; submit ticked; update unticked with No, then Yes; percent currency follows its base; two unnamed grouped views. Then `node scripts/erp-e2e.mjs` (all ERP specs).
- [ ] Verify skill walkthrough: `--demo --serve`. The demo lacks a form-only ERP person, a table with a rule and a percent currency: add them there by hand as its admin (synthetic). As builder, as a form-only person, and as someone without access (refused), Farsi and English, desktop and 375 px. The Market status line there reads "do not run on this server", which is expected.
- [ ] Docs of §7, journal, handoff.

### Task 11: PR, review, release (lead)

- [ ] Push, open the PR, bind it. Codex (GPT-6.3 Astra, high) reviews the diff; judge and fix findings; repeat the checks a fix touches. At most two review rounds.
- [ ] Merge only when every check above passes on the final commit, with `main` merged in and its newest commit without `[skip ci]`. Watch the Liara deploy. Check `https://bjeng.app/api/health`, signed out.
- [ ] The owner checks the exchanges: Settings › Currencies, USD → Market, read the status line. Signing in to production is not the lead's step.

**Rollback:** redeploy the previous release; the migrations stay (§7 lists what the old app then shows).
