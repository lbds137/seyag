---
id: TASK-403
title: >-
  discard-guard: step-0 allowance form count misses state-variable-carried reset
  flags
status: Merged
assignee: []
created_date: '2026-12-11T01:36:00Z'
updated_date: '2026-12-27T22:25:00Z'
labels:
  - guard
dependencies:
  - TASK-395
priority: medium
ordinal: 403000
merged_into: TASK-603
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Residual of the round-4 fix (PR #680): the occurrence-exact scan counting judged reset-hard forms classifies RAW text, while the judgment walk classifies STATE-EXPANDED argv. A chained variable-carried reset after the shipped step-0 block - V='reset --hard'; git $V (or git -C <main-checkout> $V) - is judged reset-hard by the walk (expand_vars resolves V from earlier assignments) but counts as zero in the scan (the literal --hard is not in the raw text), so the allowance still grants and the second reset passes silently.

Repro shape: shipped step-0 block (clean WT, agent branch) chained with 'cd <main-checkout> && V=reset\ --hard... ' - see judge_git (discard.py, destructive via parse_git on unwrapped argv) vs _scan_reset_hard (raw-text classification).

Why not fixed in #680: closing it needs either (a) threading the walk state into the scan, or (b) conservatively counting variable-bearing git stages - which re-opens the false-ask class TASK-395 closes (a harmless 'git log $REF' chained after the block would refuse the allowance and ask). Both are larger than the round; this task owns the decision.

Trigger: next discard-guard touch, or any review round raising a variable-carried bypass. The guard's documented boundary ('does not simulate bash') covers variable-carried flags until this lands.

Looked at again with #894 and still deferred: closing it needs the walk state in the scan, and counting every variable-bearing git stage would bring back the false asks TASK-395 removed. Same trigger, or a logged command that carries its reset flag in a variable.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-27: merged into TASK-603. The premise was wrong: the judgment walk does not expand git's arguments (discard.py's judge_git expands only the folder), so there is no walk/scan mismatch. Run against the hook, six variable-carried forms (V=--hard; git reset $V, git $V and others) pass with or without the step-0 block, while a literal second reset asks. That wider gap is TASK-603.
<!-- SECTION:NOTES:END -->
