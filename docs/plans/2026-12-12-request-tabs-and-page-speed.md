# Request forms on one page + faster page loads — build plan

> **Status:** approved by the owner 2026-12-12; ready to build. Step L1 (gateway keep-alive) is
> already done on Liara. **Tier:** Medium (no migration, no permission change).
> **Builder:** one agent, Tasks 1–9 in order, on its own branch. Steps marked **L** (lead / owner
> only) are NOT for the builder: they touch the live server.
> **After the builder:** the lead (Claude) reviews the branch, then merges / deploys on the
> owner's word and measures on bjeng.app (Task 10's checklist).

---

## Part A — why (read once, then build)

### A1. What the owner saw
- Umami replays: on the Request page, a click on a form tab (e.g. *Daily Work Errands*) shows
  **nothing for a few seconds**. People think the app froze and click other tabs.
- Umami › Performance (165 hard page loads, 24 h): TTFB p75 **2.30 s** (poor), FCP p75 2.76 s,
  LCP p75 3.31 s; p95 LCP / FCP > 6 s. INP (64 ms p50) and CLS are good.
- TTFB = time from tapping a link until the first byte of the page arrives. FCP = first thing
  painted. LCP = main content visible. FCP ≈ TTFB + 0.5 s at every percentile, so the time goes
  **before the first byte**: network trips, redirects, server work. Not browser JavaScript.

### A2. Why a tab click shows nothing (code)
Each form is its own `force-dynamic` route (`/request`, `/request/hourly`,
`/request/daily-errand`, `/request/errand`). The tabs are `<Link>`s. Without a `loading.tsx` below the shared
`request/layout.tsx`, Next 16 prefetches nothing for them, shows no skeleton (the `(app)/loading.tsx`
boundary stays mounted between sibling routes) and the tabs show no pending state. Every click
waits for a full server render: `(app)/layout.tsx` legs, then `request/layout.tsx`, which runs the
same `user_roles` query twice in a row (`getCachedTimeOff`, then `getCachedTestAccount`), then the
page data.

### A3. Why first loads are slow (measured 2026-12-12, read-only)
- Server work is small: inside the VM `/login` answers in 0.08–0.11 s (TLS included). VM idle.
- From outside (Canada, ~0.19 s per round trip) `/login` first byte 0.63–0.67 s. Time = trips.
- **Gateway hung up after every file** (`Connection: close`): ~20 files per page, each on a new
  connection (3 trips each). Fixed live 2026-12-12 (step L1): `/login` + 17 files fetched in a row
  went from 18 connections / ~14 s to 1 connection / ~5 s.
- **Redirects:** signed-out `/home` → `/fa/login` → `/login` = 2 extra trips (1.95 s vs 0.67 s).
  56 server redirects in 26 files are built as `` `/${locale}/…` ``, which in Farsi (the default
  locale, `localePrefix: 'as-needed'`) adds a `/fa/` that the middleware then strips with a
  second redirect. Every installed-app launch also bounces once (`start_url: '/'` → `/home`).
- **Fonts:** every page preloads Rubik regular `.ttf` (354 KB) + Rubik italic `.ttf` (349 KB) +
  Vazirmatn `.woff2` (111 KB). No `italic` class or style in `app/`, `components/`, `lib/`
  (grep 2026-12-12).
- **Cold start after deploy:** the first visit after a deploy took 13 s (chart spike).

### A4. Owner decisions (2026-12-12)
1. The four forms go on **one page**; tabs switch forms in the browser with **no server trip**.
2. **Switching tabs clears the form** (the new form starts empty).
3. **Every submit button names its form**, matching the tab's name, in English and Farsi.
4. The other speed fixes below (redirects, fonts, warm-up, timing log) are in scope.
5. HTTP/2 and Caddy mount changes are lead-only follow-ups (Part C).

---

## Part B — build tasks (builder)

### Ground rules for the builder
- Read `CLAUDE.md` first (conventions + gotchas), then this plan. Follow `docs/DESIGN.md` for UI.
  This plan is already approved: skip CLAUDE.md's Claude-only workflow (subagents, `/wrap-up`,
  tier sizing, Context7 tool, `/start`). Its code conventions and gotchas all apply.
