---
id: TASK-269
title: 'Limitation disposition: every "not supported" claim gets a "could we build it?" check'
status: Done
assignee: [seyag-a]
priority: medium
labels: [rules, hooks, continuous-improvement]
created_date: '2026-11-27'
---

## Description

Owner direction (11-27): when an agent says something is not currently supported (a tool refuses an input shape, a command skips a case, a feature is missing), the agent must not just accept it and move on. It should ask whether the limitation could be removed, and if it could, file it with a priority on the owning project's tracking surface. The aim is continuous improvement: a limitation is a candidate fix, not a fact of life.

The current rules cover only part of this. "Everything not done gets a disposition" covers work the agent declines. "Fix what you touch, file what you find" covers defects. Neither one clearly covers a capability gap in the tooling that the agent works around and then forgets.

Motivating shape (generic): a relay CLI refused a two-question ask ("single-question relay refuses partial answers"). The agent drove the UI by hand, which worked but left no log entry. A stop command skipped one session type, and the agent quit that session by hand. Only the first gap got filed, and only because the owner asked.

## Proposed shape (decide at pickup)

- **Rule clause** (one line, folded into "Everything not done gets a disposition"): a limitation hit or reported ("X doesn't support Y", "refuses", "no way to") gets a disposition in the same turn: filed (with a task id), ruled out (with the reason), or already tracked (with the id).
- **Hook** (mechanical trigger): a Stop-time check over the final message. When it matches a limitation phrase ("not supported", "doesn't support", "refuses", "no way to", "can't do") with no task id or "ruled out" nearby, it nudges once: "limitation named without a disposition". It is advisory, like the existing status-claim cite hook.
- **Workaround detector** (optional): when an agent routes a tool's refusal through a manual path (raw keystrokes, hand edits), the same nudge fires.

## Acceptance

- [x] The rule clause lands, and it reads well beside the existing disposition rule. (core.md:60 clause folded into the disposition rule, PR #1071, merge ec9952c2)
- [x] The hook has probes: a positive case (a limitation with no id, which nudges), a negative case (a limitation plus a task id, which stays silent) and a false-positive guard (quoted tool output that contains "refuses", which stays silent). (limitation-disposition-check.probe.sh, 36 cases incl. both production arms through `run.sh --event Stop`, green in PR #1071)

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2027-01-01 07:58 EST: claimed by seyag-a (z.ai lane; the lane gate went green at 07:56 after the 5h window reset). Shape decided at pickup: rule clause in core.md disposition rule + advisory Stop hook; the optional workaround detector is not built in this unit (disposition on the card when the unit closes).
Stays open: the Done transition and the two Acceptance boxes tick after the unit's PR merges, not on it — the PR's commits carry a recorded green suite run on their exact tree, and a card commit on the branch would move the tree off that recorded run; the transition lands on main by the backlog-only path once the PR is merged. (2027-01-01 11:00 EST, seyag-a)
2027-01-01 12:00 EST, seyag-a: Done via PR #1071 (review PASS on `b646c17c`, merge `ec9952c2`; the exact tree `71e989b502` carried cloud run `task-269-r4b-b646c17ccd-20270101T163716Z` green). PR #1070 closed CONFLICTING (mirrored card edits vs main's TASK-673/674); #1071 is its successor with a byte-identical diff. Shape reversed from advisory to block-once at the owner's ruling (2027-01-01, structured ask) after review r1's high verified the advisory nudge never reached the model. The optional workaround detector is **ruled out** on merit: the rule clause demands a disposition for every limitation shape regardless of how the agent routed the refusal, and the Stop hook already fires once per turn on any uncovered limitation line, so a detector for the worked-around sub-shape adds a third mechanism without a behavior the first two miss; re-propose on evidence (a real worked-around refusal with no disposition that both missed). Review r2 (PASS, 8286037408) carried 9 lows to `docs/local/next-pr-lows.md` (#1071 entry), incl. the markers.sh extraction and the curly-apostrophe gap.
<!-- SECTION:NOTES:END -->
