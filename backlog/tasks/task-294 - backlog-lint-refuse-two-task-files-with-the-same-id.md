---
id: TASK-294
title: 'backlog-lint: refuse two task files with the same id'
status: In Progress
assignee:
  - Seyag B
created_date: '2026-11-29T22:18:00Z'
labels:
  - bin
dependencies: []
priority: medium
ordinal: 294000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Two lanes filed different tasks as TASK-282 on 2026-11-29, 25 minutes apart (bf3985e security-sweep, eb458d1 claude-usage). `bash tests/store-lint.sh` exited 0 on the store holding both, so nothing caught it; it was found by eye while re-listing tasks. The later one became TASK-293.

Fix: backlog-lint collects each `id:` across `backlog/tasks/*.md` (the only dir it reads, `plugins/seyag/bin/backlog-lint:151`; this store has no completed/archive dir) and fails naming every path that shares an id. Probe: a fixture store with two files `id: TASK-7` fails with both paths named; distinct ids pass.<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 backlog-lint fails on a duplicate id, naming every file that carries it
- [ ] #2 probe covers duplicate (fail) and distinct (pass); positive control: the 2026-11-29 store shape
<!-- AC:END -->
