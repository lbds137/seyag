---
id: TASK-655
title: 'claude-role-json probe fails under a non-English locale'
status: To Do
assignee: []
created_date: '2026-12-31T15:35:44Z'
labels: []
dependencies: []
priority: low
ordinal: 655000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
On a machine with a `he_IL.UTF-8` locale, `tests/claude-role-json.probe.sh` fails one row, `--json stderr`: awk adds a translated warning about invalid multibyte data to stderr. It fails the same way on `main` at 9f641f46. The cloud run is unaffected.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The probe passes under a non-English UTF-8 locale
<!-- AC:END -->
