---
id: TASK-305
title: >-
  private-term-guard: a git call hitting _git's 10 s subprocess timeout may read
  as no outbound items (fail open)
status: Done
assignee:
  - Seyag
created_date: '2026-11-30T03:28:00Z'
updated_date: '2026-11-30T20:40:00Z'
labels:
  - security
  - hooks
  - lane-a
dependencies: []
priority: medium
ordinal: 305000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From TASK-299 council review (openai gpt-6.2-sol), not yet verified against the callers. hooks/lib/prepush_state._git returns None on subprocess.TimeoutExpired (timeout=10) and on OSError, the same value as a failing git command. If outbound_items (staged diff, commit diffs) or the public/enforcing judges collapse that None into 'no staged lines' / 'not public', a slow git (huge diff, cold cache, NFS) lets the command run unchecked. Check each _git caller in the guard's collection path; where None means 'could not check', block (fail closed) with its own message, and pin it with a git shim that sleeps past 10 s (or a seam for the per-call timeout).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Every _git caller on the guard's collection path is classified: None as clean-by-design, or could-not-check
- [ ] #2 A could-not-check result blocks with its own message; a probe pins it
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-11-30 runtime repro (Seyag; .claude/dispatch/t305/repro.sh, slow-git PATH shim): public repo, staged term, `git commit -m x`: control rc 2; slow `config --get seyag.publicRepo` (12 s > _git's 10 s) rc 0; slow `diff --cached` (32 s > commit_diff.git's 30 s) rc 0. Pushed message, `git push origin main`: control rc 2; slow `log --format` (22 s > pushed_messages' 20 s) rc 0. Slow _repo_probe still blocked (public_judge falls back to the event cwd). `ls` and `git status` run zero git calls, so a fail-closed block reaches outbound shapes only. Design: process-wide record of git calls that raised or were signal-killed (rc<0); the guard blocks when any is recorded; rc>0 keeps its current meaning.

2026-11-30: shipped after 3 review rounds (council openai + fresh Sonnet). Residual fail-closed points recorded on TASK-304; rc>0 audit TASK-314. Replay step skipped (TASK-317).
<!-- SECTION:NOTES:END -->
