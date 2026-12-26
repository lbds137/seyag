---
id: TASK-531
title: 'upstream-submission-guard prints its preflight as an absolute path'
status: Done
assignee: []
created_date: '2026-12-22T04:23:20Z'
labels:
  - hooks
dependencies: []
priority: low
type: bug
ordinal: 531000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Sibling of TASK-489, found in its sweep. The `--check` block in `hooks/upstream-submission-guard.sh` ends with a `Preflight: bash <absolute path> --check` line. A private-terms list that holds the home path can block a command copied from it, as happened with the PR body gate before `pr-body-check`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The printed preflight names a command on PATH, with no absolute path, and a probe row pins that
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Closed in the TASK-593 upstream-submission-guard fix. The `--check` block computes `CK_SELF` once before the banner: strip the `$PWD/` prefix when the hook sits under the current directory, else replace a leading `$HOME` with `~`, else fall back to `realpath --relative-to="$PWD"` (absolute path only if `realpath` fails). The printed preflight is runnable and carries no absolute path and no literal home path. Probe row: `upstream-submission-guard.probe.sh` "check: printed preflight is non-absolute, no home or fixture path". PR: filled by the driver at merge.
<!-- SECTION:FINAL_SUMMARY:END -->
