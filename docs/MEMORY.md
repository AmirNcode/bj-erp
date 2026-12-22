# MEMORY — institutional lessons & themes

Distilled memory for agents starting a session on this repo: the themes, corrections, and
conventions that are NOT obvious from the code. Read alongside `CLAUDE.md` (read order there).
Not a changelog — that's `docs/CHANGELOG.md`. Not a session journal either — that's
`docs/AGENT-LOG.md`, which every agent must append to before finishing. This file takes only
the lessons that will still matter in six months.

## Core themes

- **Built for real company use — security first.** RLS is the enforcement layer; UI only
  hides. Every access rule must exist as a Postgres policy (or guarded SECURITY DEFINER fn),
  and privacy claims get verified empirically against the live DB (role-simulation), not by
  reading code.
- **No `service_role` secret anywhere.** User creation, password change, role sets, cleanup —
  all via guarded in-DB SECURITY DEFINER RPCs (`app_create_employee`, `app_set_user_roles`,
  `app_change_my_password`, …). Deliberate: portability to self-hosted Supabase in production.
- **Dates are Gregorian in the DB, always.** Jalali is a presentation concern converted at the
  UI edge (`react-date-object`). Never store Jalali strings.
- **"Today" is Asia/Tehran** (`lib/appDate.ts` + SQL equivalents). Servers run UTC —
  naive `new Date()` drifts 3.5h nightly and breaks date-boundary logic (e.g. cancelability).
- **Farsi-first RTL discipline.** Logical CSS utilities only (`start-*`/`end-*`, no `left/right`);
  fa/en message key trees kept byte-identical; test RTL rendering, not just LTR.
- **The `data-testid` contract.** Reskins/refactors preserve every testid so the e2e suite
  survives; e2e drives native `<select>` via `selectOption`, so those stay native (shadcn Radix
  Select breaks Playwright) — a standing decision. Exception: leave type is native radios in a
  fieldset (`#leave_type_id input[value=…]`.check()); hidden native inputs keep Playwright working.
- **Cache invariant:** every mutating server action must call `invalidateAppCache()`
  (`lib/cache/invalidate-app.ts`), or the actor sees 5-min-stale tabs (`staleTimes.dynamic=300`).
- **Verify library APIs via Context7 before use** — Next 16 / Supabase APIs moved past training
  data more than once (e.g. `proxy.ts` middleware name, `getClaims`, `experimental.staleTimes`).

## Lessons learned

### Deactivation must be a database boundary, not a profile label
`profiles.active` used to shape rosters only; Auth would still issue a session and self-row RLS
continued serving leave data. An inactive account now sees only its own profile shell so login can
explain the state; every business policy/view and employee-facing definer path requires
`private.is_active(auth.uid())`. Keep both layers: login clears the session for good UX, RLS is the
authority. Likewise, a reporting relationship is not a role — `private.is_manager_of` must require
the active `manager` role or stale org-chart links preserve authority after demotion.

### An audit trail cannot accept client-authored events
`audit_log_insert_self` proved who inserted a row, not whether the claimed event happened. A signed-in
user could invent action/entity/before/after values, while app actions ignored failed audit inserts.
Runtime audit writes now happen inside guarded RPC transactions or owner-run change triggers; clients
have no INSERT grant. Any new directly writable config table needs a trigger, and any new privileged
writer must write its audit row in the same transaction.

### bcrypt accepts only 72 bytes
Postgres `crypt(..., gen_salt('bf'))` silently ignores input after byte 72. Passwords here are printable
ASCII, so enforce 8–72 characters in the UI **and** every password-writing RPC; otherwise two visibly
different long passwords can authenticate as the same value.

### Server/client time formatting needs an explicit timezone too
Pinning date logic to `Asia/Tehran` was not enough. A Client Component still server-renders first:
`Intl.DateTimeFormat` without `timeZone` used container UTC on the server and device time in Chrome,
causing production hydration error #418. Any server-rendered time label must specify
`APP_TIME_ZONE`, just like date-only calculations.

