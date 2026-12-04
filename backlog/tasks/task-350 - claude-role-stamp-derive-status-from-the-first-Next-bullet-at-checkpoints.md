---
id: TASK-350
title: >-
  claude-role --stamp: derive status from the first ## Next bullet at
  checkpoints
status: In Progress
assignee: []
created_date: '2026-12-04T02:51:00Z'
updated_date: '2026-12-04T03:15:00Z'
labels: []
dependencies: []
priority: high
ordinal: 349000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Status text is hand-composed at every checkpoint via claude-role --set status=..., duplicating what the ## Next section already says. Add claude-role --stamp [--holds TXT] [--file F]: status = the first ## Next bullet (leading '- ' stripped, otherwise verbatim; internal newlines joined with spaces; truncated at 120 chars on a word boundary with an ellipsis), written through the existing status write path (stamps updated: + status_at:). Refuse (exit 1, stderr pointing at --set status=) when ## Next has no bullet, and refuse --stamp combined with an explicit status= on the same invocation. Extend the printed output line with the derived text so a standing-bullet status is visible at write time. Update DEFAULT_PREAMBLE's first bullet (plugins/seyag/bin/claude-role:216-224): teach --stamp (keep the live task first in ## Next), keep --set status= for statuses that are not Next items, and add the rule: never commit role-file stamps yourself; the roles directory's periodic backup commits them. Tests beside the existing claude-role probes: derive happy path, verbatim bold-label bullet, truncation, no-Next refusal, status= mutual exclusion, --holds combination, rendered preamble carries the new sentences.
<!-- SECTION:DESCRIPTION:END -->

Claim working branch: worktree-a-task-350-sy.
