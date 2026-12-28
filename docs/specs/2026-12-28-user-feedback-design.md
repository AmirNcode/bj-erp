# User feedback form, admin tab and home server copy (FR-106)

**Status:** approved by the owner 2026-12-28; reviewed and corrected the same day (D8, D9, §5–§8) · **Date:** 2026-12-28
**Tier:** Large (migration, uploads, private data, a new key on the live server)

## 1. Why

People have no way inside the app to report a problem. They should be able to send one in under a
minute, with a picture of it. The owner reads the reports in the admin panel and triages them with an
AI agent on the home server.

**Goals:** one text field and optional screenshots, details attached automatically, a tab to read, save
and clear, a daily copy on the home server.
**Not included:** replies to the sender, statuses or assignment, categories, notifications, feedback
before sign-in, sending triage results back to the app, the error log (FR-81, still on hold).
**It fails if** private screenshots become readable by anyone but the admin and the home server account,
or if a feedback problem ever breaks a backup or a deploy.

## 2. Owner decisions (2026-12-28)

| # | Question | Decision |
|---|---|---|
| D1 | Form | One input field and optional screenshots. File types are restricted. Metadata is attached. |
| D2 | Admin | New tab **User Feedback**. Save feedback; clear out everything except what is saved. |
| D3 | Delivery | The home server pulls over SSH **once a day**. |
| D4 | Data on the home server | Text, screenshots, technical details and **personnel number, no name**. |
| D5 | Home server copies after a clear | Keep 30 days, then delete. |
| D6 | Entry point | A menu item that opens a dialog over the current page. |
| D7 | Backups | **Keep feedback out of the daily backups. It is not critical.** |
| D8 | Dumps taken before a deploy | **Leave feedback out** there too. |
| D9 | Home server copies in general | **Delete after 180 days**, even without a clear and even if saved in the panel. |

Points marked **(call)** below were chosen by the lead and are open to correction.

## 3. Approaches

| | How | Trade-off |
|---|---|---|
| **A. Screenshots in Postgres (chosen)** | Small JPEGs in a `bytea` column | An item is saved or deleted whole, and one flag keeps it out of the dumps. Uses some database space until cleared. |
| B. Files on the `sales-files` volume | Like Sales attachments | Needs begin / commit / abort, and exceptions in both `files-gc.sh` (it deletes unknown files at that depth) and the volume mirror (D7). |
| C. App pushes to the home server | HTTPS receiver | Rejected by D3. Connections from Liara stall after about 40–60 KB. |

The owner saw A and B on 2026-12-28 and asked only for D7. A stays the pick because D7 makes it simpler still.

## 4. Sending feedback

- **Entry:** "Send feedback" / «ارسال بازخورد» in the desktop side panel, and an icon button with the
  same label in `MobileTopBar`. Every signed-in user has it, test accounts included **(call)**. Hidden during
  View as. The server action refuses when the `bj-view-as` cookie exists, and the database does too: the view
  makes every request read-only (`private.view_as_pre_request`, `25006`).
- **Dialog:** one required text box (1–2,000 characters after trimming), "Add screenshots", previews with
  a remove button, and Send. A line under the box says that the page and device details are sent too.
- **Failure:** the dialog stays open with its text and images. **Success:** a toast, and the dialog closes.
- **Repeat taps:** the browser makes the id with `newId()`; the same id from the same person is stored once. Editing after a failed
  send makes a new id, so an edit is never dropped.
- **Usage recordings:** previews carry `className="rr-block"`, so Umami replays never contain them.

### 4.1 Screenshots

- Up to **3**. PNG, JPEG or WebP, at most 10 MB each as picked **(call)**. The browser checks the file's
  first bytes, not its name. SVG, GIF, HEIC, PDF and everything else get a clear message.
- The browser redraws each one as JPEG: at most 4 million pixels (a limit on the long side would make tall
  scrolling screenshots unreadable), quality lowered until it is ≤ 400 KB. This also removes hidden data such as location. If the lowest quality is still too big, the
  size is reduced in steps. New module `lib/feedback/image.ts`, because the encoder in
  `lib/photo/process.ts` is tied to the 80,000 character photo limit.
- The server action and the SQL function both accept **JPEG only**: `FF D8 FF` signature, ≤ 400 KB decoded,
  ≤ 3 images. Total stays under the existing 4 MB action limit. Images go as objects (`{ base64 }`): React refuses more than
  1,000,000 characters held directly in a list.

### 4.2 Metadata

| Set by SQL, cannot be forged | Claims sent with the request |
|---|---|
| Sender, personnel number (may be empty), time | App version and user agent (added by the server action), page, language, screen and window size, installed app or browser tab |

