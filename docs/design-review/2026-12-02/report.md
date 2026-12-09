# Design review — bj ERP tables engine (FR-102 core) — 2026-12-02
Mode: screenshots + code · Stack: Next.js 16 App Router, Tailwind 4, Radix (`radix-ui`), shadcn-style `components/ui`, Blueprint (`docs/DESIGN.md`) · Stack under review: `:3502` (branch `feat/tables-engine`), signed in as admin (local magic-link session), seeded Sales module.
Routes reviewed: 7 views × fa/en × 390/1440 — `/erp`, `/erp/settings` (Currencies, Modules), `/erp/t/[id]` (grid, filter popover open, row panel open, Add field dialog). Not reviewed: see end.

## Project rules applied
- `docs/DESIGN.md` wins: light only (no dark captures), `data-table` header band + row hover, tabs from `lib/ui/tabs.ts`, no `shadow-*`, phone main action = full-width button above the filters (no floating button), destructive = `outline` + `text-destructive`.
- Persian is the only calendar: dates show Jalali in both locales (correct in every capture).

## What's working (preserve)
- RTL is right everywhere: row panel opens on the end side, dialog primary action at the end (bottom-left in fa), sticky primary column, tags with colour dots + text (not colour alone).
- Grid reads clean: header band, hairline rows, money right-aligned with the Rial value under it, list tags, Jalali dates with Persian digits in fa.
- Labels above every field in dialogs and the row panel; the auto-number field explains itself ("assigned automatically").
- Phones: full-width "Add row" + "Filter and sort" above a stacked list; no horizontal overflow on home, currencies or grid.
- Empty/locked states carry reasons (auto-number disabled in the type list with the reason under it).

## Findings
| ID | P | Rule | Evidence | Fix | Effort | Tier |
|---|---|---|---|---|---|---|
| W1 | P1 | layout break (overflow 64–69 px at 390) | `settings-modules-{fa,en}-mobile.png` (Move / Rename / Retire cut off); `erp/_components/ModulesEditor.tsx` table has 3+ columns on phones | Below `md`: render modules as a stacked list (`md:hidden` `ul`, `hidden md:block` table), each item: name + status tag on one line, then a row of `h-11` buttons (Move up / Move down / Rename / Retire), as Currencies already does | M | Sonnet |
| W2 | P2 | principles #1 (primary action in one spot) | `grid-*-desktop.png`: "Add row" floats mid-header, "Table actions" at the far end; `useTableExtensions.tsx` passes both in `headerActions`, `PageHeader` spreads them | Wrap them: `<div className="flex items-center gap-2">{build.tableMenu}{edit.addRowButton}</div>` so the primary action sits at the end with the secondary one beside it (same as ERP home: Settings + New module) | S | Opus-inline |
| W3 | P2 | principles #6 / clarity | `grid-*-desktop.png`: each header's `…` field menu sits at the far end of its cell, visually next to the following column's name | In `grid/Grid.tsx` header cell, put `ext.headerMenu(field)` right after the name (`inline-flex items-center gap-1`), not at the cell end | S | Sonnet |
| W4 | P2 | principles #9 (don't disable without a reason) | `build/OptionsEditor.tsx:90,93` Move up/down `disabled` at the ends; `ModulesEditor.tsx:96,101` disabled while moving | Hide the impossible Move button (as ColumnMenu and the plan do); keep `pending` instead of `disabled` while a move saves | S | Sonnet |
| W5 | P3 | craft (consistency) | `home-*-desktop.png`: the Access column sits at a different x in every module's table | `ErpHome.tsx`: `table-fixed` with Access `th`/`td` `w-40`, so columns line up across modules | S | Sonnet |
| W6 | P3 | clarity | `home-*-desktop.png`: retired E2E modules listed between active ones, full size | Sort retired modules last and collapse them under one "Retired (n)" disclosure (builders only) | M | Sonnet |
| W7 | P3 | clarity | `grid-*-desktop.png`: No. column shows `auto_no`, and the Record no. auto-number field shows the same number again | When the table has an auto-number field, the No. column shows only the checkbox + open button (no number) — the field column already shows it | S | Sonnet |
| W8 | P3 | craft (icon meaning) | `grid-*-desktop.png`: open-row button is a bare chevron (`>` / `<` in RTL), reads as "expand" / "back"; its x shifts with the row number width | Use `Maximize2` (lucide) 16 px, and give the No. cell a fixed width (`w-20`) so the button never moves | S | Sonnet |
| W9 | P3 | principles #8 (empty states teach) | `grid-filter-en-desktop.png`: empty Filter popover shows only "Add condition" in a wide box | One muted line above the button: `erp.grid.filterEmpty` "No conditions yet. Add one to narrow the rows." / «هنوز شرطی نیست. برای محدود کردن ردیف‌ها یکی اضافه کنید.» (new key, both files) | S | Sonnet |
| W10 | P3 | craft (weight) | `row-panel-fa-desktop.png`: a full outline "Clear" button under every date field | `grid/editors/DateEditor.tsx`: replace with a `ghost` icon button (`X`, `aria-label` = `erp.edit.clear`) at the end of the input row | S | Sonnet |
| W11 | P3 | craft (number display) | `row-panel-fa-desktop.png`: deal rate input shows `1006577` (Latin, ungrouped) in fa | `CurrencyEditor` / `MoneyEditor` / `NumberEditor`: show the formatted value (`formatNumber`, locale digits, grouped) while not focused; raw value on focus | M | Sonnet |
| W12 | P3 | a11y (keyboard cost) | `grid/Grid.tsx:164` each column resize handle is its own Tab stop | `tabIndex={-1}` on the handle; resizing by keyboard moves to the column menu ("Column width" + / − items) — or keep as is and accept the Tab cost | S | Opus-inline (decide) |

