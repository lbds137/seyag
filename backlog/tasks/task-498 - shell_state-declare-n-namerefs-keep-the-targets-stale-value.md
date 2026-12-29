---
id: TASK-498
title: 'shell_state: declare -n namerefs keep the target''s stale value'
status: Done
assignee: []
created_date: '2026-12-20T14:07:00Z'
updated_date: '2026-12-29T10:24:41Z'
labels:
  - hooks
  - shell-state
dependencies: []
priority: medium
ordinal: 498000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-430 class sweep. plugins/seyag/hooks/lib/shell_state.py does not model namerefs: in the walker, D=a; declare -n r=D; r=b; cd "$D" still reaches a (run through walk(), 2026-12-20), while bash writes b into D. A guard that trusts $D then judges the wrong directory. lib/delete_commands.py handles declare -n by disabling variables; shell_state has no equivalent.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Added `State.vars_disabled` (default `False`, preserved by `State.copy()`, included in `State._key()`, and copied back at the end of `walk()`). Once `_track_vars` sees `declare`/`typeset`/`local` with `-n` and at least one operand (ignoring `-f`, `-F`, `-p`), it sets `state.vars_disabled = True` and nulls all existing `state.vars` entries. Under `vars_disabled`:
- `expand_vars` returns `word` unchanged so `$PWD`, `$OLDPWD`, `state.vars`, and `os.environ` stay unresolvable.
- `_assign_word` always records `None` in `state.vars`.
- `chdir` rewrites `~+` to `$PWD`, `~-` to `$OLDPWD`, and `~`/`~/…` to `$HOME` so they fail closed to `payload_cwd` with `unknown = True`; `do_cd` and `do_pushd` pass `"$HOME"` / `"$OLDPWD"` similarly.
- Direct `state.vars` readers updated: `pr-body-ref-gate.py` records `None` when `state.vars_disabled` is True (instead of falling through to `_ABSENT`/env), and `live_checkout.py` exports `"$"` for tracked env names when `state.vars_disabled` is True.

Folded same-file carried lows in `shell_state.py`: `#925` (1)(2) (`ctx.shell_fed` contract and fresh-ctx-above-depth-0 note in `walk()` docstring) and `#995` (3) (single-stage `inside` splice comment in `_run_pipeline`).

Round 2 (`#1013` review fixes):
- Restricted `-p`/`-F` early return in `_track_vars` to `declare`/`typeset`/`local` so `export -p D=b` and `readonly -p D=b` still assign.
- Treated unresolvable option-position words (`$` or backtick, excluding `NAME=VAL` assignments) on `declare`/`typeset`/`local` as namerefs.
- Added `_disable_vars(state)` which also seeds `TRACKED_ENV` keys as `None` in `state.vars` (covering `discard.env_repointed` when a nameref aliases `GIT_DIR`/`GIT_WORK_TREE`) and poisons already-tracked `state.env` entries to `"$"`.
- Updated `do_export` in `live_checkout.py`, `publish-gate.sh`, and `upstream-submission-guard.py` so exporting any operand under `vars_disabled` poisons `TRACKED_ENV` in `state.env` to `"$"` and `exporting and m` writes `"$"` under `vars_disabled`; added belt-and-braces `state.vars_disabled` fallback in `force_push.note_repo_env`.
- Factored `_oldpwd_word(state)` in `shell_state.py` and wrapped overlong lines in `pr-body-ref-gate.py` and `shell_state.py`.
- Known gap: `eval`/`source` namerefs remain under `shell_state.py`'s documented `eval`/`source` gap (assignments/moves inside `eval`/`source` are not tracked in the outer state).
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Disabled variable expansion in `shell_state.py` after a `declare`/`typeset`/`local -n` nameref with operands, plus companion direct-`state.vars` fixes in `pr-body-ref-gate.py` and `live_checkout.py`. Added direct cases in `tests/shell-state.probe.sh` (red-first before the fix, green after) and hook-level rows in `local-suite-guard.probe.sh`, `pr-body-ref-gate.probe.sh`, and `live-checkout-guard.probe.sh` (verified via cloud-test; local execution of those three probes is blocked by `agy-command-guard` on this host).
<!-- SECTION:FINAL_SUMMARY:END -->
