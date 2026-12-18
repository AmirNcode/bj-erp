# ERP UI redesign — build handoff (2026-12-17)

The ERP UI designs were locked on 17 Dec 2026. This file tells a build agent what to read, what to build and in which order.

## Package

| Item | Where |
|---|---|
| Screen patterns (source of truth for ERP UI) | `docs/ERP-UI.md` |
| App-wide design rules (Blueprint) | `docs/DESIGN.md` |
| Design canvas, all frames (desktop, phone, Farsi) | https://claude.ai/artifact/XjmxkXwThbUwNGRTGP15v3 |
| Design system "BJ ERP" (tokens, erp-ui section) | https://claude.ai/artifact/6G3fWg1hYhgBFeK8oKheYL |
| CEO walkthrough PDF (screenshots + notes) | `docs/handoff/erp-ui-demo.pdf` |
| Original mockup | `erp-module/design/erp-ui.pdf` (local only, git-ignored; superseded by the canvas) |
| Data model and existing ERP code | `lib/erp/types.ts`, `app/[locale]/(app)/erp/` on `feat/erp-automations` |

Rules for the agent:
- When the canvas and `docs/ERP-UI.md` disagree, `docs/ERP-UI.md` wins. Flag the conflict.
- Reuse existing components (`FormBuilder`, `FormFill`, `AutomationDialog`, `TableWorkDialog`, `ErpSettingsTabs`). Restyle; do not rewrite logic.
- Every string goes through next-intl (fa and en). Logical CSS properties only. Jalali dates.
- Access stays by role (`AccessRow`). Do not add per-user access.
- Check each screen at 1280px desktop and 390px phone, in fa and en.

## Build phases

Each phase is one PR into `feat/erp-automations`. Do not start the next phase until the previous one is merged.

1. **ERP home**: staff (tiles/list, Assigned to me, Forms section), admin (Tables/Forms/Automations sections with New buttons, Settings), phone (Records/Forms switch for staff, collapsible sections).
2. **Table page shell and grid**: icon rail, top tabs (Data/Forms/Automations/Access by role), table tabs, toolbar, grid with Row, expand and record columns, Add record (blank row), New record side panel, record panel, footer totals, view-only rules.
3. **Views**: views panel (shared + personal, Create view buttons at the bottom), Group view, month Calendar view, Hidden fields, Arrange columns, phone list/cards, views sheet, calendar as a list grouped by date, phone section dropdown.
4. **Forms**: fill (create, update pick + fields, saved), forms home grouped by table (also the Forms tab), builder polish, phone frames.
5. **Automations**: home grouped by table (also the Automations tab), builder, confirmation dialog on save, phone frames.
6. **Access and settings**: Access tab, settings (currencies, modules, cities), assigned work, add/edit field, retired fields, record history.
7. **Cleanup**: remove the old ERP links (including the old sales link) after launch sign-off.

## New backend work the designs need

- Saved views: shared (admin) and personal (any user with access), with filter, sort, group, hidden fields and column order.
- Group view and month Calendar view queries.
- Arrange columns: saved column order per view.
- Remember open/closed phone sections and tiles/list choice per user.
- "Last run" time per automation.
- Counts on the home (records, forms, automations per table).
- Check that the old Sales pages keep using the shared cities list.

## Prompts

### Kickoff prompt (paste once per phase)

```
You are building phase <N> of the ERP UI redesign in the BJ repo.
Branch from feat/erp-automations as feat/erp-ui-phase-<N>.
Read first: CLAUDE.md, docs/DESIGN.md, docs/ERP-UI.md, docs/handoff/2026-12-17-erp-ui-redesign-handoff.md.
Open the design canvas link in the handoff and look at the frames for this phase.
Scope: <copy the phase bullet from the handoff>.
Rules: reuse existing ERP components and lib/erp/types.ts; restyle, do not rewrite logic.
All strings through next-intl in fa and en. Logical CSS only. Jalali dates.
If a design detail is unclear or conflicts with the code, stop and ask me. Do not guess.
Before coding, list the files you will change and any backend changes needed. Wait for my OK.
```

### Review prompt (after the agent says a phase is done)

```
Check phase <N> against docs/ERP-UI.md and the canvas frames.
For each frame in this phase: take a screenshot at 1280px and 390px, in en and fa,
and list every difference from the design. Then run lint, typecheck and tests.
Report differences as a checklist. Do not fix anything yet.
```

### Fix prompt

```
Fix the items I ticked in the checklist. Keep changes small. Re-run the screenshots and tests, and show me the before/after.
```

## Done means

- Every frame of the phase matches at 1280px and 390px, in en and fa.
- Staff with View access see no add or edit controls.
- Lint, typecheck and tests pass.
- `docs/CHANGELOG.md` and `docs/TASKS.md` are updated.
