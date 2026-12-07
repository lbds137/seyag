---
id: TASK-360
title: 'python-heredoc-edit-guard: exempt job-tmp and per-session scratch paths'
status: To Do
assignee: []
created_date: '2026-12-07T00:18:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 360000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
2026-12-06 7-day all-slug replay of `plugins/seyag/hooks/python-heredoc-edit-guard.sh` (73,339 Bash commands across 1,282 files) produced 434 blocks (0.59%). Of those, 85/434 (19.6%) targeted `/tmp/`, `scratch/`, or `.claude/dispatch/` scratch/temporary files rather than tracked repository files (35/434 = 8.1% targeted `tests/`/fixtures; 314/434 = 72.4% targeted repo/other paths).

Exempt inline python/node file rewrites when every target resolves strictly below `$CLAUDE_JOB_DIR/tmp` or the session scratch root `$SYG_SCRATCH_ROOT/<session_id>` (mirroring `recursive-rm-guard`'s scratch boundary), while continuing to block inline rewrites of repository files.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Inline script rewrites whose targets resolve strictly inside `$CLAUDE_JOB_DIR/tmp` or `$SYG_SCRATCH_ROOT/<session_id>` pass
- [ ] #2 Inline script rewrites touching any path outside those scratch roots remain blocked
- [ ] #3 `tests/python-heredoc-edit-guard.probe.sh` pins both scratch exemptions and escape attempts (`..`, symlinks, mixed scratch + repo targets)
<!-- AC:END -->
