---
id: TASK-340
title: >-
  safe-worktree-clean check 5: a fully-ignored directory is judged as one
  collapsed entry, so per-path regenerable declarations under it never match
status: Done
assignee:
  - Seyag
created_date: '2026-12-03T16:51:00Z'
labels:
  - bin
  - tests
dependencies: []
priority: high
ordinal: 340000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner ruling via the coordinator (AskUserQuestion 12-03 ~12:07 EST): Seyag owns it; machloket
TASK-181 resumes its own queue and re-proves once this lands. Raised to high by the same
ruling (it blocks machloket TASK-181): when the release carrying the fix ships, Seyag
messages Machloket Server with that release. Unit assigned to whichever Seyag lane frees
first — lane A took it (B mid-unit, 12-03 12:0x).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A repo declaring an inner path under a whole-dir-ignored directory: a worktree holding only that inner path's scratch (empty dir and populated shapes both) shows no ignored hold on the outer directory
- [x] #2 A non-declared file elsewhere under that same directory still produces an ignored hold (the widening case cannot recur)
- [x] #3 Probe or unit coverage pins both shapes (collapsed entry empty; collapsed entry with content)
<!-- AC:END -->

Done 2026-12-03 in PR #570 (merged 0d6ee4c0, rebase-landed; Seyag lane A): `regen_verdict` judges a collapsed wholly-ignored directory by enumerating regular files and symlinks through one status-checked pipeline (a failed `find` or `sort` is a fail-safe hold), verdicting inner paths by ancestor-glob / exact template / cache-name fallback; collapsed-entry hold messages name the first failing inner path. The claude-review round found and a follow-up commit fixed a perf regression — cache-named collapsed entries pass whole again (0.34s → 16.6s → 0.53s measured on a 400-file node_modules fixture), and the inner cache walk checks ancestor leaf names before spawning `git check-ignore`. 12-row regen2 fixture pins the shapes; cloud suite green on the exact tree (run t340r3-e406a1a2ff-20261203T194528Z, 151/0, push-gate stamp tree 4df45045f4). Machloket Server gets the release ping when 0.3.267 ships (owner ruling in Description).
