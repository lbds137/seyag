---
id: TASK-344
title: >-
  Measure and cut per-tool-call hook overhead (dispatcher, tighter matchers,
  caching)
status: In Progress
assignee:
  - seyag
created_date: '2026-12-03T22:16:00Z'
updated_date: '2026-12-11T19:23:00Z'
labels: []
dependencies: []
priority: high
ordinal: 344000
---

## Why now (owner ask, priority high)

the owner ruled (2026-12-03 ~17:15, relayed by Deck): "these are the kinds of things that I'd consider high priority, because they affect the entire fleet and slow down work across the board." Deck slotted it as Seyag's next unit after TASK-342 Part A (hooks are Seyag's territory).

## Measured baseline (Deck, 2026-12-03 17:10)

Load ~20 on 8 threads with 11 z.ai sessions active. Deck sampled R-state processes every 0.5 s (60 samples over 30 s, then 40 more broken down by script):

- seyag hooks/run.sh: runnable in 39/40 samples; ~1.3 runnable processes on average — the largest single class.
- statusline_core.py: 15/40 samples.
- shellcheck (a unit gate run): ~1.0.
- claude itself: ~0.6.

Harness overhead (hooks + statusline) exceeds the sessions' own CPU. hooks.json registers 32 PreToolUse hooks; every tool call in every session pays the matching ones as separate bash/python processes through run.sh.

## Ask

1. Measure per-tool-call hook wall and CPU time (Bash, Edit, Read, SendMessage), record before numbers.
2. Cut the overhead; record after numbers. Candidate shapes (keep generic for the public plugin):
   - one dispatcher process per event that runs all matching checks in-process;
   - tighter matchers so Read/Grep calls skip Bash-only guards;
   - caching of whatever each hook re-sources on every call.

## Comments

<!-- COMMENTS:BEGIN -->
created: 2026-12-04T09:22:00Z

---

Baseline data point for this audit: a consumer repo's PostToolUse cap-guard hook (Edit|Write
guard that measures with `claude-role --size --file`, shipped 2026-12-04) probe-prints its own
per-call costs on every suite run, so the audit can diff them over time: fast path (non-role
edit - one bash startup plus one string match, no python) 10.2 ms/call over 20 runs; slow path
(role-file edit only - python plus a 4-process claude-role chain) 232 ms/call over 5 runs. The
dispatcher shape above would fold such a hook's bash prefilter in as one more in-process
check; its python slow path already only pays on role-file paths.

---
<!-- COMMENTS:END -->

## Implementation Notes
<!-- SECTION:NOTES:BEGIN -->
2026-12-09 (Seyag, backlog sweep): not active since 12-04. Phase 1 shipped (9cc47404: one run.sh --event entry per multi-hook event). Not yet done: the after numbers against the 12-03 baseline, and phase 2 (in-process checks, tighter matchers, caching). Next Seyag unit on a strong lane after TASK-384.
<!-- SECTION:NOTES:END -->
