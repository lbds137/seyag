---
id: TASK-359
title: 'private-term-guard: narrow matcher to exempt home-dir path wrappers in cd / git -C'
status: To Do
assignee: []
created_date: '2026-12-07T00:18:00Z'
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

Verify with red-first probes in `tests/private-term-guard.probe.sh` and include before/after 7-day replay counts in the PR body.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 `cd /<home>/... && gh pr create ...` and `git -C /<home>/... push|commit ...` pass when the private term appears only in the `cd` or `git -C` path argument
- [ ] #2 Private terms anywhere in outbound payloads (commit messages, PR titles/bodies/body files, branch/tag refs, diffs, or non-path command text) remain blocked (preserving all 3 non-path hits from the 7-day replay)
- [ ] #3 `tests/private-term-guard.probe.sh` pins both the exempt path-wrapper shapes and negative/escape cases (e.g. home-dir path inside `--title`/`--body`/`-m` still blocks)
<!-- AC:END -->
