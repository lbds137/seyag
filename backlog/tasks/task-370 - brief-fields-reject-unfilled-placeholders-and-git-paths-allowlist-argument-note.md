---
id: TASK-370
title: 'brief-fields: reject unfilled placeholders and .git/. paths; note that allowlist entries admit any arguments'
status: To Do
assignee: []
created_date: '2026-12-07T18:55:27Z'
labels:
  - brief-fields
  - security
dependencies: []
priority: medium
ordinal: 370000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the #635 review, round 2 (lows 3-5). These are filed rather than carried because `allowed_paths` and `proof_commands` bound what a runner lets a worker write and run.

1. A copied template placeholder validates: `- <every file the diff may touch, repo-relative>` passes as a path, and the other two placeholders pass as a command and a row, so a block that was never filled in exits 0. Reject items matching `^<.*>$` in every list (or `<` and `>` in `allowed_paths`).
2. `allowed_paths` accepts `.git/...`, `a/./b` and a bare `.`. Reject a `.git` segment and `.` segments.
3. `--allowlist` blocks chaining, but an entry admits any arguments after it (`make test -f /tmp/x.mk` under `make test`, `$VAR` expansion). Add one sentence to `--help`, the README row and the delegation SKILL.md `### Brief fields` section: allowlist entries should be scripts that ignore or validate their arguments.

Each fix gets a probe row in `tests/brief-fields.probe.sh`.

Start condition: the next brief-fields PR, or before any runner enforces `allowed_paths` as a write scope, whichever comes first.
<!-- SECTION:DESCRIPTION:END -->
