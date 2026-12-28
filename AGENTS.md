# BJ working guide

@PROJECT-RULES.md

Read [PROJECT-RULES.md](PROJECT-RULES.md) first, then the newest three entries in
[the journal](docs/AGENT-LOG.md) and [open work](docs/TASKS.md). Read domain docs as needed.
Never read or search docs/archive/ unless the owner asks. See [product](docs/PRODUCT.md),
[design](docs/DESIGN.md), [ERP screens](docs/ERP-UI.md) and [security](docs/SECURITY.md).

## Scope and permissions

- BJ is a mobile-first manufacturing app for HR, Sales and ERP. Keep Farsi first, right to left,
  and support English. Show Jalali dates, store Gregorian dates. Enforce access in Postgres.
  Check supabase/schema.sql for current definitions. Applied migrations are frozen.
- Keep each change in a separate linked worktree and branch. Follow the planning tiers in
  PROJECT-RULES.md. Check the current branch, base, status and untracked files before editing.
- A push to main can deploy to Liara. Obtain separate authorization for commits, pushes, PRs,
  merges, deployments, deletes, sends, permission changes, spending and live operations.
  Approval to test covers only temporary resources created for that run.
- Delegate only on request. One lead integrates approved work and writes the journal for the team.
  Workers have separate worktrees and disjoint files. They never commit, push, deploy or update
  shared logs. Reviewers are read-only. These rules also apply to local agents and wrap-up commands.

## Verification

- Use the [verify skill](.agents/skills/verify/SKILL.md). For code run `npx tsc --noEmit`,
  `npm run lint` and `npm run test:unit`. Before merge also check `node scripts/audit-gate.mjs`
  and `npm run test:deploy`. Investigate failures and report anything blocked.
- Use synthetic data only. Never sign in on production or the shared :3501 restore, copy its
  employee data or credentials, or use local-stack.sh clone for verification. Do not copy env files.
  Operational examples in PROJECT-RULES.md are outside verification.
- Done means the relevant checks passed, the verify skill was used and the report lists gaps.

## Continuity

- Keep unfinished work resumable. Use the handoff skill in this worktree. Run kit can-save before
  writing .handoff/state.md after each owner decision and commit, before long steps (over ten
  minutes), before agent batches and before pausing. Preserve feedback verbatim. Keep .handoff/
  private and ignored. Never include secrets, employee or customer data.
- On resume check the branch, changes, saved plan, latest attempts and running processes.
  Keep partial work. Avoid duplicate jobs. Saved approvals do not carry over.
- After the same correction twice use the learn skill. Prefer a regression check where possible.
- Before finishing every session the lead records the team's work, tests, dead ends, live actions
  and remaining gaps in docs/AGENT-LOG.md, newest first. Keep this public record free of private data.

<!-- BEGIN:nextjs-agent-rules -->

## This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->
