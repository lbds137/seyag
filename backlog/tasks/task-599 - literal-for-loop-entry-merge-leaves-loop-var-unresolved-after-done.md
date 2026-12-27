---
id: TASK-599
title: 'after a literal for-loop, the entry merge keeps the loop var None: post-loop $var stays unverifiable'
status: To Do
assignee: []
created_date: '2026-12-25T23:52:05Z'
labels:
  - hooks
dependencies: []
priority: low
type: enhancement
ordinal: 599000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The shared walk never binds a `for` variable: at every `for`/`select` entry it sets the name to None (lib/shell_state.py, the `for` handler), so `$r` is unverifiable to every walk consumer, inside the loop and after `done`. That is fail-closed. It costs a false block when the list is literal (`for r in a b; do :; done; gh pr create --repo me-owner/$r` exits 2).

Not to be fixed from the upstream-submission-guard side: resolving `$` targets there was ruled out (TASK-593). Worth doing only if a walk consumer needs post-loop values. A per-item binding also has to cover two costs found in review of an attempt that did not ship: each literal loop leaves N+1 worlds that cannot merge (a second 8-item loop hits the 64-world cap), and `_dedup` past the cap keeps the first 63 plus the last, so a middle item's world can drop unjudged.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A walk consumer that needs a `for` variable's value gets every literal item in the loop and the last item after `done`, pinned by red-first rows in tests/shell-state.probe.sh, with each other consumer's flipped rows updated in the same diff
<!-- AC:END -->
