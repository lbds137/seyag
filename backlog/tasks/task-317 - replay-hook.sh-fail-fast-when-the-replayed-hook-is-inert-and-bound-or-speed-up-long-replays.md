---
id: TASK-317
title: >-
  replay-hook.sh: fail fast when the replayed hook is inert, and bound or speed
  up long replays
status: To Do
assignee: []
created_date: '2026-11-30T19:56:00Z'
labels:
  - testing
  - hooks
dependencies: []
priority: medium
ordinal: 317000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
2026-11-30 (Deck report + measured): a gate step 'tests/replay-hook.sh private-term-guard --since 7' ran about 3 h on a CPU-clamped machine after printing 'private-term-guard is inert without SYG_PRIVATE_TERMS_FILE' (every replayed call can only allow, so the run proves nothing). With the terms file set, a --since 1 replay of the same hook did not finish within a 300 s timeout (user 59 s, sys 27 s). Fix: (1) an inert hook exits non-zero at once with the warning (or a --allow-inert flag for callers that want the old behaviour); (2) measure where the time goes (per-call process spawn?) and add a sample cap (e.g. --max-calls N) and progress output, so the CLAUDE.md gate step is affordable. Then reword the CLAUDE.md gate line if its recipe changes.
<!-- SECTION:DESCRIPTION:END -->
