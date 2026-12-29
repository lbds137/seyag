---
id: TASK-607
title: release-notes-check passed locally where CI refused the same head
status: Done
assignee: []
created_date: '2026-12-27T09:30:00Z'
updated_date: '2026-12-29T22:59:11Z'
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
- [x] #1 The cause of the local pass is found and stated
- [x] #2 A probe row fails on that shape before the fix and passes after it
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- **Root cause (AC #1):** `--base REF` was only used in Step 2 (the version-equality skip check) and to set `END=HEAD`. The commit walk still ran `git rev-list "$P_SHA..$END"`, which walks only commits reachable from `HEAD`. When a release branch branched before another PR merged to `main` (on PR #978, `0d43941a` branched at `bc1f3c46` before PR #977 `c4e1e6ac` merged), running locally with `--base c4e1e6ac` did not skip (`0.12.10 != 0.12.11`) and walked `P_SHA..0d43941a`, missing `c4e1e6ac` (#977), while CI's merge-ref walked both parents and failed naming #977.
- **Fix:** Capture `BASE_SHA` when validating `--base` (preserving `$BASE` in Step 2's messages and `git show`), and on non-skipping `--base` runs list commits with `git rev-list "$BASE_SHA" "$END" "^$P_SHA"` so commits reachable from either `REF` or `HEAD` since `P_SHA` are checked (matching CI's merge-ref) while still excluding `P_SHA` and its ancestors.
- **Probes (AC #2):** Added rows `21a`–`21d` in `tests/release-notes-check.probe.sh` covering diverged `--base` with an uncited code commit (fails before fix naming `#21`, passes after), diverged `--base` with `#21` cited (`(4 code commits, 3 PRs)`), diverged `--base` with an exempt-only backlog commit, and `--base` older than `P_SHA` excluding pre-`P_SHA` commits.
<!-- SECTION:NOTES:END -->
