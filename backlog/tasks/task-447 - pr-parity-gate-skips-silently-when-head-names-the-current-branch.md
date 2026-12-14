---
id: TASK-447
title: pr-parity-gate skips silently when --head names the current branch
status: To Do
assignee: []
created_date: '2026-12-14T22:40:00Z'
labels:
  - hooks
  - pr-parity
dependencies: []
priority: medium
type: bug
ordinal: 447000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`plugins/seyag/hooks/lib/checks/pr-parity-gate.py` skips any `gh pr create` carrying `-H`/`--head` (L143), reading it as another head branch. When `--head` names the branch checked out in the hook's cwd, the local diff is the PR's diff, so the skip is a false negative, and it prints no skip note (contrary to the fail-open note contract in `plugins/seyag/hooks/pr-parity-gate.sh`). Bit twice on 2026-12-14 (#767 and #768, both opened with `git push -u origin B && gh pr create --head B ...`): each went red on CI parity-drift and needed a body edit plus two job reruns. Replay: the same command without `--head` blocks (rc 2), with it passes (rc 0, no output).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 `--head B` (and `-H B`, `--head=B`, `owner:B`) where B is the cwd's current branch is judged like a bare `gh pr create`
- [ ] #2 A `--head` naming another branch still skips, now with a `pr-parity-gate: skipped (...)` note
- [ ] #3 Probe rows for both cases in `plugins/seyag/hooks/pr-parity-gate.probe.sh`
<!-- AC:END -->
