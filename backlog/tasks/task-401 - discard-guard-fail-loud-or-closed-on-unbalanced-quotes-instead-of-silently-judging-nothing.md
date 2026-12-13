---
id: TASK-401
title: >-
  discard-guard: fail loud or closed on unbalanced quotes instead of silently
  judging nothing
status: To Do
assignee: []
created_date: '2026-12-10T22:34:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 401000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The discard guard's quote-balance path (strip_quoted_indexed in hooks/discard-guard.sh) exits silently when the judged command carries an odd number of quote characters: the guard judges nothing, the hook exits 0, and the command proceeds with no protection. Fail-open in a guard whose job is asking the owner before destructive git.

Observed live during TASK-395: the delegation SKILL.md step-0 comment carried an apostrophe ("the unit worktree's absolute path"), making every judged copy of the shipped block quote-unbalanced; replay rounds 1-3 all appeared PASS because the judge never ran on them. TASK-395 fixed the live trigger by rewording the SKILL.md line (no apostrophe), but the seam stays: any future apostrophe in the step-0 block - comment, string, or a dispatcher-filled value - re-silences the guard the same way.

Ask: make the odd-quote case fail closed (ask, with a message naming the unbalanced quotes) or at minimum fail loud (a visible stderr line), plus a probe row in discard-guard.probe.sh pinning the new behavior. Keep the balanced-quote fast path unchanged.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 An odd quote count in the judged command no longer exits silently: the guard asks (fail closed) or emits a visible stderr line, pinned by a probe row
- [ ] #2 Balanced-quote commands judge exactly as before (existing 106 probe rows stay green)
<!-- AC:END -->
