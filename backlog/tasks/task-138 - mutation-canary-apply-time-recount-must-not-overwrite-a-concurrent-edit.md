---
id: TASK-138
title: 'mutation-canary: apply-time recount must not overwrite a concurrent edit (#395 review lows)'
status: Done
assignee: [seyag-b]
created_date: '2026-11-24T15:30:00Z'
updated_date: '2026-12-13T03:21:09Z'
labels:
  - mutation-canary
dependencies: []
priority: low
ordinal: 138000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Two lows from the PR #395 review, both on the apply-time recount path (`plugins/seyag/bin/mutation-canary`, the `py_rc -eq 4` branch).

1. If the target changes after the `.orig` backup but before the apply step reads it, the recount fails and the tool exits 2. Cleanup then runs the live restore, and with no `.mutant` yet it copies `.orig` over the target, which discards the edit the recount just detected. The window is narrow: an edit made during the baseline run is already in `.orig` (probe case 30). Intended fix, following the owner's 2026-11-24 ruling for the manual `--restore` path (refuse with exit 3 and keep the journal when later edits cannot be told apart): on rc 4, when the target differs from `.orig`, keep the journal and exit 3 instead of restoring.
2. The rc-4 message reads "old text occurs 0 times ... must be unique" when the text is gone. Say "not found at apply time" for the zero case.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 rc 4 with the target differing from `.orig` exits 3, keeps the journal and leaves the target as edited; a probe case pins it (an injected edit between backup and apply, or a documented reason it can't be seamed)
- [x] #2 the zero-count rc-4 message says "not found at apply time"; a probe case pins the text
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Fleet stale-claim clock reset 12-12 (relayed by Seyag A). Implementation EXISTS: PR #684 (head `479715a4`, branch `worktree-agent-b-task138`) is OPEN as a draft, fully green (probe shards 3/3, claude-review PASS via the zai lane, CodeQL, shellcheck; automerge idle-passing) and its body pins both ACs — the rc-4 concurrent-edit path exits 3 with the journal kept, and the zero-count message reads "not found at apply time". Held for the owner's draft read per repo policy; next: the owner's read, then merge.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped and merged in PR #684 (`479715a4`, automerged 2026-12-12).
<!-- SECTION:FINAL_SUMMARY:END -->
