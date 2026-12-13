---
id: TASK-415
title: 'claude-role: (added|due) tag matcher refuses prose like "(due diligence)"'
status: To Do
assignee:
  - seyag-b
created_date: '2026-12-13T09:50:00Z'
labels:
  - bin
  - claude-role
  - lane-b
dependencies: []
priority: medium
type: bug
ordinal: 415000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #701 review finding 1 (TASK-413): the case-insensitive `\(added\b[^)]*\)` / `\(due\b[^)]*\)` matchers in `claude-role` (`--need` validation and `--lint`'s `lint_one`) treat any parenthetical starting with "added" or "due" as a date tag. `--need "Finish vendor review (due diligence) — unblocks contract"` now exits 2 with `malformed (due ...) tag`, and `--lint` flags existing bullets like it. User-visible regression from TASK-413.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A parenthetical counts as a tag only when a digit follows the word (`\((?:added|due)\s+\d`), in both `--need` and `--lint`
- [ ] #2 Probe rows: `--need` accepts "(due diligence)" and "(added context)" prose; a real malformed tag such as `(due 12-05)` is still refused
<!-- AC:END -->
