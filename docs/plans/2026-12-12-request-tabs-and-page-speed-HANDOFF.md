# Handoff prompt — paste this to the builder agent

You are implementing an approved plan in the repository at `/Users/amir/Workspace/bj`
(Next.js 16 + self-hosted Supabase HR app for an Iranian company; Farsi/RTL by default, English second).

**Read first, in this order:**
1. `/Users/amir/Workspace/bj/CLAUDE.md`: project conventions and gotchas. Its code rules apply to
   you. Its Claude-only workflow does not (subagents, `/wrap-up`, tier sizing, Context7 tool,
   `/start`).
2. `/Users/amir/Workspace/bj/docs/plans/2026-12-12-request-tabs-and-page-speed.md`: the plan.
   Part A is the background. **Part B, Tasks 1–9, is your job, in order.** Part C is not yours.
3. `/Users/amir/Workspace/bj/docs/DESIGN.md` before any UI change.

**Goal:** the four request forms (daily leave, hourly leave, daily work errand, hourly work
errand) move onto one Request page. Switching tabs is instant, makes no server request and
clears the form. Every submit button names its form. Plus fewer redirects, lighter fonts, a
timing log and a post-deploy warm-up, exactly as the tasks describe.

**Hard rules**
- Work only in a new worktree on a new branch:
  `git -C /Users/amir/Workspace/bj worktree add ../bj-perf -b perf/request-one-page main`,
  then in `/Users/amir/Workspace/bj-perf`: `cp -Rc ../bj/node_modules node_modules` and
  `cp ../bj/.env.local .env.local`. Copy that file once; never edit, print or commit any `.env*`
  file. If the plan file is missing in the worktree, read it from the main checkout path above.
- One commit per task, on that branch. **Do not push, merge, open a PR or deploy.**
- Never touch the live server (bjeng.app, the Liara VM, SSH), `deploy/docker-compose*.yml`, any
  `Caddyfile`, `deploy/liara/apply-release.sh`, or the database schema (no migrations).
- Don't run the e2e specs (the local DB holds real people). Write / update them and prove they
  parse with `npx playwright test --list`.
- All user-facing text in both `messages/en.json` and `messages/fa.json`.
- Verify any library API you haven't seen used in this repo against current docs (Next.js 16.4,
  next-intl 4). Don't rely on memory.
- After every task: `npx tsc --noEmit` and `npm run lint` pass, plus the unit tests the task names.
- If the plan is wrong against the code, make the smallest correct change and record it. If a
  step would need anything in Part C or the live server: stop that step and report it.

**Done means** Task 9 is complete: audit gate, lint, tsc, all unit tests, `npm run test:deploy`,
`npm run build` green; the production-build redirect and font checks done; screenshots saved;
CHANGELOG, TASKS, CLAUDE.md (three one-line gotchas) and AGENT-LOG updated on the branch.

**Final report (in chat):**
1. Branch name and worktree path.
2. Each commit: hash and title.
3. Each check run, with pass/fail counts (paste the failing output in full if any).
4. Every place you deviated from the plan, and why.
5. Anything not done or not verified.
