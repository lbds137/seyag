---
id: TASK-418
title: Owner-facing commands need a copyable home beside the ask
status: Done
assignee: []
created_date: '2026-12-13T17:32:15Z'
updated_date: '2026-12-28T00:05:00Z'
labels:
  - hooks
  - process
dependencies: []
priority: medium
type: bug
ordinal: 418000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
On 2026-12-13 a session needed the owner to run a git push command (#678 force-push, owner-approved). The owner could not copy it from the AskUserQuestion. Two hooks shaped that:

1. The AskUserQuestion tool's question and option text is not a copyable surface for a command.
2. The "ask after hidden code" hook blocked the first ask because a fenced command block sat outside it, and it allows one retry per turn.

Result: the owner had to be sent the command again in plain text, after a round trip through a peer session. Commands handed to the owner need a copyable home beside the ask. Options to decide: print the command as plain text above the ask in the same reply, and have the hook accept that shape; or keep the ask text-only and make the hook's message name the plain-text placement rule. Either way the owner-facing command must not depend on the question body.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A session that asks the owner to run a command can present it as copyable text beside the ask without the hook blocking the ask
- [x] #2 The hook's refusal message names the placement rule when it fires, so the session does not have to guess
- [x] #3 A probe row pins the accepted shape and the refusal wording
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Filed 2026-12-13 from the #678 push hand-off (the coordinator relay: "commands handed to the owner need a copyable home beside the ask"). Hook: "ASK AFTER HIDDEN CODE" (seyag hook 3 on AskUserQuestion). Related: rules/core.md blocking-question channel.

Shipped shape: keep the command fenced, carry the exact line in the ask, and the Stop check (ask-command-echo-check) now holds a plain fenced command to a closing repeat; both ask-pretext-guard messages say so. A command needed before answering: fenced turn end, no ask. Ruled out: plain text above the ask in the same message as the only copy (invisible to the guard at PreToolUse, hidden on a phone client). The link from these code paths to the 2026-12-13 incident is inference; that session's ask was not read. Replay --since 30: 1/596 turn ends tripped, same as the base hook. Folded lows: #879 (1)(2), #945 (2).
<!-- SECTION:NOTES:END -->