### Translate an ICU message where its variables live; `build` won't catch it
Calling `t('confirmBody')` (it holds `{count}`) on the server without the value rendered the key
path plus `FORMATTING_ERROR` in `npm run dev` only. The production bundle skips compiling it, so
`npm run build` and a prod smoke test looked healthy. Client components now call
`useTranslations()` themselves (R-12, 2026-10-20), so pass the values: `t('selected', { count })`.
A few hooks still hand `t.raw()` templates to code that fills them later. Test rendered output of any `{placeholder}` message. A bare `{count}`
prints ASCII digits; use `{count, number}` for Persian digits.

### Ledger writes race without locks
All balance writers (`allocate_leave`, `approve_leave_request`, cancel-reversal,
`set_leave_balance`) did read-latest-balance-then-insert; concurrent writers wrote stale
balances, and approve could go negative or double-book. Fix: per-employee
`pg_advisory_xact_lock` first, then re-check balance + overlap under the lock
(migration `20260702120001_hardening.sql`). Any new ledger writer must follow this pattern.

### Nav perf: the enemy is serial Supabase round-trips
1–2s tab switches were 5–6 serial RTTs/nav (double `getUser`, roles, profile, data). Fixes that
worked: `auth.getClaims()` local JWT verify (~0.5ms vs ~140ms), roles embedded as an `app_roles`
JWT claim via custom access token hook (with `user_roles` table fallback), router `staleTimes`,
parallel home reads. Trade-off accepted: role edits propagate on token
refresh (≤1h); RLS still enforces in real time.

### RLS perf: a caller-only call inside a policy runs once per row
`SECURITY DEFINER` helpers are never inlined, so `private.has_perm(auth.uid(), …)` in a policy ran for
every row: HR counts of `leave_requests` / `leave_ledger` took 255–313 ms, and 0.3 ms once the call was
wrapped in `( SELECT … )` and put first in its `OR` list (2026-12-21). A CTE does not help unless it is
`materialized`. Helpers used in policies need `grant execute` to `authenticated`.

### Test an image fix on every real image before it runs unattended
The signature whitening was fine with a person checking the preview, but run over all 119 saved ones it
erased one and blackened shadows in others (2026-12-22). Anything that rewrites people's data without a
preview needs a run over real copies, a refusal rule for odd results and a check that a second run
changes nothing.

### e2e: cold-dev hydration race wipes the first login fill
On a cold `next dev`, Playwright's first fill on /login gets erased by hydration. Login helpers
fill-and-verify inside `expect(...).toPass()`. Keep this in any new spec's login path.

### e2e: throwaway users polluted the shared demo DB
Repeated runs left 380 junk accounts (purged 2026-07-02, user-approved). Suite now self-cleans:
admin-guarded `app_cleanup_e2e_users()` RPC (hardcoded test-code patterns) + Playwright
`globalTeardown` + `npm run cleanup:e2e`. New specs must use matching throwaway code patterns.

### e2e: Playwright's 120s webServer window can't cold-boot this app
`npx playwright test` on a cold machine dies with "Timed out waiting 120000ms from
config.webServer" — `next dev` boots, but compiling the first routes outruns the window, and
Playwright then kills the server it started, so nothing ran. Start the server yourself first
(`npm run dev`, wait for `/fa/login` to answer), then run Playwright: `reuseExistingServer`
attaches to it and the suite starts immediately. Same story for the backend — the local Docker
stack (`docker start bj-erp-db-1 bj-erp-auth-1 bj-erp-rest-1 bj-erp-gateway-1`) must be up and
`/auth/v1/health` returning 200 before any spec runs; the cloud demo project is paused.

### e2e: hardcoded dates rot; parallelism flakes
Fixed Jalali fixtures expired and turned the suite red on month-end. Use dynamic
`jalali2DayRange()` / `jalaliCurrentMonthRange()` (tests/e2e/_helpers). Run e2e serial
(`--workers=1`) — parallel DB-backed specs contend and time out; that's not a regression.

### "Dark theme bug" was Chrome auto-dark
Reports of a too-dark/transparent nav were Chrome's auto-dark feature mangling the light-only
UI, not a real theme bug. Fixed with an explicit light `color-scheme` lock. Check browser
features before hunting phantom CSS bugs.

### Work gets split across AI tools — re-sync before continuing
When usage limits hit mid-task, Amir has ChatGPT (or another agent) finish from the written
plan. Commits from elsewhere (e.g. `abaeafd`) land on `main`. On session start: diff/review
what changed, update docs, then continue. Written plans in `docs/plans/` are the handoff format.

