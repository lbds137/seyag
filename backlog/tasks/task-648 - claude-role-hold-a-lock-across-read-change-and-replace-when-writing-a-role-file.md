---
id: TASK-648
title: >-
  claude-role: hold a lock across read, change and replace when writing a role
  file
status: Done
assignee: []
created_date: '2026-12-28T17:15:00Z'
updated_date: '2026-12-29T02:44:00Z'
labels:
  - claude-role
dependencies: []
priority: medium
ordinal: 648000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Peer request (their TASK-1248), from a code reading, not reproduced: check first. Two writers at once can lose an update.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Two concurrent writes both land, pinned by a probe row
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Reproduced red-first via tests/claude-role.probe.sh section 19 (461 passed, 2 failed: concurrent --note rc_all=0 found=2/8; concurrent mixed writers rc_mix=0). Added role_lock(path, timeout_s=30.0) advisory flock context manager in plugins/seyag/lib/role_text.py under state dir (never inside role dir, O_NOFOLLOW, never unlinked, safe tmpdir fallback), wrapped read-modify-replace in plugins/seyag/lib/role_write.py and --migrate non-dry-run writes in plugins/seyag/bin/claude-role, and added deterministic timeout/realpath, contended CLI wait, and fallback state-dir probe rows.

Review round 2: moved role_lock into plugins/seyag/lib/role_lock.py locking dirname(realpath(path)) via O_RDONLY|O_DIRECTORY flock so writers with differing XDG_STATE_HOME/TMPDIR share one lock with zero lock files on disk; separated --migrate lock acquisition try block and added pre-lock lstat checks; strengthened section 19b wait-order assertion and 19c cross-env concurrent test.
<!-- SECTION:NOTES:END -->
