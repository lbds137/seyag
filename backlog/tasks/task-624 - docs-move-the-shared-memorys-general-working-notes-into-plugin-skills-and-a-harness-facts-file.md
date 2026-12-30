---
id: TASK-624
title: >-
  docs: move the shared memory's general working notes into plugin skills and a
  harness-facts file
status: Done
assignee:
  - Seyag
created_date: '2026-12-27T17:55:00Z'
updated_date: '2026-12-29T08:16:47Z'
labels:
  - docs
dependencies: []
priority: medium
ordinal: 624000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Peer request (the coordinator, 2026-12-27). Nine sections of ready text, each naming its target under plugins/seyag/, held in a private hand-off file (path in the Seyag role file; never name it or its source lines in this repo). Suggested split: one PR for the skills (sections 1 to 8), one for the new harness-facts file (9). Check each claim against current tools first; drop what is outdated or already said; shorter is better. Section 3f: if small, make the scope check accept a bare path followed by a dash instead of adding the text. When on main, send the coordinator the landed and dropped sections with reasons; the coordinator deletes the source notes only after that.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Each of the nine sections is landed or dropped with a reason
- [x] #2 the coordinator has the landed and dropped list after merge
<!-- AC:END -->

## Final Summary

- Sections 1–8 landed in PR #1010 (`7dd3c0c3`): 1a in `delegation/concurrency.md`, 1b–1e in `pr-monitoring/SKILL.md` (with rationale split to `pr-monitoring/rationale.md`), 2 in `security-sweep/SKILL.md`, 3a/3b/3g in `delegation/SKILL.md`, 3c in `delegation/stale-worktrees.md`, 3d in `delegation/concurrency.md`, 3e in `delegation/failure-and-redo.md`, 5 in `eval/SKILL.md`, 6 in `going-public/SKILL.md`, 7 in `review-response/edit-shapes.md`, 8 in `railway-ops/SKILL.md`; dropped 3f (`scope-drift` already handles bare path + dash, `aa401f4b`) and 4 (`backlog-md/SKILL.md` already covers finish-or-split).
- Section 9 landed in this follow-up PR as `plugins/seyag/skills/delegation/harness-facts.md`, linked from `plugins/seyag/skills/delegation/SKILL.md` (`## Harness facts`); dropped the `jq` `$a-$b` bullet after probing `jq-1.8.2` (`$a-$b` evaluates to `3`, not one identifier).
- Complete landed/dropped list recorded in the peer handoff upon merge.
