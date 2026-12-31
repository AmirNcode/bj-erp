# ERP — market exchange rates, "show only when" on forms, optional view names (FR-107)

**Status:** approved by the owner 2026-12-31 (two Codex reviews folded in) · **Date:** 2026-12-31 ·
**Tier:** Large (prices, migrations) ·
**Branch:** `feat/erp-rates-form-rules` in its own worktree, from `main` ·
**Builds on:** `2026-12-01-erp-tables-core-design.md` (currencies, deal rate), `2026-12-07-erp-forms-design.md`
("forms"; this lifts its G9 for one simple rule), `2026-12-08-erp-link-subforms-design.md` ("sub-forms"),
`docs/ERP-UI.md`. § numbers without a file name refer to this spec.

## 1. Why

Feedback after a CEO meeting. Three independent parts, each shippable alone:

- **A. Rates.** Someone retypes exchange rates in Settings › Currencies by hand. The free-market dollar can be
  read from public sources, and other rates can follow a rate that is already in the table.
- **B. Forms.** Bond amount and expiration should show only when Bond is ticked.
- **C. Views.** View names should be optional.

The live ERP holds real tables, forms and views. Every migration is additive, and nothing changes for a
currency, form or view until someone edits it.

## 2. Owner decisions (chat, 2026-12-31)

| # | Topic | Decision |
|---|---|---|
| D1 | Rate on records | "Follow settings." A record without its own deal rate uses the Settings rate. |
| D2 | Source | "the exchange rate pull from nobitex and wallex in the currencies table as plain market price": no margin, no 7-day average. |
| D3 | Manual stays | "either the manually input rate or the current market rate". Chosen per currency. |
| D4 | Rates that follow another | "for non-free market currencies add an option to set a "multiplier" for example "-30%" on free market EUR, or "+25%" on free market AED." |
| D5 | Euro | "Keep EUR manual for now until we find a source for it." |
| D6 | Forms | No deal rate box: "it should just use today's rate that is entered in Settings > Currencies. If no rate is entered … thats fine, it can be filled in later manually if needed." |
| D7 | Bond | "Yes, clear if unticked but prompt confirmation to user before clearing. state that unticking bond will clear the bond amount and expiration: continue? yes/no." |
| D8 | View names | Both names optional. Show the name entered, else the view type. "Add a number if more than one; i.e. Grouped, Grouped 2, Grouped 3." |

**Not in this spec**
- *Locked-in rate beside an up-to-date value.* The owner will discuss it with the CEO first (§8).
- *Sub-form inside a sub-form* (inquiry → customer → person): agreed, gets its own spec after this one.

## 3. Our calls (the owner confirms by approving this spec)

| # | Topic | Call |
|---|---|---|
| A1 | Reading of D4 | The percent applies to another row of the Currencies table: "EUR nimai = EUR free market − 30 %". |
| A2 | One effective rate | `general_rate` stays the only rate every reader uses. Market and percent rates are written into it, so Rial values, formulas, "Use today's rate" and exports need no change. |
| A3 | Market offered for | Rows whose ISO code is USD. One Tether tracks one free-market dollar; the sources have no euro. |
| A4 | No chains | A percent row is based on a Manual or Market row, never on another percent row. |
| A5 | When | Every day at 21:00 Tehran, retried every 30 minutes until it works, plus an **Update now** button. |
| A6 | Bad readings | The last good rate stays. The checks are TEMEX's: the two sources agree within 2 %, and jumps are limited (§4.3). |
| A7 | Show-when controller | One rule per field, on a checkbox or a single-choice list of the same form. No chains, no and/or. |
| A8 | Show-when fields | Every ordinary input. Not links, name lists, assignment people, Province / City, or automatic fields (§5.1). |
| A9 | Where the rule applies | Forms only. Editing in the grid or record panel hides and clears nothing. |
| A10 | Numbering | Shared views first, then the person's own, so a shared view has the same label for everyone. Numbers are not stored: deleting "Grouped" turns "Grouped 2" into "Grouped". |
| A11 | Clearing hidden fields | The page clears after the question; the server only refuses an unclear submit, never clears by itself (§5.3). |
| A12 | Someone else changed the record | If that changes which fields show, the person gets "This record changed" with Reload, and is asked again before anything is cleared. |
| A13 | Who sees the source | Every ERP reader can see that a rate is Market or a percent of another. Only builders change it. |
| A14 | Fresh rates | Forms and New record read the current rates when they open and before copying one (`app_erp_rates()`). |
| A15 | Tabs open during the update | They show an unnamed view as blank until reloaded. |

