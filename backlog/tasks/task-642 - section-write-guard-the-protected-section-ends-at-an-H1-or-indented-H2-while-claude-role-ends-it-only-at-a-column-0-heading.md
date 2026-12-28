---
id: TASK-642
title: >-
  section-write-guard: the protected section ends at an H1 or indented H2 while
  claude-role ends it only at a column-0 ## heading
status: Done
assignee: []
created_date: '2026-12-28T15:24:00Z'
updated_date: '2026-12-28T17:01:00Z'
labels:
  - section-write-guard
dependencies: []
priority: medium
ordinal: 642000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From a later Claude re-review of merged PRs, read against main 00f4393b; not re-checked since filing. (#694, demonstrated by the reviewer) hooks/lib/section_write_guard.py:167 and :26. An Edit that adds '# x' and then an item is allowed, and claude-role reads that item as part of the protected section.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The guard and claude-role agree on where the section ends, pinned red-first
<!-- AC:END -->
