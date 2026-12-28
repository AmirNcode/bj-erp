# User Feedback (FR-106) Implementation Plan

> Steps use checkboxes for tracking. Who builds, and any commit, needs the owner's word first (PROJECT-RULES.md). Workers never commit; only the lead edits `messages/*.json` and the shared docs.

**Goal:** Signed-in people send a short report with screenshots; the admin reads, saves and clears them; the home server gets a daily copy.

**Architecture:** Two `private` tables reached only through SQL functions hold text and small JPEGs. A server action submits, an admin tab manages, and both kinds of dump skip the rows. The home server pulls JSON lines through a forced-command SSH key and confirms what it stored.

**Tech Stack:** Next.js server actions and route handler, Postgres 15 functions, bash, Python 3 standard library. No new packages.

**Spec:** `docs/specs/2026-12-28-user-feedback-design.md` (approved 2026-12-28). Plan reviewed by Codex the same day; corrections are in. Branch `feat/user-feedback`, worktree `../bj-feedback`.

## Global Constraints

- Limits: body 1–2,000 characters; ≤ 3 images; picked file ≤ 10 MB (10,485,760); stored image ≤ 400 KB (409,600); 10 items per person per 24 h; 100 MB (104,857,600) of images per company.
- Picked types PNG, JPEG, WebP by first bytes. Stored type JPEG only.
- Never store an IP address. Never export a name.
- Feedback text and images never appear in errors, app logs, `audit_log` or any dump.
- Form strings in `fa.json` and `en.json` (namespace `feedback`); tab strings in `en.json` under `admin.feedback` only.
- Follow `docs/DESIGN.md`: tokens, no `shadow-*`, tabs from `lib/ui/tabs.ts`, `pending` on save buttons.
- Synthetic data only, through the verify skill. No live server action in any task.
- Read the matching guide in `node_modules/next/dist/docs/` before writing Next.js code.
- "Checkpoint" = tests green, then a local commit **by the lead, only if the owner allowed commits**. Never push.

## Review Focus

1. Send is retried after a dropped connection: one item is stored, and the text and images stay in the dialog until it succeeds (Tasks 1, 4).
2. A tall scrolling screenshot (1080 × 8000) stays readable (Task 3).
3. Farsi text keeps its half-spaces (U+200C) and line breaks; emoji count as one character on both sides (Tasks 1, 3).
4. The session ends while the dialog is open: a clear message, nothing lost (Task 4).
5. The home server's disk fills mid-write: no half folder, no confirmation, and the next run repeats the item (Task 7).

## Order

1 → 3 → 4 → 5 (4 and 5 both touch `messages/en.json`). 2 and 6 need only 1. 7 needs 6. 8 is last.

---

### Task 1: Database

**Files:**
- Create: `supabase/migrations/20261228120000_user_feedback.sql`, `tests/sql/user-feedback.sql`, `tests/sql/user-feedback-race.sh`
- Modify: `supabase/schema.sql` (generated), `lib/supabase/types.ts` (by hand)

**Produces:**

| Function | Returns |
|---|---|
| `public.app_submit_feedback(p_id uuid, p_body text, p_meta jsonb, p_images text[])` | `void`; images are base64 without a prefix |
| `public.app_admin_feedback(p_before timestamptz default null, p_limit int default 50)` | `jsonb`: `{items, newest, next, unsaved, image_bytes}`; item = `{id, created_at, name, personnel_no, body, meta, images: [1,2], saved}`; `newest` / `next` are timestamps with microseconds or null |
| `public.app_admin_feedback_image(p_id uuid, p_position int)` | `text` base64, null when missing or cleared |
| `public.app_admin_feedback_save(p_id uuid, p_saved boolean)` | `void` |
| `public.app_admin_feedback_clear(p_upto timestamptz)` | `integer` cleared |
| `private.feedback_export(p_max_bytes int default 2000000)` | `setof text`, one JSON object per row |
| `private.feedback_ack(p jsonb)` | `integer`; `p` = `[{"id","state":"stored"\|"cleared"}]` |
| `private.feedback_gc()` | `integer` emptied |

