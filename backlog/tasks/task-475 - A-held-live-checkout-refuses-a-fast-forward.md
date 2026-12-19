---
id: TASK-475
title: A held live checkout refuses a fast-forward
status: To Do
assignee: []
created_date: '2026-12-19T22:20:00Z'
labels:
  - guards
dependencies: []
priority: medium
ordinal: 475000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A hold on the live checkout (do not pull until told) exists only as prose in a role note, and the live-checkout guard allows `git pull --ff-only`, so one command deploys the held releases to every running session. It happened once: `git pull --ff-only -n` was taken for a dry run, but `-n` is `--no-stat`. Wanted: a hold that can be set and lifted explicitly (a marker carrying a reason), and while it is set, a pull or merge that would move the live checkout is refused with that reason. Cover a pull from a plain terminal if a git hook can do it (check which hook can stop a fast-forward; a PreToolUse guard alone sees only session commands). Ships with its toggle.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 With the hold set, `git pull --ff-only` (with and without extra flags) on the live checkout is refused and names the reason
- [ ] #2 With no hold set, pulls behave as before
- [ ] #3 Probe rows cover both, and the refusal is seen red first
<!-- AC:END -->
