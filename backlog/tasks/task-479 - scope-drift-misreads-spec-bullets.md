---
id: TASK-479
title: >-
  scope-drift misreads spec bullets that brief-fields accepts
status: Done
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
Weekly mining row w1220-03, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. 23/17. rc 1 with false drift for a second backticked path on one bullet, a bare path followed by prose, and a path with line ranges; one backticked path per bullet passes. Suggested: take every backticked path and end bare paths at whitespace, or refuse with 'cannot parse bullet N' and the accepted shape; show the shape in the spec template.

Reply to the coordinator with "w1220-03 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`scope-drift` reads the whole leading list of backticked paths on a bullet (separators `,` `;` `+` `&` `/` and/or, with an optional parenthetical between them), adds the first word of a bare bullet when it looks like a path, and strips line-cite lists such as `:10-20,30`. A path mentioned in prose stays out of scope: in 274 local specs every later backticked path outside a leading list was prose, so taking every backticked path would have hidden real drift. The spec template shows the shape. Probe cases 55-58 in `tests/scope-drift.probe.sh`.
<!-- SECTION:FINAL_SUMMARY:END -->
