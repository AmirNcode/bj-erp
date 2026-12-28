One line per upkeep job: when it was last done, what changed, and what is left.

| Job | Last done | Before → after | Left |
|---|---|---|---|
| Flaky tests | 2026-12-28 | `erp-formulas`: 2 failures in 5 runs → 0 in 25. `request-one-page`: 1 failure in 5 → 0 in 10. `hr-role`:468: 3 failures in 5 → 0 in 5. | 49 other browser tests passed 5 or more times each. Not covered: `leave`, `department`, `hr-leave-corrections`, `bulk-import`, `accrual`, `view-as`, `hr-role` "needs both the manager and HR", SQL tests, deploy tests. `trip-correction` ran once only. Out-of-date specs are listed in `docs/TASKS.md`. |
| Dead code | never | | |
| Hostile input | never | | |
| Finished switches | never | | |
| Slow checks | never | | |
| App size | never | | |
| Packages | never | | |
| Docs | never | | |
