---
id: TASK-530
title: 'shell_state: a mapfile/readarray -C callback can change tracked variables unseen'
status: Done
assignee: [seyag-b]
created_date: '2026-12-22T04:02:00Z'
updated_date: '2027-01-02T12:19:54Z'
labels:
  - hooks
  - security
dependencies: []
priority: low
type: bug
ordinal: 530000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Sibling of TASK-477, found in its sweep by reading the code, not by a run. `hooks/lib/shell_state.py` handles `mapfile`/`readarray` by marking only the array name unknown and skips the value of `-C`, which bash runs as code. A callback such as `export` can therefore set a variable (`GH_REPO`, a `cd` target) that the guards built on this module still expand to its earlier value. `eval` and `source` are a documented known gap in the same module, so the choice is to mark every tracked variable unknown on `-C`, or to name the callback in that known-gap line.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A `-C` callback (attached, separate or clustered) either makes tracked variables unknown, with a row in `tests/shell-state.probe.sh` that fails before the fix, or is listed in the module's known gaps with the reason
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
needs Opus read before release

Driver model: gemini-pro-orchestrator-neon (plan: Gemini Neon High, exec: Gemini Helium High); worker model: gemini-4-neon-high (agy-worker). Review rounds: 1 (BLOCK on 17c10025); round-2 fixes applied (all 7 findings: IFS/unresolved value-slot checks, stateless loop option checks, documented fail-closed operand/value-slot rule, pinned immediate-close case S/F, hermetic scan_loop_rebinds probe via vars_disabled=True, env-only array masking under has_cb, required keyword-only is_eval_like).

- Added `_parse_mapfile_opts` and `_is_mapfile_callback_argv` in `plugins/seyag/hooks/lib/shell_walk_helpers.py` and wired them into `_track_vars`, `_is_voiding_cmd`, `_scan_env_writes`, and `_apply_loop_entry` so `mapfile`/`readarray -C` callbacks (separate, attached, clustered, variable-held, IFS-splitting, or unresolvable option flags) void tracked `state.vars` and already-tracked `TRACKED_ENV` entries across straight-line commands, `||` failure arms, and loop entry while preserving non-callback forms.
- Extended `scan_loop_rebinds` in `plugins/seyag/hooks/lib/loop_rebinds.py` with optional keyword-only `is_eval_like=None` so env-only variables referenced before `mapfile`/`readarray -C` inside loops are masked at loop entry.
- Updated `plugins/seyag/hooks/lib/shell_state.py` to check `_is_voiding_cmd` against pre-command state `before` (preserving self-nulling option variables like `OPT=-C; mapfile "$OPT" export OPT`) and documented `mapfile`/`readarray -C` voiding and known gaps.
- Folded carried `#1087` walk lows: `#1` (`_close_compound_popped` reuse for `cs is None` in `case`), `#2` (deliberate outer `_approved` comment in `_walk_header_spans`), `#3` (multi-line `case` inside loop probe rows), and `#6` (`_classify_case_after_in` docstring).
<!-- SECTION:NOTES:END -->
