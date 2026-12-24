---
id: TASK-293
title: 'claude-usage: cut per-call forks (jq reads, date) — probe per-invocation cost'
status: Done
assignee: []
created_date: '2026-11-29T07:25:00Z'
updated_date: '2026-12-24T12:21:00Z'
labels:
  - bin
  - faster-tests
  - claude-usage
dependencies: []
priority: low
ordinal: 282000
---

Renumbered from a duplicate TASK-282 on 2026-11-29 (the security-sweep task filed 25 min earlier keeps 282). Session notes and PR bodies before this date that say "TASK-282 (claude-usage)" mean this task.

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during FASTER TESTS 7/N (claude-usage probe). After that PR takes out the fixed waits, the rest of the probe's wall time is per-invocation cost spread across ~358 checks. Measured 2026-11-29 on d5d1899, hermetic env (`env -i` with fixture HOME/XDG dirs; `strace -f -e trace=execve`): one call forks 23-26 processes: `--ok 90` 25 (7 jq, 3 stat, 3 date, 2 sed, 2 readlink), plain 24 (7 jq, 5 date), `--json` 26 (10 jq), `--posture` 23. Mean `--ok 90` wall 210 ms over 20 runs at load 34 (no quiet-window number yet).

Shape: `date +%s` → `$EPOCHSECONDS`/`printf '%(%s)T'` builtins; fold the cache's separate jq reads into one jq pass emitting every field the run needs; check the readlink/dirname pair at startup. A bin change on the machine's gate: needs output parity on every probe row (run origin/main's probe against the new bin via `CLAUDE_USAGE_BIN`) and an A/B of the probe with at least 5 runs per arm in a quiet window.

Promote when: the claude-usage probe is in the suite's top 5 after 7/N lands, or the next PR that touches this bin's cache read.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 execs per call measured before/after with the same hermetic command, recorded in the PR
- [x] #2 claude-usage probe green; origin/main probe green against the new bin
- [x] #3 probe A/B with at least 5 runs per arm, mean and spread, load stated
<!-- AC:END -->

- Shipped in #957 (d60a6d87). The clock and dirname/readlink forks had already gone with TASK-414; this folded the three jq reads of the cache into one, the host `sed` into bash, and skips `mkdir` when the log folder exists.
- Measured: `--ok` median 86 to 65 ms (50 interleaved calls, loaded host); base probe 53.6 to 48.8 s mean, 5 runs per arm on the cloud VM at load under 1.
- A cache that is not one whole JSON document now reads as no data in every mode.
- The review lows from #957 are carried in the lows file.
