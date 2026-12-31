---
id: TASK-655
title: 'claude-role-json probe fails under a non-English locale'
status: Done
assignee:
  - Seyag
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
- [x] #1 The probe passes under a non-English UTF-8 locale
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-31 (Seyag): cause was the message language, not the character set: gettext ranks `LANGUAGE` above `LC_ALL`, so the warning arrived translated and the probe filter (English literal) missed it. The probe now runs that call with `LANGUAGE=C`. Passes 21/21 under he_IL, en_US, C and C.UTF-8 on this machine.
<!-- SECTION:NOTES:END -->
