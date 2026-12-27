---
id: TASK-607
title: release-notes-check passed locally where CI refused the same head
status: To Do
assignee: []
created_date: '2026-12-27T09:30:00Z'
labels:
  - tests
dependencies: []
priority: medium
type: bug
ordinal: 607000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
On PR #978, `tests/release-notes-check.sh --base c4e1e6ac` passed locally on 0d43941a (and `--base bc1f3c46` passed too), while the CI `release-notes` job refused that head because the 0.12.11 notes did not cite #977. A local pass is therefore not evidence that the notes are complete. The cause has not been looked into. TASK-406 changed how the script judges merge refs, which is one place to start.

Until this is fixed, compare `git log <previous release merge>..origin/main` with the newest CHANGELOG section by hand before pushing a release.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The cause of the local pass is found and stated
- [ ] #2 A probe row fails on that shape before the fix and passes after it
<!-- AC:END -->
