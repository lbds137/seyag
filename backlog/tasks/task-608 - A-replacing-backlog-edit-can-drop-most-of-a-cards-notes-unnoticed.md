---
id: TASK-608
title: A replacing backlog edit can drop most of a card's notes unnoticed
status: Done
assignee:
  - '@Seyag'
created_date: '2026-12-27T09:31:00Z'
updated_date: '2026-12-27T10:20:00Z'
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
- [x] #1 The backlog-md skill names --append-notes as the way to add to a card's notes
- [x] #2 A commit that drops most of a card's existing notes is refused, with a named bypass for a deliberate condense or split
- [x] #3 The check has its own toggle and a probe with a positive control
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
pre-push refuses a push that keeps under half of a card's notes (SYG_PRE_PUSH_NOTES_CHECK, default on); the backlog-md skill names --append-notes. AC 2 is met at push time, not at commit, and only where seyag's git hooks are installed. Judged against one merge base: the ref's old remote commit, else the integration tip's. A replay over 928 backlog commits and 186 twenty-commit windows refused no card.
<!-- SECTION:FINAL_SUMMARY:END -->
