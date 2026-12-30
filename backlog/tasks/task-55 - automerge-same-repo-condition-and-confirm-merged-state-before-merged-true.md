---
id: TASK-55
title: 'automerge: same-repo condition, and confirm state MERGED before merged=true'
status: Done
assignee: []
created_date: '2026-11-21T04:55:00Z'
updated_date: '2026-12-30T04:34:07Z'
labels:
  - ci
  - automerge
  - review-follow-up
dependencies: []
priority: medium
ordinal: 55000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Older than #362; surfaced by the same outside review (relayed 2026-11-20). In .github/workflows/claude-code-review.yml:
1. The automerge job's `if:` gates on the author login (repository owner, or dependabot) but not on `github.event.pull_request.head.repo.full_name == github.repository`; only the branch-delete step checks that. Add the explicit same-repo condition to the job (the dependabot arm included: dependabot branches are same-repo).
2. merged=true is written as soon as `gh pr merge` exits 0 (in the `Merge` step). Under a merge queue that exit means "enqueued", so post-merge could start before anything landed. Read `gh pr view --json state` and write merged=true only on state MERGED (else merged=false with a log line). No merge queue runs here today; the workflow is generic, so other adopters may have one.

Checked and ruled out (2026-11-20, code reading of origin/main ff338d6): "post-merge skipped when only the branch delete fails". Every failure path in the delete step warns and exits 0 (the list-PRs failure, a # or % in the name, the DELETE call itself), so the automerge job still succeeds and post-merge, gated on needs.automerge.result == 'success' plus merged == 'true', still runs. Reopen if a delete-step change adds a non-zero exit.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
W53 review 2026-12-28: both gaps still in claude-code-review.yml (automerge if: has no same-repo test; merged=true written right after gh pr merge). Raised to medium: public workflow, small fix, no natural touch trigger.
2026-12-30: Fixed both gaps in `.github/workflows/claude-code-review.yml`: added `github.event.pull_request.head.repo.full_name == github.repository` at the top level of the `automerge` job `if:` (covering both owner and Dependabot arms, keeping the delete-step guard), updated the `automerge` outputs comment, and confirmed `gh pr view --json state --jq .state` returns `MERGED` before writing `merged=true` (`OPEN`/`CLOSED` write `merged=false` and exit 0 with a log line; any other/unreadable state writes `merged=false` and exits 1). Updated `tests/review-workflow-draft.probe.sh` (A4b–A4g) and `tests/review-workflow-route.probe.sh` (RT13b fork/null-repo cases and RT13d mutants).
<!-- SECTION:NOTES:END -->
