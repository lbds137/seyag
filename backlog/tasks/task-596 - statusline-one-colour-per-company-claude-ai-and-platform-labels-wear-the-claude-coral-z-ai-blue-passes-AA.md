---
id: TASK-596
title: 'statusline: one colour per company - claude.ai and platform labels wear the Claude coral; z.ai blue passes AA'
status: Done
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
- [x] #1 The claude.ai plan label and the platform.claude.com API label render in the `cc_brand` coral; no ivory constant or comment is left in bin/statusline, lib/statusline_lanes.sh or the probe
- [x] #2 zai_brand is (16,130,255) wherever it is pinned (bin/statusline, probe rows)
- [x] #3 The other accents (OpenRouter yellow, SYG violet) are measured against #1c1c1c and the figures recorded in the PR; the accessibility skill is run, colour still never the only signal (labels carry text)
- [x] #4 Probe rows updated in the same diff; on main with a release bump and CHANGELOG section
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Closed in the TASK-593 guard-fix PR. AC 3's contrast figures, computed 2026-12-25 with the WCAG contrast formula (method validated against this card's recorded zai 4.59:1, reproduced exactly): OpenRouter yellow `or_brand` (252,187,60) is 9.99:1 and SYG violet `syg_brand` (167,139,250) is 6.26:1 against #1c1c1c — both clear WCAG AA (yellow clears AAA). Colour never the only signal: labels carry text.

Accessibility skill run 2026-12-26 (Seyag, post-merge evidence): labels carry the company name as text — colour is reinforcement, never the sole signal; contrast vs dark #1c1c1c by the WCAG relative-luminance formula (method validated: reproduces the recorded zai 4.59:1 exactly) — or_brand 9.99:1 (clears AAA) and syg_brand 6.26:1 (AA); zai 4.59:1 holds AA. The surface is a terminal statusline on a dark theme; a light-theme check does not apply and the residual is stated here.
<!-- SECTION:FINAL_SUMMARY:END -->
