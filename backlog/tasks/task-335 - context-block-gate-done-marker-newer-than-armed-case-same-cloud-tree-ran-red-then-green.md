---
id: TASK-335
title: 'context-block-gate "done marker newer than armed" case — same cloud tree ran red then green'
status: Done
assignee:
  - Seyag
created_date: '2026-12-03T06:45:00Z'
labels:
  - tests
dependencies: []
priority: low
ordinal: 335000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during the 0.3.265 release's cloud runs: the SAME tree (f36a238070, the release commit — only CHANGELOG.md and plugin.json change vs the previous green tree) ran the suite twice — run `b330-f36a238070-20261203T062436Z` rc=1 (150 passed, 1 failed) with the only failure in `plugins/seyag/hooks/context-block-gate.probe.sh`'s case 9, and the same-tree re-run `b330b-f36a238070-20261203T063221Z` rc=0 green (151 passed), with `context-block-gate PASS`. The release proceeded on the green re-run's stamp; this task is the probe-side fix.

The failing case's captured output (b330):

```
FAIL [exit=2 want=0]: done marker newer than armed: gate lifted
```

Mechanism (all read from the tree, none inferred): case 9 (`plugins/seyag/hooks/context-block-gate.probe.sh:288-292`) plants the marker pair back-to-back — `arm cleared2 && touch "$(done_file cleared2)"`, where `arm()` (`:61-64`) writes the armed marker — and the gate decides with `[ "$DONE" -nt "$ARMED" ]` (`plugins/seyag/hooks/context-block-gate.sh:113`). POSIX `-nt` is false on EQUAL mtimes, so on the cloud VM's filesystem the two writes can land in the same clock tick, the comparison reports "not newer", the gate stays armed, and `assert_allow` observes exit 2. The b329 tree's run 18 minutes earlier passed the same probe, and the same-tree re-run flipped it green — content-independent, timing-only.

Fix shape: make case 9's done marker deterministically newer than the armed marker (e.g. `touch -d` an offset past the armed write, or reuse whatever distinct-mtimes helper TASK-332 introduced — this is the third instance of that class: same discovered-on-a-cloud-run pattern, same equal-mtime tie). The gate's own direction is correct and stays: equal mtimes keeping the gate armed is the fail-closed behavior for the hook; the defect is the fixture's non-determinism, not the comparison. Siblings: TASK-332 (distinct-mtimes fix), TASK-333 (extra-resume case, proven flake).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Case 9's done marker is deterministically newer than the armed marker: repeated same-tree cloud suite runs are green (the red-then-green pair above is the baseline this fix must beat)
- [ ] #2 Every assertion in the case keeps its meaning — the gate's equal-mtime-stays-armed behavior stays pinned elsewhere or is explicitly re-homed, not silently dropped
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-31 (Seyag): shipped in `e9619ad4` (2026-12-03): case 9 stamps the done marker `now + 1 hour`. #2 re-homed to TASK-338, which asks for one probe row per tie shape.
<!-- SECTION:NOTES:END -->