- Anything in Part C, or anything that would touch the live server, is out of scope: stop and
  report it instead of improvising.
- Work in a **new worktree + branch** from `main`:
  `git worktree add ../bj-perf -b perf/request-one-page main`, then
  `cp -Rc ../bj/node_modules node_modules` and `cp ../bj/.env.local .env.local` (CLAUDE.md
  worktree gotchas: copy it once; never edit, print or commit any `.env*` file). Never work in
  the main checkout.
- **One commit per task** (message `perf(request): …` / `perf(fonts): …` etc., ending with your
  own attribution line). **Do not push, merge, deploy, or open a PR.** Do not touch `.env*` files,
  `deploy/docker-compose*.yml`, any `Caddyfile`, `deploy/liara/apply-release.sh`, the Liara VM,
  or bjeng.app. No database migrations.
- All user-facing text in **both** `messages/en.json` and `messages/fa.json`.
- Check any library API you use against current docs (Next.js 16.4, next-intl 4) before using
  it. Facts already checked are noted inline.
- After each task: `npx tsc --noEmit` and `npm run lint` must pass; run the unit tests the task
  names. Full checks in Task 9.
- If a step here turns out wrong against the code, do the smallest correct thing, and write what
  you changed and why in your final report. Don't silently skip it.

### Task 1 — Submit buttons and success messages name their form (copy only)

Files: `messages/en.json`, `messages/fa.json`, a new unit test.

Set these keys (keep key names; only values change):

| Key | en | fa |
|---|---|---|
| `request.tabs.dailyErrand` | Daily Work Errand (was "Daily Work Errands"; singular like the other tabs) | ماموریت روزانه (unchanged) |
| `request.submit` | Submit daily leave | ثبت مرخصی روزانه |
| `hourly.submit` | Submit hourly leave | ثبت مرخصی ساعتی |
| `dailyErrand.submit` | Submit daily work errand | ثبت ماموریت روزانه |
| `errand.submit` | Submit hourly work errand | ثبت ماموریت ساعتی |
| `request.success` | Daily leave submitted. | مرخصی روزانه با موفقیت ثبت شد. |
| `hourly.success` (new key) | Hourly leave submitted. | مرخصی ساعتی با موفقیت ثبت شد. |
| `dailyErrand.success` | Daily work errand submitted. | ماموریت روزانه با موفقیت ثبت شد. |
| `errand.success` | Hourly work errand submitted. | ماموریت ساعتی با موفقیت ثبت شد. |

- `hourly/HourlyRequestForm.tsx` today uses `t('success')` from the `request` namespace
  (line ~88): switch it to `tHourly('success')`.
- Before changing `request.success`, grep for other users of `request.success` / `request.submit`
  (`useRequestLabels` is shared with My Requests). If anything other than the daily leave form
  uses them, give the daily form new keys (`request.submitDaily`, `request.successDaily`) instead
  and leave the old ones alone.
- The Farsi help guide `lib/help/userGuideFa.ts` names the old button («ارسال درخواست», step
  "۴" around line 315; check sections ۴٫۳–۴٫۶): update each step to the new button name for its
  form.
- New unit test `tests/unit/request-submit-labels.test.ts`: loads both message files and asserts
  each form's submit label equals the table above, and that each one contains its tab's name
  (`request.tabs.daily|hourly|dailyErrand|errand`, compared case-insensitively in English).

### Task 2 — One live `user_roles` read in the request layout

Files: `lib/auth/context.ts`, `app/[locale]/(app)/request/layout.tsx`.

- Add `getCachedLiveRoles = cache(async (userId) => string[] | null)`: one
  `user_roles.select('role').eq('user_id', userId)` read, `null` on error.
- `getCachedTimeOff` and `getCachedTestAccount` both use it (same fallbacks as today: on `null`,
  use `getCachedRoles(userId)`). Behaviour unchanged (FR-76 / FR-95: live table, not the claim).
- `request/layout.tsx`: start both checks together
  (`const [timeOff, test] = await Promise.all([...])`). Keep the redirect order: no time-off →
  Home.
