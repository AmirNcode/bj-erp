# Deploy BJ on Liara

## Current plan and access

One Debian 12 VM runs Next.js, Postgres, GoTrue, PostgREST and Caddy. No Liara
PaaS app, DBaaS or Supabase one-click installation is used. Start with a fresh
database; the client's existing installation and data are separate.

- VM: `bj-vm` / `debian-bj-vm`, 1 vCPU, 2 GB RAM, 20 GB SSD.
- Public address: `https://bjeng.app` (configured 2026-10-06).
- VM/SSH address remains `62.60.191.132`; root DNS A record points there.
- Administrator SSH from BigMac: `ssh liara-bj-vm` (port **32222**).
- Installation: `/opt/bj-erp`; backups: `/var/backups/bj-erp`.
- Docker 29.8.1, Compose 5.5.1, 2 GiB swap, Chrony, log rotation and firewall
  are installed. Only SSH 32222 and public HTTP/HTTPS 80/443 are allowed inbound.
- Docker Hub access uses `https://docker-mirror.liara.ir` because direct layer
  downloads returned HTTP 403. Application images arrive over SSH.
- Checkout quote: 1,475,000 tomans/month plan + 200,000 IPv4 + 10% VAT =
  1,842,500 before traffic. Support says powered-off plan cost is one third,
  with IPv4 billed separately. Check current account billing for actual costs.

