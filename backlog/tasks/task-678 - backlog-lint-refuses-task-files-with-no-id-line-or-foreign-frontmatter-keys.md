---
id: TASK-678
title: backlog-lint refuses task files with no id line or foreign frontmatter keys
status: To Do
assignee: []
created_date: '2027-01-01T21:52:00Z'
labels: []
dependencies: []
priority: medium
type: bug
ordinal: 676000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Observed 2027-01-01: Seyag B round-8 commit 3b4f0277 landed task-673 and task-674 with frontmatter keys state/assigned/tags and no id line (backlog.md schema is id/status/assignee/labels). The CLI renders both ids empty (TASK-TASK-), reports one duplicate-id group, and blocks ID-based commands store-wide until hand repair; task list still works, so the break is silent until an id command is needed. store-lint passed on the landing push, so the gap is real: backlog-lint should refuse a task file whose frontmatter lacks id or carries foreign keys; the pre-push task-id check cannot catch it (an empty id gives it nothing to compare). Repair of the two files belongs to Seyag B (its live files; no automatic doctor --fix per the backlog-md skill).
<!-- SECTION:DESCRIPTION:END -->