## Slop count per page
None found: no eyebrows, arrows-on-buttons, dot separators, cards around tables, coloured left borders or sparkle icons.

## Plan
- Batch A (Sonnet) — W1, W4 (ModulesEditor part), W5, W6 — files: `ModulesEditor.tsx`, `ErpHome.tsx`
- Batch B (Sonnet) — W3, W7, W8, W12 (if approved) — files: `grid/Grid.tsx`
- Batch C (Sonnet) — W4 (OptionsEditor part) — `build/OptionsEditor.tsx`; W9 — `grid/FilterMenu.tsx` + messages (lead writes the key); W10, W11 — `grid/editors/*`
- Lead inline — W2 (`useTableExtensions.tsx`), message keys for W9.
- Then: tsc, lint, unit, rebuild `:3502`, recapture `screenshots/after/`.

## Screenshots
Folder `docs/design-review/2026-12-02/screenshots/before/`, `<view>-<fa|en>-<mobile|desktop>.png`:
| View | Mobile | Desktop |
|---|---|---|
| home | ✓ fa, en | ✓ fa, en |
| settings-currencies | ✓ | ✓ |
| settings-modules | ✓ (W1) | ✓ |
| grid | ✓ | ✓ |
| grid-filter (popover open) | ✓ | ✓ |
| row-panel | ✓ | ✓ |

The `row-panel-*` shots were removed in review (2026-12-09): they showed a real employee's name in the In charge field.
| add-field (dialog) | — | ✓ |
No dark mode (light only, DESIGN.md).

## Not reviewed
Change type dialog, Access dialog, Retired fields, Currency dialog, Name dialog, delete confirms, conflict note in a cell, View as, Sort / Hide popovers, phone "Filter and sort" sheet open, keyboard pass beyond what Task 7 checked, a non-builder's home.

## Results
Implemented 2026-12-02 on `feat/tables-engine`; after-shots in `screenshots/after/` (same names, fa/en × 390/1440; fa forced with the `bj-locale=fa` cookie, the admin's stored language is en). Checks: tsc, lint, unit 1854 pass, `npm run build`, e2e `erp-core.spec.ts` PASS on rebuilt `:3502`.

| ID | Result | Where / note |
|---|---|---|
| W1 | Fixed | `ModulesEditor.tsx`: table `hidden md:block`; phones get a `md:hidden` list (name + status tag, then a wrapping row of `h-11` Move up / Move down / Rename / Retire or Restore). `settings-modules-*-mobile.png`: no overflow. |
| W2 | Fixed | `useTableExtensions.tsx`: Table actions + Add row in one group at the header end (`grid-*-desktop.png`). |
| W3 | Fixed | `ColumnMenu.tsx` trigger lost `ms-auto`; `…` sits right after the field name (Primary tag between). |
| W4 | Fixed | ModulesEditor and OptionsEditor hide the impossible Move button; the pressed module Move button shows `pending`, siblings stay disabled while it saves. |
| W5 | Fixed | `ErpHome.tsx`: `table-fixed`, Access `w-40`; columns line up across modules (`home-*-desktop.png`). |
| W6 | Fixed | Retired modules last, inside one closed `<details>` "Retired (n)" / «بایگانی‌شده (n)» for builders (count in locale digits); non-builders still never see them. |
| W7 | Fixed | With an active auto-number field the No. cell shows only checkbox + open button; otherwise the running row number in a fixed `w-10` slot. No. column width shrinks accordingly. |
| W8 | Fixed | Open-row icon `Maximize2` 16 px, no RTL flip; fixed number slot so its x never moves. |
| W9 | Fixed | `FilterMenu.tsx`: muted `erp.grid.filterEmpty` line above Add condition (`grid-filter-*-desktop.png`). |
| W10 | Fixed | `DateEditor.tsx`: ghost `X` icon button (`aria-label` = Clear, 44 px on phones) at the end of the date row (`row-panel-*-desktop.png`). |
| W11 | Fixed, with a note | New `grid/editors/useBlurFormat.ts`: Number / Money / deal-rate inputs show grouped locale digits at rest, raw text on focus; the draft is never changed. Note: fraction digits follow what was typed (max 4), not the field's decimals (editors don't get `decimals`; in TASKS). Values over 15 digits stay raw. |
| W12 | Fixed (owner chose option 1) | Resize handles `tabIndex={-1}`, arrow-key handler removed; column menu gets a "Column width" group with Wider / Narrower (±20 px, menu stays open, hidden at min / max). Non-builders, who have no column menu, get a small `…` menu with only those items. |

