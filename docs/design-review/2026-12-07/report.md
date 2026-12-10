# Design review — ERP Links UI (FR-102 b) — 2026-12-07
Mode: code-only (signed-in browser pass not available to the agent; owner is testing `:3502` by hand)
Stack: Next.js 16 App Router · Tailwind v4 · Radix · Blueprint (`docs/DESIGN.md`) · Views reviewed: 5 · Not reviewed: see below

## Project rules applied
- `docs/DESIGN.md` (Blueprint): square + flat, no shadows, tags `rounded-sm bg-secondary`, 44px phone targets, light only (dark mode skipped), logical RTL utilities, `FIELD_W` widths.
- ERP grid exception: headers at start side, numbers `text-end tabular-nums`.

## What's working (preserve)
- Tokens only: no `shadow-*`, no `rounded-[Npx]`, no `dark:`; tags follow the Blueprint tag recipe.
- Phone sizing done everywhere (`max-md:h-11`, `max-md:size-11`, `max-md:min-h-11`).
- Picker is a proper ARIA combobox (activedescendant, listbox, `aria-selected`), selected = check icon + bold (not colour alone).
- RTL handled: Back arrow flips (`ArrowRight` in fa), only `ms-/pe-/start-` utilities.
- Delete warning names row, table and field, and says what happens (history note).

## Findings
| ID | P | Rule | Evidence | Fix | Effort | Tier |
|---|---|---|---|---|---|---|
| W1 | P1 | Spec L2 ("Allow several rows" off by default) | `build/FieldDialog.tsx:117` `useState(field?.config.multiple ?? true)` | `?? false` (reverse side stays `multiple: true`, set by the server) | S | Sonnet |
| W2 | P1 | principles #3 (error next to the field) | Lookup: `build/LookupConfig.tsx:83` (`ThroughSelect` gets no `error`); Rollup: `build/RollupConfig.tsx:36,48-52` (error only on "Of", hidden when no link / no function); `build/FieldDialog.tsx:273` excludes these types from the generic error. Save with "Through" or "Summary" empty → nothing visible happens | Pass `error` to `ThroughSelect` when no link chosen, to the Summary select when no `fn`, else to `TargetSelect`; wire `aria-describedby` on each | S | Sonnet |
| W3 | P2 | principles #5 (loading state) | `grid/editors/LinkPicker.tsx:179` list is blank while the first page / a search loads; "Load more" uses `disabled` not `pending` (`:211`) | Show a muted "Loading…" row (`role="status"`) when `loading && options.length === 0`; `pending={loading}` on Load more | S | Sonnet |
| W4 | P2 | principles #6 / phones | `grid/CellView.tsx` link chip `<button>`: no `cursor-pointer`, no hover state; looks identical to static option tags and the non-clickable "+N" chip. On a hovered row the chip tint sits on the row's secondary tint, so it nearly vanishes | Chip: `cursor-pointer hover:bg-primary/10 hover:text-primary`; "+N": make it a button that opens the row panel (where the full list is) | S | Sonnet |
| W5 | P2 | phones | `row/LinkList.tsx:101` reorder is HTML5 drag (no touch) + Alt+↑/↓; `:142` shows the keyboard hint on phones too. Phone users cannot reorder and see an unusable hint | Hide hint on touch (`[@media(pointer:coarse)]:hidden`); add Move up / Move down to each chip on touch, or note phone reorder as a TASKS follow-up | M | Opus-inline |
| W6 | P2 | principles #7 (destructive confirmed knowingly) | `grid/DeleteRowsDialog.tsx:79,114` when the link check fails the dialog shows a load error but keeps the plain "Delete" button and generic title, so the user deletes without knowing about links | On `loadFailed`: Retry button + body "Couldn't check links; deleting also removes any links to these rows"; keep destructive label "Delete anyway" | S | Sonnet |
| W7 | P2 | phones (known) | `LinkPicker.tsx:157` popover `max-md:min-w-[min(92vw,24rem)]`, list `max-h-[55dvh]`; phone keyboard covers part of it | Already in TASKS (full-screen picker on phones); keep there | M | Opus-agent |
| W8 | P3 | a11y | `DeleteRowsDialog.tsx:76` no `DialogDescription` when links are listed → Radix "Missing Description" warning, screen readers get no summary | Render the first line as `DialogDescription`, or pass `aria-describedby` to the list | S | Sonnet |
| W9 | P3 | a11y | `build/LinkConfig.tsx:25-27` in edit mode `<label htmlFor>` points at a `<p>` | Use a `<span>` + `aria-labelledby` when `edit` | S | Sonnet |
| W10 | P3 | craft / grid rhythm | `CellView.tsx:127-131` a money rollup can stack 3 lines (value, in Rials, "rate missing") in a one-line grid row | Keep value + Rial line (same as money cells, `:160`); show "rate missing" as an icon with `aria-label` + `title` | S | Sonnet |
| W11 | P3 | contrast | Lookup / rollup cells all `text-muted-foreground` (#6B7280: 4.8:1 on white, about 4.5:1 on the row-hover tint) | Borderline AA; acceptable as the "computed" cue. Revisit if the owner finds it faint | — | — |

## Slop count
0 — no decorative tells in these screens.

## Plan (not started — waiting for owner)
- Batch A (Sonnet, one owner per file): W1 + W2 + W9 (`build/FieldDialog.tsx`, `LookupConfig.tsx`, `RollupConfig.tsx`, `LinkConfig.tsx`) · W3 (`LinkPicker.tsx`) · W4 + W10 (`CellView.tsx`) · W6 + W8 (`DeleteRowsDialog.tsx`, + copy in `messages/*.json` written by the lead first)
- Opus-inline: W5 (`row/LinkList.tsx`)
- Left in TASKS: W7

## Screenshots
None — code-only.

## Not reviewed
Signed-in screens in fa / en / phone; FilterMenu / SortMenu link entries; PhoneList link rows; RowHistory link refs; RetiredFields.

## Results
- W1: skipped — owner keeps "Allow several rows" on by default (2026-12-07); spec L2 updated.
- W2: fixed 2026-12-07 — the error shows under the first empty select (Through, Summary, or Show / Of), with `aria-describedby`.
- W3–W11: on hold until the UI is near final (owner, 2026-12-07).
