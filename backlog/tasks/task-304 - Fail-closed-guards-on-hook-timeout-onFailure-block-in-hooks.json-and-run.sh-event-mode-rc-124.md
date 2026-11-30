---
id: TASK-304
title: >-
  Fail-closed guards on hook timeout: onFailure block in hooks.json and run.sh
  event mode rc 124
status: To Do
assignee: []
created_date: '2026-11-30T03:07:00Z'
updated_date: '2026-11-30T09:42:00Z'
labels:
  - security
  - hooks
  - lane-a
dependencies: []
priority: medium
ordinal: 304000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From TASK-299 grounding. Claude Code docs (hooks.md: timeout default 600 s; a timed-out PreToolUse command hook does not block; 'onFailure': 'block' makes failure or timeout block, requires v2.1.295+). TASK-299 bounds private-term-guard's own work below its limit, but any guard that hangs or crashes still fails open, and run.sh event mode ignores rc 124 for every hook. Candidate class fix: a per-hook fail-closed marker (opt-in toggle) that sets onFailure block in hooks.json and makes run.sh event mode treat rc 124 / crash of a marked hook as a block. Needs: host-version floor probe (claude --version vs 2.1.295), and a decision on which guards are fail-closed (security ones: private-term-guard, push-tree-guard, publish-gate) vs fail-open by design.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Host-version floor verified by probe before onFailure lands
- [ ] #2 run.sh event mode blocks on timeout/crash of a hook marked fail-closed; probe pins it
- [ ] #3 The fail-closed set is a toggle, documented in knobs.tsv / docs
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
#506 review low 1 (security-touching, so filed here, not carried): in private-term-guard, an early sys.exit(0) inside the try (no terms, no items, bypass message, invalid regex) unwinds into finally; a one-shot alarm landing before finally's DONE[0]=True raises HookDeadline out of finally -> python exit 1 -> wrapper allows (on bypass/invalid-regex the block text is already printed). Microsecond window. Fix: set DONE / disarm before each early exit, or make on_alarm check a flag set before any exit. Folds into this task's fail-closed work (a python crash = allow is the class).
<!-- SECTION:NOTES:END -->
