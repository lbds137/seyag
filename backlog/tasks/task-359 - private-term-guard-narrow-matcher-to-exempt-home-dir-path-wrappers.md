---
id: TASK-359
title: 'private-term-guard: narrow matcher to exempt home-dir path wrappers in cd / git -C'
status: Done
assignee: []
created_date: '2026-12-07T00:18:00Z'
updated_date: '2026-12-07T02:17:28Z'
labels:
  - hooks
dependencies: []
priority: high
ordinal: 359000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
2026-12-06 7-day all-slug replay of `plugins/seyag/hooks/private-term-guard.sh` (72,096 Bash commands across 1,275 files) produced 170 blocks (0.24%). Of those, 167/170 (98.2%) matched a private term solely inside a local filesystem path argument of `cd` or `git -C` wrapper text preceding an outbound git/gh command (not in the outbound PR title/body, commit message, body file, or diff). Only 2/170 (1.2%) were non-path command-text matches and 1/170 (0.6%) matched outside command text.

Narrow the command-text scan to exempt local home-directory path segments appearing as the directory argument of `cd` or `git -C` wrapper commands only, while continuing to block private terms in outbound payloads (PR titles, bodies, body files, commit messages, branch/tag names, diffs, and non-path command text — keeping the other 3 historical hits blocking).

Verify with red-first probes in `plugins/seyag/hooks/private-term-guard.probe.sh` and include before/after 7-day replay counts in the PR body.

Done 2026-12-06 via PR #621 (`045c939b`): added `scrub_home_path_wrappers` in `plugins/seyag/hooks/lib/private_terms.py` (narrowed to `"the command text"` only in `private-term-guard.sh`, failing closed on unterminated quotes/substitutions, pending heredocs across `)`, `RecursionError`, and shallow `$HOME`). 7-day all-slug replay dropped from `170/72,096` (`0.24%`) to `33/68,720` (`0.048%`), with `0` remaining `cd`/`git -C` `$HOME`-prefix hits and `3/3` non-path blocks preserved.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 `cd /<home>/... && gh pr create ...` and `git -C /<home>/... push|commit ...` pass when the private term appears only in the `cd` or `git -C` path argument
- [x] #2 Private terms anywhere in outbound payloads (commit messages, PR titles/bodies/body files, branch/tag refs, diffs, or non-path command text) remain blocked (preserving all 3 non-path hits from the 7-day replay)
- [x] #3 `plugins/seyag/hooks/private-term-guard.probe.sh` pins both the exempt path-wrapper shapes and negative/escape cases (e.g. home-dir path inside `--title`/`--body`/`-m` still blocks)
<!-- AC:END -->
