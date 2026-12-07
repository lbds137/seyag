---
id: TASK-176
title: 'Branch-commit guard, slice B (the commit-blocking half): deferred'
status: To Do
assignee: []
created_date: '2026-11-25T15:00:00Z'
labels:
  - hooks
  - guard
dependencies: []
priority: low
ordinal: 176000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Disposition: deferred. Trigger: the non-Anthropic audit is finished.

The branch-commit guard design was accepted on 10-29; slice A shipped as 6c57d0c. Slice B (`commit-branch-guard.sh`, its probe and `lib/commit_branch_guard.py`) sat uncommitted in the `guardB` agent worktree. Its round-3 review (11-01) left about a dozen bypass findings open; the findings live in the main checkout's gitignored dispatch folder as `branch-commit-unitB-round3-review.md`.

Until 12-04 this deferral was recorded only in that gitignored file. The WIP was preserved 2026-12-04 as ab4b720 on branch `worktree-agent-guardB` (base d41779df, seyag 0.3.110; unpushed - WIP against a stale base, push gate not run). On 2026-12-07 the guardB worktree was retired: the commit now lives on the main checkout's local branch `task-176-slice-b` (outside the `worktree-agent-*` namespace the worktree cleaner deletes; still unpushed), and the worktree's gitignored dispatch notes (`branch-commit-unitB.md`, `branch-commit-unitB-round2-triage.md`, `unitB-review-brief.md`, `unitB-review2-brief.md`) were copied to the main checkout's `.claude/dispatch/task-176-slice-b/`. When picked up, start from the round-3 findings and rebase `task-176-slice-b` onto current main.
<!-- SECTION:DESCRIPTION:END -->
