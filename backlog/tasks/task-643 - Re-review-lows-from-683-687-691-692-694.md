---
id: TASK-643
title: 'Re-review lows from #683, #687, #691, #692, #694'
status: To Do
assignee: []
created_date: '2026-12-28T15:24:00Z'
updated_date: '2026-12-28T17:14:00Z'
labels:
  - review-lows
dependencies: []
priority: low
ordinal: 643000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From a later Claude re-review of merged PRs, read against main 00f4393b; not re-checked since filing.
- #683 tests/safe-worktree-clean-keep.probe.sh:323 cannot fail (the keep file never lists gone).
- #683 bin/safe-worktree-clean: --locks-apply does not protect kept trees outside the judged set (:2664); a keep entry matching no tree gives no warning (:1980); a relative keep-file path resolves against / (:187, :890).
- #683 hooks/lib/config-env.sh:298: an unquoted keep_file in config.toml is dropped with one warning.
- #687 no probe row for a head that merged a release while the base was stale (tests/release-notes-check.sh:126).
- #691 tests/pr-ci-wait.probe.sh:701 allows 2 s for two polls.
- #692 hooks local-suite-guard.py:511,:514: a background child holding stdout outlives the mode command's time limit.
- #694 section_write_guard.py: a fence line in frontmatter hides later sections (:146); a glob through a symlinked folder is bypassed by the real path (:240); curly quotes in old_string may skip the check (:272, unproven).
- #694 section-write-guard.probe.sh:419-423: three fail-open rows cannot fail.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each line is fixed or has a recorded disposition
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
#694 frontmatter fence item (:146) fixed by the TASK-642 PR; the symlinked-folder glob, curly-quote and three probe rows stay open.
<!-- SECTION:NOTES:END -->
