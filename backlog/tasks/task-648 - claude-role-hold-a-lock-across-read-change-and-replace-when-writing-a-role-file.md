---
id: TASK-648
title: >-
  claude-role: hold a lock across read, change and replace when writing a role
  file
status: To Do
assignee: []
created_date: '2026-12-28T17:15:00Z'
labels:
  - claude-role
dependencies: []
priority: medium
ordinal: 648000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Peer request (their TASK-1248), from a code reading, not reproduced: check first. Two writers at once can lose an update.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Two concurrent writes both land, pinned by a probe row
<!-- AC:END -->
