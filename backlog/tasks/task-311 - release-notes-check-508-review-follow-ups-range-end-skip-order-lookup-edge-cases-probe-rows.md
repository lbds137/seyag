---
id: TASK-311
title: >-
  release-notes-check: #508 review follow-ups (range end, skip order, lookup
  edge cases, probe rows)
status: Done
assignee: []
created_date: '2026-11-30T10:50:00Z'
updated_date: '2026-11-30T11:53:00Z'
labels:
  - releases
  - tests
  - lane-a
dependencies: []
priority: medium
ordinal: 311000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the #508 claude-review (PASS, 5 lows). (1) Code committed to a release PR after its version-bump commit is never checked: the range ends at setter(V), and the next release excludes it as the previous release PR's own commits. Fix: on a non-skip run, end the range at HEAD when setter(V) is an ancestor of HEAD; add a probe row. (2) The heading-vs-plugin.json check runs before the --base skip, so it gates every PR; move the skip first (it needs only base_v vs head_v) or document it. (3) Known-gap note: a fork-origin PR or commit->PR association lag yields 'no PR' (exit 1); note it, or retry an empty lookup on the push path. (4) Probe row for a commit associated with two PRs (any-of rule + MISSED dedupe). (5) Nit: stray 'Step 9' label in tests/release-notes-check.sh.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in #511 (da0625c): range ends at HEAD on --base runs, skip before the heading check, empty-lookup retry (SYG_RELEASE_NOTES_RETRIES/_RETRY_S), non-number lookup output exits 2, probe rows 21->33 (two-PR commit, synthetic merge, lag), Step 9 label fixed. Review PASS; 3 lows carried on the role file.
<!-- SECTION:NOTES:END -->