Export rows: `{"type":"cleared","id","cleared_at"}`, then `{"type":"item","id","created_at","cleared_at","personnel_no","body","meta","images":[base64]}`.
Errors: `feedback: invalid input` (22023), `feedback: daily limit` and `feedback: storage full` (P0001), `not found` (P0002), `admin only` (42501).

- [ ] **Step 1: Write `tests/sql/user-feedback.sql`** with the `pg_temp` helpers of `tests/sql/admin-panel-v2.sql`, plus `hooked` from `tests/sql/view-as.sql` for `anon` and View as (own transaction, rolled back). Fixtures: admin, manager, two employees, an inactive person, and **a second company with its own admin and feedback**. One `expect` per line:
  - submit: stores body, number and images; second call with the same id by the same person keeps one row; also when the person is already at the daily limit; the same id by another person → 22023
  - submit: body of spaces, 2,001 characters, 4 images, a PNG, 409,601 bytes, invalid base64 → 22023; 2,000 emoji → ok
  - submit: 11th in 24 h → daily limit; images above 104,857,600 → storage full, while text only still works (insert the filler rows directly)
  - submit: unknown `p_meta` keys dropped, long values cut; during View as (through `hooked`) → 25006; as `anon` and as an inactive person → refused
  - the other company: its admin cannot list, open, save or clear this company's items, and neither counts nor used space include them
  - a deleted sender: the item stays readable, with the number and no name
  - no private text in errors: a marker string in body, meta or a broken image never appears in the message, detail or hint
  - every `app_admin_*` as employee and manager → 42501; `select` on both tables and `execute` on the four `private` functions as `authenticated` → 42501
  - admin list: newest first, `next` pages without gaps, cleared items absent
  - clear: saved stays; item newer than `p_upto` stays; fetched item keeps a row with null body and no image rows; unfetched item keeps its content; one `audit_log` row (`feedback.clear`, entity `user_feedback`, `after = {"count": n}`)
  - save or unsave on a cleared item → P0002
  - export: no name anywhere; markers first; one 1.2 MB item returned even with `p_max_bytes = 1`; an item exported but not acked comes after items never exported
  - export: 201 small items → 200 rows, the last one in the next call; a marker never confirmed does not block newer ones
  - ack `stored`: item leaves the export; cleared between export and ack → emptied, and its marker is in the next export
  - ack `cleared`: deletes a cleared row; does nothing to a row that is not cleared; unknown id ignored
  - gc: cleared and unfetched for 7 days → emptied, marker stays; 6 days → untouched
- [ ] **Step 1b: Write `tests/sql/user-feedback-race.sh`** (separate sessions, like `erp-automations-race.sh`): clear against ack `stored`, both orders → content always gone; two submits at the 10th place and at the 100 MB edge → only one stored.
- [ ] **Step 2: Run both on a synthetic scratch database** (verify skill §3). Expected: fails, function does not exist.
- [ ] **Step 3: Write the migration.** Tables as in spec §5, with `primary key (feedback_id, position)`, RLS on, no policies, no grants. Decisions the tests do not show:
  - Every function that writes (submit, save, clear, export, ack, gc) first takes the same `pg_advisory_xact_lock(hashtextextended('user_feedback', 0))`, so no two can interleave.
  - Submit then looks for the id, then sets `created_at := clock_timestamp()`, then checks both limits.
  - All functions are `security definer set search_path = ''`. Admin ones use the company that `private.require_admin()` returns in **every** query, counts and used space included. Execute on the five `public` ones is granted to `authenticated`.
  - Submit validates everything itself and turns any data or constraint error into `feedback: invalid input`, without detail.
  - `p_meta` is rebuilt from: `page` 300, `locale` 5, `app_version` 64, `user_agent` 400, `screen` 20, `window` 20, `display` (`browser` or `standalone`).
  - "Emptying" nulls `body`, `meta`, `personnel_no`, `user_id` and deletes the image rows. One helper `private.feedback_empty(p_ids uuid[])`, used by clear, ack and gc. A clear resets `exported_at`.
  - `encode(…, 'base64')` adds line breaks: strip them. Export returns at most 200 rows, sets `exported_at` on items and markers, and orders both by `exported_at nulls first, created_at`.
  - `revoke all … from public, anon` on every function, plus `authenticated` on the four `private` ones.
