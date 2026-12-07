---
id: TASK-371
title: 'dispatch-spec-ledger-gate: accept an extensionless slash-bearing path citation (bin scripts)'
status: To Do
assignee: []
created_date: '2026-12-07T19:30:00Z'
labels:
  - hooks
  - delegation
dependencies: []
priority: low
ordinal: 371000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The cite check in `plugins/seyag/hooks/dispatch-spec-ledger-gate.sh` accepts a backtick span or a slash-bearing `path/to/file.ext[:line]` token. Extensionless bin scripts (`plugins/seyag/bin/brief-fields:208`) fail it, although they are as precise a citation as a `.sh` path. Seen 2026-12-07 on the t370 spec: the row blocked twice until the path was put in backticks. The workaround is cheap and documented, so this is a precision gap, not a hole.

Fix shape: accept a slash-bearing token whose last segment has no extension when it carries a `:LINE` suffix (keeps prose like `and/or` from counting), plus a probe row in `dispatch-spec-ledger-gate.probe.sh` for both the accepted and the still-refused forms.
<!-- SECTION:DESCRIPTION:END -->
