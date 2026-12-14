---
id: TASK-143
title: 'probe-red-check: follow-ups from the PR #400 review'
status: Done
assignee: []
created_date: '2026-11-24T17:52:00Z'
updated_date: '2026-12-14T06:19:05Z'
labels:
  - probe-red-check
  - tests
dependencies: []
priority: low
ordinal: 143000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The six low findings from the review of PR #400 (TASK-82: --expect and --both), deferred there and collected here.
1. No probe case runs --both with --expect, so the WRONG REASON path inside --both (exit 1) is untested.
2. An option given after the positionals (`probe-red-check PROBE --expect X`) prints bare usage, or "no such probe: --expect". Add a reason line naming the misplaced option, and consider accepting options anywhere or a `--` separator.
3. In --both, a failed worktree add on a later probe exits before the summary line, so the earlier probes' verdicts are lost.
4. The TERM trap only runs after the probe's `$(...)` returns, so a TERM during a long probe is deferred and case 12 can pass falsely.
5. Fixed in PR #401: TASK-139's text named a machine-local job wrapper.
6. HEAD_SHORT is empty on an unborn HEAD (a repo with no commits), which leaves a blank in the output.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Items 1, 2, 3, 4 and 6 are each fixed with a probe case, or ruled out with the reason recorded here
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #741 (merged `d1f7ce65fa13150865f2a266d69749620ea6f29a`; also folded PR #545 carried lows 1–2):
- Item 1: added `--both --expect` match (exit 0) and standard `FAIL:` `WRONG REASON` (exit 1) cases in `tests/probe-red-check.probe.sh` alongside existing bracket-form case `8c`.
- Item 2: accepted options anywhere before `--`, added `--` separator, guarded `-*` base refs, and added explicit stderr reason lines for unknown options after positionals and wrong single-mode positional counts.
- Item 3: `run_at_base` returns `1` with `BASE_VERDICT=INCONCLUSIVE` on `git worktree add` failure; single mode still exits `2`, while `--both` preserves earlier verdicts, continues remaining probes, prints the summary line, and keeps exit `1` precedence over exit `2`.
- Item 4: replaced foreground `$(...)` with async `exec setsid` + `wait` + `kill_child` so `TERM`/`INT`/`HUP` interrupt immediately and clean the child process group and temporary worktree; replaced `false-passes` in both single-mode and `--both` TERM cases with strict `rc = 143` and `< 6 s` assertions.
- Item 6: fell back to `HEAD (unborn)` when `git rev-parse --short HEAD` fails or is empty, pinned by an isolated orphan-branch fixture.
<!-- SECTION:FINAL_SUMMARY:END -->
