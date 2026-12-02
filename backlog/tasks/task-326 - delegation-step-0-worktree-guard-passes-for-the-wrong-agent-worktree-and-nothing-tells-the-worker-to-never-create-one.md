---
id: TASK-326
title: 'delegation step-0 worktree guard passes for the WRONG agent worktree, and nothing tells the worker to never create one'
status: To Do
assignee:
  - Seyag B
created_date: '2026-12-02T20:20:43Z'
labels:
  - skill
  - lane-b
dependencies: []
priority: medium
ordinal: 326000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Observed 2026-12-02 (Seyag A, reported to B; delegation is B-owned): A dispatched a seyag:implementer for t195 while the DRIVER session's cwd sat inside the t315 unit worktree. The worker inherited that cwd, and step-0's first guard — `pwd | grep -q '/\.claude/worktrees/'` (skills/delegation/SKILL.md "Worktree contract") — passed, because it checks for SOME agent worktree, not THE unit's own. The worker then created the missing unit worktree itself, running `git worktree add` from the inherited cwd; the new tree landed NESTED at `t315/.claude/worktrees/t195` instead of the repo-level `<repo>/.claude/worktrees/t195` the brief named. The contract's right-after-dispatch `git worktree list` check caught it; A relocated (remove + re-add at the canonical path, commit 65d16c8 intact) — unit code fine, one dispatch wasted.

Two defects, one root — the worker-facing step-0 never pins WHICH worktree it is in:

1. The pwd guard is "any `/.claude/worktrees/` path". Everything downstream (HEAD check, and the ONE sanctioned `git reset --hard`) is scoped by it, so a worker in a SIBLING worktree proceeds into the guard family with the wrong tree. The reset can only fire when the sibling is clean, on `worktree-agent-*`, and has no commits outside REQ (`REQ..HEAD` empty) — it moves a stale sibling pointer without discarding unique commits, but it is still a wrong-tree write from a block whose stated job is to scope the sanctioned reset.
2. Worktree creation is the DRIVER's job (SKILL.md worktree guidance; the project rules' dispatch contract), but no worker-facing line says a missing worktree is STOP-and-report. The worker improvised the add; a relative path plus the inherited `$PWD` did the rest.

Fix shape (candidates for the fixer to ground): pin step-0's guard to the exact unit worktree — the spec fills the absolute path (e.g. `[ "$(pwd -P)" = "<repo>/.claude/worktrees/<unit>" ]`, or a canonical check against the repo root from `git rev-parse --git-common-dir`), never $PWD-relative; and add one worker-facing contract line: the worker never runs `git worktree add` — a missing or mismatched worktree is STOP-and-report. Check probes that pin the step-0 block's text (wording change usually needs its probe in the same diff) and the CLAUDE.md line naming step-0 as the sanctioned `git reset --hard` (rules are A-side; route any wording change there).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-02 (Seyag B, filing): evidence — SKILL.md:135 `pwd | grep -q '/\.claude/worktrees/'` (matches any agent worktree; A's inherited t315 cwd passes it); SKILL.md:139 `case "$(git branch --show-current)" in worktree-agent-*)` (any agent branch, not the unit's); SKILL.md:137-142 the sanctioned reset block. The creation instruction A's worker improvised has no canonical-path anchor in the worker-facing text — SKILL.md:37's `-C <repo>` absolute form exists for cross-repo dispatch but the same-tenant path is prose. Fixer: grep tests/ for pins on the step-0 block (dispatch-spec-ledger-gate, delegation probes) before wording; replay A's scenario (dispatch with inherited wrong-worktree cwd) as the red-first case; the skill file is NOT md-only-exempt, so the probe suite gate applies.
<!-- SECTION:NOTES:END -->