### Stale docs actively mislead agents
CLAUDE.md once said "documentation only, not a git repo" long after the app shipped — agents
wasted time on false premises. Keep `CLAUDE.md`, `CHANGELOG.md`, `TASKS.md` current as work
lands. CLAUDE.md is caveman-compressed; the readable original is backed up at
`~/.local/share/caveman-compress/backups/bj/CLAUDE.original.md`.

### Employee code IS the auth identity — validate hard
Codes become the synthetic auth email (`code@bj-app.internal`); Persian characters/whitespace
created accounts that could never log in. Codes are normalized + validated in form, action,
and in-DB. Any new identity-adjacent input needs the same triple validation.

### Self-host gateway: browsers by IP and CORS are Kong's old jobs
Two Caddy gaps surfaced running the installer stack locally (both fixed in
`deploy/caddy/Caddyfile`): (1) TLS to a raw IP sends no SNI — without `default_sni {$APP_HOST}`
Caddy refuses the handshake ("tlsv1 alert internal error"), which would have hit the client too;
(2) GoTrue itself sends **no CORS preflight headers** (Supabase Cloud's Kong does that), so the
internal `:8080` listener answers preflights for cross-origin dev (`npm run dev` on the host).
GoTrue *does* set `Access-Control-Allow-Origin` on actual responses — don't add it again at the
proxy (browsers reject the duplicate). Dev/e2e point `.env.local` at `http://127.0.0.1:8080`
(`deploy/docker-compose.local-arm64.yml` publishes the port; not shipped).

### Every local service must be native ARM64; production packaging stays AMD64
`package.sh`/`release.sh` deliberately pin `linux/amd64` for the client's server, so an arm64 Mac
that runs those same tags can inherit emulated images. Caddy proved the failure visibly: it starts,
logs "serving initial configuration", and then fails **every** TLS handshake — `curl` reports
`error:06FFF064:digital envelope routines:CRYPTO_internal:bad decrypt` right after Server Hello, and
Caddy's own plain-HTTP `:8080` listener times out, while `app:3000`/`rest:3000`/`auth:9999` all
answer normally over the docker network. Nothing in the Caddy log says anything is wrong. Fix:
use `deploy/prepare-local-arm64.sh` plus `deploy/docker-compose.local-arm64.yml`. The overlay gives
all five services dedicated local tags and `platform: linux/arm64`; never use the production-only
canonical tags for local Compose. Recreating containers with that overlay preserves the named
`bj-erp_db-data` volume. Never use `down -v` or remove the volume. First seen 2026-08-03; policy
strengthened to prohibit all local emulation on 2026-08-05.

### Deployment target, migration state, and health must be machine contracts
Human memory was doing too much: remembering the Compose overlay, deciding whether SQL was pending,
and treating `/` as a health endpoint. `deploy/bj-deploy` now owns those contracts. Every local
command supplies the ARM64 overlay; every client command supplies the dedicated AMD64 overlay.
Migration filenames and SHA-256 values live in private `bj_deploy.schema_migrations` plus an
installed manifest, so app-only deploy is a comparison rather than a guess. The legacy client schema
is recognizable at the known 38-migration baseline. If ledger adoption is interrupted after that
baseline, known later migrations may be recorded only when a **complete catalog fingerprint** proves
their columns, constraints, function signatures/bodies, and obsolete-overload removal are all
installed; a single sentinel column is not enough. Unknown partial histories stop. Every new
migration and its ledger insert must share one PostgreSQL transaction; otherwise a process death in
between can replay non-idempotent SQL. Detached jobs must use checksummed, run-scoped migration and
seed inputs and re-verify them before mutation, never mutable shared staging paths. Keep catalog
queries on stdin and do not combine a heredoc with `-c`, which requires its own argument. The
run-scoped paths live on the Docker host, but `psql` runs inside the DB container: execute migration
content **and the variable-bearing ledger insert in the same `-f -` stdin stream**, under one
`--single-transaction`; `psql` does not interpolate `:'name'` placeholders in a separate `-c`
argument. Never pass a host migration path to containerized `psql`.
Health is `/api/health` + Auth + DB from the target network, because `/` normally redirects 307 and
the Mac cannot reach the client's private `10.10.10.50` route.

Docker Compose gives exported shell variables precedence over values read from `.env`. A deployment
shell that sourced `APP_VERSION=latest`, edited only the file, and then ran Compose recreated
`bj-erp-app:latest` while claiming to cut over to the release tag. Always update the persisted value
and exported `APP_VERSION` together (`bj_set_app_version`) for both cutover and rollback, and assert
the selected tag in deployment tests. A terminal failed run stays immutable; `retry-uploaded`
creates a new run and may reuse the large artifact only after matching local/server SHA-256 plus
unchanged migration and seed inputs.

A filesystem path recorded by one machine and consumed by another must be canonical at the point it
is written. `update.sh` recorded its verified dump as `./backups/<name>`, relative to the installer
directory it had `cd`-ed into, and the Mac's `fetch_remote_backup` accepted only the absolute form —
so a client update that had already switched the image, passed every health check, and preserved all
row counts died on its final local step. Widening the controller's pattern alone would have been
worse than the bug: `rsync user@host:relative/path` resolves against the SSH user's **home**, not the
working directory of whatever wrote the path, so it would have silently fetched from the wrong place.
Record absolute, and normalize on read. When such a value crosses into `rsync`/`ssh` it reaches a
remote shell, so validate it as a whitelist rather than a prefix: `bj_resolve_remote_backup_path`
reduces the file name to one `A-Za-z0-9._-` component, which is what actually stops traversal,
nesting, a leading dash, and `$(…)`. A prefix glob like `"$DIR"/backups/*` looks like validation but
passes every byte after the slash straight through.

Detached worker status must come from the child action's real exit code. Bash disables `set -e`
inside a function invoked on the left of `||`; this once allowed a failed `update.sh` disk preflight
to continue into `record_installed_state` and end as `SUCCEEDED`. Run mutating actions in an
isolated shell with active errexit, persist `FAILED:<code>` in the controller, and never write an
installed manifest or announce update success without the mandatory backup path/checksum. Check
remote free space before the expensive local AMD64 build and transfer, then repeat the check on the
server immediately before mutation.

For destructive resets, an on-server dump is not enough: validate it with `pg_restore -l`, copy it
off the server, verify the checksum on the Mac, then ask for an operation-specific phrase. The
detached remote run ID is the recovery handle if SSH drops. Database reset and factory reset are not
synonyms—the former preserves the Caddy CA; the latter replaces it and requires phones to trust a
new certificate. Ordinary app releases never silently adopt upstream Supabase infrastructure
changes; service versions remain pinned until a separate reviewed upgrade.

### Rate limiting a client-side login: the limit and the identity are two separate problems
Pinned GoTrue v2.170.0 routes both password logins and refresh-token calls through
one `/token` limiter (`internal/api/api.go`). In `internal/api/options.go` it
refills at `RateLimitTokenRefresh / (60*5)` requests/second with burst capacity
30. The setting is per **five minutes**, not per hour. Default 300 means about
3600/hour sustained. `RATE_LIMIT_TOKEN_PER_IP_5_MINUTES` is the correct name;
legacy `RATE_LIMIT_TOKEN_PER_IP_HOUR` remains a numeric fallback with no unit
conversion. People sharing an office public IP also share the bucket.

In this pinned version, `middleware.go` skips rate limiting when
`GOTRUE_RATE_LIMIT_HEADER` is unset or its value is absent; there is no peer-IP
fallback. Server-side refreshes need the gateway-stamped header forwarded by
the app. Stamping these with the app/gateway IP instead collapses different
clients into one bucket. Verify these semantics again before changing Auth
versions; current upstream differs from the pinned image.

So the identity has to be plumbed end to end: the gateway replaces all inbound values of the header and
re-stamps it from `{client_ip}` on both the browser's `/auth/v1` path and the app path;
the app forwards that value on its own server-side Supabase calls; and the internal unpublished
listener must **not** re-stamp, or it overwrites the forwarded value with the app's own address.
`trusted_proxies` is the security boundary that decides whose `X-Forwarded-For` is believable — keep
it to the single gateway address, never `private_ranges`, or every VPN client becomes able to claim
any identity. And none of this can live in the app: login is client-side, so the browser calls
`/auth/v1/token` directly and any app-layer check is bypassable with curl.

Every failure mode here is silent — logins keep working, the bucket is just wrong — so the
cross-file agreement is pinned by `tests/unit/login-rate-limit.test.ts` rather than left to review.

### Self-host: the public port lives in three places, and the browser bundle is one of them
Moving the app off 443 by editing the compose `ports:` line alone leaves the site reachable but
**login dead**. `NEXT_PUBLIC_SUPABASE_URL` is substituted into the compiled JS by
`deploy/docker-entrypoint.sh`, so the browser keeps calling the old origin — the failure looks
like an auth bug and is really a port bug. `.env` now separates `APP_HOST` (bare host = TLS cert
name + Caddy site address, never a port), `APP_PORT` (published port), and `APP_ORIGIN` (the URL
employees type, source of every public URL). Caddy always listens on 443 *inside* the container
and ignores the `Host` header's port when matching, so `APP_PORT` only ever changes the left half
of the compose port mapping. Two traps: putting the port in `APP_HOST` corrupts `default_sni` and
the certificate name; and changing `APP_ORIGIN` needs `up -d --force-recreate app`, because a
plain `restart` reuses a container whose files were already substituted.

### Passwords are latin — and both entry points must agree
A Farsi keyboard silently fills a `type="password"` field with Persian characters; the user sees
bullets and an unexplained failed login. Passwords here are always latin (temp passwords come
from an ASCII alphabet), so every password input filters through `toLatinPassword()`
(`lib/auth/passwordPolicy.ts`) — Persian/Arabic-Indic digits converted, other non-ASCII dropped.
The trap is asymmetry: filtering the **login** field alone, while the change-password form still
accepts Persian, lets a user set a password they can never type again. Any new password field
must filter too. Also RTL-specific: an LTR input inside the RTL layout needs `dir="ltr"` on the
**wrapper** as well, or an `end-0` affordance (the reveal toggle) lands on the visual left.

### e2e: one `.font-mono`/selector class is not a contract
The new-employee success screen's temp password was scraped via `.font-mono` — adding a second
font-mono element (code preview) silently made four specs read the wrong value. Anything e2e
reads gets its own `data-testid` (`temp-password`, `code-preview`). Also: cold-dev hydration
eats first *clicks*, not just fills — the login/upload helpers retry the whole
fill→click→assert cycle in one `toPass`. And e2e "today" must be **Asia/Tehran**
(`_helpers.todayUTC()`), or cancel-approved flakes nightly 20:30–24:00 UTC.

### Test-reserved identifier ranges beat pattern archaeology
Generated employee codes broke the old cleanup regexes; instead of stacking patterns,
personnel numbers `999#######` (10 digits) are reserved for tests and `app_cleanup_e2e_users()`
matches `^[a-z0-9]{2,6}-999[0-9]{7}$`. New e2e users must come from
`nextTestPersonnelNo()` in `tests/e2e/_helpers.ts`.

### Advisor warnings ≠ bugs here
The Supabase security advisor flags the SECURITY DEFINER RPCs and the reason-less
`team_leave_calendar` definer view — all intentional and documented (FR-25 reason privacy
depends on the view). Don't "fix" them; the HIBP leaked-password toggle is N/A (passwords set
via our RPCs, not GoTrue).

