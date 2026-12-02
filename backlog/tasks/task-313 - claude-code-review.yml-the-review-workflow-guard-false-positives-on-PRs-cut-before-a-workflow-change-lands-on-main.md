---
id: TASK-313
title: >-
  claude-code-review.yml: the review-workflow guard false-positives on PRs cut
  before a workflow change lands on main
status: Done
assignee:
  - Seyag
created_date: '2026-11-30T14:37:00Z'
updated_date: '2026-12-02T01:15:00Z'
labels:
  - ci
  - review
dependencies: []
priority: medium
ordinal: 313000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Seyag B report 11-30 (#515, run 46440372618); code-read confirmed at .github/workflows/claude-code-review.yml:98-99: `git fetch --depth=1 origin "$BASE"` then `git diff --quiet FETCH_HEAD -- .github/workflows/claude-code-review.yml` compares main's TIP with the PR tree, so any PR whose branch point predates a workflow change on main (e.g. dependabot's claude-code-action bump 1fc8aa7) is reported as changing the review workflow and never auto-merges. Workaround: rebase the PR onto main (fixup-push --onto-base). Fix: test the PR's own changes, e.g. `gh api repos/{repo}/pulls/N/files` names, or a merge-base diff with enough fetch depth. Note: this PR changes the review workflow itself, so it merges by hand.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Replaced the default-branch tip diff in .github/workflows/claude-code-review.yml with a paginated GitHub PR-files API check (handling renames, 3000-file truncation, and API/JSON errors fail-closed) and added hermetic fixture probe tests/review-workflow-guard.probe.sh.
<!-- SECTION:FINAL_SUMMARY:END -->
