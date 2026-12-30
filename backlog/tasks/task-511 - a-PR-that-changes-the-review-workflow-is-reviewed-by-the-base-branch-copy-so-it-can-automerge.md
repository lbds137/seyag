---
id: TASK-511
title: >-
  a PR that changes the review workflow is reviewed by the base branch's copy of
  the workflow, so it can automerge
status: Done
assignee:
  - seyag
blocked_on: []
created_date: '2026-12-21T01:25:00Z'
updated_date: '2026-12-24T20:42:00Z'
labels:
  - ci
  - security
  - review-guard
dependencies: []
priority: high
ordinal: 511000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by the the coordinator session (12-20, to cut the commands the owner runs by hand). Today a PR that edits the review workflow file itself gets no review, so it cannot automerge and needs a hand merge. Proposal: run the review with the BASE branch's copy of the workflow (never the PR's own copy, so a PR cannot weaken its own reviewer) and let the automerge job accept that verdict.

Security-relevant: design under the review-token embargo handling before any build. Questions the design must answer: which trigger runs the base copy and what token it holds (a PR-controlled checkout must never run with the review token); how the verdict is tied to the head sha; what happens when the base copy cannot review the new workflow's own syntax; how the automerge job tells "reviewed by the base copy" from "no review ran". Rides the review-guard rollout PR (TASK-988, queued after TASK-504) only if the design is accepted first; otherwise its own PR. Gate: fresh-context diff review with no medium+ open, and a probe with a PR that tries to weaken its own reviewer (must stay red or held).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped: #860 (a PR that edits the review workflow is reviewed by the default branch's copy, behind the repo variable CLAUDE_REVIEW_MAIN_COPY, now set to review) and #864 (a test pins which severities block). Live tests on 2026-12-22: #861 passed and #862 was blocked, both closed unmerged. Left, not before 2026-12-24 11:46 local: another model family reviews the full #860 diff; if it finds nothing serious, set the variable to merge (owner ruling 2026-12-22) and close this task.
2026-12-24: the cross-family review (glm-5.4, the sanctioned weaker fallback after the etzah council route failed structurally on the 2438-line diff) returned NOTHING SERIOUS (2 medium advisory, 1 low — findings and the follow-up task at TASK-586). The classifier blocked the files-only standing ruling, so the flip went through an in-transcript ask; the owner picked "Run it for me" and CLAUDE_REVIEW_MAIN_COPY was set to merge at 2026-12-24 13:57 (verified by read-back). The reviewer's live-proof follow-up (a comment-only workflow-edit PR merged by its own run) opened as #966. Task done.
<!-- SECTION:NOTES:END -->