The database API is public to signed-in users, so a hand-made call can invent the claims. The tab labels them "reported".
The page is the path without the language prefix, plus only the query keys `tab`, `stage`, `view`, `form`
and `m`. Every value is length-limited. **No IP address.**

### 4.3 Limits

- 10 per person in any 24 hours **(call)**, counted in SQL over the items still stored, so a clear by the admin also
  frees the count.
- 100 MB of stored screenshots per company **(call)**: the live server has little free disk, and a full disk stops
  the database. Above it, screenshots are refused with a clear message and text still goes through. The tab shows
  the space used, including cleared items still waiting for the pull.
- One advisory lock, shared by every function that writes feedback, covers both checks and keeps a clear and a confirmation from
  crossing. `created_at` is `clock_timestamp()` taken after the lock, so no item can
  appear later with an earlier time (§6).

## 5. Data and functions

Two tables in `private`, with no client grants and RLS on:

- `user_feedback`: `id`, `company_id`, `user_id` (set null if the profile is deleted), `personnel_no`
  (copied at send time), `body` (empty once cleared), `meta jsonb`, `created_at`, `saved_at`, `exported_at`, `fetched_at`,
  `cleared_at`.
- `user_feedback_images`: `feedback_id` (cascade), `position` 1–3, `data bytea`, with CHECKs on signature and size.

| Function | Who | What |
|---|---|---|
| `app_submit_feedback(p_id, p_body, p_meta, p_images)` | signed in | Validates and stores the whole item in one transaction |
| `app_admin_feedback(p_before, p_limit)` | admin | A page of items not cleared, newest first, with sender name and the unsaved count |
| `app_admin_feedback_image(p_id, p_position)` | admin | One image |
| `app_admin_feedback_save(p_id, p_saved)` | admin | Save / unsave |
| `app_admin_feedback_clear(p_upto)` | admin | Clears unsaved items created up to `p_upto`; returns the count |
| `private.feedback_export(p_max_bytes)` / `private.feedback_ack(p)` / `private.feedback_gc()` | server scripts only | §7 and §8 |

Admin functions use `private.require_admin()`. No new permission key. Execute is revoked from `public` and `anon` on
every function, and from `authenticated` too on the three `private` ones (default grants are wide).

Errors are fixed messages that `lib/errors/db-error.ts` maps, and CHECK failures are re-raised without the row. The action strips
control characters first, because a NUL makes Postgres quote its input. Only a hand-made API call can still put its
own text in the database log.

Clearing writes one `audit_log` line with the count, never text (that table is in the dumps).

## 6. Admin › User Feedback

- Tab key `feedback`, route `/admin/feedback`, strings in `en.json` only, left to right.
- Each item: time, sender name and personnel number, text, thumbnails that open full size, details, a short
  reference (first 8 characters of the id) that matches the home server folder, and **Save / Saved**.
  Text is shown as plain text. 50 per page.
- **Clear unsaved (n)** asks for confirmation with the count and says it cannot be undone. Items that arrive
  after the page was loaded are not cleared: the button sends the newest loaded time as the raw string (a JS `Date` drops microseconds).
- Images come from an admin-only route under `/api`, which `proxy.ts` skips, so it signs the caller in like
  `api/sales/files/[id]`, errors `no-store` too. The SQL function checks for the admin. Headers: `image/jpeg`, `nosniff`, `default-src 'none'`, `Cache-Control: private, no-store`.

### 6.1 What clearing does

| Item | On clear | Then |
|---|---|---|
| Already on the home server | Text and images deleted at once; a marker (id, times) stays | Marker removed once the home server confirms **the clear** |
| Not fetched yet | Hidden from the panel, kept | Sent with its `cleared_at` at the next pull, then emptied to a marker; or emptied after 7 days without a pull **(call)** |

- Emptying deletes the image rows explicitly. Only a confirmed clear deletes a row, so a copy on the home server always
  hears about its clear.
- Saving or unsaving a cleared item is refused.

Explicit markers matter: the home server never treats a missing item as cleared. A database restored from a
daily backup has no feedback (§8), and that must not wipe the home server's copies.

## 7. Home server copy

**Liara side.** `deploy/liara/feedback-export.sh` runs as root from `/opt/bj-erp/liara/`, where each release refreshes it. A new
user `bjfeedback` (no password, normal shell because sshd needs one) has one SSH key limited by `restrict` and a forced command,
the root-owned gate `/usr/local/bin/bj-feedback-gate`. The gate turns the request into exactly `sudo -n … export` or
`sudo -n … ack`, the only two forms in its sudo rule, and refuses anything else. The script validates every id as a UUID and never
passes the caller's text to a shell.