- Keep the doc comments' FR references.

### Task 3 — Redirects go straight to the final address

Files: new `lib/i18n/redirect.ts`, the 26 files with `` redirect(`/${locale}/…`) ``
(find them with `grep -rnF 'redirect(\`/${locale}/' app lib`), `app/manifest.ts`, the
`RoutePrefetcher`.

- New helper `localeRedirect(path: string, locale: string): never` that calls Next's `redirect`
  with `withLocalePrefix(path, locale)` from `lib/i18n/locale.ts` (no prefix for the default
  locale `fa`, `/en/…` for English). Narrow `locale` with the existing `isAppLocale`, falling back
  to the default locale. Unit-test it (`fa` → `/login`, `en` → `/en/login`, `/` handling,
  unknown locale → default).
- Replace all 56 `` redirect(`/${locale}/…`) `` calls with `localeRedirect('/…', locale)` (query
  strings stay part of the path argument, e.g. `'/manage/employees?filter=reports'`). Mechanical;
  check each one.
- **Don't** change redirects built some other way (e.g. `app/[locale]/page.tsx` already uses
  `withLocalePrefix`), or redirects in route handlers (`app/api/**` must stay relative, CLAUDE.md
  gotcha).
- `RoutePrefetcher.tsx` (`app/[locale]/(app)/_components/`): it prefetches `` `/${locale}${href}` ``,
  which bounces twice per tab in Farsi (open TASKS item "Farsi route prefetch takes two
  redirects per tab"). Use `withLocalePrefix(href, locale)` (or the next-intl router's locale
  handling). Remove that TASKS item.
- Don't change `app/manifest.ts` (`start_url` is a lead decision, Part C L7).
- Check by hand on a production build (Task 9): signed-out `/home` → exactly one 307 to `/login`;
  `/en/home` → one 307 to `/en/login`.

### Task 4 — Lighter fonts

Files: `app/fonts/`, `app/[locale]/layout.tsx`.

- Remove the Rubik **italic** face from the `localFont` call (nothing uses italic; the browser
  slants Rubik itself if it ever appears). Delete `app/fonts/Rubik-Italic-VariableFont_wght.ttf`.
- Convert `Rubik-VariableFont_wght.ttf` to `woff2` **without subsetting**: Rubik is first in
  `--font-sans` and carries 89 Arabic-block glyphs including the Persian digits (checked
  2026-12-12), so today some Farsi characters render in Rubik. Dropping them would change Farsi
  screens. Keep every glyph and the weight axis:
  `pip install fonttools brotli` (in a temporary virtualenv in the scratch folder, not the repo),
  then `fonttools ttLib.woff2 compress -o app/fonts/Rubik-VariableFont_wght.woff2 app/fonts/Rubik-VariableFont_wght.ttf`.
  Expect roughly 120–160 KB (from 354 KB). Keep `OFL.txt`. Point `localFont` at the `.woff2`
  (`weight: '300 900'`) and delete the old `.ttf`.
- Keep Vazirmatn as is. Keep `display: 'swap'`.
- Check (Task 9): the built `/login` HTML preloads exactly two fonts (Rubik `.woff2`, Vazirmatn
  `.woff2`); Farsi and English login + Home look the same as before (screenshots before/after on
  the dev server, no visible change in weight or spacing; English digits and Latin text still
  in Rubik).

### Task 5 — Timing log for signed-in pages (so the lead can measure the kitchen time)

Files: new `lib/perf/timing.ts`, `app/[locale]/(app)/layout.tsx`,
`app/[locale]/(app)/request/layout.tsx`, `app/[locale]/(app)/request/page.tsx`,
`app/[locale]/(app)/home/page.tsx`.

