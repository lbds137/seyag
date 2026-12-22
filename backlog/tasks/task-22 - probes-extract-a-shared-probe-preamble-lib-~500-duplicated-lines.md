---
id: TASK-22
title: 'probes: extract a shared probe preamble lib (~500 duplicated lines)'
status: Done
assignee: []
created_date: '2026-11-19T14:24:00Z'
updated_date: '2026-12-22T22:58:00Z'
labels:
  - probes
  - bin
dependencies: []
priority: medium
ordinal: 100
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A review round counted ~500 duplicated preamble lines across probe files. Extract a shared
probe lib; define the hook-wiring exemption kind while there; re-measure the idle durations
with the lib in place.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L245.1 probe sandbox helper: Fold the 4-line config-sandbox block into the shared probe lib under TASK-22. [the per-probe sandbox block remains duplicated (e.g. tests/pr-open.probe.sh:14 env -i header and :22 export SYG_CONFIG=0); the entry deferred extraction while pr-ci-wait was held]

2026-12-22, closed with #870 (3f42d8aa):
- Shared preamble lib: ruled out. The repeated lines are nearly all single lines, so a lib would add a dependency to every probe and save little. L245.1 goes with it.
- Shipped instead: probes that run a hook through `run.sh` turn config loading off, and `tests/config-hermeticity.probe.sh` requires it. Under a config that disables the hooks, 6 of 14 failed before.
- Hook-wiring exemption kinds: obsolete, `tests/hook-wiring.probe.sh` already defines and checks them.
- Idle durations: obsolete, there is no lib to measure.
<!-- SECTION:NOTES:END -->
