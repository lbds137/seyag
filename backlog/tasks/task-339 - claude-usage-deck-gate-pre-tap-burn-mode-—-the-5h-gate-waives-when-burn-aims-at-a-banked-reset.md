---
id: TASK-339
title: >-
  claude-usage/deck-gate: pre-tap burn mode — the 5h gate waives when burn aims
  at a banked reset
status: Done
assignee:
  - Seyag B
created_date: '2026-12-03T16:19:00Z'
updated_date: '2026-12-03T20:30:33Z'
labels: []
dependencies: []
priority: high
ordinal: 339000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
## Problem

When a lane holds a banked weekly reset and the burn plan aims at tapping it, the
lane's 5h window still stops sessions at 80-90% while the week sits below the tap
point: work idles for hours before the tap that clears the 5h window anyway.
Observed 2026-12-03: every session on the lane parked at 5h 80-90% with the week at
96%, below the 98 tap point. The owner waived the 5h gate manually until her tap
(owner decision 2026-12-03); this task makes that posture structural instead of
per-session.

## Shape (open; the owner delegated the design)

- A flag the gate CLIs read (suggested: extend the gates file `claude-usage`
  already resolves at call time — see TASK-180's `WEEK_STOP_CMD` gates-file
  mechanism — with a per-lane `pre-tap-burn` entry carrying the planned tap time),
  set by the coordinator session for a burn window when a banked reset exists.
  `deck-gate` and `claude-usage --ok` then skip the 5h-only STOP while it is set.
- The week hard stop (98) still binds; a 429 still checkpoints and waits.
- The flag carries an expiry (the planned tap time), so a stale flag cannot hold
  the gate open past the reset.

## Caveat to document with the flag

Free-tier consumers on the same lane lose access while the 5h window sits at 100%
until the tap. Pre-tap burn trades guest availability for driver/worker
throughput; the flag's doc must say so.

## Repos

`deck-gate` lives in the platform repo (a change there lands via its own session);
`claude-usage` is this repo's bin and reads the same flag.
<!-- SECTION:DESCRIPTION:END -->
