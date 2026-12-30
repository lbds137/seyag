---
id: TASK-343
title: >-
  backlog-md: blockers as data — a cross-repo blocked_on field in the skill and
  the store lint
status: To Do
assignee: []
created_date: '2026-12-03T12:58:00Z'
updated_date: '2026-12-24T02:27:00Z'
labels:
  - skills
  - tests
  - owner-decision
dependencies: []
priority: medium
ordinal: 343000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner ask (12-03, via the coordinator): a standing way to record blockers and dependencies as
data, not prose. backlog.md's native `dependencies:` field can only name tasks in
its own store — a blocker in another repo's backlog, a decision waiting on the
owner, or an external event can only be written into prose today, so nothing
mechanical can read or lint it.

The field: `blocked_on:` in task frontmatter, a list whose entries take one of
three forms — `<repo>:TASK-N` (a task in another repo's store), `owner:<short
line>` (waiting on the owner's decision or action), `event:<text>` (waiting on an
external event). Coordinated with the platform side's matching design task, which
owns cross-repo aggregation; this repo owns the field definition in the backlog-md
skill and the shape enforcement in the store lint (backlog-lint). Token note: the
platform-side sketch's owner-decision prefix is a name this repo's tracked-text
rules forbid, so this half proposes the neutral `owner:` token and the two halves
reconcile on it at implementation.

Scope decisions to make at implementation: whether lint also flags a task In
Progress with an empty `blocked_on` when its prose names a blocker (probably not —
shape validation only, semantics stay human); and whether `owner:` entries gate any
status move (they do not for now; the field is data for readers and future tooling,
not a new gate).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria

<!-- AC:BEGIN -->
- [ ] #1 The backlog-md skill documents `blocked_on:` with the three entry forms and at least one example of each
- [ ] #2 backlog-lint validates `blocked_on:` entry shapes and rejects malformed ones (empty entry, missing repo prefix on a TASK-N form, unquoted spaces in an `owner:` line), red-first with probe coverage
- [ ] #3 Legal entries for all three forms pass the lint, including a foreign-repo prefix, on a fixture carrying both valid and invalid stores
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
The skill half landed with TASK-569 (#934): it documents blocked_on with its three entry forms, and trigger for a Deferred task. AC 1 also asks for an example of each form; the skill gives templates and one example text, so AC 1 stays open. The lint half (AC 2 and 3) is not started: backlog-lint passes these fields without judging their shape.
<!-- SECTION:NOTES:END -->
