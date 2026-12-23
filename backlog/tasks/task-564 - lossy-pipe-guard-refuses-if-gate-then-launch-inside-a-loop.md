---
id: TASK-564
title: 'lossy-pipe-guard: `if <gate>; then <launch>` is refused inside a loop'
status: Done
assignee: []
created_date: '2026-12-23T16:06:46Z'
updated_date: '2026-12-23T18:00:37Z'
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
- [x] #1 A probe row with `if <gate>; then <launch>; fi` inside a `for` and inside a `while` body is allowed, red before the change
- [x] #2 `<gate>; <launch>` inside a loop body still blocks
- [x] #3 The second live shape is reduced to its cause, and either allowed or explained in the block text
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #914 (4c99e168). An `if` or `while` condition that opens a `then`, `do` or `else` body is now read as a condition. The same gap had let `do if <gate> | tail -1; then` pass the piped-gate check; that blocks now.

The second live shape: the `cloud-test status` after the loop was read as the launch, because any use of a listed word counted. A listed word followed by a word that only reads (status, wait, results, list, show, log, logs, help and the help and version flags) is no longer a launch.

A replay of 700 recent commands gave 10 blocks before and 9 after; the one that went is a loop of the first shape. The review lows are carried for the next same-area PR.
<!-- SECTION:FINAL_SUMMARY:END -->
