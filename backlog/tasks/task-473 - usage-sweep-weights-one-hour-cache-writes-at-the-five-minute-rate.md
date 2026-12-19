---
id: TASK-473
title: >-
  usage-sweep weights one-hour cache writes at the five-minute rate
status: To Do
assignee: []
created_date: '2026-12-19T21:16:16Z'
labels:
  - usage
dependencies: []
priority: low
ordinal: 473000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The sweep weights all cache_creation_input_tokens 1.25x. Published pricing is 2x for one-hour cache writes. Check whether session logs carry the per-duration split (usage.cache_creation) and how much of the window uses it before changing the weight.
<!-- SECTION:DESCRIPTION:END -->
