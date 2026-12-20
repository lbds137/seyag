---
id: TASK-174
title: 'lossy-pipe-guard: cover the long-job runner''s run verb piped into a filter'
status: Done
assignee:
  - Seyag
created_date: '2026-11-25T15:00:00Z'
updated_date: '2026-11-25T20:20:00Z'
labels:
  - hooks
  - guard
dependencies: []
priority: medium
ordinal: 174000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Spec from lane B (11-25). Case: `<runner> run NAME -- CMD | grep …` hid a memory-gate refusal the runner printed before the job started, and the session read "no output" as "running fine".

Shape: when a pipeline's first word is `long-job` or matches the first word of `SYG_LONG_JOB_CMD` (so nothing machine-specific enters the repo; the same matching `long-job-chain-check` uses), its second word is `run`, and it is piped into head/tail/sed/grep/awk, block with the advice the commit/push family gives: run it unfiltered, since the output is short when it works.

Evidence it is not covered: a `git grep` for the long-job runner names over `plugins/seyag/hooks` on origin/main 6591e61 matches only session-start, not lossy-pipe-guard (per lane B; re-run before building).

Before landing: replay with `tests/replay-hook.sh lossy-pipe-guard --since 7` and sample the blocked set. Owner: hooks lane (A).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Replay after merge (tests/replay-hook.sh lossy-pipe-guard --since 7, 2026-11-25): 2147 of 70933 Bash commands blocked, 904 of them by the new long-job rule; a 16-row sample of the job-rule blocks was all true positives. The replay output truncates each command at about 200 chars, so judge a block from the full command in the session log.
<!-- SECTION:NOTES:END -->
