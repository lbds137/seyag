---
id: TASK-296
title: >-
  driver-retire: spin down a driver clone safely (refuse on live or unsaved
  work, archive with checksums, release claims, remove via a trash seam)
status: In Progress
assignee:
  - Seyag B
created_date: '2026-11-30T00:21:00Z'
updated_date: '2026-11-30T01:56:00Z'
labels:
  - bin
  - lane-b
  - lanes
dependencies: []
priority: medium
ordinal: 296000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Generic counterpart to bin/driver-clone, requested by the machine platform session (its lane-scaling design assigns the generic core here; the machine wrapper for lane records, names, rc unit and trust revoke stays on that side). Searched: driver-retire / spin-down / lane-down / retire a lane in backlog and plugins, nothing; positive control: driver-clone matched.

Mechanism, as relayed (verify against driver-clone before building):
1. Refuse: target is the base clone or the declared release owner; caller cwd or session inside the target; any live process with cwd in the clone or its worktrees (/proc walk; never kills).
2. Refuse on unsaved work across the clone and every worktree: dirty/untracked outside a declared-regenerable list, commits on no remote, stashes, reflog-only commits, an open PR authored from it (gh failure = refuse). A pushed branch with no PR is listed, not refused.
3. Archive to a caller-given dir, checksums verified before anything is released or removed: git bundle of every ref; tarball of gitignored non-cache state (.claude/dispatch, .claude/state); the role file. Moving harness transcript dirs is an optional seam.
4. Release claims through SYG_TASK_CLAIM_CMD's release verb (platform contract: 'release PROJECT N --lane L --note TEXT', claim's exit codes, no-op unless In Progress under L): each In Progress task of the lane -> To Do, assignee cleared, dated note naming lane, last branch/PR, archive path. Pushed, or the run stops there, resumable.
5. Remove the clone through a caller seam (a trash command), never rm.
Dry run by default; --yes re-plans and refuses if the plan changed; every step idempotent and journaled for resume; --cancel works until the claim release.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each refusal in steps 1-2 has a probe case; a pushed branch with no PR is listed, not refused
- [ ] #2 Archive checksums verified before any release or removal; a corrupt archive stops the run
- [ ] #3 Claim release goes through the configured claim command's release verb; push failure stops resumably
- [ ] #4 Removal only via the configured trash seam; no rm path exists in the bin
- [ ] #5 Dry run default; --yes refuses on a changed plan; journal resume and --cancel probed; ships with its knobs.tsv rows
<!-- AC:END -->
