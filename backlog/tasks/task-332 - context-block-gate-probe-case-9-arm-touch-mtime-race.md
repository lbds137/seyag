---
id: TASK-332
title: 'context-block-gate probe case 9 arm/touch mtime race — same cloud tree ran red then green'
status: To Do
assignee:
  - Seyag
created_date: '2026-12-03T03:16:00Z'
labels:
  - tests
  - hooks
dependencies: []
priority: low
ordinal: 332000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during PR #556's cloud runs: the SAME tree (509e11f6fa) ran the suite twice with nothing changed in between — run `task-515-r7-509e11f6fa-20261203T012327Z` rc=1 with the only failure `FAIL [exit=2 want=0]: done marker newer than armed: gate lifted`, and the re-run `task-515-r7b-509e11f6fa-20261203T023346Z` rc=0 green end to end. The failing case is `tests/context-block-gate.probe.sh` case 9: `arm cleared2 && touch "$(done_file cleared2)"` — the probe arms the gate and immediately touches the done marker back to back. When the touch lands in the same mtime granularity tick as the arm, the marker is not strictly newer, the gate stays armed, and `assert_allow` sees rc 2. Case 10 avoids the tie with an explicit `touch -d '1 hour ago'`; case 9 relies on real-clock ordering and can tie.

Fix shape: give case 9 explicit distinct mtimes (`touch -d` a few seconds ahead for the marker, or arm with `-d` in the past) so the ordering cannot tie. Keep the case's meaning intact: a done marker strictly newer than the armed stamp lifts the gate — do not weaken the assertion, only remove the tie.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Case 9 cannot tie: the arm and the done-marker touch carry explicitly distinct mtimes, so repeated same-tree runs are deterministic
- [ ] #2 The case still asserts the gate lifts when the done marker is strictly newer than the armed stamp — the assertion is not weakened, only the race removed
<!-- AC:END -->
