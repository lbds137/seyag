---
id: TASK-439
title: 'lossy-pipe-guard: a gate followed by a launch command after `;` runs past a STOP'
status: To Do
assignee: []
created_date: '2026-12-14T16:58:10Z'
labels:
  - hooks
  - lossy-pipe-guard
  - paper-cut
dependencies:
  - TASK-436
priority: high
type: bug
ordinal: 439000
---

## Description

Follow-up to TASK-436 (PR #761), reported by the machine's platform session on 2026-12-14. Rule 5 (`gate`) blocks a gate piped into a filter only when the pipeline's status feeds `&&`, `||` or a condition; `<gate> | tail -1; <cmd>` passes by design (probe row `mem-gate | tail -1; echo done`). The platform session reports that both real STOP bypasses on its machine were the `;` form: a gate piped into `tail`, then `; <launch command>`. The launch runs whatever the gate said. The same holds unpiped (`<gate>; <launch>`), so this defect is "a gate whose verdict gates nothing", not a lossy pipe.

Frequency (`session-log grep --since 14d`, raw line counts including mined-corpus duplicates, not deduplicated): `gate…| tail -1;` 139 lines, `gate…| tail -1 &&` 191. Sampled `;` hits are mostly a gate followed by a harmless read (`… | tail -1; cat …`, `; grep …`), so blocking every command after `;` would make the guard itself a paper cut.

Design tension to resolve before building:
- (a) block a gate followed by `;` and a command from a configurable LAUNCH list (worker, suite, job-runner, cloud-test words; a knob with the plugin's own launchers as the default), piped or not;
- (b) block any next command after a gate and `;` (over-blocks the common read-after-gate shape);
- (c) a machine-side check instead (the platform session offered that as an option).
Recommendation at filing: (a), in this hook, with the `echo done` probe row kept passing and a new launch-word row blocking.

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 `<gate> | tail -1; <launch>` and `<gate>; <launch>` block with a message naming the safe shape (`<gate> && <launch>`), red before the fix
- [ ] #2 `<gate> | tail -1; <read command>` still passes (the common read-after-gate shape), and `<gate> | tail -1; echo done` is reconsidered explicitly in the PR
- [ ] #3 The launch word list is a documented knob with a generic default and ships with its toggle
<!-- AC:END -->

## Implementation Notes

Incident launch shapes (platform session, 2026-12-14): (1) `<gate> | tail -1; <suite runner script> …`; (2) `<gate> | tail -n 1; <job runner> run …`. The job runner there is machine-local, so it belongs in that machine's settings list, never the plugin default. Plugin default should cover the generic launchers the plugin itself ships or already knows: the suite words lossy-pipe-guard already reads (`SYG_LOSSY_PIPE_SUITES` family), the plugin's long-job runner `run`, and `cloud-test`; check whether the existing suite/job token lists can be reused instead of a third list. Note `tail -n 1` as well as `tail -1` in probe rows.
