---
id: TASK-558
title: >-
  safe-worktree-clean: hold a tree that a running process uses through its
  executable or arguments
status: Done
assignee: []
created_date: '2026-12-23T12:17:00Z'
updated_date: '2026-12-23T14:50:25Z'
updated_date: '2026-12-23T14:50:25Z'
labels:
  - worktrees
  - hooks
dependencies: []
priority: medium
ordinal: 558000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A tree can be judged SAFE while a running process still depends on files in it. Rule 2 calls `proc_scan cwd`, which reads only /proc/PID/cwd (checked 2026-12-23 in `plugins/seyag/bin/safe-worktree-clean`). A daemon started as /path/to/tree/bin/tool from another folder is missed. Reported by a peer session: on 2026-12-22 a checkout was removed under a running router, which then lost its helper files.

Suggested rule: hold the tree (live-cwd, or a new code such as live-process) when any process has inside the tree: its cwd (as now), its /proc/PID/exe target, or a command-line argument that is a path. Resolve a relative argument against that process cwd, and take the value of --opt=/path. Match whole path components, so /x/tree-2 does not hold /x/tree. Skip arguments that contain a newline (script text).

To settle: the cleaner names tree paths in its own arguments and in those of its parents, so its own process chain must not hold the tree it was asked about. Suggested by the requester, not tested: for the argument rule only, skip the cleaner itself, its ancestors (parent pid from /proc/PID/stat, up to 1) and every process whose parent chain reaches the cleaner (its python3 and git children carry the paths too). Keep the cwd and executable rules for ancestors, so a session sitting in a tree still holds it. A separate waiter or log watcher that names the tree would hold it; that errs towards keeping the tree.

Both ways in are open today: an unattended sweep and a session that runs the cleaner directly. Related: TASK-308 (one shared /proc scan with driver-retire).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A process started from another folder whose executable or script argument is inside the tree holds the tree, naming the pid
- [x] #2 A process that names only a sibling path with the same prefix does not hold the tree
- [x] #3 The cleaner and its own parent processes never hold a tree by naming it
- [x] #4 The scan still walks /proc once for all trees
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #903 (c190f195). `proc_scan` in `plugins/seyag/bin/safe-worktree-clean` now holds a tree when a process has its cwd, its executable or a path argument inside it, read in one walk of /proc. The new reason is `live-process`, with the pid, and it is not approvable; `live-cwd` keeps its meaning and wins over it. The check before removal uses the same scan. The cleaner, its ancestors and its descendants do not hold a tree by naming it. The same gap in driver-retire is recorded in TASK-308.
<!-- SECTION:FINAL_SUMMARY:END -->
