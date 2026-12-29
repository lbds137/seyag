---
id: TASK-579
title: >-
  hooks: one shared once-per-session marker for subagent-alias-notice and
  command-rules-guard
status: Done
assignee: []
created_date: '2026-12-24T06:57:00Z'
updated_date: '2026-12-29T12:15:31Z'
labels:
  - guards
dependencies: []
priority: medium
type: bug
ordinal: 579000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Two hooks keep a show-once marker with near-copied code: _claim in plugins/seyag/hooks/lib/checks/subagent-alias-notice.py and _show_notice in plugins/seyag/hooks/lib/checks/command-rules-guard.py. By code reading, _claim joins os.environ.get("HOME", "") with .local/state, so with HOME and XDG_STATE_HOME unset the path is relative and the marker folder lands in the current directory. _show_notice checks os.path.isabs and does not have this. A shared hooks/lib/once_marker.py could serve both. Their layouts differ: one keeps a folder per caller, the other one file per notice.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 With HOME and XDG_STATE_HOME unset, subagent-alias-notice writes nothing under the current directory and still warns
- [x] #2 Both hooks take their marker from one hooks/lib module, and the two copies are gone
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Red-first repro (before fix): running `subagent-alias-notice.py` `check()` in a fresh temp cwd with `HOME` and `XDG_STATE_HOME` unset warned once, suppressed the second call, and created `.local/state/seyag/subagent-alias-notice/s23/fable` under cwd.

Added `plugins/seyag/hooks/lib/once_marker.py` (stdlib-only, no top-level side effects):
- `valid_id(value)`, `state_dir(name)` (uses `XDG_STATE_HOME` when non-empty and absolute, never falling back to `HOME` for a relative value; else `$HOME/.local/state` when `HOME` is non-empty and absolute; never calls `os.path.expanduser("~")`), `prune_files`, `prune_dirs`, `claim_in_caller_dir`, and `claim_file`.
- Migrated `plugins/seyag/hooks/lib/checks/subagent-alias-notice.py` (`claim_in_caller_dir`), `plugins/seyag/hooks/lib/checks/command-rules-guard.py` (`claim_file`), and `plugins/seyag/hooks/lib/checks/ask-quiet-hours.py` (`claim_file`), removing all three inline marker/prune copies.
- Probe rows added for unset `HOME`/`XDG_STATE_HOME` in all three probes (plus empty `HOME` and relative `XDG_STATE_HOME` in `subagent-alias-notice.probe.sh` and `command-rules-guard.probe.sh`).
- Folded carried lows: `#940` (shared `once_marker.py`), `#931` (5) (state-dir helper for these hooks), `#935` (1) (row `7g` no longer pins `"opus"`), `#935` (4) (`prune_dirs` docstring + subfolder-preservation probe row), `#935` (5) (`subagent-alias-notice.sh` header notes 14-day idle re-notice), `#935` (6) (shared prune-by-mtime helpers), and `#968` (5) once-marker half (`ask-quiet-hours.py`).
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Extracted shared `plugins/seyag/hooks/lib/once_marker.py` and migrated `subagent-alias-notice`, `command-rules-guard`, and `ask-quiet-hours` off their inline once-per-session marker copies. Fixed the relative-path write when `HOME`/`XDG_STATE_HOME` are unset, empty, or relative (without calling `os.path.expanduser("~")`), added regression probe rows across all three probes, and folded carried lows `#940`, `#931` (5), `#935` (1)(4)(5)(6), and the once-marker half of `#968` (5).
<!-- SECTION:FINAL_SUMMARY:END -->
