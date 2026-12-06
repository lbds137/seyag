---
id: TASK-349
title: >-
  Pre-push enforcement of the backlog-only direct path: backlog-lint runs when a
  push touches backlog/**
status: Done
assignee: []
created_date: '2026-12-04T02:49:00Z'
updated_date: '2026-12-06T18:17:00Z'
labels:
  - hooks
  - probes
dependencies: []
priority: medium
ordinal: 348000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Two incidents in one day (2026-12-03): a filing push chained store-lint and push so the push ran despite the lint result, and a backlog-only push landed carrying a duplicate task id (two files claiming TASK-347) - the pushed tree provably contained both files, and both detection tools fire on exactly that tree: plugins/seyag/bin/backlog-lint exits 1 naming both files, and `backlog doctor` exits 1 with a repair preview. Detection exists on both tools; the required gate (store-lint exits 0 before git push) is procedural, and nothing runs it at push time.

Ask:
- A pre-push hook (the machine push-gate pattern is the precedent) that, when the pushed range touches backlog/**, runs backlog-lint against the store and refuses the push on rc 1.
- Own toggle per the component rule; non-backlog pushes and a clean store pass through unchanged.
- Probe rows: a duplicate-id tree is refused at push with the lint findings; a clean backlog-only push passes; a push not touching backlog/** is unaffected.

TRAP: `backlog doctor --fix` auto-renumbers a collision by its own heuristic (observed: its preview picked the FIRST-pushed file to move - the opposite of the owner first-push-wins ruling). Never wire --fix into an automated path; renumbering stays hand-done per a ruling.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A push touching backlog/** from a tree whose store carries a duplicate id is refused at push with the lint's findings
- [x] #2 A clean backlog-only push and any push not touching backlog/** pass through unchanged
- [x] #3 The hook carries its own toggle and probe rows per the component rule
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in PR #611 (merged 8e8b85bf, 16/16 CI + Anthropic Sonnet PASS + claude[bot] PASS, cloud suite w1206-03-33c5f2acbe-20261206T174036Z green on tree 2d349c257d). Added prepush_backlog.py, wired pre-push enforcement gated by SYG_PRE_PUSH_BACKLOG_LINT, documented parallel-lane ID hygiene in backlog-md skill, and added probe cases B1-B11.
<!-- SECTION:NOTES:END -->
