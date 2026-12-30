---
id: TASK-512
title: >-
  review template: a per-repo exclude list for vendored and generated files,
  and an unreadable-blob-only outcome that does not force BLOCK
status: To Do
assignee: []
created_date: '2026-12-21T01:25:00Z'
labels:
  - ci
  - review-guard
dependencies: []
priority: medium
ordinal: 512000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by the the coordinator session (12-20): two hand merges past a BLOCK came from the template's diff filter. (a) Add a per-repo exclude list for vendored and generated files in the review diff filter (one repo hard-codes a single path today); the list lives in repo config, not in the shared template text. (b) Add an `unreadable-blob-only` outcome: when the only partial reads are blobs that are excluded or recorded as swept, the verdict is not forced to BLOCK; any other unreadable blob still blocks. Edge to pin with a probe: an unreadable blob that is neither excluded nor recorded stays a BLOCK, and an exclude pattern cannot match the workflow files or the review config itself. Rides the review-guard rollout PR (TASK-988) since it edits the same workflow file; weigh it against that PR's size gate.
<!-- SECTION:DESCRIPTION:END -->