- [ ] **Step 4: Run both tests.** Expected: every line `PASS`.
- [ ] **Step 5: Regenerate `supabase/schema.sql`** from the scratch database, keep only this feature's hunks, add the five `public` functions to `types.ts`. `npx tsc --noEmit` passes. Checkpoint.

### Task 2: Keep feedback out of the dumps

**Files:**
- Modify: `deploy/lib/common.sh`, `deploy/liara/backup.sh:12`, `deploy/update.sh:123`, `deploy/remote-job.sh:100`, `deploy/bj-deploy:534`
- Create: `deploy/lib/feedback-gc.sh`
- Test: `tests/deploy/feedback-backup.test.sh`

**Produces:** `BJ_DUMP_SKIP`, a bash array in `common.sh`: `(--exclude-table-data=private.user_feedback --exclude-table-data=private.user_feedback_images)`.

- [ ] **Step 1: Write the test** with a fake `docker`, like `files-gc.test.sh`. Assert: `backup.sh` passes both flags to `pg_dump`; every `pg_dump … -Fc` line in `deploy/` uses `BJ_DUMP_SKIP` (a grep, so a new dump cannot forget it); the clean-up runs after the dump file has its final name; `backup.sh` still exits 0 and prints the dump path when the clean-up fails **or never returns** (a fake `docker` that hangs, limit lowered to 1 s by `BJ_FEEDBACK_GC_SECONDS`).
- [ ] **Step 2: Run** `bash tests/deploy/feedback-backup.test.sh`. Expected: FAIL.
- [ ] **Step 3: Add the array to all four `pg_dump` calls.** The last two do not run on Liara today; one rule everywhere is simpler. `feedback-gc.sh` follows `files-gc.sh` and sets `lock_timeout='5s'` and `statement_timeout='60s'`. As its last step before printing the path, `backup.sh` runs it as `timeout -k 5 "${BJ_FEEDBACK_GC_SECONDS:-90}" bash ./lib/feedback-gc.sh || echo "feedback-gc failed (ignored)" >&2`.
- [ ] **Step 4: Run it again, then `npm run test:deploy`.** Expected: PASS.
- [ ] **Step 5: Real dump, synthetic database:** `pg_dump` with the flags → restore into a second scratch database (known ACL messages of this image: `docs/DEPLOY-LIARA.md`): both tables exist, 0 rows, `app_submit_feedback` works. Repeat on a database without the tables: exit 0. Record the output for the journal. Checkpoint.

### Task 3: Images, details and the server action

**Files:**
- Create: `lib/feedback/image.ts`, `lib/feedback/meta.ts`, `lib/actions/feedback.ts`
- Modify: `lib/errors/db-error.ts`, `messages/fa.json` and `messages/en.json` (`dbErrors`)
- Test: `tests/unit/feedback-image.test.ts`, `tests/unit/feedback-meta.test.ts`, `tests/unit/feedback-action.test.ts`

**Produces:**

```ts
// image.ts (browser)
export const MAX_SCREENSHOTS = 3, MAX_PICKED_BYTES = 10_485_760, MAX_STORED_BYTES = 409_600;
export function sniffImage(head: Uint8Array): 'png' | 'jpeg' | 'webp' | null;
export function fitArea(w: number, h: number, maxPixels: number): { width: number; height: number };
export function encodeToLimit(encode: (maxPixels: number, quality: number) => Promise<Blob>): Promise<Blob | null>;
export type Screenshot = { base64: string; previewUrl: string };
export function prepareScreenshot(file: File): Promise<{ ok: true; value: Screenshot } | { ok: false; reason: 'unsupported' | 'tooBig' }>;
// meta.ts
export const MAX_BODY = 2000;
export type FeedbackClientMeta = { page: string; locale: string; screen: string; window: string; display: 'browser' | 'standalone' };
export function feedbackPage(pathname: string, search: string): string;
export function cleanBody(raw: string): string;   // control characters out, \n and \t kept, trimmed
export function bodyLength(s: string): number;    // code points, same as char_length()
// actions/feedback.ts
export function submitFeedback(input: { id: string; body: string; images: string[]; client: FeedbackClientMeta }): Promise<{ ok: true } | DbErrorResult>;
```

