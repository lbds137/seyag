---
id: TASK-358
title: 'core.md: automated PR review satisfies review gate when present'
status: Done
assignee:
  - Seyag
created_date: '2026-12-06T18:17:00Z'
updated_date: '2026-12-06T18:48:00Z'
labels:
  - rules
  - skills
dependencies: []
priority: medium
ordinal: 358000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner-approved ruling (2026-12-06): in plugins/seyag/rules/core.md (Subagents by default), where PRs run an automated model review job, that PR review IS the required review (no separate local pre-push review agent). Local pre-push review stays required only where no automated PR review runs (off-PR/embargoed fixes, or repos without an automated review job). Trim core.md first to keep within the lines-check byte ceiling (22,957 B), and sweep skills/delegation/SKILL.md, skills/review-response/SKILL.md, and CLAUDE.md for stale prose.

Shipped in PR #612 (`e14d897b51d9ccdcc5b8a5876c198a3d70162c90`, 2026-12-06); review lows logged in `docs/local/next-pr-lows.md`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 rules/core.md states that an automated PR model review satisfies the review gate when present, and local pre-push review is required only where none runs
- [x] #2 lines-check passes within the rules byte ceiling without loosening .github/baselines/lines-baseline.json
- [x] #3 skills/delegation/SKILL.md, skills/review-response/SKILL.md, and CLAUDE.md are swept for stale local-pre-push-review prose
<!-- AC:END -->
