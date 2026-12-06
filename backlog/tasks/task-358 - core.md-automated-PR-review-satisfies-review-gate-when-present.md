---
id: TASK-358
title: 'core.md: automated PR review satisfies review gate when present'
status: In Progress
assignee:
  - Seyag
created_date: '2026-12-06T18:17:00Z'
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
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 rules/core.md states that an automated PR model review satisfies the review gate when present, and local pre-push review is required only where none runs
- [ ] #2 lines-check passes within the rules byte ceiling without loosening .github/baselines/lines-baseline.json
- [ ] #3 skills/delegation/SKILL.md, skills/review-response/SKILL.md, and CLAUDE.md are swept for stale local-pre-push-review prose
<!-- AC:END -->
