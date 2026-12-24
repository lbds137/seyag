---
id: TASK-50
title: 'context-audit weigh: #359 review follow-ups'
status: Done
assignee: []
created_date: '2026-11-21T02:51:00Z'
updated_date: '2026-12-24T09:09:24Z'
labels:
  - context-audit
  - review-followup
dependencies: []
priority: low
ordinal: 50000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
claude-review on #359 (merged as 0.3.198) left six low findings: (1) found is set on a hook_success with empty content and 0-byte additionalContext rows are appended, so an all-empty startup batch hides an older transcript with real output; the #359 PR body wrongly said found is set only on a counted record. Set found only on counted bytes and skip 0-byte rows. (2) memory_dir slugs with replace('/', '-') while slug_of replaces every non-alphanumeric; memory_dir should reuse slug_of and honour CLAUDE_PROJECTS_DIR like session_start_rows. (3) session_start_rows stats the projects dir without the under_mount guard the docstring promises. (4) Claude Code shortens very long project folder names (hash suffix); slug_of will miss them (fails safe with the not-counted note): add a comment or match. (5) newest-by-mtime can pick a long-running session whose startup batch predates the current hooks: doc-audit Trigger should say to start a fresh session first. (6) probe cases missing: repo-root fallback, fall-through past a newer transcript with no SessionStart records, 20-file cap.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Shipped in #952, all six: (1) empty records no longer count; (2) the memory folder uses the shared slug rule and CLAUDE_PROJECTS_DIR; (3) the transcript folder is not read under a mount (the memory index still is: carried low); (4) a comment only: a shortened folder name does not match and weigh prints the not-counted note; (5) the doc-audit Trigger says to start a fresh session first; (6) rows for the three missing cases.
- The slug rule moved to `slug_of` in lib/session_common.py; a count row in .github/homes.toml holds the one remaining copy.
<!-- SECTION:NOTES:END -->
