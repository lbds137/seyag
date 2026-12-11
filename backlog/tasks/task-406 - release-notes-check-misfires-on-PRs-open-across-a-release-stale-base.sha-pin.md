---
id: TASK-406
title: release-notes-check misfires on PRs open across a release (stale base.sha pin)
status: In Progress
assignee:
  - seyag
created_date: '2026-12-11T19:01:00Z'
updated_date: '2026-12-11T23:20:00Z'
labels:
  - tests
dependencies: []
priority: medium
ordinal: 406000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
## Defect

The PR-path of `tests/release-notes-check.sh` cannot distinguish "this PR bumped the version" from "the base branch bumped the version while the PR stayed open". The skip (line 93-99) compares the checkout's plugin.json (the merge ref, which carries main) against `github.event.pull_request.base.sha`'s version — and on a synchronize event that base sha is pinned stale (pre-dates the release), so after any release lands under a long-lived PR the skip never fires again, the check audits a non-release PR as if it were a release PR, and every non-exempt commit in `P_SHA..HEAD` — the PR's own commits included — must be cited by the newest section. Honest content cannot fix it: citing the PR in an already-shipped release section is false, and bumping the version turns a normal PR into a release carrier.

## Evidence (PR #678, run 2026-12-11 18:47Z, head 485c0c80)

- Message: `0.3.321 notes miss #678 (485c0c80 ...)` — V=0.3.321 proves the runner checkout carried main's CHANGELOG (the merge ref), and the skip not firing proves `base_v != 0.3.321` (the pinned base sha carries plugin.json 0.3.318; the PR's base a1305bca is 2026-12-10 15:54).
- Every Probes run on the branch through 2026-12-10 20:38 was green (skip fired: base and merge-ref versions matched then); the first post-release event went red with no PR-side change.
- Same stale-base artifact hits parity-drift: `--diff-base $BASE_SHA` makes main's own changes since the PR base appear reversed in the diff (PR #678 was flagged SYG-03 for plugins/seyag/skills/delegation/SKILL.md, a file the PR never touched).

## Impact

A red required check (`probes` aggregates release-notes) blocks the merge of any non-release PR that stayed open across a release. PR #678 cannot merge green until this is fixed or the owner rules a release-carrier shape for it.

## Fix sketch

Skip on "did the PR change the version": compare plugin.json at the PR head sha (the merge ref's head-parent, in the fetch-depth:0 history) against plugin.json at the merge base (`git merge-base "$BASE_SHA" HEAD` — resolves the true base even when $BASE_SHA is pinned stale). Release PRs stay audited (head version differs from merge base). Needs probes: a stale-base fixture (release landed after PR open, PR carries code, no bump) now green, and the release-PR case still red-first unchanged. Also consider the same merge-base resolution for parity-matrix-lint's `--diff-base`.

## Trigger

Land before PR #678 merge-prep (rebase onto main + green-only merge, after the review lane returns).
<!-- SECTION:DESCRIPTION:END -->
