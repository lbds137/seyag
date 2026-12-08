---
id: TASK-372
title: >-
  pr-ci-wait: a startup_failure run superseded by a newer run of the same
  workflow on the same SHA still trips CI_GATE_STARTUP_FAILURE
status: Done
assignee: []
created_date: '2026-12-07T20:05:00Z'
updated_date: '2026-12-08T18:49:00Z'
labels:
  - pr-ci-wait
  - ci
dependencies: []
priority: medium
ordinal: 372000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Seen 2026-12-07 on PR #636 during a GitHub Actions outage. Probes run 47901026380 died with `startup_failure`. GitHub refuses `gh run rerun` for such runs ("cannot be retried"), so the PR was closed and reopened, which started fresh runs (Probes 47905885741) on the same head SHA. The re-armed `pr-ci-wait 636 --sha <sha>` still printed `CI_GATE_STARTUP_FAILURE` for the dead run 47901026380 and exited, while the new runs were pending.

Cause, from reading the code (not runtime-confirmed): `parse_gate_state` in `plugins/seyag/bin/pr-ci-wait` (~L529) lists every `startup_failure` run for the SHA, with no check for a newer run of the same workflow.

Fix shape: per workflow name, ignore a `startup_failure` run when a newer run (higher id or later `created_at`) of that workflow exists for the SHA. Probe row: a startup_failure run plus a newer pending run of the same workflow keeps waiting. Also fix the sentinel's "Rerun with: gh run rerun" hint, which a startup_failure run refuses: say to push, run `gh pr update-branch`, or close and reopen the PR.
Same outage, second symptom (PR #636, merged 62736c4c): a CodeQL default-setup run (event `dynamic`, id 47900740380) stayed `queued` with no jobs from 19:29Z on, and GitHub refuses both cancel and rerun for it. The automerge job in `.github/workflows/claude-code-review.yml` takes the latest run per workflow on the head SHA, so it waited on that run until its 40-minute timeout. Closing and reopening the PR did not start a new CodeQL run; `gh pr update-branch --rebase` (a new head SHA) did. Fix shape for this half: name `update-branch` as the remedy in the timeout message, and in pr-ci-wait flag a run queued with no jobs for over ~15 min.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-08: pr-ci-wait half shipped in #651 (0.3.304); #651 review lows 1-7 follow up in unit t372c (workflow_id+event key, skipped runs never supersede, stuck-lookup memo, hint wording). Still open: the review workflow's timeout message (.github/workflows/claude-code-review.yml, around line 260) should name the fresh-run fallback (push a commit; gh pr update-branch --rebase when the base moved). It changes the review workflow, so it ships as its own hand-merged PR.

2026-12-08: review-workflow half shipped in this PR (0.3.307): the automerge 40-minute timeout message names the fresh-run fallback (push a commit; gh pr update-branch --rebase when the base moved). pr-ci-wait half: #651 (0.3.304) + #653 (0.3.306).
<!-- SECTION:NOTES:END -->
