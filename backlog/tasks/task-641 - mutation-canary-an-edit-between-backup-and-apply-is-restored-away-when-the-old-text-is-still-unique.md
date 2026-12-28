---
id: TASK-641
title: >-
  mutation-canary: an edit between backup and apply is restored away when the
  old text is still unique
status: Done
assignee: []
created_date: '2026-12-28T15:24:00Z'
updated_date: '2026-12-28T17:01:00Z'
labels:
  - mutation-canary
dependencies: []
priority: medium
ordinal: 641000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From a later Claude re-review of merged PRs, read against main 00f4393b; not re-checked since filing. (#684, read but not run) bin/mutation-canary:787-796 compares the target with its backup only when the old text is no longer unique, so an unrelated concurrent edit is overwritten by the restore with exit 0; probe row 50 expects that. Patch mode looks the same. TASK-138 covered only the non-unique path.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The edit survives (refuse and keep the journal), or a comment and row state why overwriting is intended
<!-- AC:END -->