### Map SQL dependencies with the catalog, never by grepping migrations
Migration files are *history*: a later one silently redefines a function an earlier one created.
`20260713120001` moved allocation into `private.allocate_leave_impl`, so the days→minutes contract
migration (2026-07-29) — ported from the 2026-07-02 definitions — missed it, and dropping the day
columns broke both employee-creation paths with `column "allocated_days" ... does not exist`.
Before changing or removing a column, ask the live schema which code touches it:
```sql
select n.nspname||'.'||p.proname, pg_get_function_arguments(p.oid)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname in ('public','private') and p.prosrc ~ '<column|pattern>';
```
For large functions, patch `pg_get_functiondef` output programmatically rather than retyping
security-critical bodies. And keep e2e in the loop: `tsc` cannot see inside PL/pgSQL.
Without a database at hand, `supabase/schema.sql` is the same catalog dumped to a file
(`npm run schema:dump`); `grep` it, not the migrations.

### `supabase gen types` needs a container image this network won't deliver
The CLI shells out to `public.ecr.aws/supabase/postgres-meta` at runtime, so type generation fails
here for the same reason server-side Docker builds were rejected. `lib/supabase/types.ts` was
hand-edited on 2026-07-29 with that noted in its header; `tsc --noEmit` + `next build` are the
substitute gate, and they do catch wrong column names because every column has a typed call site.
The CLI is in devDependencies for machines that can reach the registry.