- `timed<T>(label: string, work: () => Promise<T>): Promise<T>` measures with
  `performance.now()` and logs one line `perf <label> <ms>ms` (`console.info`) when the work
  takes ≥ 1 ms. **On by default; `BJ_PERF_LOG=0` turns it off.** Labels are fixed strings (route
  names like `app-layout`, `request-layout`, `request-page-data`, `home-page-data`), **never
  paths, ids, names or any user data**. Server-only: import it only from server
  components / layouts (the repo doesn't use the `server-only` package).
- Wrap: the whole data part of `(app)/layout.tsx` (from `redirectIfViewDead` to the custom-role
  read), `request/layout.tsx`'s checks, the `Promise.all` in the Request page data, and Home's
  main data batch.
- In `(app)/layout.tsx`: the plain-employee custom-role read (`user_roles … roles(...)`) runs
  after the main `Promise.all`. Its condition depends only on `roles`, which comes from the
  token claim. Start it **inside** the same `Promise.all` (a function that returns `[]` when not
  needed) so it stops costing an extra leg. Same result, same subtitle.
- Unit-test `timed` (logs when on, silent with `BJ_PERF_LOG=0`, returns the value, rethrows
  errors).
- Note it in `docs/DEPLOY-LIARA.md`: read with
  `docker logs --since 1h bj-erp-app-1 | grep '^perf '`.

### Task 6 — One Request page with the four forms (the main change)

**Behaviour**
- `/request` shows, as today: the balances strip, the "New request" section (collapsible) and My
  Requests. Inside "New request": the tab strip (desktop) / select (phone), then **only the
  selected form**.
- Choosing a tab shows that form at once, with **no server request**, and **empty** (the other
  forms are not mounted; unmounting clears them; the saved signature fills in again as on first
  open, through the existing signature component).
- The selected tab is in the address: `?form=daily|hourly|daily-errand|errand`, written with
  `window.history.pushState` (Next 16.4: native `pushState` / `replaceState` sync with
  `useSearchParams` and make no server request; checked in the Next docs). Back / forward move
  between tabs. Keep other params (`all=1`).
- Reading the address: `form=daily` / `form=1` / any unknown value → daily. Any `form` value
  opens the section (as `form=1` does today); no `form` → section closed, as today.
  (The tabs live inside the section, so they are only reachable while it is open;
  `CollapsibleSection` keeps its children mounted with `hidden`. No change needed there.)
- After a successful submit, `router.refresh()` (already in `useRequestSubmit`) re-runs the server
  page. The selected tab must stay selected (it comes from the address) and the success message
  must stay visible. My Requests updates with the new request.
- Old addresses keep working: `/request/hourly`, `/request/daily-errand`, `/request/errand`
  redirect (`localeRedirect` from Task 3) to `/request?form=hourly|daily-errand|errand`.

**Files**
- `app/[locale]/(app)/request/page.tsx`: the data `Promise.all` also loads
  `isCallerHrHead()` (from `daily-errand/page.tsx`). Pass to a new client component
  `RequestForms`: `leaveTypes` (all active), `hourlyLeaveTypes` (`allow_hourly` only, as in
  `hourly/page.tsx`), `workSettings`, `perDiemAllowed`, `locale`. Replace
  `<RequestTypeTabs active="daily" /><LeaveRequestForm …/>` with `<RequestForms … />`.
- New `app/[locale]/(app)/request/_components/RequestForms.tsx` (`'use client'`): reads `form`
  from `useSearchParams`, renders the tabs + select + the selected form with `key={formKey}` so a
  switch always remounts. Hourly with no `hourlyLeaveTypes` shows the existing
  `hourly-unavailable` note (move that markup from `hourly/page.tsx`).
- `RequestTypeTabs.tsx`: becomes a client component taking `active` + `onSelect`. Desktop tabs
  become `<button type="button">`s with `role="tab"` / `aria-selected` inside a
  `role="tablist"` (keep `aria-label`), **same look as today** (folder tabs merging into the
  card) and the same `data-testid`s (`request-type-tabs`, `request-tab-<key>`). Arrow keys
  move between tabs (Radix-free is fine; respect RTL: in Farsi, ← goes to the next tab).
- `RequestTypeSelect.tsx`: controlled by `value` + `onChange` (no router, no transition), keep
  `data-testid="request-type-select"`. Option values become the form keys.
- Form heading: each form card starts with an `<h2 data-testid="request-form-heading">` holding
  the tab's name (`request.tabs.<key>`), on every width. Remove the phone-only heading block from
  `RequestTypeTabs` (now covered). Keep the card corner rules (tabs supply the top corners; the
  card keeps `rounded-t-none`).
- The four form components keep their props and logic. Remove each page wrapper's own
  `PageHeader` / `RequestTypeTabs` use. Leave the forms where they are (`hourly/`,
  `daily-errand/`, `errand/` folders); only the `page.tsx` files change, to redirects. Each
  form's submit button gets a `data-testid` if it lacks one (`daily-submit`,
  `daily-errand-submit`, `errand-submit`; `hourly-submit` exists).
