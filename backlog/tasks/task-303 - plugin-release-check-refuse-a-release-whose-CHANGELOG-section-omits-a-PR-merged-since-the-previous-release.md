---
id: TASK-303
title: >-
  plugin-release-check: refuse a release whose CHANGELOG section omits a PR
  merged since the previous release
status: To Do
assignee: []
created_date: '2026-11-30T02:40:00Z'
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
- [ ] #1 Probe: a fixture range with a PR missing from the section fails with the PR number named
- [ ] #2 Backlog-only and release commits are excluded; positive control on a range that includes one
- [ ] #3 Wired where release PRs already run plugin-release-check
<!-- AC:END -->