### Local stack ≠ `supabase start`; migrations run as `supabase_admin`
There is no CLI dev stack on :54322. The running database is the `deploy/docker-compose.yml` one
(`bj-erp-db-1`, **Postgres 15**, port unpublished, `.env.local` → the gateway). Apply SQL with
`docker exec -i -e PGPASSWORD=… bj-erp-db-1 psql -U supabase_admin -d postgres -f -`; as `postgres`
you get `must be owner of table …`, and anything you create lands with the wrong owner. There is no
`db reset`, so **every migration must be idempotent** — which `deploy/update.sh` requires anyway.
Also: `create or replace function` cannot change a return type; drop it first.

### Opening allocation and monthly accrual are two separate credits that stack
The Add Employee form writes both: the days field is a **one-off** `allocation` ledger row with
`period_month = NULL`, and the policy fields are the rule that keeps adding every month. The
annual cap governs *accruals only* — its query joins `jalali_months on gregorian_start =
period_month`, so a NULL `period_month` can never match and the opening balance never consumes
the cap. Set 12 days opening **and** 1/month capped at 12 and the employee earns 24 in a full
Jalali year. Amir hit exactly this on 2026-08-17 and read it as a bug. Two more things that look
wrong but are not: accrual starts from `getCurrentJalaliMonthStart()`, **not** the hire date
(spec §6 D10 — switching accrual on must not retroactively credit months nobody worked), so a
back-dated hire earns nothing for those months; and the current month is credited in full unless
the hire date falls inside it, in which case it is pro-rated by remaining calendar days. Net
effect: a new employee's balance jumps the moment they first log in, because accrual runs lazily
on the first balance read. The 2026-08-17 wording pass (`allocHint`, `policyAnnualCapHint`, …)
explains this in the UI; the model itself was deliberately left alone.

