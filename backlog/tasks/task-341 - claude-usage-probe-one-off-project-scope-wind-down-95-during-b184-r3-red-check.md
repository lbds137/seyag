---
id: TASK-341
title: >-
  claude-usage probe: one-off project-scope wind-down 95% during b184 R3
  red-check
status: Deferred
assignee: []
created_date: '2026-12-03T17:41:26Z'
updated_date: '2026-12-17T20:08:00Z'
labels:
  - probes
  - tests
dependencies: []
priority: low
ordinal: 341000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Flaky-probe finding (Seyag B, b184 review round 3, 12-03): during the FIRST probe-red-check here-run only, the project-scope config row failed showing `wind-down 95%` instead of the correct 75%. Five subsequent runs (direct runs, red-check reruns, and an isolated scratch repro) all show the correct, mechanistically-verified value; final state deterministic and green (386 ok / 0 FAIL on the final tree, re-confirmed by the driver). Cause unknown; nothing in the row's inputs explains a 95 (the nearest literal is the round-2 note text's reserve, not a wind-down input). Suspect: transient cross-row state under machine load, in the family of the probe-red-check-under-load INCONCLUSIVE findings (TASK-260/261) but a different symptom (a wrong value, not a dead base run).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-03 (Seyag B): deferred with trigger — if the anomaly recurs on any tree, capture BEFORE cleanup: the effective config.toml, relevant env (CLAUDE_USAGE_* and SYG_*), the run's cwd, and the fixture file contents, then dig for a hermeticity leak between rows. The capture instruction and the evidence above also live in the b-carried-lows file (driver scratch) and the b184 PR body. Area: tests/claude-usage.probe.sh (B's current unit area). No action until it recurs; the b184 PR ships as-is with this documented.

Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L202.1 claude-usage probe: Keep the wind-down-95% one-off with TASK-341 and capture effective config, env, cwd and fixture contents if it recurs. [entry's second paragraph is the unreproduced b184 R3 one-off (project-scope row showed wind-down 95% once, five later runs correct); TASK-341 in tasks.md is exactly this finding, still Deferred/open]
<!-- SECTION:NOTES:END -->
