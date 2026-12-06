---
id: TASK-357
title: >-
  delegation skill: Transfer fallback log/status checks pass vacuously if git
  fails
status: Done
assignee: []
created_date: '2026-12-06T13:48:00Z'
labels:
  - skills
  - delegation
dependencies: []
priority: low
ordinal: 357000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during PR #601 pre-PR review (2026-12-06, Anthropic Sonnet): plugins/seyag/skills/delegation/SKILL.md lines 206 and 210 in the manual Transfer fallback block use [ -z "$(git -C "$WT" log --oneline "$BASE..HEAD")" ] and [ -z "$(git status --porcelain)" ]. If either git command fails (for example, unreachable BASE, missing worktree, or corrupt index), command substitution expands to empty string and [ -z "" ] passes vacuously, matching the Step 0 class fixed in PR #601. Fix shape: capture each output into a variable and check git exit status before testing -z (for example: log_out=$(git -C "$WT" log --oneline "$BASE..HEAD") && [ -z "$log_out" ] || ...), and add a probe covering failing git log / git status in the Transfer fallback block.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

Shipped in PR #617 (`b27c7484`): hardened the `delegation` skill Transfer fallback block against vacuous git command-substitution failures, added Transfer probes `T1`–`T9` in `tests/delegation-step0.probe.sh`, and folded carried lows from PR #601 (1–4) and PR #612 (1–6).