## 4. Part A — rates

### 4.1 Data

`public.erp_currencies` gets three columns:

| Column | Type | Meaning |
|---|---|---|
| `rate_source` | `text not null default 'manual'` | `manual`, `market` or `percent` |
| `rate_base_id` | `uuid null` references `erp_currencies(id)` | the row a percent rate follows |
| `rate_percent` | `numeric null` | `-30`, `25`, `0`; more than −100, at most 1000, at most 4 decimals |

A table CHECK ties them together: `manual` and `market` hold no base and no percent; `market` needs
`iso_code = 'USD'`; `percent` needs both, and a base other than itself.

`private.erp_fx` is a single row (`id boolean primary key default true check (id)`), with no client grants:
`rial numeric`, `ok_at timestamptz` (last accepted reading); `nobitex numeric`, `wallex numeric`,
`tried_at timestamptz`, `reason text` (last attempt; `reason` null = accepted); `req_nobitex bigint`,
`req_wallex bigint`, `req_at timestamptz` (request in flight); `due boolean` (ask now, §4.4).

### 4.2 Percent rows

- Rate = base rate × (1 + percent / 100), rounded to a whole Rial when the result is 100 or more, else to
  4 decimals. A base without a rate gives no rate. The rounded result must fit the `general_rate` CHECK (above 0, below
  10¹⁵). A save that would break this, for the row or for a follower, is refused whole (`rate_range`, naming the row).
  In a market update a follower that does not fit gets no rate, and the others still update.
- `private.erp_rates_follow(p_base uuid, p_actor uuid)` recomputes every **active** percent row on that base. It is
  called in the same transaction whenever the base's `general_rate` changes, by hand or by the market.
- A save that sets `percent` computes the rate itself. A `general_rate` sent for a row that is not `manual` is
  ignored, so an old browser tab cannot overwrite a market or percent rate.
- Refused, each with its own message: a base that is retired, belongs to another company or is itself a percent
  row (`rate_base`); turning a row into a percent row while active rows follow it (`rate_followed`, with their
  names); retiring a row that active rows follow (`rate_followed`); changing the ISO code of a Market row away
  from USD (`rate_market_usd`).
- **Retired rows** can still be edited, as today, source, base and percent included, but their rate is not recomputed
  until they are restored. The base is checked when source, base or percent changes, and again on restore. Restoring a
  percent row recomputes it; restoring a Market row follows §4.4, "Switching to Market". A restore that fails
  (`rate_base`, `rate_range`) names the reason, and the row can be repaired in the dialog first.
- **One lock.** `private.erp_fx_lock()`, a single transaction advisory lock, is the first statement after the
  permission check in `app_erp_save_currency`, `app_erp_retire_currency` and `app_erp_fx_refresh`; the tick takes the
  same lock. Currency rows are then locked in uuid order. So a switch to Market can never fall between reading the last
  rate and publishing a new one. The `client_op` replay check runs after the lock, so two copies of one request cannot
  both create a currency.

### 4.3 Reading the market

- Sources (public, no key, nothing about the company is sent):
  `https://apiv2.nobitex.ir/market/stats?srcCurrency=usdt&dstCurrency=rls` and
  `https://api.wallex.ir/v1/trades?symbol=USDTTMN`. URLs are constants in SQL, never input.
- `private.erp_fx_nobitex(text) → numeric`: `stats."usdt-rls".latest`, already Rial; null when `isClosed` is true.
- `private.erp_fx_wallex(text) → numeric`: median `price` of `result.latestTrades` rows whose `symbol` is
  `USDTTMN`, × 10 (Toman to Rial). A trade with an unreadable or non-positive price is skipped; with an even count the
  median is the mean of the middle two; no usable trade gives null.
- Both round to a whole Rial last, return null for anything unreadable, non-positive or 10¹⁵ and above, and never raise.
- `private.erp_fx_combine(p_nobitex, p_wallex, p_previous) → jsonb` (`{rial}` or `{reason}`), immutable, no
  network, no clock. `previous` is the last accepted reading if it is 7 days old or less, else null.

