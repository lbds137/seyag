---
id: TASK-330
title: 'python-heredoc-edit-guard bypass misses statement forms (`export VAR=1;` / `VAR=1;`) — operators opting out still get blocked'
status: To Do
assignee:
  - Seyag
created_date: '2026-12-02T23:12:00Z'
labels:
  - hooks
  - guards
dependencies: []
priority: low
ordinal: 330000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-275 replay (7 days of session logs, PR #551): 4 real commands carry an explicit bypass and were still blocked. Shape: the bypass env var is set as a STATEMENT before the heredoc command, not as a prefix on the interpreter call:

- `SYG_ALLOW_HEREDOC_EDIT=1; python3 - <<'EOF' …`
- `export SYG_ALLOW_HEREDOC_EDIT=1; cd worktree && …`

Runtime control (run this session against BOTH the pre-PR hook at ead7d07 and the live post-merge hook): statement form → rc 2 (blocked) on both; prefix form (`SYG_ALLOW_HEREDOC_EDIT=1 python3 …`) → rc 0 (bypassed) on both. Pre-existing, unchanged by TASK-275; the anchored BYPASS_RE (hook header, "checked before everything") matches the var only in command-prefix position.

Fix shape: widen BYPASS_RE so the documented "prefix the command with SYG_ALLOW_HEREDOC_EDIT=1" contract covers the statement forms a shell session naturally writes — `(?:export\s+)?(?:SYG|TZUROT)_ALLOW_HEREDOC_EDIT=1` in statement position (start of the command or after `;`/`&&`), while keeping whatever anchoring prevents a mention inside a string/comment from bypassing. Probe cases for all four accepted forms plus a negative (the var name appearing mid-string must still NOT bypass). Replay confirms the 4 recorded occurrences then pass.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 `SYG_ALLOW_HEREDOC_EDIT=1; <command>` and `export SYG_ALLOW_HEREDOC_EDIT=1; <command>` bypass (rc 0); the legacy TZUROT spelling too
- [ ] #2 A mention of the var name inside a string or comment still does NOT bypass
- [ ] #3 Probe covers the accepted forms and the negative; replay over the logs that produced the 4 recorded blocks shows them passing
<!-- AC:END -->
