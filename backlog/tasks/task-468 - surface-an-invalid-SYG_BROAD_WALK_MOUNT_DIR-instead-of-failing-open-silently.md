---
id: TASK-468
title: surface an invalid SYG_BROAD_WALK_MOUNT_DIR instead of failing open silently
status: Done
assignee: []
created_date: '2026-12-18T21:33:00Z'
updated_date: '2026-12-20T00:07:00Z'
labels:
  - hooks
dependencies: []
priority: low
ordinal: 468000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From #790 round-3 review (claude[bot] comment 7853645673, finding 3, low): a knob value that can never watch anything (a relative value like a quoted-unexpanded $HOME/share, and after round 3 also a value normalizing to / or //) disables mount watching with no signal. Round 2 decided the treat-as-unset semantics deliberately and the knob description documents it; round 3 reviewed it again and the reviewer still argues a safety guard failing open deserves surfacing: a one-time stderr note, or a doctor/config-check line if one exists for knobs.

Scope is surfacing only - the unset semantics stay. Design notes: the hook runs per Bash call, so a one-time note needs session state; a doctor/config-check line (if a knob-check surface exists) avoids hook-output churn (probes pin hook output shapes). Also add a probe row for whatever surface ships.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A misconfigured SYG_BROAD_WALK_MOUNT_DIR (relative, or normalizing to the root) is surfaced somewhere the user reads, instead of only silently disabling mount watching
- [x] #2 The unset semantics themselves are unchanged and still probe-pinned
<!-- AC:END -->
