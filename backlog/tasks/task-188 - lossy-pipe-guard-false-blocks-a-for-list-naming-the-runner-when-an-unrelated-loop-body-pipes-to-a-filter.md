---
id: TASK-188
title: >-
  lossy-pipe-guard false-blocks a for-list naming the runner when an unrelated
  loop body pipes to a filter
status: Done
assignee: []
created_date: '2026-11-26T01:11:00Z'
updated_date: '2026-12-29T23:10:00Z'
labels:
  - hooks
  - false-positive
dependencies: []
priority: low
ordinal: 187000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Seen 2026-11-25 (TASK-142 driver): a measurement loop `for c in "long-job run x -- a && b" ...; do echo "$c" | head -1; done` was blocked as a filtered long-job run. The runner words sit inside a quoted for-list item (data), and the pipe-to-filter belongs to an unrelated echo in the loop body. Fix shape: match the runner only where it is a command word (the long-job-chain-check command_word/KEYWORDS logic from TASK-142 is a candidate to share), then replay with tests/replay-hook.sh lossy-pipe-guard --since 7 before landing.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Second sighting 2026-11-25: a backlog task create whose quoted -d text named the runner, piped to head, was blocked.

2026-12-29: checked against current main, the two shapes in this card (a quoted for-list item naming the runner with an unrelated `echo | head` in the body; a quoted task-create argument naming the runner piped to head) already pass, while a real runner piped to a filter still blocks; no guard change needed. The probe had no rows for them, so the PR adds them as regression pins (one real-block row beside them). A missed block found on the way (a runner piped to a filter inside a loop body) is filed as TASK-652.
Update: that loop-body row is not in the probe, because the shape passes today; TASK-652 owns it.
<!-- SECTION:NOTES:END -->
