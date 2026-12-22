---
id: TASK-474
title: >-
  claude-role auto-archive can move the newest stamped Handoff note while an older one without a recognised stamp stays
status: Done
assignee: []
created_date: '2026-12-19T21:16:16Z'
labels:
  - claude-role
dependencies: []
priority: medium
ordinal: 474000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Observed: a --note append over the soft target archived a same-day note carrying a live do-not-pull hold, while an older note whose leading date was not in the recognised stamp form stayed. The archiver only considers stamped notes. Options: never archive the most recent stamped note, or treat a leading date without bold as stamped. Reproduce in a probe first.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
The archiver now reads a dated stamp however the text goes on (`- **12-21 19:50** (text`, `- 12-21 ~19:50 text`), so an older note of that shape is moved before a newer one. A bare `HH:MM` still needs its colon and a date with no time stays unstamped. The soft-target trim never moves the newest stamped note already in the file, whether or not the write adds a `--note`; the last note in the document counts as the newest, as `--note` appends. The hard-cap trim and the age archive keep their rules: the hard cap may still move the newest note when nothing else makes the file fit.
<!-- SECTION:FINAL_SUMMARY:END -->