Status and deployment evidence are recorded in `docs/AGENT-LOG.md`. The first
release is installed and browser-tested. Push-to-main deployment is enabled and
verified: [run 36806814730](https://github.com/AmirNcode/bj-erp/actions/runs/36806814730)
deployed `a0cb7b1bc6534724b8c7f43ad016ee71c8981b12`. Use the journal and Actions
run status for later releases.

## Explicit deployment configuration

Use `docker-compose.yml` plus `docker-compose.liara.yml`, with project `bj-erp`.
The Liara override publishes only ports 80 and 443 and selects Linux amd64
images. Database, Auth, PostgREST, Next.js and Caddy's internal port 8080 have
no host port mappings. Docker-published ports can bypass UFW; maintain this rule.

`deploy/liara/Caddyfile` uses Caddy **2.11.4**, an explicit Let's Encrypt issuer,
HTTP-01 validation and the `shortlived` profile. IP certificates last about six
days and Caddy renews them automatically. Keep `bj-erp_caddy-data` persistent,
ports 80/443 reachable, and the VM running for renewal. Staging IP issuance and
renewal scheduling were verified before requesting a production certificate.
Production issuance and public TLS trust were also verified on 2026-09-30;
the first scheduled renewal has not occurred yet.
See [Let's Encrypt IP certificates](https://letsencrypt.org/2026/01/15/6day-and-ip-general-availability)
and [Caddy TLS configuration](https://caddyserver.com/docs/caddyfile/directives/tls).

The public gateway replaces `X-BJ-Client-IP`; server-side Auth calls forward it
through the private listener. The pinned GoTrue rate setting is per five minutes
with burst capacity 30; office users behind one public IP share the bucket.

HTTPS currently uses HTTP/1.1 for compatibility: direct HTTP/2 redirect chains
from Canada stalled, while HTTP/1.1 and HTTP/2 through an SSH tunnel succeeded.
Some reused HTTP/1.1 connections also stalled during browser asset/login requests,
so from 2026-09-30 public connections were closed after each response.
**Since 2026-11-24 (speed spec `docs/specs/2026-11-24-perceived-speed-design.md`
step 1a) connections are kept open again and responses use `encode zstd gzip`**:
users in Iran come first (owner decision); a fresh TLS handshake per request was
costly on slow links. If Canada stalls again, reach the app through a VPN or the
SSH tunnel; if Iran stalls, revert that commit. Step 1b (`protocols h1 h2`) waits
for the owner's test of 1a from Iran and Canada. Record the results here.
**1a only went live on 2026-12-12** (gateway restart): the gateway mounts the single file
`/opt/bj-erp/liara/Caddyfile`, and a deploy that replaces the file is not seen by the running
container, so until then the 2026-11-22 copy (`Connection: close`, gzip) was still serving.
After the restart, from Canada: `/login` + 17 files over 1 connection in ~5 s (was 18
connections, ~14 s). **After any Caddyfile change, restart the gateway** and check
`curl -sI -H 'Accept-Encoding: zstd, gzip' https://bjeng.app/login` until deploys do it
(speed plan 2026-12-12, step 2.2).
TLS verification remains enabled; private service connections reuse connections.

Do not run `bj-deploy ... client` for Liara: that target intentionally retains
the client's original server defaults. Do not use `liara deploy` for this VM.

## Releases and GitHub Actions

After apply and the required public health check, CI warms `/login` and signed-out `/home` through
the VM's loopback gateway. Warm-up failures only warn. If CI reports `Connection: close` on
`/login`, restart the gateway to pick up the current configuration and check the headers again.

`.github/workflows/deploy-liara.yml` runs on pushes to `main` and manual dispatch:

1. Install the lockfile, audit runtime dependencies, run lint/unit/deploy tests.
2. Build the actual Linux amd64 image with placeholder public configuration.
3. Package the image and explicit deployment files, canonical migrations and
   seed. No real `.env`, SSH key, database backup or admin password is included.
4. Store the public-code release artifact for three days. Database backups must
   never be uploaded as public-repository Actions artifacts.
5. When repository variable `LIARA_DEPLOY_ENABLED=true`, deploy through the
   `liara` environment. It needs secrets `LIARA_SSH_KEY` and `LIARA_KNOWN_HOSTS`.
   The known host is pinned from the already verified server key, not accepted
   blindly during CI. Only `main` is allowed to use this environment.

**How the release reaches the VM** (`deploy/liara/ci-deliver-release.sh`, since 2026-12-11).
Transfers into the VM from abroad can crawl (~10 KB/s on 2026-12-11, which cancelled a deploy
at the 25-minute limit), while downloads the VM starts are fast but throttled per connection.
So the build also stores `release.tar` unzipped (artifact `release.tar`), and the deploy:

1. **Pull (up to 9 min):** CI asks the artifact API for a short-lived signed URL (job
   permission `actions: read`) and hands it to the VM on SSH stdin; the VM downloads with
   `curl`, drops any connection under 100 KB/s for 20 s and resumes on a new one with a fresh
   URL. CI writes the expected checksum from the build itself. A refusal from GitHub (4xx) or a
   checksum mismatch ends the pull at once.
2. **Push (fallback, up to 12 min):** only if the pull did not finish — the old `scp` of the
   zipped `liara-release` artifact.
3. **Apply:** `bj-liara-apply <sha>` (unchanged) and the public health check.

The log says which path delivered: `pull: delivered … bytes in … s (n attempts)` or
`push: delivered by scp`. Partial files of other releases older than a day are deleted from
`incoming/` at the start of each pull. Neither the signed URL nor the token is printed or put on
a command line (curl reads them from stdin, `-K -`).

If both ways time out, the live site is unchanged. A push that was cut off leaves a partial tar,
and `gh run rerun <run id> --failed` resumes from it (2026-12-22: 97 of 138 MB kept, the rest came
in 40 s). Do this before anything else lands on `main`, and while the run's artifacts still exist.

CI uses a dedicated `bj-deploy` account. It can upload to
`/var/lib/bj-deploy/incoming`, and sudo permits only the root-owned
`/usr/local/sbin/bj-liara-apply` entrypoint with a validated commit SHA. That
entrypoint verifies the archive checksum, rejects unsafe members, serializes
releases and refuses unexpected infrastructure changes. Protect repository
write access: deployment code can affect the VM and database.

The first launch was installed and verified manually. Subsequent releases take a
private database dump, verify its archive structure, apply only pending
checksum-verified migrations, switch the app image, and check service/public
health. Failed service health restores the prior app image. **Database migrations
are forward-only: image rollback does not reverse schema changes.** Use the
pre-deploy dump and a reviewed restore procedure for database recovery.

Infrastructure changes (Compose, Caddy, Postgres init) require explicit operator
application and verification before CI resumes. Application and migration changes
can deploy automatically. No database reset is part of this workflow.
Worked example with automatic rollback, for a one-line Compose change:
`docs/plans/2026-12-27-rest-pool-idle-live-steps.md`.

To build a reviewed committed release manually:

```bash
bash deploy/liara/package-release.sh "$(git rev-parse HEAD)"
```

Artifacts are under `.bj-deploy/liara/artifacts/<commit>/`. The clean-tree
requirement prevents a release from silently omitting local work.

## Backups, credentials and operations

The daily backup timer is enabled. The first backup was restored into a disposable
instance of the same Postgres image; all 33 application, Auth and migration-ledger
tables matched by row count and content checksum. This was a recovery rehearsal
against an idle fresh database, not a restore over the live installation.

A fresh installation generates unique secrets and a random initial admin
password, saved on the VM at `/root/bj-liara/admin-password` (root only). The
login code is `admin`. No public demo passwords or sample employee accounts are
loaded. Save the initial password securely and change it after first login.

The admin panel's System tab (FR-77) shows the newest dumps: after each successful dump `backup.sh`
calls `private.record_backup` (best effort; never fails the backup). SMS (FR-78) is sent from the `db`
container by pg_net to `console.melipayamak.com`, so the VM needs outbound HTTPS from Docker (it has it);
the on-prem no-internet target cannot send.

`bj-liara-backup.timer` runs `liara/backup.sh` daily at approximately 02:00 UTC.
It retains 14 days of full logical database dumps, including Auth and application
data. Pre-deploy backups also remain in `/opt/bj-erp/backups`. These do not back
up `.env` or Caddy certificate storage; preserve secrets separately. `pg_restore
-l` checks archive structure only: validate recovery by restoring a disposable
copy. Maintain off-server copies; local VM backups alone cannot survive VM loss.

For the pinned `supabase/postgres:15.8.1.085`, full dump restoration needs one
extension-specific repair: `pg_dump` records the ACL of the dynamically generated
`graphql_public.graphql` wrapper without its definition. Make a `pg_restore -l`
list, exclude only its ` ACL graphql_public FUNCTION graphql(` entry, restore
with that list and `--clean --if-exists --exit-on-error --single-transaction`,
then run `liara/restore-graphql.sql` as `supabase_admin`. The helper restores the
wrapper, original grants and extension membership. **Do not remove all ACLs.**
This exact procedure passed the isolated restore rehearsal. Revalidate it before
changing the Postgres image. A live database restore requires a separate recovery
plan and explicit authorization; never point a rehearsal at `bj-erp-db-1`.

**Sales files (FR-94).** Uploaded files live on the Docker volume `<project>_sales-files`
(mounted at `/data/files` in `app`), not in Postgres. After the dump, `liara/backup.sh` runs
`lib/files-gc.sh` (removes stale uploads, `tmp/` leftovers and orphan files; it does nothing when the
database returns no ids) and `liara/backup-files.sh`, which `rsync`s the volume into one mirror,
`/var/backups/bj-erp/files/`. A file deleted from the volume stays 30 days in
`/var/backups/bj-erp/files-deleted/<date>/`, then is pruned. `rsync` must be installed on the VM
(`apt install rsync`; checking it is a live-server action for the owner). Watch the VM disk: the volume
plus its mirror hold every file twice. `pull-backups-to-mac.sh` copies the mirror to `~/Backups/bj-erp/files/`.
**Restore:** after restoring the database, copy the mirror back into the volume as owner `node`
(uid 1000), e.g. `rsync -a /var/backups/bj-erp/files/ "$(docker volume inspect -f '{{ .Mountpoint }}' bj-erp_sales-files)/"`
then `chown -R 1000:1000` on it. A database restored without its files shows rows whose download
fails with "file missing" (handled, not a crash).

**User feedback (FR-106) is in no dump** (owner, 2026-12-28). `BJ_DUMP_SKIP` in `lib/common.sh` leaves out the rows of
`private.user_feedback` and `private.user_feedback_images`, in the daily dump and in the one before each deploy; use it in
every new `pg_dump` in a deploy or backup script (`tests/deploy/feedback-backup.test.sh` checks). A restore therefore brings back two empty,
working tables: all feedback on Liara is lost, saved items too. What the home server already fetched is still there. After the
dump, `lib/feedback-gc.sh` empties items cleared more than 7 days ago; it can never fail or hold the backup.
**Restoring a dump made before this feature over a database that has it** fails: the new tables depend on `profiles` and
`companies`. First run `drop table if exists private.user_feedback_images, private.user_feedback;` as `supabase_admin`
(rehearsed on synthetic data, 2026-12-28). The leftover `private` functions do no harm. The next deploy with the feature then needs
them removed, or a fresh database.
The home server's daily copy, its SSH user and how to undo each step: `docs/plans/2026-12-28-user-feedback-live-steps.md`.
**A release does not update `/usr/local/bin/bj-feedback-gate`;** install it again by hand when `liara/feedback-gate.sh` changes.

After any restore (and after a restore rehearsal you intend to serve), run `deploy/lib/sync-view-as-hook.sql`
as `supabase_admin` against `postgres`, e.g. `exec -T db psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 < lib/sync-view-as-hook.sql`
from the release directory. The PostgREST setting `pgrst.db_pre_request` that switches on View as (FR-86) is a role
setting: dumps do not carry it, so a restore onto a new cluster would leave the feature off, and a restore of a
pre-feature dump over the same cluster would leave the setting naming a function that no longer exists, which fails
every request. The file sets or resets it to match the restored schema; deploys run it automatically after the migrations.

```bash
cd /opt/bj-erp
sudo docker compose -f docker-compose.yml -f docker-compose.liara.yml ps
sudo systemctl list-timers bj-liara-backup.timer
sudo bash liara/backup.sh
```

### Offsite copies on the owner's Mac

`deploy/liara/pull-backups-to-mac.sh` copies new daily dumps from the VM to
`~/Backups/bj-erp` over the `liara-bj-vm` SSH alias, verifies each against the
VM's `.sha256`, keeps 90 days (never fewer than the newest 14), and shows a macOS
notification when a pull fails, the newest dump is over 36 hours old, or the VM
disk is over 85% full. `install` sets up the launchd job `app.bjeng.backup-pull`
(09:00 daily and at login; a missed run starts on wake). `status` shows its state.
The copies hold personnel data and password hashes: FileVault on, not in a synced
folder. Installed on BigMac 2026-10-06.

```bash
bash deploy/liara/pull-backups-to-mac.sh status
```

### Uptime

`.github/workflows/uptime.yml` runs every 15 minutes from GitHub: app health, the
login page, Auth health, an anonymous REST read (a real database query that RLS
answers with no rows) and certificate expiry (fails under 36 hours, which means
Caddy's renewal is failing). A failed run is the alert: GitHub emails whoever last
committed the cron line. In a public repository GitHub pauses schedules after 60
days without a commit; re-enable it on the Actions tab.

Monitor memory/swap during the test rollout. The backup pull reports disk use, and
the uptime check reports certificate expiry.
Builds run off the VM. Upgrade capacity if measured use warrants it. Release
artifacts and old images also consume the small disk; retain recovery images
and remove superseded artifacts deliberately rather than pruning all volumes.

### Page timing

Read server data timings with `docker logs --since 1h bj-erp-app-1 | grep '^perf '`.
Only fixed labels and elapsed milliseconds (≥ 1 ms) are logged. Set `BJ_PERF_LOG=0` to disable.

### Usage statistics (Umami)

bjeng.app forwards page views and replays from `/stats/api/*` to `https://stats.datafort.ca`
(the owner's home server, Cloudflare Tunnel). Checked reachable from the VM on 2026-12-10
(`curl https://stats.datafort.ca/api/heartbeat` → 200, ~1 s). A stats server that is off or
unreachable costs each report one aborted request (3 s; 5 s for replays) and never an error.

- Replays off: Umami → bjeng.app → Edit → Replays & Heatmaps (reaches people within 5 minutes).
- Everything off: set `STATS_WEBSITE_ID = ''` in `lib/stats/tracker.ts` and deploy.

### Service worker kill switch

`public/sw.js` (since 2026-11-24) caches only build files, icons, the logo and `public/offline.html`;
it never stores pages or data. If it ever misbehaves (stale app, broken loads), replace `public/sw.js`
with this and deploy; each browser drops the caches and the worker on its next visit:

```js
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((names) => Promise.all(names.filter((n) => n.startsWith('bj-static-')).map((n) => caches.delete(n))))
      .then(() => self.registration.unregister())
  );
});
```

`/sw.js` is served `no-cache` (`next.config.ts`), so the replacement reaches users on their next page load.
In the same deploy, remove `<ServiceWorkerRegister />` from the root layout; otherwise every page load
registers the stub again and it reinstalls, clears and unregisters each time.

## Company domain

`bjeng.app` is delegated to Liara nameservers with a root A record for
`62.60.191.132`. The live `.env` now sets `APP_HOST=bjeng.app` and
`APP_ORIGIN=https://bjeng.app`. Auth/app/gateway were recreated, and Caddy issued
a trusted domain certificate using the existing short-lived ACME profile and
persistent storage. Deployment health checks use the domain; SSH retains the IP.
The app and API share one origin; no separate API subdomain is needed. `www` is
not configured. Existing IP-address browser sessions do not transfer to the domain.
For future hostname changes, update these settings, recreate URL-dependent
containers, verify TLS/login, and update both workflow and installed release health checks.
