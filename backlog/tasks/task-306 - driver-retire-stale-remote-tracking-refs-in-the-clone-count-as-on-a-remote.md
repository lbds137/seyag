---
id: TASK-306
title: >-
  driver-retire: stale remote-tracking refs in the clone count as "on a remote"
  (fetch --prune the clone before the R8 checks)
status: In Progress
assignee:
  - Seyag B
created_date: '2026-11-30T04:22:00Z'
labels:
  - bin
  - lane-b
  - lanes
dependencies: []
priority: medium
ordinal: 306000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From #502 claude-review (low 1, filed because it touches data). driver-retire's "commits on no remote" checks (`rev-list ... --not --remotes` for branches, detached HEADs and tags) read the clone's own refs/remotes/*, and only the base checkout is fetched. A lane branch pushed, then deleted on the remote (PR closed unmerged), keeps its stale refs/remotes/origin/<b> in the clone, so R8 passes and the branch is listed "pushed, no open PR" although no remote holds it. Nothing is lost today (refs.bundle --all carries the commits and the trash seam is recoverable), but the refusal is weaker than it reads. Fix: `git -C "$dest" fetch --prune -q origin` through nolock before R8, refusing when it fails (or compare against the base's freshly fetched remote refs).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A branch whose remote branch was deleted after the push refuses as "commits on no remote" (probe case red before the fix)
- [ ] #2 A failing fetch in the clone refuses rather than falling back to stale refs
<!-- AC:END -->
