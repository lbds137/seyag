---
id: TASK-608
title: A replacing backlog edit can drop most of a card's notes unnoticed
status: In Progress
assignee:
  - '@Seyag'
created_date: '2026-12-27T09:31:00Z'
labels:
  - hooks
  - skills
dependencies: []
priority: high
ordinal: 608000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`backlog task edit <id> --notes` REPLACES the notes; `--append-notes` adds. Sessions have lost most of a card's notes this way. In 1.55.3, `--plan`, `--description`, `--final-summary` and `--acceptance-criteria` replace too (scratch-store probe, 2026-12-27). No tracked skill, doc or bin message tells a session to use `task edit --notes`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The backlog-md skill names --append-notes as the way to add to a card's notes
- [ ] #2 A commit that drops most of a card's existing notes is refused, with a named bypass for a deliberate condense or split
- [ ] #3 The check has its own toggle and a probe with a positive control
<!-- AC:END -->
