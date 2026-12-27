---
id: TASK-620
title: 'lossy-pipe guard: a launch after a wait loop that ran out of tries, and two false blocks'
status: To Do
assignee:
  - Seyag
created_date: '2026-12-27T16:45:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 620000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From another session's weekly sweep, 2026-12-27; an engineering decision made there, not by the owner. The "gate verdict thrown away before a launch" check fired 311 times in the week. Their runs were on main 5a9b8acc, not re-checked here. Fix in this order.

- [ ] A loop that runs out of tries and then launches anyway passes: block it (the real gap).
- [ ] A launch word that only gets `--help` is wrongly blocked.
- [ ] A bounded wait loop that exits on failure is wrongly blocked.
<!-- SECTION:DESCRIPTION:END -->
