---
id: TASK-443
title: >-
  pr-body-ref-gate: count-unit regex reads a model size ("35B") in an
  attribution footer as a counted claim
status: Done
assignee: []
created_date: '2026-12-14T20:37:00Z'
updated_date: '2026-12-14T21:46:12Z'
labels:
  - hooks
  - paper-cut
dependencies: []
priority: medium
type: bug
ordinal: 443000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported 2026-12-14 by a peer session running on a local model. `CLAIM_SHAPE_PR_BODY_EXTRA_REGEX` (`plugins/seyag/hooks/lib/claim-shapes.sh:30`) has a unit alternative `\b[0-9]+(\.[0-9]+)? ?(...|b|...)([^0-9A-Za-z]|$)`, matched case-insensitively. It matches the model size in a mandated attribution footer, such as "Qwen 4 35B-A3B": the `-` after `35B` satisfies the trailing class. As a result, every PR body from a local-model session takes a one-shot block. The documented unchanged-retry ack path gets past it, but the block costs a turn on every PR.

Fix candidates (decide at work time): drop bare `b` from the unit list, since `bytes?` already covers it and a bare B after digits is far more often a parameter count; or require the unit to be followed by whitespace or end of text rather than any non-alphanumeric character; or exempt the attribution footer line. Probe rows: the footer line passes; `512 b` and `3 bytes` still match; `35B-A3B` does not.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A PR body whose only digit run is a model size like 35B-A3B passes pr-body-ref-gate; a probe row pins it and a counted-bytes claim still blocks
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Done via PR #766 (540aaaf0): bare `b` counts as a unit only after a space; four probe rows (35B-A3B footer and Gemma 4 12B pass, `512 b` and `3 bytes` block). Review PASS; its two lows ride docs/local/next-pr-lows.md.
<!-- SECTION:NOTES:END -->
