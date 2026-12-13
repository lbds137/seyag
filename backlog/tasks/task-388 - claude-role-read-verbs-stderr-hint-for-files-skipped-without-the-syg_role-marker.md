---
id: TASK-388
title: 'claude-role: read verbs print a stderr hint for files skipped without the syg_role marker'
status: Done
assignee:
  - seyag-b
created_date: '2026-12-09T04:39:00Z'
updated_date: '2026-12-13T03:21:09Z'
labels:
  - bin
dependencies: []
priority: low
ordinal: 388000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Since TASK-348 (0.3.313), `claude-role --board`, `--in-person`, `--json` and `--list` list only role files whose frontmatter is exactly `syg_role: true`. A role dir that was never migrated lists nothing, with no word about why. Add one stderr line when files were skipped for a missing marker, e.g. `claude-role: 3 files skipped: no syg_role marker (claude-role --migrate --dry-run)`. Keep stdout unchanged, because launchers and dashboards parse it. Dated archive copies, skipped by name, are not counted.

Requested by a consumer session on 2026-12-08.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Each read verb prints exactly one stderr hint with the skipped count when at least one non-archive `.md` in the role dir lacks the marker; it prints nothing when none are skipped
- [x] #2 Stdout and exit codes are unchanged; probe rows pin the hint, its absence, and archive copies not counted
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped and merged in PR #693 (`a408abed`, automerged 2026-12-13).
<!-- SECTION:FINAL_SUMMARY:END -->
