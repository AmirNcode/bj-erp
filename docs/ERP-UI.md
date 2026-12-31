# ERP UI — screen patterns

Living document. How every screen of the new ERP (`app/[locale]/(app)/erp`) looks and behaves.
Locked with the owner on 2026-12-17. It builds on `docs/DESIGN.md` (Blueprint): tokens, tables, tabs,
buttons and RTL rules there still apply. Where this file is more specific, it wins for ERP screens.

**Reference designs:** the "ERP UI designs" canvas
(https://claude.ai/artifact/XjmxkXwThbUwNGRTGP15v3), pages *Non-admin*, *Admin*, *Table page*,
*Form pages*, *Automation pages*, *Settings and table tools*. Values in the frames (inquiries, prices,
people) are sample data; Farsi wording in the frames is a draft.

## 1. Who sees what

| Person | ERP home | Table page top tabs | Phone |
|---|---|---|---|
| Admin (`caps.build`) | Modules › Tables / Forms / Automations | Data · Forms · Automations · Access | Same, as a dropdown |
| Staff with Edit | Assigned to me / Created by me + Forms | Data · Forms | Same |
| Staff with Form | same | Data · Forms | Same |
| Staff with View | same | Data · Forms; no "+ New …", no "+ Add record" (a grey **View only** tag sits where the button was) | Same |

The admin builds tables, forms and automations and does not work the records, so **admin home has no
"Assigned to me"**.

## 2. Shells

- **Desktop, ERP home and form filling:** the full blue side panel (`MainNav`, `--sidebar` #20409a,
  logo plate at top). Staff open forms from home, so the filling pages keep this shell.
- **Desktop, table page and everything under it** (Data, Forms, Automations, Access tabs, builders,
  table tools): the side panel **collapses to a 64px icon rail**, with the company favicon
  (`app/apple-icon.png`, 40px, 1px white outline) at the top instead of the logo. Active item = white
  fill at 16% plus a 3px white rule on the start edge. Every rail icon has `aria-label` and `title`.
- **ERP settings:** icon rail + a top bar "ERP › Settings" with tabs.
- **Phone:** blue top bar 56px: section name at the start, **last-updated time in the middle**
  (white, 12px, refresh icon), logo plate at the end. Flat white bottom bar (Home, Request, Calendar,
  ERP, More), active tab = primary text + 3px top rule. Full-screen pages (record, new record,
  builders) replace the top bar with ← / ✕, the title and an optional ⋯.

## 3. Page building blocks

- **Section** (desktop): title row min-height 60px, title 17-18px semibold + count tag (`.cnt`:
  `bg-secondary text-primary` 11px, 2px radius) + optional muted meta ("1,284 records"); the create
  button (outline, 36px, `+ New …`) at the end of the same row; 1px `--border` line under the row;
  40px between sections. **No tinted band on desktop.**
- **Section** (phone): a box with 1px border, 3px radius; title row 60px with the band `#F3F4F8`;
  **collapsible** (chevron down = open, to the side = closed, mirrored in RTL); the `+ New …` button
  (44px) shows only while open; count stays visible when closed; first section open by default;
  remember each person's open/closed state.
- **Tile** (record or form card, desktop only): white, 1px `--border`, 3px radius, padding 14×16,
  hover border = `--primary`. Number line 12px muted · title 15px semibold · meta line at the bottom.
  4 per row at 1280px. Tiles are allowed here because each one is an item a person acts on.
- **List row** (phone): 60-64px min, hairline between rows, title 15px semibold, sub-line 12px muted,
  ⋯ or › at the end in a 44px button.
- **Tile / List switch:** square segmented control (`seg`), icons + labels, desktop only. Phones always
  show lists.
- **Records / Forms switch** (non-admin phone only): two equal 44px segments with counts, full width,
  under the top bar.
- **Tags:** status tags use the status colours below; kind tags ("Adds a row", "Create rows") use
  `secondary`; neutral tags use `#F1F3F6` / `#4B5563`. Always 2px radius, 12px.
- **Status colours** (bg / text): Open `#E7E9F6/#2E3C92` · Bid & Due soon `#FEF3C7/#92400E` ·
  No bid & Off `#F1F3F6/#4B5563` · Won & On `#DCFCE7/#15803D` · Lost & Overdue `#FDECEC/#B91C1C` ·
  New `#E7E9F6/#2E3C92`. Text is always on the tag; colour is never the only signal.
- **Switch** (on/off): 32×18 desktop, 40×24 phone, on = `--success`. `role="switch"` +
  `aria-checked` + a label that names the item.
- **Choice buttons** instead of dropdowns when a list has ≤ 6 options (Type, Status, "What it does"):
  bordered boxes with a radio dot; selected = primary border + `#F3F4FB` fill. Multi-select = the same
  with a checkbox.
- **Side panel** (record, new record, table tools): slides from the end edge,
  520px (600px for field settings), scrim `rgba(20,22,29,.42)`. Header: context tag
  ("Inquiries · 11637"), actions, ✕; title 20px; optional tabs. Body scrolls. Footer sticks: status
  text at the start, buttons at the end.
- **Confirm dialog:** centred, 520px, title as a question with the count ("Create 2 entries in
  Sales?"), what will happen as a list, warnings in an amber note, "can't undo" line, Cancel + verb button.
- **Plain-language summary panel** (builders): right column, sticky, light grey frame, rows tagged
  When / Do / Fill / Ask; plus "Last runs".

## 4. ERP home

The module follows `?m=` or the last module in this browser tab. For non-admin ERP readers, the navigation badge counts unopened assignments from `totals.new` on layout load.

- **Non-admin desktop:** title; tabs *Assigned to me (n)* / *Created by me (n)*; filter row
  (quick filters Overdue · n, Due soon · n, New · n) with the Tile/List switch at the
  end; record tiles (number · table, title, due + tags); then a **Forms** section (form tiles or a
  table in list view).
- **Non-admin phone:** Records/Forms switch; Records = the tabs, a full-width Filter and sort button,
  a list; Forms = a list with ›.
- **Admin desktop:** Settings + New module at the top; module tabs; Tile/List switch; sections
  Tables / Forms in Sales / Automations in Sales, each with its New button on the title row. Table tile ⋯
  opens: Rename table, Access…, Forms…, Automations…, Assigned work…, Retired fields…, — Retire table (red).
- **Admin phone:** Settings button (full width) at the top; module tabs; the three sections,
  collapsible.

## 5. Table page (desktop)

Top to bottom:

1. **Top bar** 56px: "ERP ›" + module switcher ("Sales ▾", 18px bold) · section tabs Data / Forms /
   Automations / Access (underlined, icon + label) · last-updated time.
2. **Table tabs** on a `#F3F4F8` band, 42px: active tab = white folder tab with border; then a 1px
   divider and **"+ Add table"** (admin) spaced away from the tabs.
3. **Toolbar** 48px: views-panel toggle · current view ▾ · Filter · Sort · **Manage fields** (order by drag +
   show / hide, one Apply; *n* hidden as its count) · Group · search · primary **+ New {row}**
   (opens the create form in the side panel). Active tools use the `secondary` fill with a count.
4. **Views panel** 248px at the start (a view without a name is called by its type: "Grouped", "Grouped 2"): "Find a view" search at the top; **Shared views** (admin makes
   them; lock icon for staff); **My views** (staff, personal). The create button sits **under its own
   list**: "+ Create view" under Shared (admin), "+ Create personal view" under My views (anyone with
   ERP access to the table). It is a dashed outline button with primary text, so it never looks like a view.
5. **Grid:** header band `#F3F4F8`, 12px, type icon + name, start-aligned, 1px column lines (resizable).
   First column header reads **"Row"** (no select-all checkbox); then an **expand ⤢ column** that opens
   the record panel, then the fields. Builders get **+ Add column** in the last header, on empty tables and on phones. Row height 36px, hover
   `#F5F6FB`. "+ Add record" under the last row adds a blank row inline (Edit access only).
   Footer: record count at the start, a total at the end.
6. **Grouped view:** a group bar per value (chevron, field label, value tag, count); groups collapse.
7. **Calendar view:** **month only**; weeks start Saturday; Jalali months; "Today" + ‹ › + month
   title; "Date field ▾" picker; records as chips coloured by status (3px start rule); today = filled
   primary circle; a note counts records with no date. The calendar fetches all pages for the month.
   On desktop, expand the count below the first three records to open any other record on that day.
8. **Record panel** (from ⤢): context tag + "Update with form" + ⋯ + ✕; title; tabs **Fields** /
   **History (n)**; fields stacked, label above with a type icon, two short fields share a row;
   footer "Changes save as you go" + Close.
   **History:** one entry per change: avatar, "Name changed **Field**", old → new, time, and
   "by automation “…”" when an automation did it.
9. **Access tab** shows one row per role with None / View / Forms / Edit and a Save button. Admins always have Edit. Member counts are deferred.

**Phone table page:** "Sales ▾" at the start, a section dropdown (Data / Forms / Automations /
Access) at the end; table tabs scroll sideways; full-width "+ New {row}"; a row of view picker ▾ +
filter (dot with count) + sort + search; records as cards (number · type, due; company + status;
goods + person). Views open as a **bottom sheet** (Shared, My views, "+ Create personal view").
A calendar view shows as a **list grouped by date** with month arrows. The record opens full screen
with the fields people change most first (Status, In charge, due date). Admin also gets Forms,
Automations and Access on the phone, built from the same list patterns.

## 6. Forms

- **Forms home / Forms tab** (admin): "Forms in {module}" + search; one section per table with
  "+ New form" on its title row (no global New button: a form always belongs to one table); a table:
  Form · What it does · Who can use it · Fields · Updated · Open · ⋯; Retired tag; empty text for a
  table with no forms. Phone: collapsible sections per table.
- **Builder:** icon-rail shell, Forms tab active; header "‹ Forms in {module}", "Edit form “…”" +
  table tag, "Unsaved changes", Open the form, Save. Two columns: settings (Form · Who can use this
  form · Fields) and a sticky live **Preview** with an English/فارسی switch. Fields are a reorderable
  list (grip, type icon, label, Heading/Required tag, ↑ ↓ ✕; Alt+↑/↓ from the keyboard); one item
  open at a time shows Label fa/en, Help fa/en, Required, **Show only when**, and for links "Create new rows from this form".
  A field with a rule carries a tag ("When Bond is ticked") in the list and in the preview, which always shows every field.
  Removing a field that others depend on asks first. A form saved elsewhere meanwhile shows a banner with Reload.
  Phone: Edit / Preview tabs; Farsi name, intro and roles behind one row; each field opens its settings.
- **Filling** (staff): full side panel shell; one centred 720px column: breadcrumb, a kind tag
  ("Adds a row to Inquiries"), title 24px, intro, fields under blue section headings, help text under
  each field, sticky Cancel / Submit. Fields with a rule appear and disappear as their field changes; when values would be
  lost a Yes / No question names them first. Money fields show today's rate (or the rate on the record) as text, never a rate box. Links show the chosen row as a chip + Choose + "+ New {row}".
  **Update forms** are two steps: 1) pick a row (search + list tagged Assigned / Added by you), 2) a card
  "Updating · 11637 …" with Change, then the fields; button "Save changes".
  **Saved:** green confirmation, "What changed" (old → new), "Also done by automations" (created rows
  as chips, filled fields), then Update another / View row / Back to ERP home.
  Phone: full screen, full-width buttons in a bottom bar.

