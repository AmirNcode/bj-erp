# Umami analytics + session replays for bjeng.app — plan (Medium)

**Owner request (2026-12-10):** add Umami (self-hosted on the home server, same as TEMEX) so the
CEO can see how people use the app and help troubleshoot when someone runs into a problem.
Worktree `../bj-umami`, branch `feat/umami-analytics`. No migration, no permission change.

## Owner decisions (2026-12-10)

| # | Decision |
|---|---|
| D1 | Website ID `37c51425-3362-4b5b-9493-3f5e433d9d5f` on `https://stats.datafort.ca` (Umami 3.5.0). |
| D2 | CEO approved sending usage data to the home server. |
| D3 | Page views **and** session replays + heatmaps. |
| D4 | Replay mask level **moderate everywhere**: typed input masked, page text recorded as shown (names, balances, prices, customer data). Owner accepted that recordings hold company data on the home server. |
| D5 | Sessions tagged with the **personnel number** only (`umami.identify(personnel_no)`), no name. |
| D6 | Liara VM → `stats.datafort.ca/api/heartbeat` checked: 200 in 0.97 s (2026-12-10). |

Lead calls (not asked):

- **Generated passwords are never recorded** (credentials, not usage): the elements that show an
  admin-issued / reset password get `rr-block` (drawn as an empty box).
- **View as (FR-86) is not tracked at all** — an admin acting as someone would be filed under
  that person's personnel number.
- Only host `bjeng.app` reports (`data-domains`); LAN stacks (`:3501`, `:3502`) and dev stay silent.
- Mask level is **pinned to `moderate` by bj's proxy** whatever the Umami UI says (`strict`
  allowed through, anything else → `moderate`), so it can only get stricter from the UI.

## Design (copied from TEMEX `~/Workspace/IndustrialSupply`, `src/lib/statsTracker.ts`)

Browsers never talk to the home server: no CSP change, no ad-blocker / filtering issues, and the
home server's address stays out of the page.

- `public/stats/script.js`, `public/stats/recorder.js` — copies of Umami 3.5.0's tracker and
  recorder (from TEMEX, same Umami version). Upgrading Umami = copy the new files.
- `app/stats/api/send/route.ts` — POST → `STATS_ORIGIN/api/send`. Body ≤ 16 KB, allow-listed
  headers only (content-type, user-agent, accept-language, x-umami-cache) — **never cookies /
  Authorization** (the `bj-auth` cookie rides every same-origin request). Visitor IP from
  `X-BJ-Client-IP` (set by Caddy from `{client_ip}`) → `x-forwarded-for`. 3 s timeout; any
  failure answers 204 quietly.
- `app/stats/api/record/route.ts` — replay / heatmap uploads → `STATS_ORIGIN/api/record`,
  ≤ 600 KB, same header rules, 5 s timeout. **Built differently (2026-12-10):** uploads are only
  shape-checked (`checkRecorderUpload`), not rewritten — at mask level moderate page text is
  recorded by choice and no bj address carries a bearer key; secrets are kept out by `rr-block`.
- `app/stats/api/websites/[id]/recorder/route.ts` — GET the recorder settings, only for our ID,
  fields allow-listed, mask level pinned (above); `Cache-Control` short (no CDN here: cache the
  answer in memory for 5 min in the route module).
- `lib/stats/tracker.ts` — constants (`STATS_ORIGIN`, `STATS_WEBSITE_ID`, `STATS_DOMAINS`),
  `statsForwardHeaders`, `recorderSettings`, `scrubStatsString`, and the before-send filter as a
  JS string (`STATS_BEFORE_SEND_JS`), printed inline before the tracker.
- `proxy.ts` matcher: add `stats` to the excluded prefixes (else next-intl rewrites
  `/stats/api/*` to `/fa/stats/...` → 404). `public/sw.js` unchanged (allowlist; `/stats` never cached).

### What leaves the browser (before-send + scrub)

- **Paths:** every UUID segment and every all-digit segment → `[id]`
  (`/sales/records/1b2c…` → `/sales/records/[id]`), so routes group in reports.
- **Query strings dropped** except an allow-list of UI-state keys that carry no data
  (`tab`, `stage`, `view`); referrer: no query string.
- Titles kept (static app titles).

### Where it is mounted

- Tracker + filter: root `app/[locale]/layout.tsx` (login page included — its inputs are masked).
  **Built as:** while viewing as someone, the (app) and (print) layouts print an inline
  `window.bjStatsOff = true`; the filter and the recorder loader check it (View as starts and
  ends with a full page load). The root layout stays static.
- Recorder loader: `lazyOnload`, same host check, not on `/print/*`.
- **Built as:** `(app)` and `(print)` layouts print `window.bjStatsId = "<personnel_no>"` inline;
  the before-send filter sets `payload.id` from it on every report, so the first page view is
  already tagged (an `identify` after load came too late for the visit and its replay).
  `components/stats/StatsIdentify.tsx` covers sign-in by client navigation (sets the global, calls
  `umami.identify`, clears it on sign-out). Not rendered while viewing as someone; no personnel
  number → no tag.
- Password display elements → `className="rr-block"`: `manage/employees/new/NewEmployeeForm.tsx`,
  `manage/employees/[id]/EditEmployeeForm.tsx`, `manage/employees/EmployeesTable.tsx` (bulk reset /
  import result). Implementer greps for any other place a generated password is rendered.

## Tasks

0. Lead: `lib/stats/tracker.ts` constants + types; copy `public/stats/*.js` from TEMEX.
1. Unit tests first (`tests/unit/stats-tracker.test.ts`): run `STATS_BEFORE_SEND_JS` in a
   sandbox — UUID / digit paths → `[id]`, query dropped except allow-list, referrer stripped;
   `statsForwardHeaders` drops cookie/authorization, sets x-forwarded-for; `recorderSettings`
   pins mask level, drops unknown fields, `{enabled:false}` on junk; `scrubStatsString`.
2. The three route handlers + `proxy.ts` matcher.
3. Layout wiring (root: filter + tracker + recorder loader; `(app)`: `StatsIdentify`; View-as skip).
4. `rr-block` on password displays.
5. Checks: `tsc`, lint, unit, `node scripts/audit-gate.mjs`, `npm run build`. On `:3501`
   (temporarily allow its LAN host in `data-domains` **only in a local, uncommitted edit**):
   DevTools/network shows `/stats/script.js` 200, `/stats/api/send` 200 without a `Cookie`
   header upstream (log the forwarded headers once), a replay appears in Umami with typed input
   masked and a password box blank; View as sends nothing.
6. Docs: `docs/CHANGELOG.md`, CLAUDE.md gotcha (one line: `/stats/*` = Umami proxy, never
   forward cookies, mask pinned, `rr-block` for secrets), `docs/PERMISSIONS.md` note on what the
   home server stores, `docs/DEPLOY-LIARA.md` (off switch: empty `STATS_WEBSITE_ID`), AGENT-LOG.

## Owner steps (outside the repo)

- In Umami → bjeng.app → Edit → **Replays & Heatmaps**: turn on, choose sample rate.
- Umami admin account has 2FA on (recordings now hold HR/Sales data).
- Off switch if needed: Umami UI (replays off) or empty `STATS_WEBSITE_ID` + deploy.

## Out of scope (ask later)

- Custom events (request filed, approval signed) and goals/funnels.
- `umami.captureException` (Umami 3.5) from error boundaries — bj has no `error.tsx` yet.
