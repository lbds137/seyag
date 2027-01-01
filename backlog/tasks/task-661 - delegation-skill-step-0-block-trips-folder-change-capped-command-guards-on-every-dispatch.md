---
id: TASK-661
title: >-
  delegation skill step-0 block trips folder-change-capped command guards on
  every dispatch
status: Done
assignee:
  - Seyag B
created_date: '2027-01-01T01:24:00Z'
updated_date: '2027-01-01T06:48:00Z'
labels:
  - skills
dependencies: []
priority: medium
ordinal: 661000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The delegation skill's Worktree contract section tells dispatchers to paste the step-0 block verbatim into every spec, and workers run that block at step 0. The block is one compound command: a case over the WT value, an if/then heal branch containing git reset --hard, and command substitutions that change directory. A local command guard that caps how many folder changes a single command may make refuses the shape (refusal message: changes folder too many times to check), so the sanctioned self-heal is blocked at dispatch and again inside the worker - recurring on every delegation unit.

Observed across independent sessions and consecutive unit dispatches, on two shapes: the pasted verbatim block, and a plain multi-grep compound whose echo labels contain the literal substring that names the change-directory builtin. Both refusals were visible rc-2 blocks; work in both cases continued only through per-session workarounds.

Two workarounds are in use and both were observed to pass: splitting the block verbatim into two commands at its natural seam (the WT identity check, then the base self-heal), and writing the block to a script file the worker executes. Both are per-session knowledge, not recorded in the skill, so the next dispatch trips the guard again.

Fix direction: make the sanctioned shape itself guard-safe. Split the skill's step-0 block into two self-contained commands (each re-checks what it needs), update the skill text and tests/delegation-step0.probe.sh (it runs the block in a scratch repo and must follow the split), and say in the skill that the block ships as two commands so adopting machines' folder-change-capped guards pass it. Alternative: bless the step-0-as-script shape (the spec carries a script path; the worker runs the file) as the sanctioned transport.

Related: TASK-659 (live-checkout-guard loses a chained change-directory into a compound block - the walk-side cousin of the same block shape).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The skill's step-0 block ships as two self-contained commands and tests/delegation-step0.probe.sh pins the two-command shape (heals a stale base, stops on each failing condition it stopped on before)
- [x] #2 The skill text says the block ships as two commands and why, so dispatchers paste the passing shape
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2027-01-01 (lane A, advisor pass on TASK-659): the folder-change cap that refuses the step-0 block run inline is a host-level machine guard outside this plugin, not a seyag hook; a tracked-text search finds no such cap in seyag. Landing this card needs no seyag-side cap change, and the cap's verdict on the rewritten two-command shape stays a machine-side question.
Done 2027-01-01 (Seyag B): the block ships as two commands split at the identity/self-heal seam by a marker comment line - command 1 is the WT identity check, command 2 restates REQ and carries the base self-heal, no variable crosses the seam. The probe splits on the marker, runs the parts as separate bash invocations (the real transport), pins command 2 healing a stale tree standalone, and fails if the block is rejoined; all STOP messages and pins byte-identical. 139 probe rows green (22 step-0 cases plus the T1-T9 transfer cases and prose pins). The cap's verdict on the new shape stays machine-side per the note above.
<!-- SECTION:NOTES:END -->
