---
id: TASK-318
title: >-
  Slim role files: handoff + queue only (carried lows, rulings and note history
  move out)
status: Done
assignee:
  - Seyag B
created_date: '2026-11-30T21:47:00Z'
updated_date: '2026-12-02T01:23:00Z'
labels:
  - claude-role
  - rules
dependencies: []
priority: high
ordinal: 318000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner ruling 2026-11-30 (relayed): slim role files. Measured on one machine: role files hit the session-start cap (10000 rendered chars) constantly; about 2100 chars are fixed preamble + frontmatter, leaving ~7800 for content. Growth: (a) carried review lows in Next (~4.6k in one file); (b) standing rulings/traps sections (~4.4k in one); (c) timestamped Handoff --note lines that only accumulate (~3.9k in one). The cap is enforced only on --set, so files creep over between stamps and sessions hand-trim. Approved shape: the role file holds handoff + queue only. Pieces: (1) core.md wording: carried review lows go to a per-repo file (configurable path, e.g. docs/local/next-pr-lows.md) instead of 'role-file Next or the project status file' (rules PR, owner approves); (2) claude-role: auto-archive Handoff --note lines older than N days (knob) into an archive dir beside the role file; optionally warn over the cap on every write path, not only --set; (3) rulings/traps move to a reference file the role file links to (convention + skill/doc line). Migrating individual role files is the machine owner's job once these land. Order: not before TASK-316; runs when lanes reopen, or after TASK-316 if the usage gate allows.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Lane A claimed pieces (1) core.md carried-lows wording + (3) slim role-file rulings/traps convention and doc-audit skill; piece (2) claude-role + pr-monitoring/review-response wording updates reserved for Lane B.

Lane A pieces (1)+(3) + SYG_CARRIED_LOWS_FILE knob + pr-monitoring/review-response wording alignment merged in PR #524 (4f8d0d8); handing assignee to Seyag B for piece (2) bin/claude-role.

Lane B piece (2) bin/claude-role age-based Handoff note auto-archive (SYG_ROLE_NOTE_MAX_AGE_DAYS) + over-cap stderr warning on all write paths + #516 lows merged in PR #526 (b0c4fd0). All three pieces landed; marking Done.
<!-- SECTION:NOTES:END -->
