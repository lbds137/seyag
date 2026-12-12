---
id: TASK-409
title: >-
  Pick protocol: start-the-unit fallback when the /compact pick cannot be
  applied
status: To Do
assignee: []
created_date: '2026-12-12T17:01:00Z'
labels:
  - process
dependencies: []
priority: medium
ordinal: 409000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
At a finished unit the pick protocol names clear/compact/keep, but a /compact pick cannot always be applied: fleet-health holds restarts for sessions with live crons (seyag 759ee7bc, DP-A ae076dd0, Deck 42b313c8), and a restart-applied compact drops session effort (max->high) until the effort-preserve fix TASK-757 (PR #162, review round 1, platform store) lands. Measured 12-12 (last six compact_boundary rows per z.ai lane, 18/18): in-session trigger=auto compactions kept effort (13 max->max, 5 high->high); the only drops (3) were trigger=manual restart compacts; a live session cron also survived its lane's auto-compact. A lane naming /compact with session-pick keep recorded therefore parks idle at the threshold (observed: a lane idle 10:46-12:00 EST at 197k with a queued unit; the owner asked "seyags idle again?", 11:50 EST).
<!-- SECTION:DESCRIPTION:END -->

## Fix shape

Rules and files (owner ask 2, 12-12 ~12:00 EST via Deck; rules/** and hooks/** = lane A): `plugins/seyag/rules/core.md` "Sessions and handoffs" and the `handoff-pick-check` hook text gain ONE branch — when the pick would be `/compact` AND the next unit needs nothing from the owner, start the unit instead, let in-session auto-compaction fire, and record `session-pick keep`. Units that DO need the owner keep the current stop-and-name behavior. Scope: seyag's own core.md + handoff-pick-check hook text (and its probe); the machine-level pick surface is a separate port. This is the fallback for when the applier cannot act, not a reversal of TASK-284's ruling (platform store) that auto-compact is not the PRIMARY applier (11-22: fires mid-work, not at a handoff boundary).

