---
id: TASK-343
title: >-
  backlog-md: blockers as data — a cross-repo blocked_on field in the skill and
  the store lint
status: Done
assignee:
  - Seyag
created_date: '2026-12-03T12:58:00Z'
updated_date: '2027-01-01T11:50:00Z'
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
- [x] #1 The backlog-md skill documents `blocked_on:` with the three entry forms and at least one example of each
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
The skill half landed with TASK-569 (#934): it documents blocked_on with its three entry forms, and trigger for a Deferred task. AC 1 also asks for an example of each form; the skill gives templates and one example text, so AC 1 stays open. The lint half (AC 2 and 3) is not started: backlog-lint passes these fields without judging their shape.

2027-01-01 (Seyag, claim): In Progress, lane A. Split at claim per the lane rule (bin/** is Seyag B's while both lanes run): AC 2-3 moved to TASK-668 (backlog-lint shape validation, lane B); this card keeps the skill half (AC 1). Token reconciled de facto: the platform side's fleet-brief parser (lib/fleet_brief.py:3823, its TASK-453 scope 2) ships the BLOCKED_ON_FORMS grammar (repo:TASK-N, owner TEXT, event TEXT) citing this card as the shared grammar — no owner decision pending. Scope pre-decisions stand: shape validation only, no status-move gating.

2027-01-01 (Seyag): DONE in this unit PR (number lands in a backlog follow-up note): AC 1 shipped — the skill wait-as-data bullet now carries one blocked_on example of each form (example-app:TASK-42, owner and event forms) and the event: prose says double-quoted when it carries spaces, byte-compatible with the platform-side parser grammar (its lib/fleet_brief.py:3823 BLOCKED_ON_FORMS, TASK-453 scope 2). The lint half lives on TASK-668 (lane B, red-first, byte-compatible shapes). The #1065 wording fold (docs/ask-to-block-audit.md four sites + one two-skeleton clause; agents/implementer.md step-0 lines) rides this PR with the folds #1011 item 4 (implementer half) and task-125 item 5.

2027-01-01 (Seyag): review round 1 (PR review, VERDICT BLOCK) fixed in this PR: quoting clause scoped to blocked_on entries — trigger: event text stays unquoted per the probe fixture (tests/backlog-lint.probe.sh:570), which the round-1 wording contradicted; example block comments moved to the lead-in, entries bare. Finding 3 (stale wording elsewhere) tracked: R30 probe comments in Seyag B in-flight TASK-662, \u dedupe in carried lows.

2027-01-01 (Seyag): that PR is #1068, merged as 7962a8fe (round-2 review PASS; the note above saying "this unit PR" is the same PR).
<!-- SECTION:NOTES:END -->
