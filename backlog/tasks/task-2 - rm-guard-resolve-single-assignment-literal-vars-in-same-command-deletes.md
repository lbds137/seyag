---
id: TASK-2
title: 'rm-guard: resolve single-assignment literal vars in same-command deletes'
status: Done
assignee: []
created_date: '2026-11-19T14:22:00Z'
updated_date: '2026-12-07T01:27:44Z'
labels:
  - hooks
  - deferred
dependencies: []
priority: medium
ordinal: 2000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deferred; trigger: next recursive-rm-guard or delete_commands touch. 23 blocks in 14 days
where a job-tmp delete goes through a same-command variable (`T=$CLAUDE_JOB_DIR/tmp/x;
rm -rf "$T"`, `T=$(mktemp -d) ... rm -rf "$T"`). Resolve single-assignment literal vars;
keep refusing reassignment and loops.

Promoted 2026-11-19 (prioritization pass): trigger fired - recursive-rm-guard was touched by the per-session scratch-roots unit (PR #335).

2026-12-06 replay measurement (7-day all-slug corpus, 73,061 Bash commands across 1,291 files): 114 total blocks (0.16%). Breakdown: 12/114 (10.5%) offline-replay artifacts (11 literal session scratch dirs gone from tmpfs + 1 unset CLAUDE_JOB_DIR), 29/114 (25.4%) session scratch dirs reached via same-command variables, quotes, or shell redirects (this task + TASK-3), 57/114 (50.0%) non-scratch /tmp or mktemp dirs, and 16/114 (14.0%) real non-/tmp recursive deletes (7 worktrees, 9 other).

Done 2026-12-06 via PR #620 (`8b8249c8`): resolved single-assignment literal variables under strict execution-order dominance in `delete_commands.py` with fail-closed security pins.
<!-- SECTION:DESCRIPTION:END -->
