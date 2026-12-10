# ERP tables engine — sub-forms inside a link field (FR-102 g2)

**Status:** approved by the owner 2026-12-08 (builder check: 5 points settled as A17–A21) · **Date:** 2026-12-08 ·
**Branch:** `feat/tables-engine` (worktree `../bj-tables`) · **Builds on:**
`2026-12-07-erp-forms-design.md` ("forms"), `2026-12-07-erp-links-design.md` ("links"),
`2026-12-01-erp-tables-core-design.md` ("core"). § numbers without a file name refer to this spec.

## 1. Why

On the "Add customer" form, the person filling it also has the customer's contact people in
front of them. Today they must first add each contact through the Contacts form, then come back
and pick them. With a sub-form, the customer form's **Contact person** field lets them pick
existing contacts *or* add new ones right there, and everything is saved together on Submit:
the customer, the new contacts, and the links between them (the contact's **Current company**
fills itself through the reverse link). Nothing is saved if the form is abandoned or refused,
so there are no half-made contacts.

The same "new rows created with the parent row, in one Submit" piece is what the next
sub-project (**Items field**: line rows inside a record) is expected to reuse.

## 2. Owner decisions (chat, 2026-12-08)

| # | Topic | Decision |
|---|---|---|
| S1 | Feature | A link field on a form can pick existing rows **and** add new rows of the target table through one of that table's create forms, shown inline. New rows are created and linked in the **same transaction** as the Submit. |
| S2 | Approach | **One submit call** (§3.1 A): `app_erp_submit_form` carries the new rows too. |
| S3 | Previous company | A **second link field** (Contacts → Customers "Previous company"), set by an editor. No dated history, no engine work beyond what links already do. |
| S4 | Editing linked rows inline | **No.** Existing linked rows are picked or removed, never edited from the parent form. New (not yet submitted) rows can be edited until Submit. |
| S5 | Contact already at another company | When the reverse side takes one row only (Current company) and a picked contact already has one, Submit is **refused with a sentence naming both**: "«Ali Rezaei» already has «Pars Steel» in Current company. An editor must change it there first." No automatic move (that belongs to the later automation sub-project). |

## 3. Agent calls (owner confirms by approving this spec)

