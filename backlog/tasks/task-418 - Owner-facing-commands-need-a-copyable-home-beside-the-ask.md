---
id: TASK-418
title: 'Owner-facing commands need a copyable home beside the ask'
status: To Do
assignee: []
created_date: '2026-12-13T17:32:15Z'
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
- [ ] #1 A session that asks the owner to run a command can present it as copyable text beside the ask without the hook blocking the ask
- [ ] #2 The hook's refusal message names the placement rule when it fires, so the session does not have to guess
- [ ] #3 A probe row pins the accepted shape and the refusal wording
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Filed 2026-12-13 from the #678 push hand-off (Deck relay: "commands handed to the owner need a copyable home beside the ask"). Hook: "ASK AFTER HIDDEN CODE" (seyag hook 3 on AskUserQuestion). Related: rules/core.md blocking-question channel.
<!-- SECTION:NOTES:END -->
