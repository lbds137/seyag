---
id: TASK-480
title: >-
  delegation spec gates should name the lint probe matching the kind of change
status: Done
assignee: []
created_date: '2026-12-20T11:43:52Z'
labels:
  - skills
  - mining
dependencies: []
priority: medium
ordinal: 480000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-04, relayed by the the coordinator mining sweep on 2026-12-20. Counts and probes are the sweep's, not re-checked here. 22/19. The first cloud run goes red on a repo lint the unit touched (pipe-early-exit, config-reference, cli-contract, shellcheck, format). Suggested: the spec gates name the matching single-file probe per kind of change; no local suite.

Reply to the coordinator with "w1220-04 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
The delegation skill's spec template has a gate line for the lint checks that fit the unit's kinds of change, and its adopting guide asks each project for that table. This repo's table is `docs/lint-checks.md`, linked from CLAUDE.md where it describes specs; `tests/lint-checks-doc.probe.sh` fails when the table names a path that is not tracked. Not measured: whether first cloud runs go red less often.
<!-- SECTION:FINAL_SUMMARY:END -->
