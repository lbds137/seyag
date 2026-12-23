---
id: TASK-200
title: backlog-priority-guard misses a create nested in a span fed to a shell
status: Done
assignee: []
created_date: '2026-11-26T10:05:00Z'
updated_date: '2026-12-23T22:46:00Z'
labels:
  - hooks
  - false-negative
dependencies: []
priority: medium
ordinal: 200000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found 2026-11-26 by the TASK-191 round-3 worker; present before TASK-191 (rc 0 with the prose gate forced closed, which is the pre-TASK-191 path). `bash -c "$(echo 'x=$(npx backlog task create foo)')"` and `eval "$(printf %s 'x=$(npx backlog task create foo)')"` exit 0 though bash executes the create. walk extracts the outer span at depth 0, then recurses on the span text alone (`echo 'x=$(…)'`); there `_SKIP_UNSAFE_TEXT` finds no shell word (the `bash`/`eval` was in the outer text), so `substitution_span_offsets` takes its skip-single-quoted fast path and drops the inner create. Fix direction: carry "an enclosing context executes this text" into the recursive scan (e.g. pass the outer unsafe verdict down), with both commands as `run 2` probe rows. Not added to the probe in TASK-191 because they are red at base.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #925 (07023519). Whether a shell runs the text is decided once, on the outermost text, and carried down: `names_shell` and `executed_spans` in `plugins/seyag/hooks/lib/prose_skip.py`, used by `shell_state.walk`, `discard._scan_reset_hard`, `outbound.all_pipelines` and `branch_switch._substitution_hides_execution`.

- Both commands in the description block, as `run 2` rows in the backlog probe; printed-text controls still pass.
- The walker is shared, so force-push-guard and discard-guard had the same hole; each has a row.
- Second hole, fixed here and older than this task: the delegation step-0 block followed by a quoted-path hard reset in a double-quoted substitution was allowed (row R23d).
- Over-blocking, one week of recorded commands: 9 of 102,603 walk differently. After the merge those 9 were replayed on the merged hooks against 812d306f through 13 guards: 117 pairs, no verdict change. The figure in the PR body came from an earlier prototype. The reset count is the same on all 231 recorded commands naming a hard reset.

Left open: `outbound.all_pipelines` stops two levels deep (TASK-568). The other review lows are carried for the next same-area PR.
<!-- SECTION:FINAL_SUMMARY:END -->
