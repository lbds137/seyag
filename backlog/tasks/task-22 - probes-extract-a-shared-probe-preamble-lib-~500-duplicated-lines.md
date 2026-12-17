---
id: TASK-22
title: 'probes: extract a shared probe preamble lib (~500 duplicated lines)'
status: To Do
assignee: []
created_date: '2026-11-19T14:24:00Z'
updated_date: '2026-12-17T20:08:00Z'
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
<!-- SECTION:NOTES:END -->
