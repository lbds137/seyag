---
id: TASK-350
title: >-
  claude-role --stamp: derive status from the first ## Next bullet at
  checkpoints
status: Done
assignee: []
created_date: '2026-12-04T02:51:00Z'
updated_date: '2026-12-04T13:01:00Z'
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

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
12-04 (claude-role lane): Shipped in 0.3.269 — feature PR #577 (merged bfb6a48e; verify: `gh pr view 577 --json state,mergeCommit`), round-4 docs residue #578 (merged 61a33508), release PR #580 (plugin.json + CHANGELOG, merged ec824aa3). Beyond the spec: status also derives through bold-label bullets verbatim; a trailing "(added YYYY-MM-DD)" tag is stripped before the 120-char word-boundary cut; --holds/--file ride --stamp; --stamp+status=, duplicate --stamp, and --holds/holds= collisions refused (exit 1); rendered DEFAULT_PREAMBLE checkpoint bullet teaches --stamp and keeps --set status= for non-Next statuses. 246-row probe suite green on the shipped trees (task-350-r7 tree 467f6a25af, r8 tree 81897f5d91, both recorded; release tree run task-269-r10 on tree 0df574d8bb recorded before the release push). The "never commit role-file stamps yourself; the roles directory's periodic backup commits them" sentence is host-specific (backup mechanism differs per host) and ships in the host's role-preamble override rather than the plugin default.
<!-- SECTION:NOTES:END -->
