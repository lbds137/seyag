---
id: TASK-449
title: 'probe speed: trim the slowest remaining probes after the TASK-414 sweep trim'
status: To Do
assignee: []
created_date: '2026-12-15T23:58:00Z'
updated_date: '2026-12-20T12:20:00Z'
labels:
  - test-speed
  - probes
dependencies:
  - TASK-414
priority: low
type: chore
ordinal: 449000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Scoped follow-up split from `TASK-414` (its AC#4: deferred follow-ups filed). After the `security-sweep` trim (PR #735) and the duration refresh (PR #770), the serial cloud profile in `tests/probe-durations.tsv` puts these probes next: `pr-ci-wait`, `claude-usage`, `private-term-guard`, `safe-worktree-clean`, `mem-watch`, `hook-wiring`, `handoff-pick-check`. Each is under about 40 s serial, and a full `-j 0` run was about 12 minutes on a four-core cloud VM, so the return is small: only the critical-path tail matters under `-j 0`. Measure which probe is last to finish in a `-j 0` run before trimming anything.

Method: `seyag:testing-discipline` measure-then-fix. Trace where the wall time goes (fork-heavy loops, repeated fixture repos, sleeps) and trim it without dropping an assertion; check each trim with a mutation or red-first control. `private-term-guard` is fork-heavy (user plus sys time dominate locally); keep any product-side change separate from probe-side trims.

Also owed from `TASK-414` AC#3: an interleaved before/after full-suite comparison. The recorded totals (1510.7 s, then 1185.2 s) came from separate serial runs on different VMs, so they are not interleaved.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The `-j 0` critical-path tail is identified from a cloud run (which probe finishes last, and by how much)
- [ ] #2 The top tail probes are trimmed with assertions kept, each checked red-first or by mutation
- [ ] #3 Interleaved before/after timing recorded for the trimmed probes and the full suite
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L222.1 pr-ci-wait probe: Refresh the pr-ci-wait duration row during TASK-449's --durations-out pass. [tests/probe-durations.tsv carries pr-ci-wait.probe.sh at 39.4 pending the +8s refresh from a --durations-out pass]

2026-12-20 AC#1 (cloud run `t449m-eb86941a6f-20261220T115435Z`, `-j 0`, 4 cores, 173 probes, green): wall 381 s = 1524 s probe time / 4, so there is no critical-path tail; the last probes to finish take 0.2 s or less. Slowest: security-sweep 58.7 s, event-bundle 57.5, claude-usage 49.2, private-term-guard 44.3, pr-ci-wait 41.7. Trimming saves only (seconds cut)/4 of wall. PR #805 refreshed `tests/probe-durations.tsv` from that run (closes the L222.1 pr-ci-wait row).

AC#2/AC#3 deferred under the 2026-12-02 faster-tests ruling. Trigger: a probe passes 60 s VM-time (security-sweep is 1.3 s under) or a CI shard passes 4 min wall (163 s max on #805).
<!-- SECTION:NOTES:END -->
