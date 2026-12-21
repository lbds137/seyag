---
id: TASK-406
title: release-notes-check misfires on PRs open across a release (stale base.sha pin)
status: Done
assignee:
  - seyag
created_date: '2026-12-11T19:01:00Z'
updated_date: '2026-12-13T03:58:00Z'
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

## Progress
- 2026-12-12 (seyag): claim refreshed ahead of the fleet clock (B's relay — the CLAIM-STALE flag fires tomorrow otherwise). Implemented and parked: PR #687 is open READY (not draft) at head `67e72c78` — `3042412e` plus the round-2 shape-guard fix (the reviewer's sha-equality skip form was unsound; probe row 19d pins the legacy fallback) — and the review round recorded at that head is a PASS (glm-5.4 fallback reviewer, per the carried-lows row). The `claude-review` check ROW is red at workflow level (quota-wall class, same shape triaged on #678, comment 7631654268), so automerge idles on it. blocked_on: owner:"stamp route for the merge chain — cloud-test down (a downstream task), stamps pre-auth pending"; the review rerun (or the #678-precedent empty trigger commit) happens at merge-prep, owned by the Sun 01:05 wake cron (759ee7bc). This merge unblocks #685 (TASK-344), then #678.

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #687 (`79132742`, merged `8f57d072`):
- `tests/release-notes-check.sh`: on verified two-parent merge-ref checkouts (`HEAD^2` present, no `HEAD^3`, `$BASE` ancestor of `HEAD^1`, `HEAD^2` not ancestor of `HEAD^1`), resolves `git merge-base --all HEAD^1 HEAD^2` and compares `HEAD^2`'s `plugin.json` version against the merge base instead of `$BASE` vs work tree; fails closed (exit 2) on multiple merge bases or unreadable `plugin.json` inside the merge-ref branch, and falls back to legacy compare for non-merge, octopus, ancestor-merge, and mirrored-merge trees.
- `tests/release-notes-check.probe.sh`: added rows `19a`–`19h` covering stale-base skip, release-PR audit, mirrored/ancestor/octopus fallbacks, unreadable `HEAD^2` `plugin.json`, and criss-cross multi-merge-base exit-2.
- Verified by 41/41 probe rows, 163/163 local full-suite stamp, and 14/14 CI checks + `claude-review` VERDICT: PASS.
<!-- SECTION:FINAL_SUMMARY:END -->
