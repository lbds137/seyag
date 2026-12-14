---
id: TASK-91
title: 'Tooling edges: pr-closeout fetch, CHANGELOG PR-number fill helper, security-sweep dedup'
status: Done
assignee: []
created_date: '2026-11-22T16:45:00Z'
updated_date: '2026-12-13'
labels:
  - pr
  - release
  - security
dependencies: []
priority: medium
ordinal: 91000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Mining row w1115-23 (counts not recorded in the source row). Three edges to fix. (a) pr-closeout fetches before it judges a branch merged. (b) The helper that fills CHANGELOG (#PR) refs covers the newest section only and skips the template line; a global sed clobbered line 3 on 5 or more PRs (counts 7/6: items/sessions). Limit the fill to the newest section and exclude the template line. (c) security-sweep dedups repeated alerts (counts 2/2: items/sessions).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Closed 2026-12-13 after PR #728 (`497efe71`):
- **(a) `pr-closeout` fetch before judging merged (shipped in #728):** `pr-closeout` already runs `branch-sweep --only` (which runs `git fetch --prune` by default) before judging branch/worktree state; PR #728 surfaces `branch-sweep`'s `fetch: failed` line on stderr instead of swallowing it and adds stale-remote fetch pins in `tests/pr-closeout.probe.sh` (Cases 15–16) for both an `ELIGIBLE` branch and a `SAFE` worktree, plus folds `#713` lows 1–6 across `pr-closeout`, `backlog-lint`, and `skills/pr-monitoring/SKILL.md`.
- **(b) CHANGELOG `(#PR)` fill helper (superseded by `00c1108b`):** no `bin/` helper exists; `00c1108b` replaced post-PR `(#PR)` placeholder filling with PR-number prediction in `plugins/seyag/skills/versioning/SKILL.md`.
- **(c) `security-sweep` repeated-alert dedup (shipped in #728):** `_dedupe_by_number()` deduplicates repeated integer alert numbers across paginated responses in `summarize_code_scanning`, `summarize_dependabot`, and `summarize_secret_scanning` (matching `summarize_history`, pinned by `tests/security-sweep.probe.sh` Case `1d`), while preserving distinct open alert numbers sharing a rule/package per Case `1c` (moved-copy renumbered alerts are already handled by `TASK-144` / `e78986bc`).
<!-- SECTION:NOTES:END -->
