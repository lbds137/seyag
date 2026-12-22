---
id: TASK-534
title: >-
  check in a live agy session that a built agent gets its mapped tools
status: To Do
assignee: []
created_date: '2026-12-22T05:16:22Z'
labels:
  - agy
dependencies: []
priority: low
type: chore
ordinal: 534000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`agy-plugin-build` maps agent tool names from the converter guide agy 1.6.1 ships, and `agy plugin validate` accepts any name, so nothing yet shows that a built agent can use them (#836). Do this when the plugin is next installed in agy and the agy usage window has room.

Also look at whether agy has search or fetch tools the guide does not list, since `Glob` and `Grep` map to `read_file` and `WebFetch` to `search_web`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 a live run shows the built `implementer` edit a scratch file and run a command
- [ ] #2 the mapping is corrected, or recorded as checked with the agy version
<!-- AC:END -->
