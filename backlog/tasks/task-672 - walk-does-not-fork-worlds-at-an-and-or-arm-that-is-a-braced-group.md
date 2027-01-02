---
id: TASK-672
title: >-
  walk does not fork worlds at an and-or arm that is a braced group
status: Done
assignee:
  - seyag-b
created_date: '2027-01-01T15:05:00Z'
updated_date: '2027-01-02T06:43:20Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 672000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The walk forks worlds at `&&` for a simple command (two judged records for `false && V=x; git $V --hard`: the arm world and the fell-through world), but walks a braced-arm group straight-line in a single world: in `false && { V=status; V=other; }; git $V --hard` it applies BOTH group assignments to the one world before the use, so no judged record at the use ever carries the unknown world the rebind scan asked for. Runtime capture (2027-01-01, TASK-662 round-2 verification, after the scan-side arm-group fix): records `for→V:None, false→None, V=status→status, V=other→other, V=other→other, git→other, V=reset→reset, done→None/reset` — the scan fired (the `for` record carries the entry-null) and the walk's straight-line group application shadowed it before the use, so the guard stays silent on a real iteration-dependent rebind.

Same family as TASK-669 and TASK-670 (walk coarseness the rebind scan cannot compensate for). Found by TASK-662's round-2 row for the arm-group shape (a stop-condition counterexample: the scan-side fix alone cannot turn the row green). Fix shape (to measure): fork worlds at `&&`/`||` when the arm is a compound, mirroring the simple-command fork. Careful: TASK-662's re-pinned arm-group walk row pins today's shadowed records and flips to the forked wants when this lands; the withdrawn arm-group end-to-end ask row (removed because it asserted an ask the walk defect prevents) returns with this fix. Related: TASK-662, TASK-669, TASK-670.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Driver model: `gemini-pro-orchestrator-neon` (plan: Gemini Neon High, exec: Gemini Helium High); worker model: `gemini-4-neon-high` (`agy-worker`). Review rounds: pending PR review.

- Split `plugins/seyag/hooks/lib/shell_state.py` (1,498 -> 1,298 lines) by extracting stateless helpers and constants (`TRACKED_ENV`, `_BUILTIN_RUNNERS`, `_ASSIGN_RE`, `_VOIDING_NAMES`, `_CMD_POS_WORDS`, `_FUNC_SKIP_WORDS`, `_collect_functions`, `_void_tracked`, `_scan_env_writes`, `_apply_loop_entry`, `_anchor_snapshot`, `_subseq_indices`, `_unplaced_anchor`, `_next_after_redirs`) into `plugins/seyag/hooks/lib/shell_walk_helpers.py` (333 lines, zero circular imports, re-exported by `shell_state.py`).
- Added `_enter_arm()` / `_exit_arm(arm, next_op)` and 4-tuple frames `(kind, entry, saved_list, arm)` in `shell_state.walk()` so compound and-or arms (`{ }`, `( )`, `if`, `for`/`select`, `while`/`until`, `case`) fork and preserve bypassed worlds without breaking TASK-674 `saved_list` or `t674-*-or` behavior.
- Folded carried lows from `#1069` (`func_name_pending` flag in `_apply_loop_entry` `scan_tokens` filter and fail-closed over-count comment above `if rebinds:`) and `#1082` (conservative comment above `t674: brace/if/for/case followed by ||`, 3 `_next_after_redirs` redirect rows, and `shell_state.py` split).
- Verification: `probe-red-check --both` 2/2 red at base and passing here (`tests/shell-state.probe.sh`, `plugins/seyag/hooks/discard-guard.probe.sh`); purpose canary returning `None` from `_enter_arm` produced 17 failures in `tests/shell-state.probe.sh` (note: `V=log; true && { V=reset; false; } || git $V --hard` is green-stable at base because `list_entry` already carried both worlds into throwaway `||`); `homes-check` (`fail: 0`), `shellcheck-gate -S warning` (clean), `shell-syntax`, `pipe-early-exit`, `json-line-readers`, `python-isolation`, `config-hermeticity`, and `coupling-lint` all pass.
- Closeout: Review rounds: 1 (PR #1083 round-1 PASS `68dc9898`, merged `c26b943b`, cloud `b672-68dc9898cf-20270102T061319Z` green tree `510a3a3105`; 5 lows carried in `docs/local/next-pr-lows.md`).
<!-- SECTION:NOTES:END -->