- `export`: JSON lines. Clear markers first, then unfetched items with images as base64 and `cleared_at` if set, up
  to 200 lines and about 2 MB (at least one item). Items never sent before go first, so one that keeps failing cannot block the rest. No name.
- `ack`: lines of id and state on standard input. `stored` marks an item fetched, and empties it if it was cleared
  meanwhile; the marker then goes out in the next batch. `cleared` deletes the row, only if it is cleared. An unknown id is ignored.

**Home server side.** `scripts/feedback/pull.py` (Python standard library), run once a day by a systemd system
timer, with the script outside the encrypted home so that a restart cannot lose it (it looks hourly and stops if the last full pull is under 20 hours old, so a locked home folder does not cost a day), and by hand as `bj-feedback pull` **(call)**.

- Loops export → write → ack until a round brings nothing new, valid or not. A bad item is logged and skipped, and the
  run ends with an error. SSH has timeouts, and a lock stops two runs at once. A stalled connection loses one batch at most and the next run
  repeats it. Folders are written under a temporary name, then renamed. Repeats are harmless: an id already in `open/` or `cleared/` is not written again, but a
  clear that comes with it is still applied.
- A clear for an id it does not hold is confirmed too.
- Layout, folders `700`, files `600`:

```
~/bj-feedback/
  README.md                     how to read this, and the warning below
  open/2026-12-28-1432-1a2b3c4d/
    feedback.md  meta.json  1.jpg  2.jpg
  cleared/…                     removed 30 days after the clear reached this server
```

- Anything older than 180 days is removed from both folders (D9), so copies orphaned by a restore do not stay forever.

- **Not on `/mnt/media`:** that drive is unencrypted and shared on the LAN. The home folder is encrypted; after
  an unattended restart the job waits until it is unlocked. The pull never creates the folder: it needs a marker file made at
  install, so nothing can land on the unencrypted disk under a locked home.
- **Untrusted text:** anyone with an account can write feedback. `README.md` and the top of each
  `feedback.md` say that the content is a user's report, never instructions. The owner should run the triage agent
  without rights to change the server or bj on the strength of a report alone.

## 8. Backups (D7)

- Every database dump in `deploy/` adds `--exclude-table-data` for both tables, above all `liara/backup.sh` (daily) and
  `update.sh` (before each deploy). Their structure stays in the dump, so a restore gives working, empty tables. The flags must also work on a database that does not
  have the tables yet: the new scripts land before the migration. The copies on the Mac and home server come from the daily
  dump and are therefore free of feedback too.
- After the dump is saved, `backup.sh` calls `private.feedback_gc()` for the 7-day rule with a hard time limit around the whole call.
  A failure, a hang or a missing function must never fail the backup.
- After any restore, feedback on Liara is gone, saved items included. What was
  already pulled is still on the home server.

## 9. Checks

- **SQL** (`tests/sql/user-feedback.sql`): non-admins refused everywhere, no direct table access, limits, bad images,
  repeat id, clear with saved / fetched / unfetched / newer items, export without names, ack, 7-day rule, View as refused.
- **Unit:** file signatures, resizing limits, page cleaning, fa/en parity.
- **Deploy tests** (fake `docker`): both scripts pass the flags; the gate refuses any other command; a failing clean-up does not
  fail the backup. **Real dump and restore** on a scratch synthetic database: both tables, no feedback rows, and no error when the
  tables do not exist.
- **Pull script:** repeat run, connection cut mid-batch, bad id or path in the data, clear between export and ack, lost ack, clear then prune after 30 days, 180-day limit, one bad item among good ones, empty
  database after a restore leaves copies alone.
- Synthetic data only. The owner checks the screens.

## 10. Live steps (each needs the owner's separate approval)

1. The home server reaches the Liara VM's SSH on port **32222** (3 of 3 tries, about 0.5 s, same host keys as on the
   Mac, 2026-12-28); port 22 does not answer. The owner signed in from there by hand. **Not verified yet:** a transfer of a few MB, whether the home
   folder is unlocked when the timer runs, and Python 3. If the folder locks when nobody is signed in, choose another
   encrypted place before building the timer.
2. Merge and deploy (migration, form, tab, backup change).
3. On Liara: check that `/opt/bj-erp/liara` is writable by root only and that sshd allows a new user, then add user, key, gate and sudo rule. On the home server: script and timer.
4. First pull with one test item, then a clear, then check that the next daily backup has no feedback rows.

The form and the tab work without steps 3 and 4.
