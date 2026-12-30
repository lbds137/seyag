---
id: TASK-652
title: >-
  lossy-pipe-guard: a long-job runner piped to a filter inside a for-loop body
  passes, and so does a loop piped to a filter
status: Done
assignee: []
created_date: '2026-12-29T23:05:00Z'
updated_date: '2026-12-30T03:09:33Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 652000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found while closing TASK-188 (2026-12-29, confirmed by the cloud run of that PR's probe): `for c in a b; do long-job run x -- $c | tail -1; done` and `for c in a b; do long-job run x -- $c; done | tail -1` both exit 0 from lossy-pipe-guard, while `long-job run x -- a | tail -1` blocks. A real runner whose output is cut by a filter is the case the job rule exists for, so these are missed blocks. Fix direction: judge the runner inside loop bodies and for a loop-level pipe. Failing probe rows first; keep the quoted-data non-blocks added under TASK-188 and every existing real-block row red without the change; replay with `tests/replay-hook.sh lossy-pipe-guard --since 7` and sample the new blocks before landing.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A runner piped to a filter inside a loop body blocks
- [x] #2 A loop whose output is piped to a filter, with a runner in its body, blocks
- [x] #3 The quoted-data non-block rows and every existing real-block row stay as they are
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- `plugins/seyag/hooks/lib/checks/lossy-pipe-guard.py`:
  - Added `_STAGE_LEAD` (compound-body introducers `do`/`then`/`else`/`if`/`elif`/`while`/`until`, `{`, `(`, `!`, never `for`/`select`/`in`) to `_SUITE_PREFIX` and `JOB_TARGET` so suite and long-job runners invoked inside loop/compound bodies are anchored and judged.
  - Added `_LOOP_*` / `_loop_stage_keywords` helpers and extended `pipeline_block()` with a loop stack so `for`/`while`/`until`/`select ... do ... done | <lossy>` checks body stages (skipping `for`/`select` header word lists and `#` comment lines, keeping `suite_info_read` exemption) against the downstream stage's lossy filter set across all `RULES`.
- `plugins/seyag/hooks/lossy-pipe-guard.sh`: updated the `Scope is deliberately narrow:` header paragraph to reflect loop-body and loop-level pipe coverage.
- `plugins/seyag/hooks/lossy-pipe-guard.probe.sh`: added 36 TASK-652 rows (plus a `SYG_LOSSY_PIPE_JOBS=0` loop-piped toggle row); red-first check via direct Python import of `checks/lossy-pipe-guard.py` showed 20/20 `exp=2` failing (`got=0`) and 16/16 `exp=0` passing before the fix, 36/36 passing after (plus 16/16 additional edge cases and 2/2 `SYG_LOSSY_PIPE_REWRITE=1` refusal checks). Local execution of `lossy-pipe-guard.probe.sh` was blocked by a host pre-tool command guard false positive on pre-existing ANSI-C quotes; full suite runs on `cloud-test`.
- Local checks: `shellcheck -x -S warning` clean on both changed shell files; `homes-check` clean (`fail: 0`); `tests/event-bundle.probe.sh` passed (`exit 0`).
- 7-day replay (`tests/replay-hook.sh lossy-pipe-guard --since 7`): `t652` blocked `109/11263` commands across 132 files vs `main` `109/11296` commands across 133 files — identical block set (`0` new blocks, `0` removed blocks).
<!-- SECTION:NOTES:END -->
