---
id: TASK-370
title: 'brief-fields: reject unfilled placeholders and .git/. paths; note that allowlist entries admit any arguments'
status: Done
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

## Final Summary
<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in 0.3.289. All three are in `plugins/seyag/bin/brief-fields`: `check_placeholders` rejects `<...>` items in every list, the path case adds `*/./*` and `*/.git/*`, and the allowlist argument note is in `--help`, the README row and the delegation skill's `### Brief fields`. Probe rows: "placeholders: an unfilled template item in each list is rejected" and "allowed_paths: .git and . segments rejected, .gitignore and .github kept". The #635 carried lows 1-3 rode the same PR: duplicates in every list, the "surrounding" wording, and `line N:` on `duplicate key:`.
<!-- SECTION:FINAL_SUMMARY:END -->
