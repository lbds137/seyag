---
id: TASK-601
title: >-
  claude-role refuses to write a file that is not marked as a role file unless a
  create flag says so
status: To Do
assignee: []
created_date: '2026-12-26T01:15:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 601000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
First check how unmarked files are treated today; that case has not been run. Red test first: a notes file with no marker and --set status=x is refused and the file is unchanged; the same with the create flag gets marked. Evidence from the field: a notes file under roles/ carried session markers (syg_role true) and surfaced as its own session in the session listing; the marker decides (plugins/seyag/bin/claude-role:452) and a role write would put the marker back (plugins/seyag/bin/claude-role:802-812). Tests in the claude-role probe. Filed from the coordinating session, 2026-12-25.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Unmarked file plus a session-field write is refused and the file bytes are unchanged
- [ ] #2 The same write with the create flag marks the file and succeeds
- [ ] #3 Marked role files behave exactly as before
<!-- AC:END -->
