---
id: TASK-528
title: >-
  session-log: split a module out before the file reaches its line ceiling
status: To Do
assignee: []
created_date: '2026-12-22T01:22:10Z'
labels:
  - bin
dependencies: []
priority: medium
type: chore
ordinal: 528000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`plugins/seyag/bin/session-log` is 24 lines under its 2,400-line ceiling after #827, so the next feature there would need a ceiling raise. Move one self-contained command (the `stats` hook-block parsing or `extract-due`) into a module under `plugins/seyag/lib/`, imported with the explicit path insert that `python3 -I -B` needs.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 the split lowers the homes.toml ceiling for `bin/session-log` to the new line count
- [ ] #2 `tests/session-log.probe.sh` passes with no assertion edited except import-path pins
<!-- AC:END -->
