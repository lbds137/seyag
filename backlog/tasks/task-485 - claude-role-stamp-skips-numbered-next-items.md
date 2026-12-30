---
id: TASK-485
title: >-
  claude-role --stamp skips numbered Next items
status: Done
assignee: []
created_date: '2026-12-20T11:43:52Z'
labels:
  - bin
  - mining
dependencies: []
priority: medium
ordinal: 485000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1213-04, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. Reads only '- ' bullets, so a numbered Next yields a status from a later bullet. Accept '- ', '* ' and 'N.' items; probe a numbered-only and a mixed Next.

Reply to the coordinator with "w1213-04 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`claude-role --stamp` reads `- `, `* `, `N. ` and `N) ` items at column 0, so a numbered or mixed Next derives its status from the first real item. Four probe rows in `tests/claude-role.probe.sh`, red at base.
<!-- SECTION:FINAL_SUMMARY:END -->