| # | Topic | Call |
|---|---|---|
| A1 | Where the setting lives | On the **form item**, not the field: a link item gets `new_form` = the id of an active **create** form of the link's target table. Different parent forms may use different child forms; the grid is unaffected. |
| A2 | Forms only | "+ Add new" exists only on form fill pages. The grid and row panel link picker are unchanged this round. |
| A3 | Who may add | The caller needs `form` (or higher) on the **target** table, and the child form must be active (its table / module not retired). Without that, the item shows only the picker (no "+ Add new"); a submit with new rows anyway → `erp: forbidden`. Test accounts can't submit at all (forms rule 1). |
| A4 | One level deep | The inline child form ignores any `new_form` setting of its own items (they show as plain pickers). New rows can't link to other new rows of the same submit. |
| A5 | Caps | At most **20 new rows per submit**, across all link items. Each new row must appear in exactly **one** link cell of the parent submit (else `bad_value`): no orphan, no row linked twice. |
| A6 | Back-link field hidden | If the child form contains the **reverse** field of the parent link (e.g. Current company on the New contact form), that item is hidden inline and its key may not be sent for a new row (`bad_value`); the link is written from the parent side. Its `required` is checked after the parent write, so a required Current company is satisfied by the link itself. |
| A7 | Required checks | Each new row is checked against **its own** child form's required items, after the parent row and its links are written (A6). The parent's required link item counts picked + new rows. |
| A8 | Error location | Any error raised while handling a new row carries `new_row: <its id>` in the detail (plus the usual `field_id`), so the fill page shows it inside that row's inline form and opens it. |
| A9 | Attribution | Log entries for creating a new row carry the **child** form's id ("created via form «New contact»"); the parent's entries (incl. the reverse-side entries on the new rows) carry the parent form's id (forms G6). |
| A10 | Idempotence | One `client_op` for the whole call (forms rule 5): a replay returns the saved result before anything else; new rows are created without their own `client_op`. |
| A11 | Form versions | Each new row sends its child form's `version`; a mismatch → `erp: conflict`, reason `form`, detail adds `form_id` (that child form). Message as forms G13. |
| A12 | Single-row links | If the parent link takes one row (`multiple: false`), adding a new row replaces the picked one (and vice versa). |
| A13 | Refusal sentence (S5) | The link write's `link_single` refusal names the rows when the clash is with **another** row: detail `names = [picked row's name, the row that already holds it]` plus `field_id` = the field on whose side the clash is (Current company). This lives in the shared link write, so the grid shows the better sentence too. A clash within one cell (2+ rows in a single link) keeps today's sentence. |
| A14 | Update forms | Work the same: an update form's link item with `new_form` can add new rows; they are created and linked in the same call as the update. |
| A15 | Drafts stay in the browser | New rows live in page memory until Submit. A reload loses them (as it loses every unsaved entry today). No server drafts. |
| A17 | Error field (builder check) | A13 keeps `field_id` = the field being written (the grid and fill page put the error there, as today) and adds `clash_field_id` = the field on whose side the clash is (named in the sentence). |
| A18 | Names in the refusal | The holder row's name is shown as-is: links L4 / forms G10 (anyone with ERP access reads all ERP data) still hold. When row-level visibility comes (forms §9) this sentence must fall back to "another row" for rows the caller can't see — TASKS line. |
| A19 | Lock order | Before step 2 the submit locks every table involved **once, in uuid order**: the parent table and each new rows' table `for no key update` (they bump `auto_seq`), every link target of the parent and child cells `for share`. The inner `erp_row_create` / `erp_row_save` calls then re-take locks the transaction already holds, so a sub-form submit can't deadlock with a plain submit. Concurrency case in the SQL test. |
| A20 | Stored result | The inner parent write keeps the real `client_op` (its log entries stay tied to the op, as today); new rows' creates pass `null`. After step 4 the stored `erp_ops` result for that op is **replaced** with the full result (incl. `new_rows`), so a replay shows the same Saved panel. |
| A21 | Drop is safe | No ERP migration is on `main` / Liara; the tables engine ships as one unit, so dropping the 7-argument `app_erp_submit_form` breaks no running app. The deploy restarts PostgREST after migrations as usual. |
| A16 | No duplicate check | No "a similar contact exists" warning this round (the picker's search is the guard). Listed in TASKS as a later follow-up. |

### 3.1 Approaches considered

- **A. One submit call carries the new rows (chosen, S2).** Child rows are validated against
  their own forms and created in the parent's transaction; all or nothing; errors point at the
  exact inline row. Reusable for the Items field.
- **B. Browser submits each child form, then the parent.** Almost no SQL, but a refused parent
  leaves orphan contacts. Rejected.
- **C. Server-side drafts confirmed on Submit.** Survive a reload, but need a draft state on every
  row, a cleanup job, and drafts leaking into searches / rollups. Rejected.

## 4. Data model

No new table. `erp_forms.items` field items gain one optional key:

```
{"t": "field", "field_id", ..., "required": bool, "new_form"?: uuid}
```

`app_erp_save_form` validates `new_form` (`bad_item`, field id in detail) when: the item's field
is not a link field; the form isn't in the company, isn't `kind = 'create'`, or isn't on the
link's target table. A `new_form` pointing at a form that is **later** retired, changed to
`update`, or whose table is retired is kept but **inactive** (no "+ Add new"), like a retired
field (forms G8). Saving the child form never touches its parents.

## 5. SQL

### 5.1 `app_erp_submit_form` — new argument

```
app_erp_submit_form(p_form, p_form_version, p_schema_version, p_cells,
                    p_row = null, p_base_version = null, p_client_op = null,
                    p_new jsonb = null)
