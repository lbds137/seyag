---
id: TASK-472
title: >-
  usage-sweep: cache-read weight per model
status: Done
assignee: []
created_date: '2026-12-19T21:16:16Z'
labels:
  - usage
dependencies: []
priority: medium
ordinal: 472000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The sweep weighted every cache read 0.1x. Published API pricing is 0.025x on Fable and Mythos 5.1/5.2, 0.05x on Opus 5.5 and Sonnet 5.5, 0.1x elsewhere. Weights are now keyed by model ID.
<!-- SECTION:DESCRIPTION:END -->
