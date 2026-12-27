---
id: TASK-611
title: load-gate judges CPU pressure and memory stall
status: To Do
assignee: []
created_date: '2026-12-27T14:02:00Z'
labels:
  - bin
dependencies: []
priority: medium
ordinal: 611000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
load-gate judges 1m and 5m load; it reads /proc/pressure/cpu only to print it and reads no memory stall. Gate on CPU pressure and on /proc/pressure/memory, each with a limit setting and an off switch. long-job already waits for load-gate before starting a job (a test seam empties it); give users an off switch for that wait if none exists.
<!-- SECTION:DESCRIPTION:END -->
