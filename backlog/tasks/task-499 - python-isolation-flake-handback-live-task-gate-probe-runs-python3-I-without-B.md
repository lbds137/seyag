---
id: TASK-499
title: >-
  python-isolation flake: handback-live-task-gate probe runs python3 -I without
  -B
status: To Do
assignee: []
created_date: '2026-12-20T14:40:00Z'
labels:
  - probes
  - flaky
dependencies: []
priority: medium
ordinal: 499000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
handback-live-task-gate.probe.sh lines 299, 302, 307 and 310 run python3 -I, which ignores the PYTHONDONTWRITEBYTECODE=1 exported at line 15, so importing handback_tasks can write a pyc under plugins/ and fail python-isolation. Seen on #807, run 50637651591 shard 1/3. Cause from code reading. Fix: add -B to the four calls, and grep other probes for the same shape.
<!-- SECTION:DESCRIPTION:END -->