## 7. Automations

- **Automations home / tab:** like Forms home. Columns: Automation (⚡ amber icon) · When ·
  Does (kind tag + short text) · Last run · On switch · ⋯. Phone: collapsible sections with switches.
- **Builder:** header with an **On** switch next to Save. Sections: Name (en/fa) · **When** (table
  fixed, Field, filled / changed / cleared or selected values) · **Do this** (three choice cards with examples: Create rows
  in another table / Fill in fields of this row / Change the linked rows) · target settings (Create in,
  Link back through, One row for each name in) · **Fill in** (one row per field: field ‹ source ▾
  value ▾, Keep up to date, ✕; sources: a field of this row, a fixed value, the person who saves,
  today's date, the name being created) · **Before it runs**. "Ask before creating" shows for
  **create rules only**; change-linked rules always ask; fill rules never ask. Right: the plain-language
  summary and Last runs. Change-linked rules skip finished rows unless **Also change finished rows** is on. The saved result names skipped rows.

## 8. Settings and table tools

- **ERP settings** (admin): tabs Currencies · Modules · Cities.
  Currencies table: name en + fa under it, ISO, symbol, decimals, Rials per unit with a tag for its source
  ("Market", "US Dollar −30 %"), rate updated (date, person or market), status, Edit. Currency editing opens a dialog: the source is
  a choice (by hand · market, US dollar only · percent of another currency, with the result shown while typing). ISO locks after first use.
  With a Market row, a line above the table shows the last reading and **Update now** (builders).
  Retire in the footer. Modules: order ↑↓, name en/fa, tables, status, Rename, Retire/Restore.
  Cities: province list with search at the start; the chosen province's cities with Hide/Show and
  "+ Add city"; the note that Old Sales shares the list.
- **Assigned work** (table menu, side panel): note on who counts as assigned; Finished when (field +
  values); up to 3 reminders (date field + days before); Number shown first; a preview of an
  "Assigned to me" row.
- **Add field** uses a searchable type list. **Primary column** is available for text, number, date and auto-number. The existing options editor remains in place.
- **Edit field:** type shown read-only with "Change type…"; names en/fa; for lists, options rows
  (grip, colour, en, fa, Retire) + Add option; default value.
- **Retired fields:** list with type, date and Restore.
- Smaller dialogs not drawn (change type, link / lookup / rollup / formula settings, name list editor,
  column menu, rename, new module/table names, sub-form rows) **reuse these patterns:** side panel for
  settings, centred confirm dialog for anything that can't be undone, choice buttons for short lists.

## 9. Rules that hold everywhere

- One primary (navy) button per screen; everything else outline or ghost.
- Desktop controls 36px; phone controls 44px; buttons that sit together are the same size.
- Phone: one column; the main action is a full-width button above filters; never a floating button.
- Text ≥ 4.5:1: muted text is `#6B7280` on white, never lighter (`#9CA3AF` fails).
- Every icon-only button has `aria-label`; tables use `<th scope>`; switches use `role="switch"`.
- Logical properties only; chevrons and arrows mirror in Farsi; Farsi inputs `dir="rtl"`.
- Numbers and money: `tabular-nums`, end-aligned.
- Dates: Jalali, `1405/09/27` in tables, "Fri 27 Azar" in headings; weeks start Saturday.