| Answers | Previous | Result |
|---|---|---|
| both, ≤ 2 % apart | any | average; refused as `jump` if > 25 % from previous |
| both, > 2 % apart | none | refused `disagree` |
| both, > 2 % apart | yes | the one nearer to previous (a tie takes Nobitex); refused `jump` if > 10 % from it |
| one | none | refused `needs_both` |
| one | yes | that one; refused `jump` if > 10 % from previous |
| none | any | refused `no_source` |

  Percent apart = difference ÷ the smaller number, unrounded. The average is rounded to a whole Rial (half up) before
  the jump check. "More than" is strict: exactly 2, 10 or 25 % passes.
- A real move above the limit is refused until the previous reading is 7 days old. Until then an admin can switch
  the row to Manual and type the rate.

### 4.4 The job

One pg_cron job, `bj-erp-fx`, every 30 seconds, `select private.erp_fx_tick()`, scheduled only where pg_cron exists
(as `bj-sms-dispatch`). pg_net sends after commit and its replies expire after 6 hours, so one run cannot send and
read; a short tick does both. The tick:

1. Tries the §4.2 lock and leaves if someone holds it.
2. **Collect.** With a request in flight: when both replies are in `net._http_response`, or 2 minutes have passed
   (a missing reply, a timeout or a non-2xx status counts as no answer), **first** clear the request and set `tried_at`,
   outside any exception block. Then, inside one, parse, combine and store the attempt. If accepted: store `rial` and
   `ok_at`, write it to every active Market row of every company, and recompute their percent rows. An exception undoes
   only this inner part and stores `reason = 'error'`, so a failed reading can never be retried every 30 seconds or
   leave a request stuck.
3. **Send.** Only with no request in flight and at least one active Market row, and then when `due` is set, or when there
   is no accepted reading since the latest 17:30 UTC (21:00 Tehran; Iran has no summer time) and no attempt in the last
   30 minutes. Clears `due` and sends both requests with `net.http_get(…, timeout_milliseconds := 15000)`, inside one
   exception block. If sending fails, no request is stored, and `tried_at` and `reason = 'error'` are written outside
   the block, so the next try is 30 minutes later and step 2's work is kept.

An accepted reading also clears `due`.

With no Market row the tick reads one row and stops, and nothing is sent. pg_net sends its own client name
(`pg_net/0.14.0`), which both sources accept; no header of ours is added.

- **History.** The tick has no signed-in person, and `private.erp_log` takes the company and the actor from the
  session, so the writer inserts its `erp_changes` row itself (`entity 'currency'`, `op 'update'`, the row's company,
  `actor` null) and only when the rate changed. It sets `rate_updated_at` and clears `rate_updated_by`,
  also when the reading equals the typed rate (then without a history line).
- **Switching to Market.** If the last accepted reading is 36 hours old or less it applies at once, and
  `rate_updated_by` is cleared. Otherwise the
  current rate stays and the next tick asks for a reading, whatever the time and the 30-minute wait: the save sets
  `due`, and sending clears it. Until then the row says it is waiting for a reading:
  a Market row is waiting when its rate is not the last accepted reading. The last reading is kept, so the
  jump checks still have something to compare with.

### 4.5 Functions the app calls

- `app_erp_save_currency(p)` also accepts `rate_source`, `rate_base_id`, `rate_percent`. An absent key keeps its
  value, so the old app keeps working during a deploy. `private.erp_currency_json` returns the three fields to
  every ERP reader, who already receives every rate; only changing them is for builders.
- `app_erp_fx_status()` (stable, builders only): whether a Market row exists, last accepted reading and time, last
  attempt with both prices and reason, whether a request is in flight, and whether the job runs here (it exists
  in `cron.job` and is active).
- `app_erp_fx_refresh()` (builders only): sends the two requests now, checking under the lock. Refused while one is in
  flight or within 30 seconds of the last attempt (`fx_busy`), when no active Market row exists, or where the job does
  not run (`fx_no_job`), since nothing would collect the replies. View as is already read-only.
