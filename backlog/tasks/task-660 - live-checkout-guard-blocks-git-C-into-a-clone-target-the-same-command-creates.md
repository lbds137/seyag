---
id: TASK-660
title: live-checkout-guard blocks git -C into a clone target the same command creates
status: Done
assignee: []
created_date: '2026-12-31T22:31:00Z'
updated_date: '2027-01-01T05:19:43Z'
labels:
  - guard
dependencies: []
priority: medium
ordinal: 660000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Sibling of TASK-561 (Done), which taught live-checkout-guard to resolve scratch repos created in the same command by `git init`. A target created by `git clone` is not recognized: with the session's cwd at the live plugin checkout, `git clone -q <repo> /tmp/<dir>/old` followed by `git -C /tmp/<dir>/old checkout -q -B main <sha>` is refused with `git checkout -B in live checkout` (rc 2) — the clone target does not exist when the judge runs, so `-C` resolution falls back to cwd, which is the live root. A following `git -C <target> worktree add` is refused the same way.

Runtime evidence: a hook-JSON probe on the current main reproduces rc 2 with that exact message; a session driving the delegation step-0 flow hit the refusal live. Non-repro shapes, runtime-verified while narrowing: the same two lines with cwd outside every live root pass; a clone target that already exists on disk as a real repo outside every live root passes. Blocking variable: the target is created (not yet on disk) by an earlier statement of the same command, and cwd is the live root.

Fix direction: extend the TASK-561 same-command-created-target resolution to clone-shaped statements (`git clone ... <dst>` binds <dst> as created), or resolve `-C` targets against earlier statements of the same command before falling back to cwd. Related: TASK-23 (Deferred, trigger: next live-checkout-guard touch) holds review leftovers for this guard.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Red-first probe row in plugins/seyag/hooks/live-checkout-guard.probe.sh: git clone plus git -C into the just-created target from a live-root cwd is allowed
- [x] #2 The same-command-created-target resolution covers both init-created (TASK-561) and clone-created targets
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Built in PR #1064. `note_git_clone` records the clone's last positional as a created repository through the same `_note_new_repo` chain `note_git_init` uses (scratch-var, expansion, absolute-or-cwd-join, live-root and newness checks; init and clone keep their own early returns). Refusal branches pinned as deny rows in the probe: one-positional, `--separate-git-dir`, destination under a live root, and a value option's word skipped while scanning positionals; the existing-non-empty destination refusal is deliberately not row-pinnable (its refusal makes `git -C <dest>` resolve to an ordinary directory outside every live root, so the command is allowed and fails naturally at run time).
<!-- SECTION:NOTES:END -->
