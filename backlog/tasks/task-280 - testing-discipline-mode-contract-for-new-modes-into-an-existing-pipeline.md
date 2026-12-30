---
id: TASK-280
title: 'testing-discipline: mode contract for a new mode into an existing pipeline'
status: Done
assignee: []
created_date: '2026-11-28T23:39:58Z'
updated_date: '2026-11-29T10:40:00Z'
labels:
  - skills
dependencies: []
priority: high
ordinal: 280000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by a peer session on 2026-11-28. It relayed an owner ruling: hard-won testing wisdom moves into seyag so every project gets it. The project keeps only its wiring.

The gap: a change adds a new mode, flag or entry point to an existing pipeline. Examples: "regenerate as of an earlier time" running through code that assumes "as of now", or user-supplied text that may carry the app's own decorations back in. Each module is unit-tested with its neighbours mocked, and the bug sits at the seam. The skill's "Cover every mode and branch arm" and "one in-order test for a pipeline" bullets are close, but they fire per module.

Evidence (generic shape): one owner smoke of two just-shipped modes found three bugs that no test or review caught.
- In two of them, the as-of-earlier mode flowed into a fetch, a DB history load and a reconcile-deletes pass, all bounded "as of now". The reconcile pass soft-deleted rows outside the fetched window.
- In the third, user-edited text carried the app's own footer back in.

The unit:
1. **Mode contract** in plugins/seyag/skills/testing-discipline/SKILL.md: the spec or PR carries a table with one row per input the pipeline reads and per side effect it has (DB writes and deletes, sync or reconcile passes, caches, derived data, history loading). Each row states the new mode's required semantics and names the test that pins it.
2. **Review check:** the reviewer looks for the table and challenges missing rows. Locate the review agent's prompt or checklist at implementation time (grep the review workflow and skills); don't assume its path.
3. **Real-chain test:** at least one per new mode, faking only external boundaries (network, DB or an in-process DB, model client), and shown red against a deliberate mutation before it is trusted.

Constraints: no project specifics in tracked text. Check what tests/*.probe.sh pin in the skill before editing. Cut before adding.

Promote when: the first A-lane batch after the 2026-11-29 01:00 reset, after TASK-277 and with or after TASK-278 and TASK-279.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 the skill carries the mode-contract table rule, with the seam-not-module reason in one sentence
- [x] #2 the review agent's check challenges a new mode whose PR has no table or is missing rows
- [x] #3 the real-chain, mutation-shown-red test rule is in the skill
- [x] #4 probes green; no project-specific text (coupling lint)
- [x] #5 the requesting session is told the version it shipped in
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
0.3.248 (#481) shipped §5; the source project told (with a paste line for its own CI review prompt). AC #2 waits on lane B's delegation reviewer-brief clause; close on its merge.

AC 2 shipped in #482 (9406261, lane B): delegation reviewer brief checks the mode-contract table. Release line folds into the next lane-A release; tell the source project that version.
<!-- SECTION:NOTES:END -->
