---
id: TASK-389
title: 'statusline: effort-drift hint matches a model by longest prefix; match exact canonical/variants only'
status: To Do
assignee: []
created_date: '2026-12-09T00:00:00Z'
labels:
  - statusline
dependencies: []
priority: medium
ordinal: 389000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
User-visible. `plugins/seyag/bin/statusline` (effort-drift hint, about lines 335-345) falls back to the longest `modelSettings` key that is a prefix of the live model id when there is no exact match. A key can therefore match an unrelated model family or a stale variant, and the hint reports drift that is not real. The fallback should match only the exact canonical id or its declared variants (suffixes such as `[1m]` are the case it was written for; keep that one), not any prefix.

Filed 12-09 from a Seyag session per the owner's decision. Not to be implemented before the GPU-only restriction lifts (z.ai or later).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A model id with an exact key or a declared variant (including a `[1m]`-style suffix) resolves to that key's effortLevel
- [ ] #2 A model id that only shares a prefix with a key (e.g. `glm-5.3-flash-x` against key `glm-5.3`) gets no drift intent from that key
- [ ] #3 Probe rows pin both cases
<!-- AC:END -->
