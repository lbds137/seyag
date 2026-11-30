---
id: TASK-305
title: >-
  private-term-guard: a git call hitting _git's 10 s subprocess timeout may read
  as no outbound items (fail open)
status: In Progress
assignee:
  - Seyag
created_date: '2026-11-30T03:28:00Z'
updated_date: '2026-11-30T12:28:00Z'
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
