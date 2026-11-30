---
id: TASK-15
title: 'claude-role/driver-clone: route-empty-string and parsing fixes'
status: Done
assignee:
  - Seyag B
created_date: '2026-11-19T14:23:00Z'
updated_date: '2026-11-30T16:55:01Z'
labels:
  - bin
  - probes
dependencies: []
priority: medium
ordinal: 60
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
- driver-clone dies on `route: ""`, which claude-role and driver-clone themselves write
  (second-generation clone breaks; reachable).
- Section extraction ignores code fences.
- CRLF base file plus a --name value carrying CR.
- --handoff replacement can lose the blank line and mismatches the `## Next` prefix check.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in #516 (5d98f88): all four items, plus a CRLF base-file fix in driver-clone and frontmatter skipping in the fence-aware readers (council review). claude-review PASS with three lows, carried on the Seyag B handoff surface.
<!-- SECTION:NOTES:END -->