- [ ] **Step 1: Write the tests.**
  - `sniffImage`: real headers of the three types; null for GIF, SVG text, PDF, HEIC, `RIFF…WAVE` and an empty array
  - `fitArea(1080, 8000, 4_000_000)` → about 735 × 5443; `fitArea(800, 600, 4_000_000)` unchanged
  - `encodeToLimit`: tries 4, 3, 2 and 1.2 million pixels, each at quality 0.85, 0.75, 0.65, 0.55; returns the first ≤ 409,600; null when none fits
  - `feedbackPage('/en/sales/x', '?tab=a&q=secret&m=1')` → `/sales/x?tab=a&m=1`; only `tab`, `stage`, `view`, `form`, `m` with values matching `[A-Za-z0-9_-]{1,64}`
  - `cleanBody('\u0000می\u200cروم\nدو ')` → `'می\u200cروم\nدو'`; `bodyLength('😀')` → 1
  - action: refused with the `bj-view-as` cookie and without a session; more than 3 images or non-JPEG base64 (not starting `/9j/`) refused before the database; so are broken base64 and an image over 409,600 decoded bytes; an unexpected database error logs its code only, never the message; `app_version` and `user_agent` come from the server, not the input
  - `dbErr` maps the three `feedback:` messages and never reaches `console.error`
- [ ] **Step 2: Run** `npx vitest run tests/unit/feedback-*`. Expected: FAIL.
- [ ] **Step 3: Implement.** Files are processed one after another. Every exit releases the canvas and object URLs, and the result must really be `image/jpeg`. The action logs only the error code for an unmapped database error. Paint white before drawing (JPEG has no transparency). Shrink the canvas to 0 afterwards, as `lib/photo/process.ts` does for iOS.
- [ ] **Step 4: Run the tests.** Expected: PASS. Checkpoint. (Real phone decoding is checked in Task 8.)

### Task 4: The form

**Files:**
- Create: `components/feedback/SendFeedback.tsx` (button, `variant: 'side' | 'bar'`), `components/feedback/FeedbackDialog.tsx`
- Modify: `MainNav.tsx` (above Help), `MobileTopBar.tsx` (before the logo), `messages/fa.json`, `messages/en.json`
- Test: `tests/unit/feedback-dialog.test.tsx`, `tests/unit/main-nav.test.tsx`

**Consumes:** Task 3; `newId()` from `lib/erp/uuid.ts`; `useViewAs()`.

Copy (`feedback`):

| Key | fa | en |
|---|---|---|
| `open` | ارسال بازخورد | Send feedback |
| `body` | مشکل یا پیشنهاد خود را بنویسید | Describe the problem or your suggestion |
| `add` | افزودن تصویر صفحه | Add screenshots |
| `hint` | حداکثر ۳ تصویر، PNG، JPEG یا WebP، هر کدام تا ۱۰ مگابایت | Up to 3 images, PNG, JPEG or WebP, 10 MB each |
| `notice` | نام شما، نشانی این صفحه و مشخصات دستگاه هم ارسال می‌شود. | Your name, this page's address and device details are sent too. |
| `send` | ارسال | Send |
| `sent` | بازخورد شما ثبت شد. ممنون! | Feedback sent. Thank you! |
| `unsupported` | این نوع فایل پذیرفته نمی‌شود. | This file type isn't accepted. |
| `tooBig` | این تصویر بیش از حد بزرگ است. | This image is too large. |
| `remove` | حذف تصویر | Remove image |

- [ ] **Step 1: Write the tests:** Send disabled for a blank body; a refused send keeps text and previews; an unchanged retry uses **the same id**, and any edit after a failed send makes a **new id** (a lost answer may duplicate a report, but never drops the edit); success closes, clears and makes a new id; a fourth image is refused; previews carry `rr-block`; the page is captured when the dialog opens; no button during View as; the side button has `nav-link`, `nav-label` and a `title` (narrow rail).
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement.** `accept="image/png,image/jpeg,image/webp"`. Revoke preview URLs on remove and close. A thrown action (lost connection) shows the general error and keeps everything. The bar button is an icon with an `aria-label`, at least 40 px.
- [ ] **Step 4: Run the tests and the messages parity test.** Expected: PASS. Checkpoint.

