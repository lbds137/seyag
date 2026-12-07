---
id: TASK-361
title: 'cwd-drift-guard: pass stated leading cd intent and cover relative git -C / nested worktree add'
status: Deferred
assignee: []
created_date: '2026-12-07T00:18:00Z'
labels:
  - hooks
  - deferred
dependencies: []
ordinal: 361000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deferred; trigger: next `cwd-drift-guard` touch or when weekly FP volume rises above noise.

2026-12-06 7-day all-slug replay of `plugins/seyag/hooks/cwd-drift-guard.sh` (72,730 Bash commands across 1,286 files) produced only 6 blocks total (0.008%): 3/6 (50%) were linked-worktree warn-once blocks on commands starting with an explicit `cd <worktree> && ...`, and 3/6 had no leading `cd`. Because total FP volume is 3 commands per week (0.004%), ruled out as a standalone PR for now; fold stated leading `cd` pass-through (plus relative `git -C` / nested `worktree add` checks) on the next touch of `cwd-drift-guard`.
<!-- SECTION:DESCRIPTION:END -->
