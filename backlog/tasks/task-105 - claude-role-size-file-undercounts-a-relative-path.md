---
id: TASK-105
title: 'claude-role --size --file undercounts a relative path'
status: Done
assignee: []
created_date: '2026-11-22T23:20:00Z'
updated_date: '2026-12-06T10:44:12Z'
labels:
  - bin
  - peer-ask
dependencies: []
priority: low
ordinal: 105000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`claude-role --size --file` with a relative path undercounts against the session-start limit. The size line renders `{path}` as given (`plugins/seyag/bin/claude-role:161,171`, and `--file` is stored as given at line 276), while the SessionStart hook passes the absolute path, so the rendered text is shorter. Observed gap 41 chars (9896 vs 9937).

Fix: resolve `--file` to an absolute path before measuring.

Probe: relative and absolute `--file` on the same file report equal sizes.

Note: `claude-role` lives in this repo at `plugins/seyag/bin/claude-role`, so the fix lands here.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

- Normalized `{path}` to an absolute path inside `preamble()` in `plugins/seyag/bin/claude-role` (preserving logical symlink `$PWD` when `os.path.samefile(pwd, ".")` holds, falling back to `os.getcwd()`, then `os.path.normpath`), fixing `--size --file <rel>` and write verbs (`--set`, `--stamp`, `--note`, etc.) with zero extra forks while keeping missing-file errors showing the caller's path.
- Added probe coverage in `tests/claude-role.probe.sh` verifying bare and unnormalized relative `--size --file` and relative `--set --file` match absolute `--size --file`.
