---
id: TASK-390
title: 'backlog-lint: flag done-but-open tasks; offer PR closeout for merged PRs that name a fully checked task'
status: Done
assignee: []
created_date: '2026-12-09T00:00:00Z'
labels:
  - backlog-lint
dependencies: []
priority: medium
ordinal: 390000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A consumer session's ask (12-09). Add a lint to `backlog-lint` for done-but-open tasks: a task in `In Progress` whose acceptance criteria are all checked, when the task has at least one AC. Message format: `<id>: every acceptance criterion is checked but status is <status>: set it Done or add the open criterion.`

Also offer a PR closeout when a merged PR names a fully checked task (the PR's task is checked off but still open). Check the `seyag:backlog-md` skill for the create step before writing the check.

Filed 12-09 from a Seyag session per the owner's decision.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 backlog-lint reports the done-but-open message for an In Progress task with every AC checked and at least one AC
- [x] #2 A task with an open AC, or with no AC, is not flagged
- [x] #3 Probe rows pin the message and the two non-flag cases
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #713 (`3b9782c6`, 2026-12-13; claude-review PASS `a353eb93`, cloud run `b390-a353eb9365-20261213T182506Z` green): added the done-but-open check (`SYG_BACKLOG_DONE_OPEN_STATUSES`, default `In Progress`, `off` disables) to `plugins/seyag/bin/backlog-lint` and merged-PR backlog closeout offers (`offer:` line, exit 1) to `plugins/seyag/bin/pr-closeout`, registered the knob in `plugins/seyag/config/knobs.tsv` (`user-ceiling: 249`) + `docs/config.md`, and pinned the behaviors in `tests/backlog-lint.probe.sh` (`17a`–`17h`), `tests/pr-closeout.probe.sh` (`11`–`14`), and `tests/store-lint.probe.sh`. Also folded PR #498 backlog-lint carried lows (paired quote stripping via `_unquote`, `completed/`/`archive/` unscanned docstring note).
<!-- SECTION:FINAL_SUMMARY:END -->