- `app_erp_rates()` (stable, every ERP reader): currency id → current rate. Pages keep the currency list they were opened
  with, which a daily rate makes stale. The app calls this when a form, New record or Settings › Currencies opens, and
  before the browser copies a rate (**Use today's rate** in New record and in automation values).

### 4.6 Screens

**Settings › Currencies**
- The rate column shows the rate with a small tag: *Market*, or *EUR free market −30 %*. Manual rows look as today.
- "Rate updated" shows the date, and the person's name or *Market* / *Automatic*.
- When a Market row exists, a line above the table reads "Market dollar: 3,023,000 Rial · 10 Dey 1405, 21:00" with
  **Update now**. Dates are Jalali and times Tehran in both languages. After a press the button spins and the
  page asks for the status every 5 seconds until the request is finished, at most 3 minutes, then refreshes. Where the
  job does not run, the button is off and the line says automatic rates do not run on this server.
- If the last attempt failed, the line says why in a sentence and that the last good rate is still in use. After
  36 hours without an accepted reading it becomes an amber note.
- Phone list: the same tag and line.

**Currency dialog.** *Rate source*: Manual · Market · Percent of another currency. Manual shows the rate box. Market
appears only for ISO USD and shows the current reading. Percent shows a base picker (active rows that are not percent
rows) and a percent box that takes `-30`, `+25`, Persian digits and a trailing `%`, with the resulting rate under it.

### 4.7 The deal rate box on forms (can be dropped without touching the rest)

- On forms and sub-forms the Currency field is the picker alone. Under it: "Today's rate: 3,023,000 Rial", or "No rate
  yet. It can be entered later in Settings or on the record." Choosing a currency sends `{c, r: null}`.
- On an update form, a record that already has a deal rate shows "Rate on this record: …" and keeps it while the
  currency is unchanged. Choosing another currency drops it.
- `FormFields` / `FieldInput` get an explicit option for this, set only by the form page, its sub-forms and the builder
  preview. They also draw the New record panel and fixed values of automations, which keep the box.
- This is a screen change, not an access rule: `app_erp_submit_form` still accepts a rate, as it does today.
- The grid, the record panel and New record keep the deal rate box and **Use today's rate**. The stored shape
  `{c, r}` does not change, so whatever is decided in §8 can build on it.

## 5. Part B — "Show only when" on forms

### 5.1 The rule

A field item of `erp_forms.items` may hold `show_when`: `{"field_id": uuid, "values": true}` for a checkbox, or
`{"field_id": uuid, "values": [option id, …]}` (1–50) for a single-choice list. The item shows when the box is ticked,
or when the chosen option is in the list.

`private.erp_form_items` checks on save (`bad_item`, with the field):
- the controller is an active checkbox or single-choice field of the same table, is itself an item of this form, is
  another field, and has no `show_when` of its own;
- the options exist in the controller's list (retired options are allowed, since old records hold them);
- the item is not a heading, link, name list, assignment person, Province, City or automatic field. Those either
  cannot be cleared by a form or are tied to a second field.

A rule is **broken** when its controller is retired, changed type, left the form or got a rule of its own; when none of
the chosen options is active any more; or when the item's own field became one the list above excludes (for example an
assignment person). An item with a broken rule is **always shown**, treated as if it had no rule, and marked in the form
builder. Hiding a field with no way to bring it back would be worse, and a form must never clear an assignment.

One definition of "shown" lives in SQL (`private.erp_form_shown(items, fields, cells)`) and TypeScript
(`shownItems(form, values)` in `lib/erp/forms.ts`). Both run `tests/fixtures/erp-form-visibility-cases.json`.

### 5.2 Filling a form

- Hidden items are not drawn, not required and not checked for typing errors.
- When a change to the controller would hide fields **that hold something**, a dialog asks first. Holding something
  means non-empty, or typed text that does not parse; on a new record, an untouched default does not count.
  - Checkbox: "Unticking Bond will clear Bond Amount Rial and Bond Expiration in Days. Continue?"
  - List: "Changing Status will clear …. Continue?"
  - Buttons **Yes** and **No**. No, Escape and closing keep the controller as it was. Names come from the form's labels.
- Yes clears those fields and their errors. With nothing to clear there is no dialog. Clearing is sent as an explicit
  `null`. A cleared Currency must also leave the Money field's label: `FormFields` reads `values[id] ?? row.cells[id]`
  today, which would bring the old one back.
- The page remembers which `null`s came from hiding. Whenever it takes in a fresh row (Reload, "Use mine"), it drops
  them and takes the fresh values. Submit then asks the same question again if a field that this submit hides holds a
  value. So a Yes for 100 never clears the 500 someone else entered since. The person's own edits to a field that the
  fresh row hides are dropped too, and the page names those fields; sending them would only be refused again.
  A field that another list option shows again counts as answered: its empty box is the person's own edit. Text that
  does not parse gives way to a newer value and is named too. "Use mine" submits only once no other conflict is open.
