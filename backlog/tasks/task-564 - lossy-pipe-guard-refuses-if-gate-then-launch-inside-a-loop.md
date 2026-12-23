---
id: TASK-564
title: 'lossy-pipe-guard: `if <gate>; then <launch>` is refused inside a loop'
status: To Do
assignee: []
created_date: '2026-12-23T16:06:46Z'
labels:
  - hooks
  - lossy-pipe-guard
  - paper-cut
dependencies: []
priority: medium
ordinal: 564000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The gate-discard check (TASK-439) blocks a retry loop that honours the gate's verdict. Run through the hook on 2026-12-23 with `my-gate` as the listed gate and `cloud-test` as the launch word:

- `if my-gate; then cloud-test x; fi`: allowed
- `for i in 1 2; do if my-gate; then cloud-test x; fi; done`: blocked, though the launch runs only when the gate passes
- `while ! my-gate; do sleep 5; done; cloud-test x`: allowed
- `my-gate; cloud-test x`: blocked, as intended

A second live block the same day: a `while` loop holding `<gate> >/dev/null 2>&1 && cloud-test …; [ -s FILE ] || sleep 20`, with no later launch in the command. Not reduced to a minimal case yet; the command also ran `cloud-test status` after the loop, which may be what counts as a launch there.

Waiting for a busy machine is the case where a loop around a gate is the right shape, so the block pushes a session toward a worse one.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A probe row with `if <gate>; then <launch>; fi` inside a `for` and inside a `while` body is allowed, red before the change
- [ ] #2 `<gate>; <launch>` inside a loop body still blocks
- [ ] #3 The second live shape is reduced to its cause, and either allowed or explained in the block text
<!-- AC:END -->
