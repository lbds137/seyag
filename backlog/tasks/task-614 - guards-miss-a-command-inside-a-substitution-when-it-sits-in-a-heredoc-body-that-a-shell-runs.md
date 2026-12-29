---
id: TASK-614
title: >-
  guards miss a command inside a substitution when it sits in a heredoc body
  that a shell runs
status: Done
assignee:
  - Seyag
created_date: '2026-12-27T15:59:00Z'
labels:
  - bug
dependencies: []
priority: medium
ordinal: 614000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during the #983 sweep; all miss with or without any quote in the body, so this is a different class from TASK-152. Related: TASK-565, TASK-544.

- [x] lossy-pipe-guard allows a filtered push inside a substitution inside a shell-read heredoc (verified by running the hook: rc 0, against rc 2 for the same text outside the heredoc).
- [x] substitution_spans_matching strips every body, shell-read ones included (read and probed, not run through a hook).
- [x] branch_switch _substitution_hides_execution misses the same shape (probed, not through a hook).
- [x] shell_state.walk missed a gh subject nested as eval of a quoted substitution inside another (reported by the fix worker, not re-verified).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

- Added shared `heredoc_scan_text(text)` and `_has_executed_heredoc_span(body_free, depth=0)` in `plugins/seyag/hooks/lib/open_quote.py` (keeping `plugins/seyag/hooks/lib/shell_quotes.py` at 3337/3350 lines). It short-circuits when `strip_heredoc_bodies(text) == text` and keeps bodies (neutralized via `neutralize_unbalanced_bodies`) when any pipeline command reads a script from stdin or an executed substitution feeds a heredoc body into code.
- `plugins/seyag/hooks/lib/shell_quotes.py`: updated `substitution_spans_matching` to clean via `heredoc_scan_text` (preserving executed spans) and preserved `keep_bodies` across recursive unquoted-`$(` calls in `_unsplit_span_interiors` so `command_pipelines` sees `x=$(bash <<'S' ...)`.
- `plugins/seyag/hooks/lib/checks/lossy-pipe-guard.py`: switched `_scan` to `heredoc_scan_text`, gated heredoc rejoin on `_bodies_dropped`, and kept `heredoc_body_spans(raw_cmd)` unconditional for unquoted bodies.
- `plugins/seyag/hooks/lib/branch_switch.py`: switched `_substitution_hides_execution` to `heredoc_scan_text` and propagated `keep_bodies=is_exec` (checking executed spans directly), and folded `#916` low (3) in `_erased_executing_heredoc` (`body_spans=False` on both sides).
- `plugins/seyag/hooks/lib/shell_state.py`: switched `_tokens_of` to `heredoc_scan_text` with `_keep_bodies` threaded from `walk` into `_run_one` and tracked across `ctx.leftovers` replay via `ctx.keep_bodies_leftovers` (cleared at each depth-0 walk).
- Added red-first tests in `plugins/seyag/hooks/lossy-pipe-guard.probe.sh`, `tests/shell_quotes_cases.py`, `tests/branch_switch_test.py`, and `tests/shell-state.probe.sh`.

## Final Summary

Closed all four TASK-614 gaps via a single shared `open_quote.heredoc_scan_text` helper across `lossy-pipe-guard`, `shell_quotes.substitution_spans_matching` / `_unsplit_span_interiors`, `branch_switch._substitution_hides_execution`, and `shell_state.walk` (including leftover replay), and folded `#916` low (3) in `branch_switch._erased_executing_heredoc`. Data heredocs remain stripped. Verified with targeted probe runs, lints, `homes-check`, and the full cloud-test suite.
