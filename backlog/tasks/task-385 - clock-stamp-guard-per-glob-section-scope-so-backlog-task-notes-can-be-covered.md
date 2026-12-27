---
id: TASK-385
title: 'clock-stamp-guard: per-glob section scope so backlog task notes can be covered'
status: Done
assignee: []
created_date: '2026-12-09T01:39:00Z'
updated_date: '2026-12-27T21:57:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 385000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
2026-12-08: a session wrote two unread clock times (future by ~15 and ~30 min) into TASK-380 Implementation Notes and pushed them; the guard did not fire because its machine config covers only roles/*.md, and its section: lines are global, so adding a backlog glob would still future-check only inside Handoff sections, which task files lack. Fix: let a section: line (or a glob suffix) bind to the glob above it, so a backlog glob can scope to the whole file or to the notes section, then ask the machine owner to add the backlog glob. Caught the same turn in a role-file edit; the backlog stamps were removed in eb592783.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A config can scope section filtering per glob; existing global section: lines keep their meaning (probe row)
- [x] #2 A future stamp added to a matched backlog task file blocks (probe row)
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Added glob-section: lines in the paths file, bound to the glob above (* = whole file); existing section: lines unchanged. The machine owner still has to add the backlog glob after the release.
<!-- SECTION:FINAL_SUMMARY:END -->
