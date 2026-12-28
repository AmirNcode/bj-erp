---
description: Orient on bj (branch, worktree, last log entry), then handle the request
argument-hint: [what you want — fix X / how does X work / build X]
---

Session start: bj (Iranian manufacturer ERP: Next.js + self-hosted Supabase, Farsi/RTL, Liara).

Orient before acting. Keep it to a few quick checks:
1. Read AGENTS.md and PROJECT-RULES.md. Follow its read order: newest 3 entries of docs/AGENT-LOG.md, then
   docs/TASKS.md. Other docs only when the task touches them.
2. Run `git status`, `git branch --show-current` and `git worktree list`. Tell me which
   branch/worktree you're in and whether that matches the work I'm asking about
   (feature work often lives in ../bj-* worktrees).
3. Reply with a 3-line status: branch, last thing logged, anything uncommitted or half-done.
4. Below the status, write "How I read it:" - one line restating my request as a concrete goal,
   then "Assuming:" with the 1-3 choices you made that I didn't state. Example:
   How I read it: fix Home showing the old leave balance after an approval.
   Assuming: balance is stale (not wrong in the DB); bug is in the Home cache, not the ledger.
   Then start the work in the same reply.
   Instead, stop after these lines and wait for my OK when the work deletes, merges, pushes,
   deploys, adds a migration, changes permissions/RLS, or is Large tier.
   Ask a question only when the answer changes what you'd do and the repo can't answer it.

Then handle my request based on what kind it is:
- "How does X work": read the code and answer with file:line refs. Change nothing.
- "Fix X": find the root cause first (reproduce it or point to the exact line), then make
  the smallest fix that follows the conventions in PROJECT-RULES.md (RLS, Gregorian dates in the DB,
  fa+en strings). Add or update a test and run the relevant Vitest/Playwright tests.
- "Build X": check docs/specs/ for an existing spec, size it with the Small / Medium / Large
  tiers in PROJECT-RULES.md "Working agreements", tell me the tier, and confirm scope in a few
  bullets before writing code.

Before finishing any session that changed something, add the AGENT-LOG.md entry PROJECT-RULES.md requires.

Rules: check library APIs with Context7. Don't commit, push or deploy unless I ask.
Don't touch .env* files or production (Liara/bjeng.app). Ask only when blocked. Otherwise
pick sensible defaults and say what you picked.

If no request is given below, do the orientation, report status, and wait.

My request: $ARGUMENTS
