---
id: TASK-499
title: >-
  python-isolation flake: handback-live-task-gate probe runs python3 -I without
  -B
status: Done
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

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Fixed in commit 9cab5a4e: `-B` added to the four handback calls (handback-live-task-gate.probe.sh lines 299, 302, 307, 310) and to the three agy-adapter calls (tests/agy-adapter.probe.sh lines 743, 766, 769). Verified on disk: all seven now carry `-I -B`.

Sweep of the other isolated calls (2026-12-20): the discard-guard and agy-transcript probes also imported plugin modules without -B and got it too. In the rest, a read of the grep hits for path inserts and local imports found none that loads a module from the plugin tree.
<!-- SECTION:NOTES:END -->
