---
id: TASK-453
title: >-
  shellcheck-gate: uvx fallback version flags pre-existing SC warnings at base
  (TASK-186 class)
status: To Do
assignee: []
created_date: '2026-12-17T16:04:00Z'
labels:
  - bin
dependencies: []
priority: low
ordinal: 453000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Observed 2026-12-17 on the Deck: no local shellcheck binary on PATH, so plugins/seyag/bin/shellcheck-gate falls back to `uvx shellcheck` (latest), whose newer rules flag pre-existing warnings base-wide (SC2128/SC2178/SC2337/SC2336/SC2209 across hooks probes, tests/*.probe.sh and .claude/cloud/setup.sh): base run exits 1, while the repo docs expect `shellcheck-gate -S warning` to be silent. run.sh itself is clean under the fallback.

Same class as TASK-186 (local run flags what CI passes), different mechanism (binary absence -> unpinned uvx version).

Fix direction: pin the fallback's shellcheck version (SYG_SHELLCHECK_BIN default or a version knob aligned with CI), or add a documented baseline/changed-files mode so a version-drifted local run still gates the touched files. Source: driver pre-run for the TASK-438 PR 1 unit.
<!-- SECTION:DESCRIPTION:END -->
