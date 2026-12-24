---
id: TASK-569
title: 'backlog-md skill: say how a task waiting on the owner is written'
status: Done
assignee: []
created_date: '2026-12-23T22:46:00Z'
updated_date: '2026-12-24T02:27:00Z'
labels:
  - docs
dependencies: []
priority: medium
ordinal: 569000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Asked for by another session on this machine. The backlog-md skill names no form for "waiting on the owner", so such waits are prose and cannot be listed. Wanted text:

- a Deferred task waiting on the owner carries the trigger `owner:<question or action>`
- a task that is not Deferred carries a `blocked_on` entry `owner:"<question or action>"`
- it is written as the thing the owner does or decides; a wait on a session, a job or a date keeps its `event:`, `task:` or `after:` form
- a project may collect these across repos, oldest first, and never drops one for its age

First check which trigger forms `plugins/seyag/bin/backlog-lint` accepts: the skill must not teach a form the lint refuses.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The skill states the owner: form for a Deferred task and for one that is not Deferred
- [x] #2 backlog-lint passes a store holding each documented form
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Done in #934. backlog-lint passes a store with every documented form (tests/backlog-lint.probe.sh, case 16b2), and an edit with the pinned CLI (1.55.3) keeps both fields.
<!-- SECTION:NOTES:END -->
