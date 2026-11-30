---
id: TASK-306
title: >-
  driver-retire: stale remote-tracking refs in the clone count as "on a remote"
  (fetch --prune the clone before the R8 checks)
status: Done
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
- [x] #1 A branch whose remote branch was deleted after the push refuses as "commits on no remote" (probe case red before the fix)
- [x] #2 A failing fetch in the clone refuses rather than falling back to stale refs
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped without `--prune`, against the title's sketch: pruning would erase tracking refs and so drop their commits from refs.bundle --all. Instead the clone is fetched with `--no-prune` (a user's fetch.prune default is overridden) and `followRemoteHEAD=never`, each remote's branches are listed with `ls-remote --heads`, and R8 (branches, detached HEADs, tags) judges against those live tips only. R10 lists an upstream the remote dropped as "its upstream X is gone from the remote". The fetch, the listing or a moved tip each refuse. Probe t306a-e covers this (red 13/157 before the fix, plus the fetch.prune case red 1/169). The same PR folds #502 lows 2, 5, 6 and 7: state_sums is checked after the tar; a worktree inside the clone but outside .claude/worktrees is refused; NUL output is read directly and names with a newline are refused; a partial extra/ is moved aside. Cross-family review via council (OpenAI): adopted --no-prune, a status check on each tag's walk, and a check after the mv. Its unpatched fail-open claim was falsified (a failed git cherry keeps every commit, so the branch is refused).
<!-- SECTION:NOTES:END -->
