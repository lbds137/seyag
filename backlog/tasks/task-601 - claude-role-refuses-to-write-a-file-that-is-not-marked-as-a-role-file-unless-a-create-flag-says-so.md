---
id: TASK-601
title: >-
  claude-role refuses to write a file that is not marked as a role file unless a
  create flag says so
status: Done
assignee: []
created_date: '2026-12-26T01:15:00Z'
updated_date: '2026-12-31T15:35:44Z'
labels: []
dependencies: []
priority: medium
ordinal: 601000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
First check how unmarked files are treated today; that case has not been run. Red test first: a notes file with no marker and --set status=x is refused and the file is unchanged; the same with the create flag gets marked. Evidence from the field: a notes file under roles/ carried session markers (syg_role true) and surfaced as its own session in the session listing; the marker decides (plugins/seyag/bin/claude-role:452) and a role write would put the marker back (plugins/seyag/bin/claude-role:802-812). Tests in the claude-role probe. Filed from the coordinating session, 2026-12-25.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Unmarked file plus a session-field write is refused and the file bytes are unchanged
- [x] #2 The same write with the create flag marks the file and succeeds
- [x] #3 Marked role files behave exactly as before
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-31. The starting case was run at 9f641f46 with `--set status=x`: a file with `role:` and no marker, `syg_role: false` or `syg_role: "true"` exited 0 and was stamped `syg_role: true`; a file with no `role:` exited 0 and got the session fields unmarked. The stamping lives in `lib/role_write.py`, not at the `--migrate` lines the description cites.

Now every write verb refuses an unmarked file (exit 1, bytes unchanged). `context-block-gate` lets `--create` through on its record-only calls, so the fix the refusal names works under an armed gate. `--create` marks it, and is refused when there is no non-empty `role:`, as `--migrate` refuses that shape. **Breaking change for the release notes:** an unmigrated role file is refused until `claude-role --migrate`.
<!-- SECTION:NOTES:END -->