### Only a decision completes a request — chain edits can strand it (2026-10-31)
`private.finalize_approval_request` runs only from a decision (`decide_approval_request`) or at
submission. Turning a step off, or a step ceasing to apply (department manager changed), after
the others signed leaves a pending request with no open step and nothing to finish it: Liara
1405-0001 showed every chip ✓ and Approve/Reject failed with "already signed". Since
`20261031120000` the admin override completes or rejects it. Any new path that changes which
steps apply must expect pending requests to be left complete-but-pending.

### Liara hosting decision (2026-09-30)
The initial PaaS/one-click proposal was superseded by one Debian VM running the
repository's minimal Docker stack. Use `docs/DEPLOY-LIARA.md` and the latest AGENT-LOG.
- Fresh database; do not copy, reset or modify the client's existing installation.
- Caddy stamps the client-IP header on Liara too. Its internal listener stays private.
- Use the explicit Liara override and public certificate configuration. The legacy client
  target retains its old host and port; it must not be mistaken for the Liara target.
- Public values are substituted into a placeholder-built Linux image at container startup.
  Never build/send actual private configuration or database backups.

### Scheduled SQL runs with no user; the profile guard refuses it (FR-54)
pg_cron (in the db image, `cron.job`) runs jobs as `supabase_admin` with no `auth.uid()`, and
`enforce_profile_update_scope` refuses any profile update without one. The clearance job sets a
transaction-local GUC (`bj.separation_apply`) that the guard honours for `active` true→false only,
the same pattern as `bj.password_flag_write`. A new scheduled job that writes guarded tables needs
its own narrow flag; never make the guard trust a null uid. Jobs are not in `schema.sql` (it dumps
public/private only): check `cron.job` / `cron.job_run_details`.