### Task 5: Admin › User Feedback

**Files:**
- Create: `app/[locale]/(app)/admin/feedback/page.tsx`, `FeedbackList.tsx` and `ClearFeedback.tsx` beside it, `lib/actions/admin-feedback.ts`, `app/api/feedback/[id]/[n]/route.ts`
- Modify: `AdminTabs.tsx` (after `signIns`), `lib/admin/types.ts`, `messages/en.json`
- Test: `tests/unit/admin-feedback.test.tsx`, `tests/unit/feedback-image-route.test.ts`

**Produces:** `getFeedback(before: string | null)`, `setFeedbackSaved(id: string, saved: boolean)`, `clearFeedback(upto: string)`; types `FeedbackItem` and `FeedbackPage`, matching Task 1.

- [ ] **Step 1: Write the tests:** Save and Unsave update the row and the count; "Load more" keeps the **first** page's `newest` as the clear limit; thumbnails point to the route; `newest` reaches `clearFeedback` as the unchanged string; the confirmation shows the unsaved count; the button is disabled at 0; no number shows "—"; `<b>x</b>` renders as text; the reference is the first 8 characters of the id. Route: 200 with the exact JPEG bytes for the admin; 401 signed out, 404 for an error, a bad id or `n` outside 1–3, and every answer has `no-store`, `nosniff` and `default-src 'none'`.
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement.** Tab label key `admin.tabs.feedback` = `User Feedback`. Plain `<img>`, never the Next.js image optimizer (it would cache a private picture). The list loads its own data in the browser (changed after the Codex review: no report stays in the page cache). Times through `formatPersianConsentTimestamp`. Confirmation text: "Clear {n} unsaved feedback items? Saved ones stay. This cannot be undone here. Home server copies are removed 30 days later." Details are headed "Reported by the browser". Show used space as "{x} of 100 MB for screenshots".
- [ ] **Step 4: Run the tests.** Expected: PASS. Checkpoint.

### Task 6: Liara export and gate

**Files:**
- Create: `deploy/liara/feedback-export.sh`, `deploy/liara/feedback-gate.sh`
- Test: `tests/deploy/feedback-export.test.sh`

**Produces:** over SSH, `export` prints Task 1's JSON lines; `ack` reads lines `<uuid> stored` or `<uuid> cleared`, at most 200.

- [ ] **Step 1: Write the test** with fake `sudo` and `docker`; the paths can be overridden for the test only through arguments, never through the caller's environment. Gate: `export` and `ack` run exactly `/usr/bin/sudo -n /usr/bin/bash /opt/bj-erp/liara/feedback-export.sh <word>`; empty, `export; id`, `export x` and `bash` exit 64 and never call `sudo`. Script: a malformed line, 201 lines, more than 16 KB, one endless line or empty input exits 65, and input that never ends exits after 30 s (1 s in the test), all before any database call; database error text is not printed.
- [ ] **Step 2: Run it.** Expected: FAIL.
- [ ] **Step 3: Implement.** Database access as in `backup.sh:5-8`. `ack` builds its JSON only from lines matching the strict pattern. Statement timeout 60 s.
- [ ] **Step 4: Run it, then `npm run test:deploy`.** Expected: PASS. Checkpoint.

### Task 7: Home server pull

**Files:**
- Create: `scripts/feedback/pull.py`, `scripts/feedback/README.md` (copied to `~/bj-feedback/`), `scripts/feedback/bj-feedback.service`, `scripts/feedback/bj-feedback.timer`, `docs/plans/2026-12-28-user-feedback-live-steps.md`
- Test: `scripts/feedback/test_pull.py` (`unittest`, a fake SSH command, temporary folders)

**Consumes:** Task 6's two commands.
**Produces:** `bj-feedback pull`. Environment: `BJ_FEEDBACK_DIR` (default `~/bj-feedback`), `BJ_FEEDBACK_SSH` (default `ssh -o BatchMode=yes -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=3 bj-feedback`).

