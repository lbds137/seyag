---
id: TASK-550
title: >-
  A session that compacts every few calls is told to name /clear, not /compact
status: Done
assignee: []
created_date: '2026-12-23T07:22:00Z'
updated_date: '2026-12-23T14:22:23Z'
labels:
  - usage
dependencies: []
priority: medium
type: feature
ordinal: 550000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Some sessions compact again within a few calls, because the context right after a compaction (rules, the summary, the skills invoked so far) already sits close to the trigger. Measured with `usage-sweep --process --by-session` over 2026-12-20 06:00Z to 2026-12-23 05:50Z: two sessions compacted 289 times, one of those paid off, and together they were about 17% of the weighted Claude bill. Nothing tells such a session what is happening.

A second, separate measurement over five sessions agrees (an inference, not a test): the number that matters is the room between the first call after a compaction and the trigger. The worst session had about 23k tokens of room, the healthy ones about 90k. In it a compaction left about 187k tokens where a fresh start was about 114k, so `/clear` frees far more than `/compact`.

Ask: when the last few compactions of a session each bought fewer than about 10 calls, say so once, with the room left, and tell the session to name `/clear` with a handoff at its next boundary. `context-size-reminder` or the post-compaction text of `session-start.sh` can carry it; both already read the log or know that a compaction just ran. The compaction arithmetic lives in `plugins/seyag/lib/usage_process.py`: no second copy.

It advises only: it never blocks and never clears.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A fixture log whose last three compactions are each followed by under 10 calls gets the line, with the room left; one with 30 calls between them does not
- [x] #2 A replay over local logs names the sessions it fires on and how often, before the threshold is fixed
- [x] #3 The check has its own toggle, documented in `docs/config.md`
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #901 (961c72d2). On a compact start, a session whose last three compactions were each followed by fewer than 10 calls gets one line, once per session, with the room left and the advice to name `/clear`. The rule is `short_streak` in `plugins/seyag/lib/usage_process.py`, and its own switch is the component `compact-streak`. A 14-day replay (378 sessions that compacted) fired on 8 sessions once streaks ended by a requested compaction were left out.
<!-- SECTION:FINAL_SUMMARY:END -->
