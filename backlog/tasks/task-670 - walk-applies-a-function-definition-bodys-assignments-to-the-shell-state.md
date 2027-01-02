---
id: TASK-670
title: >-
  walk applies a function-definition body's assignments to the shell state
status: Done
assignee:
  - seyag-b
created_date: '2027-01-01T13:45:00Z'
updated_date: '2027-01-02T09:06:52Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 670000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Defining a function runs nothing, but the walk applies a definition body's assignments to the shell state: `f() { V=status; }; git $V --hard` walks `('f',)`, then `('V=status',)` with `V` applied, and judges `git status --hard` — a value bash never sets (runtime capture 2027-01-01, during TASK-662's round-1 driver verification). Downstream, a reset-hard judged with a fabricated value asks or denies on the wrong count; and the loop-rebind scanner must exclude definition-body assignments it can never see run (`loop_rebinds.py` carries that exclusion as a conditional frame — it exists because the walk cannot be trusted here yet).

Fix shape (to measure): a definition's body should not execute into the state at the definition site, mirroring the walk's treatment of other non-executed compounds. Careful: probe rows pin today's judged records (`('f',)`, the applied `V=status`) — grep `shell-state.probe.sh` and the guard probes for function-definition shapes before changing, and re-pin those rows in the same diff.

Related: TASK-662 (found during its review), TASK-669 (the other walk-side defect found in the same verification).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
needs Opus read before release
Driver model: `gemini-pro-orchestrator-neon` (plan: Gemini Neon High, exec: Gemini Helium High); worker model: `gemini-4-neon-high` (`agy-worker`). Review rounds: pending PR review.

- Isolated function-definition bodies in `plugins/seyag/hooks/lib/shell_state.py` (`walk()`, 1,298 -> 1,433 lines, under 1,500 limit): extended frames to 5-tuples `(kind, entry, saved_list, arm, func_name)`, recognized POSIX `NAME ()` and `function NAME [()]` / `function NAME ( ... )` headers without emitting header commands or clearing `list_op`, snapshotted `pre_loop_entry` before loop-header binding/`_apply_loop_entry`, and restored `entry` (`worlds`, `S`, `F = []`) on `fi`/`done`/`esac`, `}`, and `)` when `func_name is not None`.
- Preserved call-site `TRACKED_ENV` voiding (including functions exporting a `TRACKED_ENV` key without prior outer export, transitively and in loop entries) via `func_env` threaded through recursive `walk()` calls and `_scan_env_writes`/`_apply_loop_entry` in `plugins/seyag/hooks/lib/shell_walk_helpers.py` (333 -> 339 lines).
- Folded carried lows: `#1083` #1 (unclosed `&&`-arm brace EOF pin), #2 (`function for`/`function done` `func_name_pending` pins; `_apply_loop_entry` directly for `function done` because out-of-scope `loop_rebinds._loop_body_tokens` truncates it), #3 (removed dead `cur = _dedup(F + S) if list_op else worlds` at 4 openers), #5 (comment on `_CMD_POS_WORDS` vs `loop_rebinds._CMD_POSITION_WORDS`); `#1069` #4 left R30 lines 912-917 untouched (`5e6a694d` intentionally aligned all three lines).
- Probes: added TASK-670 positive and negative rows across `tests/shell-state.probe.sh`, `plugins/seyag/hooks/discard-guard.probe.sh` (with `; : reset` on rows lacking `reset` to pass `discard-guard.sh:188`'s prefilter), and `plugins/seyag/hooks/upstream-submission-guard.probe.sh`.
- Verification: `probe-red-check --both --base 1736e1d2` 3/3 red at base and passing at head; worker purpose canary (3 restore branches disabled) 24 failures in `shell-state.probe.sh` and 2 in `upstream-submission-guard.probe.sh`; `homes-check` (`fail: 0`, `notice: 0`), `shellcheck-gate -S warning` (clean), `json-line-readers`, `config-hermeticity`, `shell-syntax`, `pipe-early-exit`, `python-isolation`, and `coupling-lint` all pass.
- Round-1 fixes (addressing PR #1085 `claude[bot]` `VERDICT: BLOCK` on `4ae3b04b`): `shell_state.py` 1,433 -> 1,457 lines (under 1,500 limit), `shell_walk_helpers.py` 339 -> 372 lines; added cycle-safe transitive `func_calls` / `_resolve_func_env` resolution for callers defined before callees, `_same_shell_out` merging for `eval`/`source`/`.`-defined functions, 8 new `shell-state.probe.sh` rows + 3 new `upstream-submission-guard.probe.sh` rows, conservative dynamic-command `func_env` export handling in `_scan_env_writes`, redefinition-accumulation fail-closed comment, shared `_is_valid_func_name` predicate (keeping `function` keyword branch open for `function for`/`function done`), `_t662_slr is not None` guard around `t1083-low2`, and clarified `t1083-low1` unclosed-arm comment.
- Round-1 verification: `probe-red-check --both --base 4ae3b04b` 2/2 red at round-0 head and passing here; `probe-red-check --both --base 1736e1d2` 3/3 red at claim base and passing here; worker purpose canary (`func_calls.setdefault` and `_same_shell_out` writeback disabled) 4 failures in `shell-state.probe.sh`; `homes-check` (`fail: 0`, `notice: 0`), `shellcheck-gate -S warning` (clean), `json-line-readers`, `config-hermeticity`, `shell-syntax`, `pipe-early-exit`, `python-isolation`, and `coupling-lint` all pass.
- Closed: PR #1085 merged as f55894a1 (2027-01-02T08:13:35Z); review rounds: 2 (round-1 BLOCK 4ae3b04b, round-2 PASS 63c49303, 5 lows carried in docs/local/next-pr-lows.md); cloud-test runs: b670-4ae3b04b04-20270102T072404Z (green, tree 25c0f9e816), b670-r1-63c49303e3-20270102T075925Z (green, tree 80713d76a7).
<!-- SECTION:NOTES:END -->
