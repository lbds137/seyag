---
id: TASK-438
title: 'event bundle: migrate cohorts 2 and 3 of python-hosted Bash hooks'
status: In Progress
assignee:
  - seyag
created_date: '2026-12-14T16:15:20Z'
updated_date: '2026-12-17T18:56:00Z'
labels:
  - hooks
  - performance
dependencies:
  - TASK-344
priority: high
ordinal: 438000
---

## Description

Follow-up to TASK-344 (owner ruling 2026-12-03: hook overhead is high priority, fleet-wide). PR #685 built the event bundle and moved cohort 1 (5 hooks); Bash calls dropped 16% hook CPU in one same-window bench pair. The rest of the python-hosting Bash hooks still fork a fresh interpreter per call. #685's body lists them:

- Cohort 2 (single invocation): quoted-cmdsub-guard, recursive-rm-guard, broad-walk-guard, session-url-gate, local-suite-guard, worktree-branch-guard, push-tree-guard, temporal-marker-guard, backlog-priority-guard, pr-merge-review-check, ask-pretext-guard, handback-live-task-gate.
- Cohort 3 (multi-invocation + reminders): grep-escaped-dollar-guard, python-heredoc-edit-guard, upstream-submission-guard, lossy-pipe-guard, long-job-chain-guard, live-checkout-guard, env-print-guard, pr-body-ref-gate, pr-monitor-reminder, ask-pretext-reminder.
- Stays a fork: private-term-guard (its probe pins the bash-side prefilter).

The #685 PR estimated about 0.8–1.0 s CPU saved per Bash call once all cohorts move (unverified extrapolation from cohort 1).

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each cohort-2 hook has a `lib/checks/<hook>.py` module and `runner: python` in events.json, with a fork-vs-bundle equivalence row (rc, stdout, stderr) in `tests/event-bundle.probe.sh` or the hook's own probe
- [ ] #2 Same for cohort 3; hooks that run more than one python invocation per call are folded into one module or recorded as staying forks with the reason
- [ ] #3 Before/after numbers from `bash tests/hook-overhead-bench.sh --runs 5`, same window, recorded in the PR body and here
- [ ] #4 The #685 carried lows that touch event_bundle.py (next-pr-lows.md #685 rows) are folded or dispositioned in the first PR
<!-- AC:END -->