```

The old 7-argument function is **dropped** in the migration and the new one created with the
same grants (an added default argument would otherwise leave two overloads and PostgREST could
not choose). `lib/supabase/types.ts` adds `p_new?: Json | null`.

`p_new` = `null` or an array (≤ 20, A5) of

```
{"id": uuid, "form": uuid, "form_version": int, "field": uuid, "cells": {…}}
```

- `id`: client-generated, must not exist (`bad_value`). `field`: the parent link item it belongs
  to; that item must have an **active** `new_form` = `form` (else `bad_value`, `field_id` =
  `field`). The parent's `p_cells[field]` must list `id` (A5).
- `cells` follow forms rule 2 against the **child** form (input items only; assignment fields
  forbidden for non-edit holders on the target table; retired keys skipped); the A6 reverse key
  is refused; link values in `cells` may only name existing rows (A4).

**Order of work** (one transaction; locks per A19):

1. Forms rules 1–2 for the parent (unchanged); `client_op` replay returns first (A10).
2. For each new row, in array order: child form active, its version (A11), caller `form` on
   the target table (A3), cell keys; then `private.erp_row_create(target, id, cells, null)` with
   `erp.form_id` = the child form (A9). Errors re-raised with `new_row` (A8).
3. Parent create / save exactly as today, `erp.form_id` = the parent form. The link write sees
   the new rows as existing rows; S5 / A13 refusals apply. The inner write keeps `client_op` (A20).
4. Required: parent (`erp_form_missing`, unchanged) then each new row against its child form
   (`new_row` on the error).
5. Result as today, plus `new_rows: [{id, table_id, p, auto_no}]` (names for the "Saved" panel).
6. Replace the stored `erp_ops` result for `client_op` with this full result (A20).

### 5.2 Link write refusal (A13)

`private.erp_link_set`'s two "already linked elsewhere" checks (owner side and reverse side)
pass `names` = `[the picked row's primary display value, the holder row's primary display
value]` and `clash_field_id` (A17); `field_id` stays the written field. Primary display = the same text `app_erp_form_rows` uses
for `p` (auto-number when the primary is empty). The read stays inside the function's existing
locks.

### 5.3 Reads

`app_erp_form(p_form)` adds `subforms: {<child form id>: {id, table_id, kind, name_fa, name_en,
version, items, fields, linked}}` for each item whose `new_form` is active **and** the caller
has `form` on its table (A3); otherwise the key is absent and the item is a plain picker. The
child entry's `items` already have the A6 back-link item removed and nested `new_form` keys
dropped (A4). Same `stable`, read-only rules as every read.

`app_erp_row_history` needs no change (A9 rides on `form_id`).

## 6. Screens (functional, plain Blueprint; UI polish on hold)

**Form builder** (`/erp/forms/[formId]/edit`): a link field item gets a select **"New rows use
form"**: None + the active create forms of the target table (name in the UI language). The live
preview shows "+ Add new …" under the picker when set.

**Fill page** (`/erp/f/[formId]`), link item with an active sub-form:

```
Contact person *
[ Ali Rezaei × ] [ New: Sara Ahmadi ✎ × ]
[ + Pick existing ]  [ + Add new contact ]
┌ New contact ──────────────────────────── ┐
│ Name *        [ Sara Ahmadi        ]     │
│ Mobile        [ 0912…              ]     │
│ Title         [ Purchasing ▾       ]     │
│                         [ Remove ] [ Done ] │
└──────────────────────────────────────────┘
```

- The button reads "+ <child form name>" (e.g. "+ New contact"); it opens the child form **inline** under the
  field (one open at a time; on phones full-width in place, not a dialog). **Done** runs the
  client required pre-check of the child form and collapses it into a chip "New: <primary
  value>" (✎ reopens, × removes it). Fields and editors are the forms ones.
- The chips list picked and new rows in one order (the link's order on save).
- Single links (A12): adding a new row replaces the chip; picking replaces a new row (asked
  first if the new row has entries: "Discard the new contact?").
- Errors: an error with `new_row` opens that row's inline form and shows it on its field; the
  parent field shows "Check the new contact «…»". S5 sentence under the parent field, naming
  both rows.
- "+ Add new" hidden when the cap (20) is reached, with a short line saying so.
- **Saved** panel: lists the new rows by name ("Also added: Sara Ahmadi (Contacts)").

All strings fa + en under `erp.forms.*` / `erp.errors.*`; every error is a readable sentence.

## 7. Goals, non-goals, anti-goals

- **Goals:** add a customer and its new contacts in one Submit; reverse link filled; no
  orphans; clear sentences for every refusal.
- **Non-goals:** grid / row panel "+ Add new" (A2); editing existing linked rows inline (S4);
  automatic move to Previous company (S5); nested sub-forms (A4); duplicate detection (A16);
  server drafts (A15).
- **Anti-goals:** a new row saved without its parent (or the other way round); a form holder
  creating rows in a table they have no `form` access to; a sub-form bypassing the child form's
  required items or assignment rule.

## 8. Testing

- `tests/sql/erp-subforms.sql` (clone of db `erp`): `save_form` `new_form` validation (not a
  link, update form, other table, other company); submit create with 0 / 1 / 3 new rows; new
  row not referenced / referenced twice / in a field without `new_form` → refused; 21 rows →
  refused; caller without `form` on the target → forbidden; assignment key in a new row by a
  non-edit holder → forbidden; back-link key → refused; child required missing → `required`
  with `new_row`; child required back-link satisfied by the parent link; child form version
  mismatch → conflict with `form_id`; retired child form → refused; parent refused (required)
  → no new row left; S5 sentence names (`names` both rows) from both sides; `client_op` replay
  creates nothing twice; log entries carry the child / parent form ids (A9); update form with a
  new row; new row ids that already exist → refused; `app_erp_form` `subforms` present / absent
  by access, back-link item removed, nested `new_form` dropped.
- Existing `tests/sql/erp-forms-*.sql` still pass with the new signature (calls by name).
- Unit (Vitest): payload builder (new rows ↔ link cell ids, single-link replace, cap),
  error-to-location mapping (`new_row`), A13 sentence from `names`.
- e2e `tests/e2e/erp-subforms.spec.ts` on `:3502`: a `form` holder fills "Add customer", picks
  one contact, adds one new contact, submits; the customer shows both contacts, the new
  contact's Current company is the customer; picking a contact already at another customer is
  refused with the sentence.

## 9. Demo seed

`scripts/seed-erp-demo.mjs` adds (idempotent): table **Contacts** (Name primary, Mobile,
Title list) with link fields **Current company** (single) and **Previous company** to
Customers (their reverses on Customers: "Contact person", "Former contacts"); a create form
"New contact" on Contacts; a create form "Add customer" on Customers whose Contact person item
uses "New contact". Two demo contacts, one already at a customer (to try S5).

## 10. Docs and touch list

- SQL: new migration `2026120815…_erp_link_subforms.sql`: `app_erp_submit_form` (drop + create),
  `app_erp_save_form` (`new_form`), `app_erp_form` (`subforms`), `private.erp_link_set` (A13).
  `supabase/schema.sql` patched by the diff method; dry run on a clone first.
- TS: `lib/erp/types.ts` (item `new_form`, `subforms`, error `new_row`), `lib/erp/forms.ts`
  (payload, error mapping), `lib/actions/erp.ts` (`p_new`), `FormBuilder.tsx`, `FormFields.tsx`
  / `FormFill.tsx` (inline sub-form, chips), error sentences (`erp.errors.link_single` with
  names), `messages/{fa,en}.json`.
- Docs: REQUIREMENTS FR-102, DATA_MODEL (forms items `new_form`), CHANGELOG, TASKS (A16
  follow-up, grid "+ Add new" later), AGENT-LOG, CLAUDE.md gotcha (submit signature, `new_row`).

## 11. Left to the builder

Exact client state shape for drafts; how the re-raise adds `new_row` to the detail; icons and
layout within Blueprint. Anything that changes what a user sees or who may do what goes back to
the owner.
