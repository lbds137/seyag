---
id: TASK-111
title: 'delegation: dispatch template says when a worker cannot run Bash'
status: Done
assignee:
  - Seyag B
created_date: '2026-11-23T03:31:00Z'
updated_date: '2026-11-30T21:28:12Z'
labels:
  - mining
  - delegation
dependencies: []
priority: medium
ordinal: 111000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From session mining (~36 items across ~13 sessions in one week, more before): headless edits-only workers and reviewers rediscover, one command at a time, that every Bash form is gated; once a verdict was lost to a gated write and the review ran twice.

Owner ruling: a line in the delegation prompt template. Shape: when the worker's route has no Bash, the spec says so up front, lists the checks the driver will run instead, and tells the worker to put its verdict in its final message rather than a file.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #518 (merged 266f6e3): the spec template opens with a conditional no-Bash line (driver runs Step 0, any red-first red and every gate; verdict in the final message, never a file), and the review-agent bullet carries the same clause. claude-review PASS with 3 lows, carried on Seyag B's handoff for the next delegation-skill PR.
<!-- SECTION:FINAL_SUMMARY:END -->
