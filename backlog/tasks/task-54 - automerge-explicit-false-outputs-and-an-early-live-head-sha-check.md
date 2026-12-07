---
id: TASK-54
title: 'automerge: explicit false outputs and an early live head-SHA check'
status: Done
assignee: []
created_date: '2026-11-21T04:55:00Z'
labels:
  - ci
  - automerge
  - review-follow-up
dependencies: []
priority: low
ordinal: 54000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Follow-ups from the outside review of #362 (TASK-10, merged ff338d6), relayed by the machine-management session 2026-11-20. Both in .github/workflows/claude-code-review.yml, automerge job:
1. The live-state step writes ready=true only (case arm in the `Read the live draft state` step), and the `Merge` step writes merged=true only; write ready=false / merged=false explicitly on the other paths instead of leaving the outputs empty, so downstream `== 'true'` checks and logs read plainly.
2. Read the PR's live head SHA early in the job (next to the live draft read) and stop with a clear log line when it differs from the reviewed SHA, before the up-to-40-minute checks wait. `gh pr merge --match-head-commit` stays the final guard.

**Candidate implementation (2026-12-07, Gemma driver demo):** uncommitted in the main checkout's linked worktree `.claude/worktrees/gemma-demo` (branch `worktree-agent-gemma-demo`), 15+/4- in `.github/workflows/claude-code-review.yml`, actionlint clean. Its core is right: it adds the ready=false arm, plus an early head-SHA check step that gates Wait and Merge with `if:`. Not yet reviewed against these three open points:
- merged=false is written only on the draft path, not on every non-merge path.
- An empty `gh` read is logged as "SHA changed".
- A SHA change ends the job green with a warning; decide whether it should fail instead.
Keep that worktree until this lands (commit it to its branch before any cleanup).
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in 0.3.281 (#627). The three open points were settled as follows:
- (a) merged: the job output is `steps.merge.outputs.merged || 'false'`, so every green non-merging path (draft hold, moved head) reads `false`; a red job publishes no outputs and downstream reads `''` there.
- (b) empty read: the new `Read the live head commit` step tests the empty read in its own case arm, placed before the `$SHA` arm, and exits 1 with its own error.
- (c) moved head: green. Concurrency `cancel-in-progress` means the new head's run reviews and merges it, so failing this run would add a red X with no information.
Wait and Merge are gated on `steps.head.outputs.current == 'true'`; `--match-head-commit` stays the final guard. The probe now runs 20 assertions, all green; mutants m1 (drop ready=false), m2 (SHA arm first) and m3 (head step after the wait) each fail exactly their matching assertion. Gemini r1 review: one medium and three lows, all applied before the PR.
<!-- SECTION:FINAL_SUMMARY:END -->
