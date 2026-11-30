---
id: TASK-309
title: >-
  handoff-pick-check: a session closed with the pick in prose and no pick call
  despite emitter mode (diagnose)
status: To Do
assignee: []
created_date: '2026-11-30T04:23:00Z'
labels:
  - hooks
  - stop-gates
  - lane-a
dependencies: []
priority: medium
ordinal: 309000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deck relay 11-29: a session ended with prose 'My pick is /compact', never ran the configured pick command; the fleet auto-apply logged 'pick named in prose, not by session-pick or on a Pick: line'. The proposed fix (SYG_PICK_CMD requires a Bash call of that command) already shipped as emitter mode (TASK-107; handoff-pick-check.sh header 'SYG_PICK_CMD (emitter mode)'). So the gap is elsewhere. Candidates, none verified: (1) SYG_PICK_CMD absent from that session's env (lane/harness without the setting); (2) that turn wrote no handoff, so the handoff trigger stayed silent, and the stale-pick/prose-pick triggers did not fire or are off; (3) the component off (SYG_HEADLESS_OFF lists handoff-pick-check for sdk-* entrypoints; a profile without it). Narrow with the transcript: Stop envelope, env SYG_PICK_CMD, which triggers ran (replay-stop-hook.sh on that transcript).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Root cause named from the incident transcript (replay-stop-hook on it), not inferred
- [ ] #2 The gap closed with a probe case reproducing the incident shape, or ruled out with reason
<!-- AC:END -->
