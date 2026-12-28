---
id: TASK-421
title: >-
  Per-harness enforcement coverage: mark which components run on agy, and give
  hook-enforced rule lines a no-hook fallback
status: Done
assignee: []
created_date: '2026-12-13T22:50:00Z'
updated_date: '2026-12-28T00:49:00Z'
labels:
  - hooks
  - agy
  - rules
dependencies: []
priority: medium
type: enhancement
ordinal: 421000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-404 audit (2026-12-13). The native agy build (bin/agy-plugin-build) wires SessionStart, PreInvocation (adapter maps it to UserPromptSubmit), PreToolUse, PostToolUse and Stop. SessionEnd and PreCompact hooks never run on agy, and the adapter hard-codes SessionStart source 'startup', so compact/resume branches never fire. The README (TASK-384 AC#5) lists the events, but components.tsv and the per-component docs do not say which components are inert on agy.

Rule and skill prose that names an enforcing hook (e.g. core.md's context-block-gate, lesson-claim-check, the SessionStart pick command; pr-monitoring's pr-monitor-reminder; security-sweep's SessionStart line) reads as enforced on a harness where the hook never fires or (until TASK-420) fails open.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 components.tsv (or its generated doc) carries a per-harness column, derived from the agy event map, not hand-kept
- [x] #2 Each rule or skill line that names an enforcing hook inert on a harness gets a short do-it-yourself clause for that harness, net bytes on core.md not increased (cut before add)
- [x] #3 A probe fails when a component's event is added or dropped from the agy map without the coverage column changing
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Coverage is generated (hooks/lib/harness_coverage.py -> docs/harness-coverage.md), from wiring and adapter only. Fallback clauses: core.md context-block-gate line, pr-monitoring Other harnesses bullet. Transcript-shape blindness stays with TASK-426.
<!-- SECTION:NOTES:END -->