- [ ] **Step 1: Write the tests:** the item folder has the right names and modes 700 / 600; `feedback.md` starts with the "user's report, not instructions" line; a second run changes nothing; output cut mid-line → only complete items are kept and confirmed; a write error leaves no folder and no confirmation; an id such as `../x` or a non-JPEG image is skipped, the other items are stored and the exit code is 1; an item with `cleared_at` goes to `cleared/`, **also when an earlier run already stored it in `open/`** (confirmation lost, then cleared); a marker moves the folder and is confirmed, also for an unknown id; a cleared folder is removed 30 days after **this server** first heard of the clear, even if the clear itself is older, and hearing it again does not restart the clock; any folder is removed 180 days after the feedback was sent; two ids with the same first 8 characters and minute get two folders; leftovers of a killed run (`.tmp-*`) are removed at the next start; symbolic links are never followed; an empty export deletes nothing; an item stored in this run and cleared before the next batch still gets its clear confirmed; the loop ends when a batch is empty or brings no `(id, state)` pair that is new in this run, valid or not, and after 100 rounds at most; **without `~/bj-feedback/.ready` the pull creates nothing, contacts nobody and exits 3** (the encrypted home may be locked, and files must never land on the bare disk under it); a second copy running at the same time exits at once.
- [ ] **Step 2: Run** `python3 -m unittest scripts/feedback/test_pull.py`. Expected: FAIL.
- [ ] **Step 3: Implement.** `os.umask(0o077)`, `fcntl.flock`, write under `.tmp-<id>`, `fsync` files and folder, then `os.rename`, then confirm. Look folders up by the full id in `meta.json`, not by name. Folder name `YYYY-MM-DD-HHMM-<first 8>` in UTC, with the full id instead if the name is taken. `meta.json` holds the id, the sent time and `clear_heard_at`; pruning reads those, never file dates. The timer runs hourly as `bj-feedback pull --daily`, which does nothing if the last full pull was under 20 hours ago: one pull a day, and a locked home or a dropped connection is retried within the hour.
- [ ] **Step 4: Run the tests.** Expected: PASS.
- [ ] **Step 5: Write the live-steps file** from spec §10. It installs the gate as root (`install -o root -g root -m 755`), the exact sudo rule and the exact `authorized_keys` line, and checks that no folder above the script is writable by others. A release does not update the gate. Then: each command, a check after it and how to undo it. It creates the folder and `.ready` once, with the home unlocked, and checks that the timer runs when nobody is signed in (a user timer needs a login or lingering). It says that every step needs the owner's separate approval. Checkpoint.

### Task 8: Prove it and write it down

- [ ] **Step 1: Side by side:** `npx tsc --noEmit`, `npm run lint`, `npm run test:unit`, `npm run test:deploy`, `node scripts/audit-gate.mjs`. All pass.
- [ ] **Step 2: Sandbox** (`node scripts/erp-e2e.mjs --demo --serve`): `2001` sends text and 3 images in Farsi at 375 px; `1001` is refused at `/admin/feedback` and at the image address; `admin` sees, saves and clears; View as shows no button. Try a 1080 × 8000 screenshot and a 12-megapixel photo. The owner checks the look and a real phone afterwards, wherever they choose.
- [ ] **Step 3: End to end on the sandbox database,** with a small test-only stand-in for SSH that calls the two SQL functions in the database this run created: export → pull into a temporary folder → clear → pull → the folder is in `cleared/`.
- [ ] **Step 4: Docs:** `REQUIREMENTS.md` (FR-106), `DATA_MODEL.md`, `PERMISSIONS.md` (who can read feedback, what the home server holds), `SECURITY.md`, `DEPLOY-LIARA.md` (what the dumps skip, what a restore loses), `CHANGELOG.md`, `TASKS.md` (live steps), `AGENT-LOG.md`, and one PROJECT-RULES.md line: any new dump command must use `BJ_DUMP_SKIP`.
- [ ] **Step 5: Stop** for the owner's word on review, PR and merge.