- `app/[locale]/(print)/layout.tsx`: update the comment that names the old screens.

**Don'ts**
- Don't keep or restore values when switching (owner decision: clear).
- Don't fetch anything on tab switch. Every form's data comes from the page load.
- Don't change the request-writing server actions or SQL.

### Task 7 — Tests for the one-page Request

- Update e2e specs that open the old routes or the tabs (grep `tests/` for `request/hourly`,
  `request/daily-errand`, `request/errand`, `request-tab-`, `request-type-select`): go to
  `/request?form=hourly` (etc.) or click the tab. Files known to match: `_helpers.ts`,
  `approval`, `calendar`, `cancel-approved`, `errand`, `hourly`, `hr-role`, `leave`,
  `replacement`, `request-edit`, `settings`, `signature-personal-info`, `touch-fields`,
  `trip-correction` (most only use `/request?form=1&all=1`, which must keep working unchanged).
  Also grep for the test ids `request-type-heading` (replaced by `request-form-heading`) and
  `hourly-unavailable` (moves into the hourly tab, keep the id).
- New `tests/e2e/request-one-page.spec.ts` (use the throwaway-user pattern of the existing specs):
  1. Type into the daily leave reason, switch to Hourly work errand, switch back: the reason is empty.
  2. Each tab's submit button text equals the table in Task 1 (English run; one Farsi check).
  3. A tab switch sends no server request: listen to `page.on('request')` around the click and
     allow only `/stats/` requests.
  4. `/request/daily-errand` lands on `/request?form=daily-errand` with that tab selected.
  5. Back after two tab switches returns to the previous tab.
  6. Phone width (375 px): the select switches forms the same way.
- Unit: `tests/unit/daily-errand-own-travel.test.tsx` still passes (fix imports only if needed).

### Task 8 — Warm the app after each deploy + flag a stale gateway

