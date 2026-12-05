---
id: TASK-347
title: >-
  Role-file soft size budget: claude-role --set trims at a measured target below
  the 10000-char cap
status: Done
assignee: []
created_date: '2026-12-04T00:03:00Z'
updated_date: '2026-12-05T02:36:21Z'
labels:
  - claude-role
dependencies: []
priority: high
ordinal: 347000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
TASK-318 (#526) gave role files an age-based archive and an over-cap warning, but both key off the 10000-char rendered hard cap: files grow until they hit it, and every --set write near the wall pays a trim first. Measured 2026-12-03 with claude-role --size: 14 active role files sit between 9032 and 9947 of 10000.

Ask:
- Measure the fixed preamble + frontmatter size first (TASK-318 measured about 2100 - re-verify against the current binary), then pick the target from that measurement so the budget still leaves room for a working Handoff + Next (~7000 is the starting candidate shape, not the spec).
- When a --set write crosses the target, archive the oldest Handoff notes and stamped Next lines down to the target - a trim lands with headroom left, not at the wall.
- The 10000-char rendered cap stays the hard limit; the target is a soft budget that trims early.
- Expose the target as a generic env knob.
- Coordinate with the machine's role-file PostToolUse cap guard (shipped: a separate private-repo task) so both mechanisms read ONE shared threshold - no diverging constants.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Preamble + frontmatter size measured before the target is fixed (re-verifies TASK-318's ~2100)
- [ ] #2 A --set write crossing the target archives oldest-first down to the target; under-target writes untouched
- [ ] #3 10000-char hard cap unchanged; probe pins crossing-trims, under-target-untouched and cap behavior
- [ ] #4 One shared threshold agreed with the machine's role-file PostToolUse cap guard effort
<!-- AC:END -->


## Comments

<!-- COMMENTS:BEGIN -->
created: 2026-12-05T02:31:01Z

---

The task's ask text named archiving "stamped Next lines" alongside the Handoff notes; ruled
out for v1 (shipped in PR #581): the trim machinery moves Handoff-note stamps, and the first
`## Next` bullet is the live status `claude-role --stamp` derives its STATUS frontmatter from,
so auto-archiving Next lines would silently break checkpoint derivation for every session
stamped from the file. AC #2 as listed (oldest-first Handoff notes, under-target untouched)
ships as-is; Next archiving would need a stamp-aware carve-out and its own task.

---
<!-- COMMENTS:END -->
