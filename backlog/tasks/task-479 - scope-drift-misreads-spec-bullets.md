---
id: TASK-479
title: >-
  scope-drift misreads spec bullets that brief-fields accepts
status: To Do
assignee: []
created_date: '2026-12-20T11:43:52Z'
labels:
  - bin
  - mining
dependencies: []
priority: medium
ordinal: 479000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-03, relayed by the Deck mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. 23/17. rc 1 with false drift for a second backticked path on one bullet, a bare path followed by prose, and a path with line ranges; one backticked path per bullet passes. Suggested: take every backticked path and end bare paths at whitespace, or refuse with 'cannot parse bullet N' and the accepted shape; show the shape in the spec template.

Reply to Deck with "w1220-03 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->
