---
id: TASK-381
title: pr-body-ref-gate lints a body file the same command rewrites
status: Done
assignee: []
created_date: '2026-12-08T23:55:00Z'
updated_date: '2026-12-24T00:49:00Z'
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

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Done in #928. The gate now follows the command's own writes to the body file, in order, up to the first PR command that names the file.

- A heredoc whose text the hook can read is judged by that text. Any other write is skipped with a note on stderr. A file the command does not write first is read from disk, as before.
- A relative body path resolves in the directory the PR command runs in, so a `cd` before it counts.
- pr-parity-gate uses the same write log (`plugins/seyag/hooks/lib/written_files.py`).
- 35 probe rows in `pr-body-ref-gate-written.probe.sh`, the redirect write, the `tee` write and the control included. The header passage is rewritten.

Known gap: when the body is piped in (`cat F | gh pr create --body-file -`), a later write followed by another PR command with a body can still turn a block into a skip. It and four smaller review lows are on the carried-lows list for the next change to this hook.
<!-- SECTION:FINAL_SUMMARY:END -->
