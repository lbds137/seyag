---
id: TASK-29
title: carry the claude-role hooks wiring deferral and siblings
status: Done
assignee: []
created_date: '2026-11-19T14:24:00Z'
updated_date: '2026-12-28T13:38:00Z'
labels:
  - hooks
  - deferred
dependencies: []
priority: medium
ordinal: 29000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deferred items from a review round, carried so the trigger is not lost: claude-role hooks
wiring plus siblings. Full list in the private ledger; trigger: next claude-role touch.

Promoted 2026-11-19 (prioritization pass): trigger fired - claude-role was touched (bytecode-flag additions) by the python-config unit; the wiring question itself stays a small design item, hence Low.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 claude-role in hook mode prints the unreadable SYG_ROLE_PREAMBLE_FILE warning once, not twice (cause: head_text runs at claude-role:1307 to measure and again at :1365); pin in the probe
- [x] #2 claude-role's hooks are wired through the plugin hooks.json behind their own toggle
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
W53 review 2026-12-28: the item list is in a private ledger not found on this machine (searched .claude/dispatch and shared memory); no role hook ships in hooks/hooks.json. Waits on the host session recovering the list.

List recovered 2026-12-28 by the the coordinator session from line 10 of .claude/dispatch/fold-ledgers.md in the the coordinator checkout (gitignored); deferred from PR #328 (0.3.176). Item 1 reproduced by the coordinator on 12-28; code lines checked here. Item 2 trigger was 'first adopter outside the the coordinator, or extraction step 7'; treated as fired, because the Pixelbook runs claude-role and had its hooks wired by hand. Item 3, a queued cross-family review of #328, is ruled out: bin/claude-role has 49 commits since 11-18, so that diff is no longer the code to review.

Built 2026-12-28: claude-role renders the preamble once in hook mode; new opt-in component role-start (SYG_ENABLE=role-start) as its own SessionStart command in hooks.json. Claude Code only for the separate output allowance; agy merges it with other SessionStart output (not runtime-checked).
<!-- SECTION:NOTES:END -->
