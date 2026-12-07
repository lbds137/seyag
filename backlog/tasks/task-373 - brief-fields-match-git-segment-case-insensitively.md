---
id: TASK-373
title: 'brief-fields: reject a .git segment case-insensitively in allowed_paths (.GIT/config on case-insensitive filesystems)'
status: To Do
assignee: []
created_date: '2026-12-07T20:20:00Z'
labels:
  - brief-fields
  - security
dependencies: []
priority: medium
ordinal: 373000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the #636 review (claude[bot] PASS 7241aedc, low 4), filed rather than carried because it touches security: `allowed_paths` bounds what a runner lets a worker write. #636 (0.3.289) rejects `.git` segments through `case "/$p/" in */.git/*` in `plugins/seyag/bin/brief-fields`, but the match is case-sensitive. `.GIT/config` passes, and on a case-insensitive filesystem (macOS default, some Windows checkouts) it resolves to the git dir.

Fix shape: match the segment against the lowercased path (`${p,,}`) and add a probe row (`.GIT/config` and `a/.Git/x` rejected; `.github` still valid).

Start condition: the next brief-fields PR, or before any runner enforces `allowed_paths` as a write scope, whichever comes first (the same trigger as TASK-370).
<!-- SECTION:DESCRIPTION:END -->
