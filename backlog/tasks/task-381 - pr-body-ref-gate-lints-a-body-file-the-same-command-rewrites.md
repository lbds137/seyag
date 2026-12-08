---
id: TASK-381
title: pr-body-ref-gate lints a body file the same command rewrites
status: To Do
assignee: []
created_date: '2026-12-08T23:55:00Z'
updated_date: '2026-12-08T23:55:00Z'
labels:
  - hooks
  - pr-body
dependencies: []
priority: medium
ordinal: 381000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
This is the second site of the #661 review's medium finding (pr-parity-gate, TASK-378). A PreToolUse hook runs before the shell does. So in `printf … > body.md && gh pr create --body-file body.md`, or `cat > body.md <<EOF … EOF` followed by `gh pr create`, the hook reads body.md's OLD contents.

On a retry after a block, that can re-block a body that is already fixed: the hook reads the stale file. It can also pass a stale body that happens to look clean.

pr-body-ref-gate.sh documents a "stale view" hazard in its header known-gaps (TASK-87) but does not skip or flag the case. #661 fixes pr-parity-gate by reusing `turn_scan.bash_write_targets` (plugins/seyag/hooks/lib/turn_scan.py:516). When the body file is a write target of the same command, that hook skips with a stderr note.

Acceptance:
- pr-body-ref-gate applies the same mechanism to its `--body-file` / `-F` / `-F body=@path` reads. The choice is skip-with-note or a distinct "written in this command" message; decide at build.
- Probe rows cover a redirect write and a `tee` write, plus a negative control (a write to another file still scans).
- The header gap bullet is rewritten to match.
<!-- SECTION:DESCRIPTION:END -->
