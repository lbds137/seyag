---
id: TASK-596
title: 'statusline: one colour per company - claude.ai and platform labels wear the Claude coral; z.ai blue passes AA'
status: In Progress
assignee: []
created_date: '2026-12-25T17:55:00Z'
updated_date: '2026-12-25T17:55:00Z'
labels:
  - bin
  - statusline
dependencies: []
priority: high
type: enhancement
ordinal: 596000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner request (2026-12-25): one colour per company on every statusline surface. The claude.ai plan label and the platform.claude.com API label still use the ivory `anth_brand` (240,238,230); they take the same coral as `cc_brand` (217,119,87). `zai_brand` moves from (11,127,255) to (16,130,255), which passes WCAG AA on #1c1c1c (4.59:1; the old value was 4.46:1). The other platform accents are checked, and the comments that explain the ivory are rewritten.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The claude.ai plan label and the platform.claude.com API label render in the `cc_brand` coral; no ivory constant or comment is left in bin/statusline, lib/statusline_lanes.sh or the probe
- [ ] #2 zai_brand is (16,130,255) wherever it is pinned (bin/statusline, probe rows)
- [ ] #3 The other accents (OpenRouter yellow, SYG violet) are measured against #1c1c1c and the figures recorded in the PR; the accessibility skill is run, colour still never the only signal (labels carry text)
- [ ] #4 Probe rows updated in the same diff; on main with a release bump and CHANGELOG section
<!-- AC:END -->
