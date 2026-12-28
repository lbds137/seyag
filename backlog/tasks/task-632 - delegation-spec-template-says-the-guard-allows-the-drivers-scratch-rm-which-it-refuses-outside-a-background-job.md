---
id: TASK-632
title: >-
  delegation spec template says the guard allows the driver's scratch rm, which
  it refuses outside a background job
status: To Do
assignee: []
created_date: '2026-12-28T01:04:00Z'
labels:
  - docs
  - skills
dependencies: []
priority: low
ordinal: 632000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
skills/delegation/spec-template.md (Landmines, Scratch) says the driver removes the unit scratch with rm -r <literal path> and 'recursive-rm-guard allows it'. The guard's exemption needs CLAUDE_JOB_DIR, so in an interactive session the same command on a scratch-dir path is blocked (seen 2026-12-27, closing TASK-421; the whole chained command was cancelled with it). Word the template so the delete is allowed in a job only, and otherwise the scratch is left alone.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The template no longer promises the delete outside a background job
<!-- AC:END -->