Files: `deploy/liara/ci-deliver-release.sh`, `tests/deploy/liara-deliver.test.sh`,
`docs/DEPLOY-LIARA.md`. (Not `apply-release.sh`: it is installed by hand on the VM as
`/usr/local/sbin/bj-liara-apply`, so repo edits don't reach it.)

- In the `apply` mode, after the existing public health check: run on the VM (through the
  script's existing `vm` helper)
  `curl -s -o /dev/null --max-time 30 --resolve bjeng.app:443:127.0.0.1 https://bjeng.app/login`
  and the same for `/home` (signed out → its redirect; that is fine, it loads the server code).
  Failures here only print a warning; they never fail the deploy.
- Then fetch the `/login` headers the same way. If they contain `Connection: close`, print a
  GitHub warning line (`::warning::Liara gateway still sends Connection: close — the running
  Caddy has an old Caddyfile; restart the gateway (docs/DEPLOY-LIARA.md)`). Warning only.
- Extend `tests/deploy/liara-deliver.test.sh` (it fakes ssh/curl): the warm-up requests are made
  after apply; a warm-up failure doesn't fail; the warning is printed when the fake header has
  `Connection: close` and not otherwise.
- `docs/DEPLOY-LIARA.md`: one short paragraph on both.

### Task 9 — Check everything, then document

1. `node scripts/audit-gate.mjs`, `npm run lint`, `npx tsc --noEmit`, `npm run test:unit`,
   `npm run test:deploy` (needs Docker), `npm run build`. All green.
2. Production build check: `npm run build && npm start` (or the dev server for e2e), signed out:
   `curl -sI localhost:3000/home` → one 307 to `/login`; `/en/home` → `/en/login`; the `/login`
   HTML preloads exactly two `.woff2` fonts and no `.ttf`.
3. e2e: **write and update the specs, but don't run them.** The local DB holds the real roster
   and the e2e global setup rewrites the admin's settings there; the lead runs them on the
   isolated stack in L2. Do run `npx playwright test --list` to prove the specs parse.
4. Screenshots (dev server, signed in or via the CLAUDE.md "UI check without a login"
   temporary page, deleted afterwards): Request page desktop + phone, Farsi + English, one per
   tab, showing the heading and the submit button. Save under `docs/design-review/2026-12-12-request-one-page/`.
5. Docs:
   - `docs/CHANGELOG.md`: a dated entry (one Request page, submit names, redirects, fonts,
     timing log, deploy warm-up).
   - `docs/TASKS.md`: remove the Farsi prefetch redirect item; add "lead: review branch
     `perf/request-one-page`, then Part C".
   - `CLAUDE.md` Gotchas, one line each: request forms are one page with client tabs
     (`?form=`, switching clears); redirects use `localeRedirect`; `perf` log lines
     (`BJ_PERF_LOG=0` off, labels never carry user data).
   - `docs/AGENT-LOG.md`: newest-first entry per its template: what changed, what was run, what
     failed or was skipped, anything left.
6. Final report to the owner (in chat): commits (hash + title), test results with counts, anything
   you changed from this plan and why, anything not done.

---

## Part C — lead / owner only (not for the builder)

- **L1 — Switch on gateway keep-alive.** ✅ Done 2026-12-12 22:26 UTC. `caddy validate` first,
  old copy saved on the VM as `/var/tmp/Caddyfile.loaded-until-2026-12-12` (revert = copy over
  `/opt/bj-erp/liara/Caddyfile` + restart gateway). Watch for stall reports from Iran.
- **L2 — Review the builder's branch** against this plan + CLAUDE.md, run the checks, fix what's
  wrong, then `/wrap-up` (PR → owner's "merge" → deploy).
- **L3 — Measure after deploy (Task 10 checklist below).**
- **L4 — Caddy mount** (infrastructure: `apply-release.sh` refuses releases that change
  `docker-compose*.yml` / `liara/Caddyfile`, so this is a manual apply): mount the `liara/` folder
  instead of the single file, or reload Caddy as part of a manual infra apply. Until then:
  restart the gateway after any Caddyfile change (CLAUDE.md gotcha).
- **L5 — HTTP/2** (`protocols h1 h2`, the 2026-11-24 speed spec step 1b): a manual infra apply, a
  few days after L1 with no stall reports, then a test from an Iranian mobile network and the
  office network. Canada may stall (owner: Iran first). HTTP/3 not now.
- **L7 — Installed-app start address:** `app/manifest.ts` `start_url: '/'` → `'/home'` saves one
  redirect per app launch. Before changing it: confirm on a real token that the middleware's
  FR-34 locale rule covers what the root page's backstop does, and add `id: '/'` so installed
  apps keep their identity (the manifest has no `id` today).
- **L6 — If still slow** after all this: the remaining time is the phone network's distance and
  quality. Report numbers to the owner (Liara region / plan).

### Task 10 — lead's measuring checklist (after deploy)
- From this Mac: `curl -w` first byte for `/login`, `/home` (signed out, expect 1 redirect), and the
  sequential `/login` + files fetch (compare: before L1 ~14 s / 18 connections, after L1 ~5 s /
  1 connection; fonts now ~2 files, ~200 KB).
- Live Request page in the browser: tab switch makes no network request; buttons named.
- VM: `docker logs --since 1d bj-erp-app-1 | grep '^perf '` → median / p95 per label.
- Umami after 7 days vs targets: TTFB p75 < 1.0 s (was 2.30 s), FCP p75 < 1.8 s (was 2.76 s),
  LCP p75 < 2.5 s (was 3.31 s); INP / CLS stay good. The network share may make TTFB miss its
  target; the `perf` log shows what's left on the server.

## Not planned
- The Umami recorder (191 KB, loads `lazyOnload` after the page). INP is good; revisit only if
  INP p75 passes 200 ms.
- A loading screen or background prefetch for the old separate pages (replaced by Task 6).
