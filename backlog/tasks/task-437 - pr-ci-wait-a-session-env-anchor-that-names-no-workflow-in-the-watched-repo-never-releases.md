---
id: TASK-437
title: 'pr-ci-wait: a session-env anchor that names no workflow in the watched repo never releases'
status: To Do
assignee: []
created_date: '2026-12-14T16:06:30Z'
labels:
  - bins
  - pr-ci-wait
  - paper-cut
priority: medium
type: bug
ordinal: 437000
---

## Description

Factory paper cut (owner priority 2026-12-14). `SYG_CI_ANCHOR` / `SYG_CI_REVIEW` / `SYG_CI_AUTOMERGE_JOB` are usually set in a project's `.claude/settings.json` env, so every watcher a session arms inherits its home repo's values, including a watcher on a PR in another repo (`cd <other repo> && pr-ci-wait N`). When the other repo has no workflow with the anchor's name, `parse_gate_state` (plugins/seyag/bin/pr-ci-wait) never sees `anchor_complete`, and the watcher prints `anchor not done` heartbeats until its timeout although every check, the review and the automerge job have finished. Observed 2026-12-14: a cross-repo PR merged while its watcher still reported `pending: none; anchor not done; review done` at 10 minutes.

Fix shape (engineering call at implementation): when the configured anchor (or review workflow) matches no workflow in the watched repo (`gh api repos/{owner}/{repo}/actions/workflows`, by `name`), say so once at startup and fall back to the no-anchor quiet-window rule for that run; and/or read per-repo config from the watched repo's own settings rather than the caller's env. A repo-scoped override must stay a generic knob.

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 An anchor name absent from the watched repo's workflows is reported at startup and does not leave the watcher waiting past the repo's real completion (probe: a fixture repo whose workflow list lacks the anchor releases via the fallback).
- [ ] #2 A present anchor keeps today's anchor rule unchanged (existing probes stay green).
- [ ] #3 The same check covers SYG_CI_REVIEW (a review workflow absent from the repo does not hold the gate).
<!-- AC:END -->
