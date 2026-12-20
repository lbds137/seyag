---
id: TASK-387
title: 'pipe-status guard: ask on `cmd | filter; …$?` with pipefail off'
status: Done
assignee: []
created_date: '2026-12-09T04:39:00Z'
updated_date: '2026-12-20T13:50:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 387000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Candidate #6 from TASK-380's inventory (split out of TASK-380 AC#2 on 2026-12-08). With pipefail off, which is the tool shell's default (probed: `false | tail -1; echo $?` prints 0), `cmd | <filter>; echo …$?` reads the filter's exit status, not cmd's. The 7-day corpus had 392 hits. A seeded sample of 25, read by hand, found 21 misreads: the label names the upstream command, e.g. `npm run build | tail -3; echo build-exit=$?`. The other 4 were not misreads: 2 used `grep -c`/`grep -v grep`, where the filter's rc was the point, and 2 were parser hits on a pipe inside `<(… | sort)`. That is over TASK-380's correctness threshold (>= 3). The full measurement is in TASK-380's notes.

Build: a PreToolUse guard that asks (or blocks) on `cmd | filter; …$?` and `var=$?` / `[ $? …` reads when pipefail is off. Its message points to `set -o pipefail` or `${PIPESTATUS[0]}`. It skips pipes inside process substitution and a final `grep -c`/`grep -q` stage. Before building, check the overlap with lossy-pipe-guard, which already blocks filters on commit/push and job-runner output, so the `git push | tail` shapes are covered there.

Deferred 2026-12-08 by owner direction (no new Anthropic units before the 2026-12-13 weekly reset). Promote when: the next seyag build slot after that reset, or sooner if a misread exit status causes an incident.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Overlap with lossy-pipe-guard measured on the 7-day replay (hits it already blocks vs new)
- [x] #2 Guard with components.tsv toggle and probe rows: ask on the misread shape; pass process-substitution pipes, a final `grep -c`/`grep -q` stage, and commands with `set -o pipefail` or `PIPESTATUS`
- [x] #3 Sampled replay FP rate in the PR body; a core.md § Lossy steps cut of only the prose the guard enforces (net negative bytes)
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L145.1 lossy-pipe-guard: Credit only a segment-leading set -o pipefail (or document the exemptions) on the next lossy-pipe-guard touch (TASK-387). [plugins/seyag/hooks/lossy-pipe-guard.sh:919,:954 PIPEFAIL_SET is still a text search over `before`, so subshell-confined and later `set +o pipefail` and echoed text stay exempt]
- L146.5 lossy-pipe-guard: Work the five #764 lows (segment-scoped status reads, conditional-exit groups, PIPESTATUS shape, case sensitivity, "$?" anchor) on the next lossy-pipe-guard touch (TASK-387). [plugins/seyag/hooks/lossy-pipe-guard.sh:976 LAUNCH_EXTRA and the rule-5 status logic; Known gaps (:70,:115) name substitution cases but not the intervening-command status read, the conditional-exit group, ...]

2026-12-20: shipped in #806 (0.3.348, merged 2faefa2a) as pipe-status-guard, a BLOCK (not ask: the rewrite is mechanical and the shape is too frequent to prompt on). AC#1: of 325 hits over 7 days, lossy-pipe-guard blocked 33. AC#3: replay blocked 356 of 60,013 calls; 15 sampled: 12 misreads, 2 deliberate, 1 ambiguous; no core.md cut (the guard enforces none of that prose). The lossy-pipe-guard leftovers above and the #806 lows are carried in the carried-lows file.
<!-- SECTION:NOTES:END -->