### SQL scenario files: a check in the same statement reads the old snapshot
`select expect(..., try_as(... rpc ...) || (select status from t))` reads `t` as of the statement
start, before the RPC wrote. Assert the RPC and its effect in separate statements. Same for
`expect('x', file(...), (select id from fx ...))`: the expected value is computed before `file()`
stores it.

### next-intl: a key can't be both a string and a namespace
`clearance.print` was a button label and the print sheet's namespace; the JSON object silently won
and `t('print')` threw `INSUFFICIENT_PATH` at render, logged by the server while the page still
rendered. Grep server output after an e2e run, and give namespaces names no string uses.

### `next start --hostname 127.0.0.1` loops every Farsi route
Middleware's `NextURL` rewrites any loopback host to `localhost`, so next-intl's default-locale
rewrite (`/login` → `http://localhost:3002/fa/login`) no longer matches the router's origin
(`http://127.0.0.1:3002`, built from `--hostname`). Next then proxies it as an *external* URL;
the proxied `/fa/login` hits next-intl's prefix-strip redirect back to `/login` →
`ERR_TOO_MANY_REDIRECTS`. English (`/en/…`, no rewrite) works, which hides it. Bind local servers
with `--hostname localhost` (or `0.0.0.0`, as the Docker image does) — not an app bug
(2026-10-19, `next` 16.3.8, `resolve-routes.js` `getRelativeURL` vs `initUrl`).

### Some access is per person, not per role (FR-75)
Who sees approved absences is a row in `absence_watchers`, not a catalog permission (owner,
2026-11-02: "each individual person needs to be added"). Reads go through the definer function
`watched_absences`, so a watcher needs no `leave_requests`/`people` read. When a future "who gets
told about X" list comes up, ask whether it is a role power or a named-person list before reaching
for the catalog: the catalog makes everyone holding a role see it.

### Retiring a catalog permission touches more than the catalog
Delete its `role_permissions` rows **before** redefining `private.permission_allows` (the
`role_permissions_catalog` CHECK calls it), keep the legacy `has_permission` alias answering for
the old app during the swap, and update `seed_company_roles`. Counts and preset contents are
asserted in `tests/sql/fr55-roles-permissions.sql`, `tests/unit/permissions-catalog.test.ts` and
`tests/unit/permission-section.test.tsx`; removing a preset item can also change D4/`can_act_on`
outcomes (HRLite started acting on Security holders).

### Editing Persian files with shell one-liners corrupts them
`perl -0pi` with a `\x{…}` in the replacement re-encodes the whole file (Persian strings became
mojibake). Use `perl -CSD`, or a small Python script that reads and writes `encoding='utf-8'` and
asserts each match count, and check `git diff` for unrelated hunks.

### A compose change blocks the Liara CI deploy; keep new wiring inside the database or the image
`deploy/liara/apply-release.sh` refuses a release whose `docker-compose*.yml`, `liara/Caddyfile` or
`sql/init/00-init.sh` differ from the VM's ("Infrastructure changed"), so a new env var or mount means a
manual VM step. FR-78 therefore sends SMS from Postgres (pg_cron + `pg_net`, preloaded in
`supabase/postgres`; it only runs requests in the `postgres` DB) and FR-77 bakes the version in with a
Docker `--build-arg`. Files under `deploy/liara/` other than the Caddyfile (e.g. `backup.sh`) do roll out.

### Deferred constraint triggers never fire in the SQL tests
`tests/sql/*` roll back, and `deferrable initially deferred` triggers run at COMMIT. Force them with
`set constraints all immediate; set constraints all deferred;` after each step (`pg_temp.flush()` in
`tests/sql/sms.sql`). Also: a row inserted by a function called inside a statement is not visible to that
same statement's outer query; assert it in a second statement.

### A second GoTrue on a restored clone DB
`pg_restore --no-owner` hands `auth.*` to `supabase_admin`, and GoTrue then dies with
`relation "schema_migrations" already exists`. Give the schema, tables, functions and enum types in
`auth` back to `supabase_auth_admin` (sequences follow their tables). Browse through one Caddy that also
proxies the dev server: GoTrue answers `Access-Control-Allow-Origin: *` with credentials, which
browsers reject cross-origin.

