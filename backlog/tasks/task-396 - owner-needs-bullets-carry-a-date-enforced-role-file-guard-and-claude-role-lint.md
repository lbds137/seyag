---
id: TASK-396
title: >-
  owner-needs bullets carry a date, enforced: role-file edit guard plus a
  claude-role lint for backfill
status: To Do
assignee: []
created_date: '2026-12-10 13:56'
labels:
  - hooks
  - role-files
dependencies: []
priority: medium
ordinal: 396000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The owner wants every owner-needs bullet in a role file to carry a date, enforced structurally rather than by convention (Deck, 2026-12-10, on her behalf). Measured on this machine at filing time: 9 of 51 bullets across 17 role files have no date. `claude-role --need` already dates the bullets it writes, so the undated ones come from direct Edit/Write on role files.

Two deliverables, both generic (seyag is public; no owner names or machine paths in tracked text):

1. A guard: a PreToolUse hook on Edit/Write of files under the role directory that blocks a change which adds or leaves an undated bullet in the owner-needs section or the in-person section. "Dated" means a stamp shape `claude-role` already accepts. The block message names `claude-role --need` as the fix. Positive-control the guard against a real undated bullet before merge.
2. A lint: `claude-role --lint` (or a flag on an existing subcommand) that lists existing undated bullets so they can be backfilled. `claude-role` itself lives outside this repo; that half is a cross-repo change to coordinate with its owning repo.

Sequencing: after #678 and TASK-395 unless judged smaller. Deck (peer session) does the backfill of the existing undated bullets on this machine once the lint exists.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 the guard blocks an Edit/Write that adds or leaves an undated bullet in the owner-needs or in-person section of a role file, names `claude-role --need` in the block message, and is positive-controlled against a real undated bullet
- [ ] #2 the guard is date-shape-compatible with what `claude-role --need` writes (a bullet it just wrote passes; the same bullet minus the date is blocked)
- [ ] #3 the lint lists every existing undated owner-needs/in-person bullet across role files, one line each, so the backfill is mechanical
- [ ] #4 the component ships with its own toggle per the repo's component-toggle rule
<!-- AC:END -->

## Implementation Notes
<!-- SECTION:NOTES:BEGIN -->
- Filed from Deck's cross-session task (2026-12-10 13:53); owner decision behind it relayed by Deck, not typed by the owner in this session.
- Env names in Deck's ask (`SYG_ROLE_DIR`, `SYG_NEEDS_OWNER_SECTION`) are placeholders to pin at spec time against what the role tooling actually reads.
- The lint half touches the `claude-role` bin in its own repo; keep this task's AC there coordinate-shaped so either repo can close its half without stalling the other.
<!-- SECTION:NOTES:END -->
