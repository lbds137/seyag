---
id: TASK-647
title: >-
  relay-ruling: transcript path, session id precedence and relayed
  AskUserQuestion answers
status: Done
assignee: []
created_date: '2026-12-28T17:15:00Z'
updated_date: '2026-12-29T00:30:00Z'
labels:
  - relay-ruling
  - security
dependencies: []
priority: medium
ordinal: 647000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Peer request (their TASK-1246), from a code reading, not reproduced: check each first. (a) refuse a --transcript file outside the harness transcript folder; (b) do not let an env session id outrank the real one; (c) do not quote as the owner's words an AskUserQuestion answer that the typed log marks as relayed by another program.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Each of a, b, c is reproduced and fixed with a probe row, or ruled out with the reason
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
12-28: Reproduced all three items red-first in tests/relay-ruling.probe.sh, then fixed in plugins/seyag/bin/relay-ruling:
- (a) --transcript must resolve inside CLAUDE_PROJECTS_DIR (else CLAUDE_CONFIG_DIR/projects) or SYG_AGY_BRAIN_DIR (else ANTIGRAVITY_APP_DATA_DIR/brain; "off" disables). Symlink escapes and '..' traversal exit 2.
- (b) Default lookup checks CLAUDE_CODE_SESSION_ID, then ANTIGRAVITY_CONVERSATION_ID, then SYG_SESSION_ID as fallback; an unfound harness id fails closed (exit 4) instead of falling through.
- (c) AskUserQuestion results marked isMeta, carrying a non-human origin.kind, or matching a relayed=true tool_use_id in SYG_TYPED_LOG_DIR (default ${XDG_STATE_HOME:-~/.local/state}/typed-text; "off" disables; symlinks ignored) are excluded (exit 3).
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Reproduced and fixed all three items in plugins/seyag/bin/relay-ruling with red-first probe coverage in tests/relay-ruling.probe.sh, updated knobs.tsv (SYG_TYPED_LOG_DIR, user-ceiling 302 -> 303), regenerated docs/config.md, and updated docs/tools.md.
<!-- SECTION:FINAL_SUMMARY:END -->
