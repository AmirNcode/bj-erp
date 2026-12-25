---
name: verify
description: Use when a change in bj needs to be proven working - before a commit, before a PR or handing work to the owner, or when asked to verify, test, check, try, open, screenshot or sign in to the app, check a migration, or run e2e / Playwright specs.
---

# Verify a change in bj

Prove the change in the running app, signed in, on throwaway data. Passing unit tests are not enough
for anything a person can see or click.

**`:3501` holds a copy of real employee data.** Verifying never changes it: no `local-stack.sh use`,
`build`, `migrate` or `deploy`, no e2e against it, no sign-in. Putting a branch there is a separate step
the owner asks for. Never verify on `bjeng.app`.

## 1. Pick the checks

List what changed: `git diff --name-only origin/main` plus `git status --short`. Do every row that matches.

| Changed | Run |
|---|---|
| Docs or comments only | Nothing. Say so in the report. |
| Any code | `npx tsc --noEmit`, `npm run lint`, `npm run test:unit` (side by side) |
| Anything a user sees or does (`app/`, `components/`, `lib/`, `messages/`, a migration behind a screen) | Sandbox walkthrough (section 2) + the matching specs in `tests/e2e/` |
| ERP tables (`lib/erp`, `app/**/erp`) | also `node scripts/erp-e2e.mjs` (all ERP specs, own data) |
| `supabase/migrations/` | SQL tests on a clone (section 3) + the sandbox, which applies the new migrations itself |
| `deploy/`, `scripts/local-stack.sh` | `npm run test:deploy` |

A new worktree first needs `cp ../bj/.env.local .env.local` and `npm ci`.

## 2. Sandbox: the app with a demo company

Start it in the background and wait for the `READY` line (about a minute: it builds the app first):

```bash
node scripts/erp-e2e.mjs --demo --serve > "${TMPDIR:-/tmp}/bj-sandbox.log" 2>&1
```

Open `http://127.0.0.1:3515/login`. It is a production build, so restart it after a code change. Stop it
with the `kill` command it prints; that also drops its database. One sandbox at a time (ports 3515-3518).
Never use `kill -9`: it leaves things behind. If that happened, find them with `docker ps -a --filter name=x_erp_e2e_`
and `scripts/local-stack.sh status` (clones), then `docker rm -f <container>` and
`scripts/local-stack.sh drop erp_e2e_<id>`. Remove only what your own run created.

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
   Set cookie `bj-locale` to `fa` or `en`; the URL prefix alone does not switch Farsi on.
4. Check the browser console and the sandbox log for errors.

Run specs against the running sandbox, one worker. `e2e cleanup skipped` at the end is expected.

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

## 3. Migrations: SQL tests on a clone

A clone is a full copy of the real employee data: never put its rows in a report, commit or PR. Always type the
`x_` name: `psql` without a database name runs on the real `:3501` database.

```bash
scripts/local-stack.sh clone myfix
scripts/local-stack.sh psql x_myfix < supabase/migrations/<new file>.sql
scripts/local-stack.sh sqltest x_myfix tests/sql/<touched area>.sql
scripts/local-stack.sh drop myfix
```

Some SQL tests fail on real data without your change. Before blaming the migration, run the same file on
a clone that does not have it. Always drop the clones.

## 4. If your tool blocks a step

Some agents run in a sandbox that blocks Docker, local ports or starting a browser (Chromium then dies with
`Permission denied (1100)`). Ask for permission if you can.
If you cannot, list the step under "Not checked" with the exact command, so the lead agent or the owner
can run it. A step that did not run is never reported as passed.

## 5. Finish

Stop the sandbox, drop clones, delete temporary specs and screenshots. Then report in this form:

```
Verified: <what works now, in the owner's words, per role>
Checks: <command → result, one line each>
Where: sandbox with demo data | clone | code only
Broken or odd: <failures, including specs that were already out of date>
Not checked: <each gap and why, or "nothing">
```
