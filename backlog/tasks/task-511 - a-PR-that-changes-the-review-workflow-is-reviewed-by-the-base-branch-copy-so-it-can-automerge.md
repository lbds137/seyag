---
id: TASK-511
title: >-
  a PR that changes the review workflow is reviewed by the base branch's copy
  of the workflow, so it can automerge
status: To Do
assignee: []
created_date: '2026-12-21T01:25:00Z'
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
Requested by the Deck session (12-20, to cut the commands the owner runs by hand). Today a PR that edits the review workflow file itself gets no review, so it cannot automerge and needs a hand merge. Proposal: run the review with the BASE branch's copy of the workflow (never the PR's own copy, so a PR cannot weaken its own reviewer) and let the automerge job accept that verdict.

Security-relevant: design under the review-token embargo handling before any build. Questions the design must answer: which trigger runs the base copy and what token it holds (a PR-controlled checkout must never run with the review token); how the verdict is tied to the head sha; what happens when the base copy cannot review the new workflow's own syntax; how the automerge job tells "reviewed by the base copy" from "no review ran". Rides the review-guard rollout PR (TASK-988, queued after TASK-504) only if the design is accepted first; otherwise its own PR. Gate: fresh-context diff review with no medium+ open, and a probe with a PR that tries to weaken its own reviewer (must stay red or held).
<!-- SECTION:DESCRIPTION:END -->
