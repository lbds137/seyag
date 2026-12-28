---
id: TASK-634
title: >-
  backlog-lint: fail when a changed card loses notes-section lines compared with
  HEAD
status: To Do
assignee: []
created_date: '2026-12-28T03:33:00Z'
labels:
  - tests
dependencies: []
priority: medium
ordinal: 634000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
backlog-lint should fail when a changed card loses lines from its notes section compared with HEAD: a plain notes edit replaces the whole section, and earlier notes vanish unnoticed. The message names the card and the number of lost lines and points to --append-notes. A deliberate rewrite needs a documented way through. Tests: lines lost, lines only added, the documented way through, a new card. Requested by a peer session.
<!-- SECTION:DESCRIPTION:END -->
