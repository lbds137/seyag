---
id: TASK-378
title: Run parity-matrix-lint against the PR body before gh pr create/edit
status: Done
assignee: []
created_date: '2026-12-08T17:21:00Z'
updated_date: '2026-12-09T00:18:00Z'
labels:
  - process
  - ci
dependencies: []
priority: medium
ordinal: 378000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Twice now a PR went red on CI parity-drift only because the body did not cite the impacted SYG row: claude-usage → SYG-09 earlier, claude-role → SYG-08 on #650 (2026-12-08). The check is local and cheap: `plugins/seyag/bin/parity-matrix-lint --diff-base origin/<base> --pr-body FILE` is what .github/workflows/probes.yml runs. A role-file note says to run it by hand; nothing enforces it. Fix: a PreToolUse Bash check on `gh pr create`/`gh pr edit` with `--body-file` that runs parity-matrix-lint against the body and the diff base and blocks with its drift line. It goes in its own hook, not pr-body-ref-gate (kept as is by TASK-87), and needs its own toggle. Acceptance: a probe where a body missing the impacted row is blocked with the drift message, and one where the cited body passes.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in PR #661 (merged 2026-12-09T00:16:09Z, release 0.3.312): `plugins/seyag/hooks/pr-parity-gate.sh`, component `pr-parity` (full, guards). Blocks only on lint rc 1; every other outcome fails open with a note. Review round 1 (BLOCK) added the skip for a body file the same command writes and a shared 25 s budget; round 2 PASS with 5 lows, carried under #661. The pr-body-ref-gate twin of the stale-body issue is TASK-381.
<!-- SECTION:NOTES:END -->