- If the controller ends where the stored record has it, hidden fields go back to their stored values and nothing is
  sent for them. So ticking and unticking in one sitting changes nothing. For what the person typed meanwhile, the
  question is still asked.
- Showing a field again gives an empty field, or its default on a new record.
- On a new record, an item that starts hidden is sent as `null` if its field has a default, never as the default. The
  same goes for sub-forms (`createCells`).
- An update form opened on a record whose controller is off but whose hidden field has a value (entered in the grid)
  hides the field and leaves the value alone. Ticking the box shows it.
- The page after saving lists cleared fields under "What changed", as any other change.
- Sub-forms behave the same way, within the sub-form. A `null` made by hiding does not count as an entry, so an
  untouched sub-form stays blank and creates no row.

### 5.3 The server

**The server never clears or changes a value on its own; it only refuses.** The page sends each clearing as a `null`,
after the question. A `null` is always a deliberate clearing: a tab or call that does not know the rule sends none, so
it is refused and nothing is lost.

**Locks.** When the parent form or a sent sub-form holds a rule, `app_erp_submit_form` always takes the table locks it
takes today for sub-forms: the forms' own tables `for no key update`, link targets `for share`, in uuid order. Every
function that writes rows or fields takes at least a share lock on the table first, so from there on neither the stored
row, nor a field's settings, nor its options can change.

**Order**, after the locks:

1. The second `private.erp_op_get`, as today. A retry of a submit that went through gets its result.
2. The check that a new row's id is free moves here from before the locks. Today a retry that overlaps the first call
   can fail on it.
3. `private.erp_form_cells` runs again for each form, so a field that has just become an assignment is refused. If it
   drops a field that was accepted before the locks, the answer is the existing `schema` conflict.
4. The rules below, on the stored cells with the sent ones over them (for a new row: the sent ones, else defaults).
5. Saving, required checks and automations, as today.

| Row | Case | Answer |
|---|---|---|
| Update | A controller this submit did not send was changed after the person's `p_base_version` (the `erp_changes` test `erp_row_save` uses) | conflict `visibility` |
| Update | This submit hides a field that holds a value, without sending its `null` | conflict `visibility` |
| Update | A field hidden before this submit and still hidden after it is sent, even as `null` | `bad_value` on that field |
| New | A hidden field has a default, and its `null` was not sent | conflict `visibility` |
| Any | A field that is hidden after this submit is sent with a value | `bad_value` on that field |

- They are checked in this order. For a sub-form row the error carries `new_row`, as today.
- A controller that was sent and also changed by someone else fails in `erp_row_save` as a cell conflict, as today.
- A value that was already hidden before this submit (entered in the grid) is left alone.
- `private.erp_form_missing` skips hidden items.
- **On the page.** `visibility` is a new reason of `erp: conflict` (PT409). It shows one banner: "This record changed
  while you were filling the form", with **Reload**, which loads the row, the form and its sub-forms again and keeps the
  person's own edits. **Any** conflict, `bad_value` or `required` error about a field the page hides shows this banner
  too, never a message under a field nobody sees. That covers a rule that broke while the page was open. Errors on
  visible fields work as today.
- Automations need no change: a clearing is a sent key like any other, so "becomes empty" triggers and kept copies see
  it. An automation may still fill a hidden field; that is the rule builder's choice.

### 5.4 Form builder

An opened field gets **Show only when**: a picker of allowed controllers on this form, then *is ticked* or a list of
options. "Always" removes the rule. The closed row shows a small tag, "When Bond is ticked". Removing a controller from
the form asks first and removes the rules that use it. The preview shows every field, with the tag under conditional
ones. Saving a rule raises the form version as any content change does, so a page opened earlier must reload.

A builder tab opened before the deploy rebuilds the items without `show_when` and would delete every rule on Save. So
`app_erp_save_form` accepts `base_version`, which the new builder sends with `items`. If sent, it must equal the form's
current version; if missing, the save is refused when the stored items hold a rule. Both answer with conflict `form`,
and the builder says the form was changed elsewhere and offers Reload. This also stops two open builders from
overwriting each other.

## 6. Part C — view names

