# Historical local operations notes

These are older operator notes retained for reference only. Do not follow them for agent verification,
even when earlier sessions suggest reusing a local server. Never copy environment files, credentials
or real data into agent worktrees. The clone operation below can delete an existing database.
For an explicitly authorized operation consult the current runbook and verify the target separately.
See [current testing instructions](../.agents/skills/verify/SKILL.md).

## How to run

```bash
npm install
cp .env.example .env.local     # fill NEXT_PUBLIC_SUPABASE_URL + ANON_KEY (public keys only)
npm run dev                    # http://localhost:3000 → boots fa-RTL at /login
```

Other commands: `npm run build` · `npm run lint` · `npm run test:unit` (Vitest) ·
`npm run test:deploy` (all `tests/deploy/*.test.sh`; needs Docker) · `npm run test:e2e` (Playwright — needs reachable
Supabase + dev server; run serial `--workers=1`; `E2E_BASE_URL` targets an external server) ·
`npm run cleanup:e2e` (delete e2e throwaway users; teardown runs it too) · `npm run seed` (demo org) ·
`npm run schema:dump` (regenerate `supabase/schema.sql` from the local DB).
Deploying: Liara → `docs/DEPLOY-LIARA.md`; local Docker → `docs/DEPLOY-ASSISTANT.md`.
**Running the app locally = the newest live backup** (`~/Backups/bj-erp`), not demo data, unless the
owner asks for demo data. Procedure: `docs/DEPLOY-ASSISTANT.md` › "Running the app locally".
Demo-seed login (local/demo DB only): `admin` / `Admin!2026`; others `Demo!2026` (hr: `hr-101`,
finance: `4002`). `hr-101` needs `SUPABASE_SERVICE_ROLE_KEY` (local: `SERVICE_ROLE_KEY` in `deploy/.env`) when seeding. Liara admin password:
`.bj-deploy/liara/admin-password`.

## Prior local setups

- **Local `postgres` DB lags `main`** (since 2026-11-02 it lacks `20261102140000`+): a dry-run clone must apply those first, or `schema:dump`-from-clone loses them.
- **Local stack:** run `./deploy/bj-deploy` from the main checkout (`deploy/.env` and
  `.bj-deploy/local` are untracked, absent in worktrees). LAN URL = `APP_ORIGIN` in `deploy/.env`;
  if the Mac IP changes, edit it and recreate all containers. After migrations, restart `bj-erp-rest-1`.
- **`.env.test-accounts` passwords don't work on a live-data restore** (`:3501`): the restore carries the real passwords, so agents can't sign in there; ask the owner to test.
- **Separate DB for a long-lived branch** (keeps the shared local DB on main's schema): `pg_dump -Fc` db `postgres` and `pg_restore` into a new database in `bj-erp-db-1` (only pg_cron/graphql objects fail; pg_cron exists only in `postgres`), run a second GoTrue + PostgREST + gateway on it (network `bj-erp_default`, `…@db:5432/<db>`), and dump `schema.sql` with `pg_dump -d <db>` — `npm run schema:dump` is hard-wired to `postgres`.
- **Local SQL as superuser:** `postgres` is not one in the db image; use `supabase_admin` with `PGPASSWORD` from `deploy/.env` (see `tests/sql/*` header).
- **Dev server against the isolated demo stack:** `bj-dev-isolated` in `.claude/launch.json` (:3100); sign in at `http://localhost:3501` first (the gateway's CORS rejects :3100, the cookie is shared).
- **Restoring a live dump locally:** create role `supabase_functions_admin` (NOLOGIN) on the fresh cluster first, and switch SMS off (`private.sms_settings` mode `off`, key NULL) + `cron.job` inactive BEFORE the app starts — the dump has live SMS and a real key.
- **Local `postgres` has anon/ACL drift:** a raw `pg_dump` adds anon grants and 15 `tests/sql` files fail on any clone. Update `schema.sql` by diffing schema dumps of the clone before/after the migration and patching only those hunks.
- **Eleven `tests/sql` files fail on a live-data DB before any migration** (fr55 and ten others, listed in TASKS): to judge a migration, run the same files on a restore of the same dump without it and compare.
- **Release dry-run on real data:** restore the newest `~/Backups/bj-erp/daily-*.dump` into a scratch DB in `bj-approvals-finance-db-1` (`pg_restore -U supabase_admin --no-owner`; only cron/graphql errors are expected), then `bj_apply_migrations` from `deploy/lib/migrations.sh` with `pgexec` pointed at it.
- **Drive `:3501` with `scripts/local-stack.sh`** (works from any worktree): `status` · `use <worktree|main>` · `deploy <label>` (pre-dump, keeps 5 → ledger migrations + View as hook → rest restart → app rebuild → health, prunes build cache at ≥ 80 % disk) · `clone|drop <name>` + `sqltest x_<name> <files>` for dry runs · `psql [db]`. Full output goes to `.bj-deploy/approvals-finance/logs/`. `use` warns when the DB holds migrations the worktree lacks (going back needs a pre-dump restored). Never `D="docker exec …"; $D` — zsh does not word-split it.
- **Worktree build needs `.env.local`** (untracked): `cp ../bj/.env.local .env.local`, or `npm run build` fails on `NEXT_PUBLIC_SUPABASE_URL`.
- **Agent browser checks on `:3501` without typing a password on the LAN host:** get a session from `http://127.0.0.1:3501/auth/v1/token?grant_type=password` (anon key) and set cookie `bj-auth=base64-<base64url(session JSON)>` on `http://localhost:3501`; server pages and actions work.
