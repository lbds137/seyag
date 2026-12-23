---
id: TASK-452
title: >-
  core.md: reversible-by-default clause under the disposition section (owner
  ruling 2026-12-15)
status: Done
assignee: []
created_date: '2026-12-17T16:04:00Z'
labels:
  - rules
dependencies: []
priority: medium
ordinal: 452000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner preference (memory feedback-reversible-by-default, owner ruling 2026-12-15): unless a decision is certainly permanent, implement closes/disables as a toggle that keeps config intact (especially quota- or credit-driven ones), and name the one-line flip-back.

Rule candidate: one line under core.md's "Everything not done gets a disposition" section. core.md is always-loaded on every session (paid on every turn): keep it to one sentence, e.g. "A close or disable that is not certainly permanent lands as a toggle keeping its config, with the flip-back named." The implementing session compresses the wording; never grow the section beyond the one line.

Coordination: when promoted and shipped, the matching memory entry and its index line are deleted.

Source: a downstream consumer's inbox note (2026-12-15) (rule candidate, generic).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Done: PR #907, merged e6f6080b (review PASS on ec78bc27). The line: "Turn things off with a toggle that keeps the config, unless certainly permanent; name the flip-back." The room came from shortening neighbouring lines; core.md stands at 23,989 of 24,000 bytes. Three review lows are carried in the repo's carried-lows file under #907.
<!-- SECTION:NOTES:END -->
