---
id: TASK-282
title: 'security-sweep: moved-copy auto-dismiss re-checks the original rationale'
status: Done
assignee: []
created_date: '2026-11-29T07:01:15Z'
updated_date: '2027-01-02T04:18:15Z'
labels:
  - skills
  - security
dependencies: []
priority: medium
ordinal: 282000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the council review (openai/gpt-6.2-sol) of TASK-278 on 2026-11-29. In plugins/seyag/skills/security-sweep/SKILL.md §2, the moved-copy auto-dismiss checks three things: same rule with `fixed_at` set, a one-change move in git history, and the same sink with no new source. They don't check that the fact which justified the original dismissal survived the move. A guard, clamp or reachability condition can be dropped in the same change that moves the flagged lines, and the alert would still auto-dismiss.

TASK-278 already requires the asked "same as #N" path to show that the justifying fact still holds. The proposed fix is a fourth moved-copy check: the original dismissal's stated rationale (its `dismissed_comment` or tracked evidence) is verified at the new location, and if it can't be verified, the alert goes to the owner. This is a security dimension, so the wording change is the owner's call if it narrows the existing auto-dismiss ruling.

Promote when: the next PR that touches skills/security-sweep.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 the moved-copy checks include "the original rationale holds at the new location, or the alert goes to the owner"
- [x] #2 the owner has ruled on narrowing the auto-dismiss rule, if it narrows it
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Owner approved 2027-01-01 20:39 EST (`"Yes, add the check (Recommended)"`), recorded in the maintainer's role handoff.
- Added the fourth moved-copy check to `plugins/seyag/skills/security-sweep/SKILL.md` §2 verifying that the original dismissal's stated rationale (`dismissed_comment` or tracked evidence) still holds at the new location (otherwise, or if missing/unverifiable, the alert goes to the owner).
<!-- SECTION:NOTES:END -->
