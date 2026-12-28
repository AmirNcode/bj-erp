---
name: verify
description: Use when a change in bj needs to be proven working - before a commit, before a PR or handing work to the owner, or when asked to verify, test, check, try, open, screenshot or sign in to the app, check a migration, or run e2e / Playwright specs.
---

# Verify a change in bj

Prove the change in the running app, signed in, on throwaway data. Passing unit tests are not enough
for anything a person can see or click.

Use a dedicated linked worktree with locked dependencies, local Docker Desktop and the BJ DB,
auth and REST services running locally. Use a clean shell without inherited credentials or Docker
overrides. No env files except .env.example. Never copy credentials, backups or a private roster.
Do not sign in on :3501 or production. Never run the full browser folder or seed a shared database.
The test helper reads local service configuration, schema, migration metadata and public reference
lists. It creates a separate database in that local database container, temporary services and a
fresh signing key. Never dump or print configuration. Stop if isolation is uncertain.

## 1. Pick the checks

List what changed: `git diff --name-only origin/main` plus `git status --short`. Do every row that matches.

| Changed | Run |
|---|---|
| Docs or comments only | Review links. For agent rules also check kit doctor, handoffs and worker permissions. |
| Any code | `npx tsc --noEmit`, `npm run lint`, `npm run test:unit` (side by side) |
| Anything a user sees or does (`app/`, `components/`, `lib/`, `messages/`, a migration behind a screen) | Sandbox walkthrough (section 2) + the matching specs in `tests/e2e/` |
| ERP tables (`lib/erp`, `app/**/erp`) | also `node scripts/erp-e2e.mjs` (all ERP specs, own data) |
| `supabase/migrations/` | SQL tests on synthetic data (section 3) + the sandbox, which applies the new migrations itself |
| `deploy/`, `scripts/local-stack.sh` | `npm run test:deploy` |

Before merge also run `node scripts/audit-gate.mjs` and `npm run test:deploy`.

## 2. Sandbox: the app with a demo company

Start one sandbox at a time (free ports 3515–3518). Keep its terminal private.

```bash
node scripts/erp-e2e.mjs --demo --serve
```

Wait for READY from this run. Use only http://127.0.0.1:3515/login. A server already there is
not yours. Restart after edits because the helper builds once. Stop with the printed command after
confirming its PID. Check for Dropped with the same name as Created. Never force-kill or sweep
other sessions. If interrupted without a confirmed cleanup, record the run ID privately and
investigate before retrying. Never drop by prefix or reuse a database name.

| Sign in as | Password | Who |
|---|---|---|
| `2001`, `2002` | `Demo!2026` | employees of `1001`, 26 annual + 10 sick days |
| `1001` | `Demo!2026` | their direct and department manager (one signature fills both steps) |
| `1002` | `Demo!2026` | another department's manager: must not see or approve them |
| `hr-101` | `Demo!2026` | HR, and the last approval step |
| `4002` / `1004` | `Demo!2026` | finance / security |
| `admin` | `Admin!2026` | admin |

Walk the changed flow like its users do:

1. Do it as each role that takes part, to the end. A leave request is: `2001` files and signs at
   `/request?form=1&all=1` → `1001` approves at `/manage/approvals` → `hr-101` approves → `2001` sees it
   approved and the balance reduced.
2. Try it once as a role that must be refused.
3. Look at the changed screens in Farsi (right to left) and English, on desktop and at 375 px wide.
   After login set cookie `bj-locale` to `fa` or `en`; the URL prefix alone does not switch Farsi on.
4. Check the browser console and the sandbox log for errors.

Run the reviewed approval spec against your own running sandbox, one worker. `e2e cleanup skipped` at the end is expected.

```bash
E2E_BASE_URL=http://127.0.0.1:3515 NEXT_PUBLIC_SUPABASE_ANON_KEY= \
  E2E_MANAGER_CODE=1001 E2E_MANAGER_PASSWORD='Demo!2026' \
  npx playwright test tests/e2e/approval.spec.ts --workers=1 --trace off
```

To run specs without keeping a sandbox open: `node scripts/erp-e2e.mjs --demo tests/e2e/approval.spec.ts`.
Pick the specs that match the change, not the whole folder: some old specs hang for minutes each.
`erp-*` specs run only through `node scripts/erp-e2e.mjs` without options. `view-as.spec` cannot run here
(it reads another local database): walk that flow by hand.

**A spec fails:** run it once more on a fresh sandbox, read `test-results/*/error-context.md`,
and decide which it is: your change broke it, or the spec was already out of date (`docs/TASKS.md` ›
"Browser specs out of date" lists the known ones). Fix the first kind. Report the
second kind by name.

## 3. Migrations

Use only disposable synthetic fixtures. Check the schema and target identity before every SQL run.
The helper applies pending migrations to its new database. A browser pass alone cannot prove SQL
policies. Review the relevant tests/sql files for side effects. If a verified empty or synthetic
target is unavailable, report the SQL checks blocked. Never run local-stack.sh clone for verification.
It copies employee data and drops a database of the same name before creating it. Never default to
postgres. Keep applied migrations frozen and compare failures with a synthetic baseline.

## 4. Finish

Stop your sandbox and confirm cleanup. Keep artifacts private. Report **Verified / Checks run /
Where / Broken or odd / Not checked** with actual results by role. Include any blocked commands
and reasons. Ask for needed local access. Never count a skipped step as a pass.
