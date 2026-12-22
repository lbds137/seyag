---
id: TASK-361
title: 'cwd-drift-guard: pass stated leading cd intent and cover relative git -C / nested worktree add'
status: To Do
assignee: []
created_date: '2026-12-07T00:18:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 361000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deferred; trigger: next `cwd-drift-guard` touch or when weekly FP volume rises above noise.

2026-12-06 7-day all-slug replay of `plugins/seyag/hooks/cwd-drift-guard.sh` (72,730 Bash commands across 1,286 files) produced only 6 blocks total (0.008%): 3/6 (50%) were linked-worktree warn-once blocks on commands starting with an explicit `cd <worktree> && ...`, and 3/6 had no leading `cd`. Because total FP volume is 3 commands per week (0.004%), ruled out as a standalone PR for now; fold stated leading `cd` pass-through (plus relative `git -C` / nested `worktree add` checks) on the next touch of `cwd-drift-guard`.

Reopened 2026-12-22: the deferral rested on a wrong number. The replay cannot reproduce the warn-once rule (it feeds the recorded cwd of each entry and wipes the state per file), so its 6 blocks are not the live rate. Block results in the transcripts of the last 7 days: 279 different calls blocked by the warn-once rule, each counted once by call id; 132 of them start with their own `cd` (131 to an absolute path), and 59 repeat a session and directory already warned about. (An earlier count here, 412 and 188, included copies of one call.) The next-touch trigger had also fired (the hook changed on 12-14 and 12-17). Do it together with TASK-412 (memo per cwd), same function.
<!-- SECTION:DESCRIPTION:END -->
