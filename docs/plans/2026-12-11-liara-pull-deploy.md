# Plan — Liara deploy: the VM pulls the release (push stays as fallback)

**Tier:** Medium (CI workflow + one script + a deploy test; no migration, no permission or RLS change, nothing installed on the VM by hand). Owner approves this plan before any code.
**Branch / worktree:** `fix/liara-pull-deploy` in `../bj-pull-deploy` (from `main`).

## Why

Run 48823002756 (PR #49) was cancelled at the 25-minute `deploy` limit: `scp` pushed the 134 MB
release into the VM at ≈ 14 KB/s. Measured 2026-12-11 (AGENT-LOG): transfers **into** the VM from
abroad ≈ 10 KB/s; downloads **started by the VM** are fast but throttled per connection — the VM's
`curl` of the real artifact from GitHub's storage ran at 44 KB/s on the first connection and took
19 s for all 134 MB on the second. A single `scp` cannot resume or switch connection; a pull with
"drop slow connections and resume" can.

## Design

1. **Build job:** in addition to the existing zipped `liara-release` artifact (kept: fallback and
   checksum source), upload `release.tar` on its own with `actions/upload-artifact` `archive: false`
   (artifact name = `release.tar`, retention 3 days). Expose `artifact-id` as a job output, and the
   `release.tar` SHA-256 (from `release.sha256`) as a second output.
2. **Deploy job** (`permissions: actions: read` for this job only), new script
   `deploy/liara/ci-deliver-release.sh <sha>` replaces the inline `scp` lines:
   - **Pull phase (≤ 10 min):** loop: ask the REST API
     `GET /repos/{repo}/actions/artifacts/{id}/zip` with `GITHUB_TOKEN`, **don't follow** the
     redirect, take the signed blob URL (valid ~10 min). Over SSH as `bj-deploy`, send the URL on
     **stdin** (never argv: it would show in `ps`) to a short inline command:
     `curl --fail -C - --speed-limit 100000 --speed-time 20 --max-time 300 -o incoming/<sha>.tar`.
     A slow or dropped connection ends that attempt; the next attempt gets a fresh URL and resumes
     at the bytes already on disk (`-C -`). Stop when the file size equals the expected size.
   - **Checksum:** CI writes `incoming/<sha>.sha256` itself over SSH from the build output. The
     download never supplies its own checksum, so a corrupt or swapped file fails in
     `bj-liara-apply` (unchanged) before anything is extracted.
   - **Fallback phase (≤ 12 min):** if the pull did not finish, download the zipped artifact on the
     runner (today's `download-artifact`) and `scp` it as today. Log which path delivered.
   - Then `sudo -n /usr/local/sbin/bj-liara-apply <sha>` and the health check, as today.
   - The script prints only sizes, timings and the path used; never the signed URL or token.
3. **Job limit:** 35 min (review: 10 pull + 12 push + ~3 apply + setup did not fit in 25, so the limit could land inside `bj-liara-apply`); `Apply release` has its own 10-minute step limit.
4. **Leftovers:** the script deletes `incoming/*.tar` / `*.sha256` older than 1 day for other SHAs
   before starting (the cancelled run left a 21.7 MB `3cef1ca….tar`).

## Tasks

0. **Spike — done 2026-12-11:** download-artifact docs: `archive: false` artifacts are stored and
   served as the raw file (no zip). Real run from this Mac against the VM (as root, scratch dir,
   deleted): the existing zipped artifact, 134 MB, pulled in 63 s, checksum matched. The pull also
   checks size + checksum, so an unexpected zip only means a fallback push.
   Original note: **Spike (no commit):** confirm the REST `…/artifacts/{id}/zip` endpoint returns the **raw**
   `release.tar` bytes for an `archive: false` artifact (one throwaway `workflow_dispatch` run on
   the branch with deploy disabled, or the docs). If it returns a zip anyway, keep one artifact and
   unzip on the VM with `python3 -m zipfile` instead (VM has no `unzip`). Record the answer here.
1. **Test first** — `tests/deploy/liara-deliver.test.sh`: fake `ssh`, `scp`, `curl` on `PATH`
   that record calls; cases: (a) pull succeeds first try → no `scp`; (b) first attempt slow, second
   resumes → `-C -` used and a fresh URL fetched; (c) pull never finishes → fallback `scp` runs;
   (d) signed URL never appears in stdout/stderr or any argv recorded by the fakes; (e) sha256 file
   written from the build output, not downloaded; (f) old leftovers removed, current SHA kept.
2. **Script** `deploy/liara/ci-deliver-release.sh` (bash, `set -euo pipefail`, same `SSH_ARGS` as
   today) until the test passes.
3. **Workflow** `.github/workflows/deploy-liara.yml`: second upload step + job outputs; deploy job
   `permissions`, env (`GITHUB_TOKEN`, artifact id, sha256, size), call the script; the zipped
   `download-artifact` step moves inside the fallback (only runs when needed).
4. **Docs:** `docs/DEPLOY-LIARA.md` (how a release reaches the VM, fallback, how to read the log
   line), CHANGELOG, CLAUDE.md gotcha line (replace the one added 2026-12-11), TASKS.
5. **Checks:** `npm run test:deploy`, `node scripts/audit-gate.mjs`, lint, unit. Then `/wrap-up`
   (review). Real proof only comes from the next push to `main`: its log must show which path
   delivered and the time; watch the first run.

## What can go wrong (and the answer)

| Risk | Answer |
|---|---|
| Download direction throttled too on a bad day | Fallback push; deploy is slower, not broken |
| GitHub / Azure storage blocks Iranian addresses (sanctions) | Same fallback; the log names the path, so it is visible |
| Signed URL expires mid-download | Each attempt asks for a fresh URL; `-C -` resumes |
| Corrupt / swapped download | Checksum comes from CI over SSH; `bj-liara-apply` refuses a mismatch before extracting |
| Artifact expired (re-running a run older than 3 days) | Rebuild by re-running the whole workflow (as today) |
| Token or URL leaking into logs | URL on stdin, never printed; token only on the runner; test (d) |
| Two deploys at once | Unchanged: `concurrency: liara-main` + the apply lock |

## Out of scope

Changing `bj-liara-apply`, the sudo rule or anything on the VM; making the release smaller
(possible later: the app image is most of the 134 MB); a mirror on another host (e.g. object storage
inside Iran) — only if GitHub's storage turns out unreachable from the VM.
