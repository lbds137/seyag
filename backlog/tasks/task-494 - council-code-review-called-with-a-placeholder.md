---
id: TASK-494
title: >-
  council code_review gets called with a placeholder instead of the diff text
status: Done
assignee: []
created_date: '2026-12-20T11:46:08Z'
labels:
  - skills
  - mining
dependencies: []
priority: low
ordinal: 494000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1201-01, approved by the owner on 2026-12-20 (relayed by the the coordinator session). Counts and probes are the sweep's, not re-checked here. The council skill has no line saying to pass the diff inline.

Reply to the coordinator with "w1201-01 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".

Closed 2026-12-22: shipped in 600ed978 (#846). The council skill says that `code` takes the diff text itself, and none of its examples shows a placeholder any more.
<!-- SECTION:DESCRIPTION:END -->
