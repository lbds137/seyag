---
id: TASK-401
title: >-
  discard-guard: fail loud or closed on unbalanced quotes instead of silently
  judging nothing
status: Done
assignee: []
created_date: '2026-12-10T22:34:00Z'
updated_date: '2026-12-23T09:42:15Z'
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
- [x] #1 An odd quote count in the judged command no longer exits silently: the guard asks (fail closed) or emits a visible stderr line, pinned by a probe row
- [x] #2 Balanced-quote commands judge exactly as before (existing 106 probe rows stay green)
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #894. The early exit on an odd quote is gone from the discard, force-push, push-tree and worktree-branch guards, so the walk below it judges the command. The step-0 check reads comment-free text (`strip_comments` in `shell_quotes.py`, which takes comments from the bash-words scanner). Review found that a rebind behind `${x:-a #b}` would have passed; that is fixed, and so is an older hole where two apostrophes in comments hid the lines between them.

Every existing discard-guard row stayed green. On 252 logged heal blocks none stopped matching and nine started to; on 64 logged commands with an odd quote six verdicts changed, each one read. The same exit in the live-checkout and cwd-drift guards is TASK-552. The open review lows are in the carried-lows file.
<!-- SECTION:FINAL_SUMMARY:END -->
