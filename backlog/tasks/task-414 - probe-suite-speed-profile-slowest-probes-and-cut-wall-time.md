---
id: TASK-414
title: 'probe suite speed: profile slowest probes and cut full-suite wall time'
status: To Do
assignee: []
created_date: '2026-12-13T05:48:25Z'
labels:
  - test-speed
  - probes
dependencies: []
priority: high
ordinal: 414000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Full probe suite runs (`tests/run-probes.sh`, ~165 probes) currently take 8-11+ minutes wall time on local backup runs and slow down cloud-runner turnaround as well. Speeding up the suite benefits every branch and PR regardless of whether verification runs locally or in cloud runners.

Follow the measure-then-fix workflow (`seyag:testing-discipline`):
1. Profile current per-probe wall times with `tests/run-probes.sh --durations-out` (refreshing `tests/probe-durations.tsv` if stale) and rank the top contributors to total wall time and critical-path parallel tail.
2. For the top slowest probes (including `safe-worktree-clean` probes noted in `TASK-287`, plus any newer heavy probes added since `2026-11-29`), trace where wall time actually goes (repeated fixture repo creation, redundant subprocess/interpreter spawns, sleep/poll intervals, serial vs batched sub-cases).
3. Cut wall time on the highest-leverage probes without weakening behavioral coverage or introducing flakes (verify with mutation checks / red-first controls and interleaved before/after timing).
4. Keep any product-side optimizations (for example cutting forks inside bin tools) cleanly separated from probe-side fixture/harness trims when risk differs, and split follow-up units if multiple independent wins emerge.

Strictly generic and public-safe: no private names, paths, or downstream tooling references in code, probes, or PR text.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Fresh per-probe duration profile captured via `tests/run-probes.sh --durations-out` (and `tests/probe-durations.tsv` updated if stale), identifying the top wall-time and parallel-tail bottlenecks
- [ ] #2 Top bottleneck(s) traced to root cause (fixture setup, subprocess/interpreter churn, polling/sleeps, or tool-side overhead) before editing
- [ ] #3 Measurable, recorded wall-time reduction (interleaved before/after numbers) on the targeted probes and full suite without losing assertions or introducing flakes
- [ ] #4 Targeted probes and full suite pass cleanly; any deferred product-side follow-ups filed as scoped tasks
<!-- AC:END -->
