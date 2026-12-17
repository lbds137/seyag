---
id: TASK-452
title: >-
  core.md: reversible-by-default clause under the disposition section (owner
  ruling 2026-12-15)
status: To Do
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

Coordination: when promoted and shipped, Deck deletes the memory entry and its index line (feedback-reversible-by-default).

Source: DP TASK-850 step 3 inbox (rule candidate, generic), ~/Projects/deck/seyag-inbox-2026-12-15.md.
<!-- SECTION:DESCRIPTION:END -->
