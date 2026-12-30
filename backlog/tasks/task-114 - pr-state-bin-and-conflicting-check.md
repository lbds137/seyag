---
id: TASK-114
title: 'pr-monitoring: a pr-state bin, and a CONFLICTING check before diagnosing silent CI'
status: Done
assignee: []
created_date: '2026-11-23T03:31:00Z'
updated_date: '2026-12-14T04:30:38Z'
labels:
  - mining
  - pr
dependencies: []
priority: low
ordinal: 114000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From session mining: silent CI was diagnosed by hypothesis for hours, twice, while the PR was CONFLICTING; looking up a PR's state (review bot's issue comment, field names) takes several tries; the PR report step is hand-built with many jq shapes across many PRs; fixup commits conflict with a fixup gate at the last round.

Owner ruling: a pr-monitoring skill row plus a small pr-state bin. Shape: one call prints mergeable state, checks for the head SHA, and the review verdict; the skill says to run it first when CI is silent. Check what `pr-ci-wait`'s zero-job handling already covers.
Relayed finding (the coordinator, 2026-12-03, from a peer repo): a PR opened before its branch was pushed fails pr-open late with "No commits between main and <branch>". Also have pr-ci-wait print the PR's mergeable state (gh pr view --json mergeable) once at startup, next to its PR head check, so this whole class shows up immediately instead of after a failed pr-open.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in PR #736 (merged `bc9cc390`, `claude[bot]` PASS `a1146213`, cloud suite `b114-a1146213a1-20261214T041446Z` green & recorded):
- Added `plugins/seyag/bin/pr-state` + `tests/pr-state.probe.sh`: single-call PR diagnostic printing PR metadata & `mergeable`/`mergeStateStatus` (with loud `CONFLICTING` callout), head-SHA workflow runs, head-SHA check runs, paginated `SYG_MERGE_REVIEW_LOGIN` (default `claude[bot]`) `VERDICT: PASS|BLOCK <sha>` (with stale-SHA and earlier-`BLOCK` detection), and formal PR reviews.
- Updated `plugins/seyag/bin/pr-ci-wait` + `tests/pr-ci-wait.probe.sh` (M1–M5): prints `mergeable` state once at startup right after the PR head check (advisory; warns loudly on `CONFLICTING` or lookup failure).
- Updated `plugins/seyag/skills/pr-monitoring/SKILL.md` (`SYG-03`): documents `pr-state` first when CI is silent and explains `pr-ci-wait`'s zero-job coverage vs `CONFLICTING` (0 runs created).
- Regenerated `docs/config.md` (`bin/pr-state` reading `SYG_MERGE_REVIEW_LOGIN`) and folded `#728` carried lows (1)–(3) (`pr-closeout`, `backlog-lint`, `tests/pr-closeout.probe.sh` case 19).
<!-- SECTION:NOTES:END -->
