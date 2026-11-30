---
id: TASK-301
title: >-
  Find what writes hooks/lib/__pycache__ (handback_tasks pyc seen 2026-11-29
  16:00)
status: To Do
assignee: []
created_date: '2026-11-30T02:06:00Z'
labels:
  - hooks
  - hygiene
dependencies: []
priority: low
ordinal: 301000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A stray hooks/lib/__pycache__/handback_tasks.cpython-314.pyc appeared in the main checkout at 16:00 on 2026-11-29 and was removed with safe-clean. Writer unknown: the importers seen so far run python3 -B. Grep every python3 invocation that can import hooks/lib for a missing -B or PYTHONDONTWRITEBYTECODE.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Writer identified with evidence, or ruled out with the sweep recorded
- [ ] #2 If found: fixed, and a probe or lint keeps __pycache__ out of hooks/lib
<!-- AC:END -->
