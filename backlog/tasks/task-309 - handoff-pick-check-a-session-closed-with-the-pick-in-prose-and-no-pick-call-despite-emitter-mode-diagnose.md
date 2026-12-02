---
id: TASK-309
title: >-
  handoff-pick-check: a session closed with the pick in prose and no pick call
  despite emitter mode (diagnose)
status: Done
assignee:
  - Seyag
created_date: '2026-11-30T04:23:00Z'
updated_date: '2026-12-02T13:52:00Z'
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
- [x] #1 Root cause named from the incident transcript (replay-stop-hook on it), not inferred
- [x] #2 The gap closed with a probe case reproducing the incident shape, or ruled out with reason
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Incident pointers (Deck 11-29): session Tzurot B 93b9dc08-b2a2-461a-a740-5cab505c28ea, transcript ~/.claude/projects/-home-deck-Projects-tzurot-b/93b9dc08-b2a2-461a-a740-5cab505c28ea.jsonl, its last turn (~23:0x local 11-29, ends 'My pick is /compact'); Anthropic direct, interactive tmux; fleet-health logged the prose pick at 23:20. Unknown: whether that turn wrote the handoff, and whether Tzurot's project settings change the profile. Start: tests/replay-stop-hook.sh on that transcript.

Deck read (11-29, config + transcript, no replay): the last turn (transcript line 244 on) wrote only claude-role --set status=... (no --handoff, no Edit under roles/), so SYG_HANDOFF_CMDS (claude-role --set\b.*--handoff) never matched and the handoff trigger stayed silent. Open question for the fix: why the separate prose-pick trigger (component prose-pick, on in the full profile) did not fire on 'My pick is /compact'; check whether it runs in emitter mode and what SYG_PROSE_PICK_RE matches. Fix direction is ours: widen the trigger to any claude-role --set, and/or make a named pick in prose require the emitter call.

Seyag 11-29: prose-pick shipped 0.3.231 (2026-11-26, #447), so 'old plugin' needs B's session to predate it without a reload; B's transcript has no 'seyag plugin <ver>' line (grep found the phrase only as 'is enabled'/'is not loaded'), version unknown. Further candidate: prose-pick defers while a background shell task is live (CHANGELOG 0.3.231) - check whether B had one live at its last Stop. replay-stop-hook on the transcript decides between: old version, deferral, regex miss (SYG_PROSE_PICK_RE vs 'My pick is /compact'), handoff-trigger gap.

Root cause (AC #1): replay-stop-hook and direct prefix replay on the incident transcript's last turn confirmed no matching SYG_HANDOFF_PATHS/SYG_HANDOFF_CMDS write and no live background shell task; prose_pick_verdict ran and DEFAULT_PROSE_RE missed direct present-tense declarations without still/already/now or a Pick: colon label. Fix (AC #2): added clause-anchored direct present-tense declarations (_DECL) bound directly to _TOK with rationale-scoped vetoes, widened My/The/Boundary pick: labels bound directly to _TOK with exclusive sentence ownership, and tightened _TOK against hyphenated paths; pinned with 37 new positive/negative probe cases in handoff-pick-check.probe.sh (direct incident prefix replay flips from rc=0 to rc=2). Folded #378 low (session-start.sh SYG_PICK_CMD ASCII whitespace parity + probe).
<!-- SECTION:NOTES:END -->
