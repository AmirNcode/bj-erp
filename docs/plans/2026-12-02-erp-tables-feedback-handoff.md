/start Take the owner's testing feedback on the ERP tables engine (FR-102 core) after the design-review fixes W1–W12. This message is your OK to fix, commit on the branch and rebuild :3502 for each feedback round, without stopping after orientation.

## Where things are
- Branch `feat/tables-engine`, worktree `/Users/amir/Workspace/bj-tables`. Work ONLY there; the main checkout `/Users/amir/Workspace/bj` stays on `main`.
- HEAD: `f90fbb9` (W1–W12 fixes) plus one docs commit adding this file. Local commits only: nothing pushed, no PR, nothing on Liara.
- Test stack: **:3502** at `http://192.168.2.85:3502` (LAN `APP_ORIGIN`). Db `erp` in container `bj-approvals-finance-db-1` (a copy of the live roster, so the owner signs in with the real admin account and password). Agents get an admin session without a password: GoTrue magic link with the stack's service-role key → cookies `bj-auth.0/.1` (see `tests/e2e/erp-core.spec.ts` › `adminSession` / `signInAsAdmin`). To see Farsi as that admin, set cookie `bj-locale=fa` (the admin's stored language is English).
- Rebuild: `/Users/amir/Workspace/bj/.bj-deploy/erp-tables/stack.sh build` (logs in `.bj-deploy/erp-tables/logs/`); migrations: `stack.sh migrate <label>`. Runbook: `docs/DEPLOY-ASSISTANT.md` › "Branch stack for the ERP engine (:3502)".
- Docker VM is 2 GB / 15 GB disk: run ONE build at a time, stop the app container first (`docker stop bj-erp-tables-eapp-1`), and run `docker builder prune -f` when `docker run --rm alpine:3 df -h /` shows > 80 %. A full disk makes GoTrue fail sign-in with 500 "could not extend file".
- The :3501 stack (`bj-approvals-finance-app/-gateway/-rest/-auth-1`) is stopped on the owner's OK so :3502 has the memory; its db container must stay up (it holds `erp`). Never deploy the ERP migrations to :3501 or use `scripts/local-stack.sh` for this branch.
- e2e: `E2E_BASE_URL=http://192.168.2.85:3502 NEXT_PUBLIC_SUPABASE_ANON_KEY= npx playwright test tests/e2e/erp-core.spec.ts --workers=1` (the "e2e cleanup skipped" line is expected).

## Read first
- Spec: `docs/specs/2026-12-01-erp-tables-core-design.md`
- Plan: `docs/plans/2026-12-01-erp-tables-core.md`
- Design review (findings + Results + before/after screenshots): `docs/design-review/2026-12-02/report.md`
- Journal: top two entries of `docs/AGENT-LOG.md`; open work: `docs/TASKS.md` › FR-102.

## What W1–W12 changed (one line each)
- W1: Settings › Modules on phones is a stacked list (name + status, then 44 px Move / Rename / Retire buttons); no sideways overflow.
- W2: Table page header: Table actions and Add row sit together at the end.
- W3: Each column's `…` menu sits right after the field name.
- W4: Move up / down buttons hidden where impossible (modules, list options); the pressed module Move shows a spinner.
- W5: ERP home: the Access column lines up across modules.
- W6: ERP home: retired modules last, collapsed under "Retired (n)" (builders only).
- W7: No. column shows no number when the table has an auto-number field.
- W8: Open-row button is a Maximize icon that no longer shifts with the row number.
- W9: Empty Filter popover explains itself ("No conditions yet…").
- W10: Date fields clear with a small X at the end of the field instead of a full Clear button.
- W11: Number, money and deal-rate inputs show grouped digits (Persian in fa) when not focused, raw text while typing.
- W12: Column resize handles are out of the Tab order; the column menu has Column width › Wider / Narrower (non-builders get a width-only `…` menu).

## Open items (TASKS › FR-102)
- (a) Core: owner tests on :3502, then push / PR only when the owner says.
- Next sub-projects: (b) Links / lookups / rollups → (g) Forms → (c) Formulas → (d) Views → (e) Attachments + comments → (h) Sales on the engine.
- Later: in-app notifications + basic automations (no SMS).
- e2e does not cover builder UI, `/erp/settings` editors, phone layout, View as.
- Security low: bind `erp_ops` replay to function + target and purge `erp_ops.result` before go-live.
- Views not yet design-reviewed: Change type / Access / Currency / Name dialogs, Retired fields, delete confirms, conflict note, View as, Sort / Hide popovers, phone "Filter and sort" sheet, a non-builder's home.
- W11 note: at-rest number formatting uses the typed fraction digits (max 4), not the field's decimals.

## Rules
- No push, PR or merge until the owner says so. Nothing on Liara or bjeng.app. :3502 only.
- Follow CLAUDE.md (Blueprint `docs/DESIGN.md`, fa + en strings, migrations only in `supabase/migrations/`, frozen once applied). Stop and ask before a migration or permission change.
- Add an `docs/AGENT-LOG.md` entry every session, including what you ran against :3502 / the Docker VM.

Wait for my feedback list. For each item: find the cause, fix, verify (tsc/lint/unit + the affected e2e), rebuild :3502, then report per item what changed and what to re-test. Run /wrap-up with the same overrides when I say I'm done.
