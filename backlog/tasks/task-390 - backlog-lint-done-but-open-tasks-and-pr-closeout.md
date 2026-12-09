---
id: TASK-390
title: 'backlog-lint: flag done-but-open tasks; offer PR closeout for merged PRs that name a fully checked task'
status: To Do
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
Deck Platform's ask (12-09). Add a lint to `backlog-lint` for done-but-open tasks: a task in `In Progress` whose acceptance criteria are all checked, when the task has at least one AC. Message format: `<id>: every acceptance criterion is checked but status is <status>: set it Done or add the open criterion.`

Also offer a PR closeout when a merged PR names a fully checked task (the PR's task is checked off but still open). Check the `seyag:backlog-md` skill for the create step before writing the check.

Filed 12-09 from a Seyag session per Deck's decision. Reply owed to Deck: none.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 backlog-lint reports the done-but-open message for an In Progress task with every AC checked and at least one AC
- [ ] #2 A task with an open AC, or with no AC, is not flagged
- [ ] #3 Probe rows pin the message and the two non-flag cases
<!-- AC:END -->
