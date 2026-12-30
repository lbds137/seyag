---
id: TASK-467
title: >-
  queued-message-receipt: absorbed mid-turn message re-listed after /compact as
  new
status: Done
assignee: []
created_date: '2026-12-18T21:21:00Z'
labels:
  - hooks
  - peer-ask
dependencies: []
priority: medium
ordinal: 467000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Peer ask (the coordinator session, 2026-12-18, read from a session JSONL, Claude Code 2.1.353). The UserPromptSubmit MID-TURN MESSAGES hook (plugins/seyag/hooks/queued-message-receipt.sh) re-listed a cross-session message that a turn had ALREADY absorbed, on the first prompt after a /compact + resume.

Observed once, timeline (UTC):
- 20:41:06Z queue-operation enqueue (cross-session message, full body in the queued_command attachment)
- 20:41:45Z queue-operation remove, reason absorbed_mid_turn
- 21:11:42Z first prompt after /compact + resume: hook printed 1 user message(s) arrived while a turn was in flight and listed that same message, preview cut to the opening wrapper tag (cross-session-message from=... from-name=...) with no body visible

Cost: the receiver took it for a new, truncated delivery, searched the session logs, and asked another session to find the sender. A second session got the same cut-off preview on its first prompt after a headless compact at about 20:58Z; not verified whether that one was a repeat too.

Verified second repro (2026-12-18 ~21:22Z, the reporting receiver itself — the Seyag session handling this report): the coordinator's message was absorbed and answered mid-turn, then the MID-TURN MESSAGES hook re-listed it on the session's next prompt with the same wrapper-tag-only preview. The repeat is not one-off.

Fix leads (CHECK AGAINST THE HOOK CODE - neither reporter has read it):
1. Do not re-list a message once an earlier prompt or turn handled it, including across a compaction - the absorbed marker either does not survive the compact or the hook re-derives the list from a stale queue view on resume.
2. Preview for cross-session messages: build it from the body first line plus the sender name; today the wrapper tag alone fills the cut. This half overlaps TASK-100 (preview truncation on the same hook) - route the preview work there.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 An absorbed message is not re-listed on the first prompt after a simulated compaction
- [x] #2 A cross-session message preview shows the sender and body start, not only the wrapper tag
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-19: compaction is not the cause. UserPromptSubmit fires as the queued peer message is absorbed, and its `remove` record lands a few ms later, so the current-prompt exclusion cannot match; the next firing (post-compact or not) listed it. Both reported incidents replayed: the old hook re-lists, the fixed one is silent. The fix is scoped to cross-session content; TASK-476 holds what was left.
<!-- SECTION:NOTES:END -->
