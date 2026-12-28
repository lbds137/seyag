---
id: TASK-644
title: 'discard-guard: follow-ups from the TASK-434 review (#999)'
status: To Do
assignee: []
created_date: '2026-12-28T15:24:00Z'
labels:
  - discard-guard
  - security
  - review-lows
dependencies: []
priority: low
ordinal: 644000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
All in plugins/seyag/hooks/lib/discard.py.
- A tagged file whose blob has a valid header and a corrupt body passes (cat-file --batch-check reads headers only); reproduced with a truncated loose object. Fix idea: also run cat-file --batch with stdout to /dev/null and deny on non-zero.
- The whole-tree heal check hashes every present tagged file in Python; bound it with a byte budget or git hash-object --no-filters --stdin-paths.
- _worktree_oid: lstat-to-open race; open with O_NOFOLLOW|O_NONBLOCK and fstat.
- Build _git_out on _git_bytes.
- No rows for git add -N, an eol/filter-rewritten file, a sha256 repo, or GIT_NO_LAZY_FETCH.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each line is fixed or has a recorded disposition
<!-- AC:END -->
