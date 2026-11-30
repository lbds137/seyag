---
id: TASK-303
title: >-
  release-notes check: refuse a release whose CHANGELOG section omits a PR
  merged since the previous release
status: Done
assignee:
  - Seyag
created_date: '2026-11-30T02:40:00Z'
updated_date: '2026-11-30T10:49:00Z'
labels:
  - releases
  - tests
  - lane-a
dependencies: []
priority: medium
ordinal: 303000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Release 0.3.251 (#501) shipped notes missing #499: the driver built the batch from a hand-kept ledger instead of the versioning skill's 'git log <prev-release-base>..HEAD' step (SKILL.md:34-37). The claude-review CI job caught it; nothing mechanical did. Check: every '(#N)' rebase-merged code commit in the range (backlog-only commits excluded) appears as (#N) in the new section.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Probe: a fixture range with a PR missing from the section fails with the PR number named
- [x] #2 Backlog-only and release commits are excluded; positive control on a range that includes one
- [x] #3 Wired where release PRs already run plugin-release-check
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Premise corrections (Seyag 11-30): (1) rebase-merged subjects carry no (#N) (b6d28c6 = #506, subject has none); PR numbers come from gh api repos/OWNER/REPO/commits/SHA/pulls (probed: b6d28c6->506, a1b8533->501, 46502e7->499, 3d56434->500, dde6210->none). (2) plugin-release-check is the live-session staleness tool and no release PR runs it; AC 3 means CI. Design: tests/release-notes-check.sh (lane A); range = commit that set the previous section's version .. commit that set the newest; commits touching only backlog/**, CHANGELOG.md, plugin.json excluded by PATH; citation = #N inside an item's closing parenthetical, word-bounded; PR lookup via a knob (probe stubs it offline). CI: a probes.yml job on pull_request and push to main, in the probes aggregator's needs; skips when the version did not change vs base. Gap: ruleset strict=false, so a PR merged after the release PR's last CI run slips the PR check; the push-to-main run catches it after the fact (red main). Replay: b8a4fe5 must fail naming #499, a1b8533 must pass.

Shipped #508 (3dcbb7f). AC3 met in CI (release-notes job in the probes aggregator), not plugin-release-check (premise correction above). #508 review lows → TASK-311.
<!-- SECTION:NOTES:END -->