### A CHECK violation prints the whole row, secrets included
A failed CHECK or NOT NULL on a row puts DETAIL `Failing row contains (…)` with every column value in
the error. PostgREST hands DETAIL to the caller and the database log keeps it. Inside a SECURITY DEFINER
function the owner can read every column, so nothing is masked. Any write to a table holding a secret
(`private.sms_settings.api_key`) must catch `check_violation` / `not_null_violation` and re-raise with
the constraint name only (PR #17 review F1, `20261104120000`).

### Melipayamak has two keys; only one fits each endpoint
The panel's **API key** (panel › Developers › Web service settings) signs
`rest.payamak-panel.com/api/SendSMS/<Method>` together with the username, in the `password` field. The
**console key** is a different token from registering at console.melipayamak.com, and only
`console.melipayamak.com/api/…/<key>` takes it. A panel key sent to the console is refused with «کلید کنسول
معتبر نیست». The REST host binds JSON bodies (415 for XML/text), so pg_net's JSON-only `http_post` works.
Replies are `{Value, RetStatus, StrRetStatus}`. Repeated failed sign-ins block the server IP (-108), and the
IP must also be on the panel's allowed list (-109). Fixed 2026-11-16 (`20261116150000`).
The panel's allowed-IP list also limits **panel login**: with only the server IP on it, the owner was locked out
(«آیپی شما جهت ورود به سامانه معتبر نمی باشد») and got back in through `ssh -D 1080 -N liara-bj-vm` + a SOCKS
Chrome. A refused send is `RetStatus 35` with the reason code in `Value`; this account may not send links (14),
so texts end with «لغو11» instead of `bjeng.app`.

### pg_net opens schema `net` to anon and authenticated
The Supabase image's event trigger grants `anon` and `authenticated` USAGE on `net`, all privileges on
`net.http_request_queue` / `net._http_response` and EXECUTE on `net.http_get` / `net.http_post`. Safe
only while PostgREST exposes `public` alone (`PGRST_DB_SCHEMAS`). The queue row holds the full URL
(the Melipayamak key) until the worker sends it. Revoke before ever exposing another schema
(PR #17 review F3).

## Working conventions with Amir

- Non-technical owner. **The final message must stand alone**: outcome first, plain language,
  no shorthand/arrow-chains; each ask spelled out fresh. He reads only that message.
- Replies are terse ("proceed", "approved", "continue"). Ask clarifying questions **up front**,
  then execute uninterrupted — "once you start don't stop" is the norm.
- He batches work to dodge usage limits: list batches/phases, wait for a go per batch.
- Destructive/irreversible ops (DB purges, branch deletion) get explicit approval first —
  writes to the demo DB are otherwise fine.
- **Commit only when asked; push only when asked.** He sometimes creates/merges PRs himself.
- Workflow: superpowers brainstorm → spec (`docs/specs/`) → plan (`docs/plans/`) →
  subagent-driven or inline-batched execution with review gates; ledger in
  `.superpowers/sdd/progress.md`.
- Keep `docs/CHANGELOG.md` + `docs/TASKS.md` updated as part of landing work, not after.

## Stored generated columns on `profiles`

Stored generated columns are NULL inside BEFORE triggers. `enforce_profile_update_scope` compares
`to_jsonb(new)` with `to_jsonb(old)` to let the separation job through, so a generated column there would
make the comparison false and the nightly job fail. Use a computed field (a `public.fn(profiles)` function:
PostgREST can order by it) (FR-83).

## Pointers

- Read order: see `CLAUDE.md`.
- Granular task + commit history: `.superpowers/sdd/progress.md`.
- Host (since 2026-09-29): **Liara** — `docs/DEPLOY-LIARA.md`; Liara docs index
  `https://docs.liara.ir/all-links-llms.txt` (Context7 `/liara-cloud/docs`).
- Retired 2026-10-04: the Vercel demo (`fra1`), its paused Supabase Cloud project `bj-app` (ref
  `rimshsfkjpwlvjxbxhqm`), and the on-prem client server `10.10.10.50`.
- GitHub: `AmirNcode/bj-erp`. Demo logins: `admin`/`Admin!2026`; seeded roster `Demo!2026`.
- Cross-session agent memory: `~/.claude/projects/-Users-amir-Workspace-bj/memory/`.
