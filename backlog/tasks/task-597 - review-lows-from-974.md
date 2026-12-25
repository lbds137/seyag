---
id: TASK-597
title: 'the #974 round-3 review lows (banner scope, uncited credit shape, recipient trade-off, three cut meanings)'
status: To Do
assignee:
  - Seyag
created_date: '2026-12-25T22:20:00Z'
labels:
  - review-lows
dependencies: []
priority: low
ordinal: 597000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Round-3 review lows from #974 (claude[bot] PASS on c588583b; the PR merged 5d344728 with the verdict). All low; none blocking. Tick on the next touch of each area.

- [ ] blocking-question-channel-check.sh: with the no-RC banner variant and the crediting matrix in place, the boundary-less "lenient" comment (pre-merge ~:162-166; the QBLOCK no-RC variant and the python comment near :233-236) reads wider than what the hook now does — the near-strict answered-ask rules and the lane matrix narrowed it to the crediting path. Update its scope, or list what it covers as a bound.
- [ ] blocking-question-channel-check.probe.sh: the SendMessage credit rows read the formal-channel record from `input.message` with no cite. Cite a real transcript record that shows that field on a SendMessage tool_use, or mark the shape unverified in the probe's header.
- [ ] blocking-question-channel-check.sh: a SendMessage credits the formal channel regardless of recipient — the hook cannot tell the coordinating session from any other. Record that trade-off in the hook's header comment (caller-side judgment, matching core.md's "your coordinating session").
- [ ] rules/core.md: the three round-3 cuts — "Apply this at the moment of the miss: fix …" (:149, dropped the self-address), "Memory is shared by every session." dropped (:153), "a practice, rule, tool or fix" → "anything" (:156) — each shift meaning slightly. Optionally reconsider on the next rules touch that cuts bytes first (5 left under the 24,000 cap).

Resolved during the merge bookkeeping, not carried: round-3 low 5 (tick the TASK-587 card post-merge) — done in the same backlog commit that files this card.
<!-- SECTION:DESCRIPTION:END -->