- `erp_views.name_en` becomes nullable; its CHECK allows null or 1–80 characters. `app_erp_save_view` no longer
  requires a name, and an emptied name is stored as null (today an emptied English name cannot be told from an absent
  one; test `p ? 'name_en'`). It reads the old row `for update`, so an automatic save of the layout cannot write back a
  name that another tab has just cleared.
- `private.erp_view_json` sends `name_en` as `''` when null. Tabs still running the old app call
  `name_en.localeCompare(…)` and would crash on null. Until reloaded, such a tab shows a view without an English name
  as blank. That is accepted.
- `viewLabels(views, locale, kindText) → Map<id, string>` in `lib/erp/views.ts` is the only place that names a view:
  name in the page's language, else the other name, else the type (Grid / Grouped / Calendar, from `config.kind`,
  default grid). Unnamed views of one type are numbered from the second on, with digits of the page's language. Shared
  views are labelled first, looking only at shared names; the person's own come after, looking at all labels. A label
  that is already a view's name is skipped. Labels come from the full list, before any search filters it.
  Search matches the label and both stored names, so finding a view by its other language still works.
- `sortViews` orders by position, then id, instead of the English name.
- Every place that shows or searches a view name uses the label: the page title and phone bar (`TableView.tsx`), the
  view list with its search and menu labels (`ViewList.tsx`), and the rename and delete dialogs.
- `ViewDialog.tsx`: neither name is required. A hint says "Leave both empty to use the view type".
- "All records" is not a saved view and keeps its name.

## 7. Safety, tests, rollout

**Access.** Rate settings, status and refresh need `private.erp_can_build()`. New `private.*` functions are revoked from
`public`, `anon` and `authenticated`. Fetched text is parsed as data inside exception blocks and is never logged.

**Tests**
- SQL `tests/sql/erp-rates.sql`: parse and combine tables including TEMEX's cases (Toman/Rial mix-up, closed market,
  odd trade, jumps, stale previous); percent rounding, followers, refusals, restore; a tick with made-up rows in
  `net._http_response` (skipped with a notice where pg_net is absent); company and actor in the history row;
  rows that do not fit; an exception while sending and while applying; an inactive job; permissions.
  **No test calls the network.**
- SQL `tests/sql/erp-form-show-when.sql`: item checks, the shared fixture, create with a hidden default, a clearing
  with and without its `null`s, a stale value left alone, required skipped, sub-form rows, each row of the §5.3 table,
  broken rules (including a field that became an assignment), automations seeing the clear, an overlapping retry,
  `base_version`.
- SQL race script (as `erp-automations-race.sh`): a value filled, the controller changed, a default added, or a field
  made an assignment while a submit waits; a switch to Market during a tick; two refreshes at once; one currency create
  sent twice.
- SQL `erp-ui-views.sql`: unnamed views, emptied names, the wire shape. Its present check that a blank name is refused
  is replaced.
- Unit: visibility fixture and its sync test, the confirm dialog, blank sub-forms, clears dropped on reload,
  currency form and percent parsing,
  view labels, and `sortViews` with equal positions.
- Browser: the `verify` skill's demo company, signed in as builder and as a form-only person, Farsi and English, phone
  and desktop.

**Migrations.** Three files in this order: rates, show-when, view names. Each keeps the running app working. After a
rollback the old app shows every form field, may be refused on a hidden one, cannot save the items of a form that
holds rules, and shows an unnamed view as blank. None of this loses data.

**After deploy.** Whether the Liara server reaches both exchanges is not known. Setting USD to Market and reading the
status line answers it, with no SQL on the server. If one source is unreachable, the first reading fails as
`needs_both`, and the sources need rethinking before relying on Market.

**Docs on completion:** REQUIREMENTS (FR-107), DATA_MODEL, PERMISSIONS, ERP-UI, SECURITY (two new outside hosts),
CHANGELOG, TASKS, one-line PROJECT-RULES entries.

## 8. For the CEO call: a locked-in rate beside today's value

Not designed here. The parts exist: a Currency cell can hold a deal rate that beats Settings for that record, and
**Use today's rate** copies the current rate into it. The simplest next step is to name that action **Lock rate**, note
who locked it and when, and show two Rial values on a locked record: *Locked* and *Today*. An unlocked record shows
today's only.

To ask the CEO: at which step the rate is locked (offer, contract, payment); whether by hand or automatically at a
status; who may change or unlock it; whether a sale has one rate or one per payment; which of the two values reports
add up.
