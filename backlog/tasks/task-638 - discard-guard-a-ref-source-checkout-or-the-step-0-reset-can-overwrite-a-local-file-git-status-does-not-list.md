---
id: TASK-638
title: >-
  discard-guard: a ref-source checkout or the step-0 reset can overwrite a local
  file git status does not list
status: To Do
assignee: []
created_date: '2026-12-28T14:55:00Z'
labels:
  - discard-guard
  - security
dependencies: []
priority: medium
ordinal: 638000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-434 review (same result before and after that change), reproduced on git 2.98.0. (1) HEAD has file p, branch other has p/q, p is edited or ignored locally: 'git checkout other -- p/q' passes, git replaces p with a directory and the content is lost (path status and ls-files are both empty for p/q). Fix idea: for a source other than HEAD/index, deny when a proper ancestor of a path word inside the tree exists and is not a real directory. (2) The step-0 heal's status call has no --ignored, so 'reset --hard other' overwrites an ignored file that other tracks. Adding --ignored=matching would over-deny trees holding node_modules; comparing against the target tree is better.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Both repros deny, pinned red-first in discard-guard.probe.sh
<!-- AC:END -->
