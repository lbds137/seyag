---
id: TASK-620
title: 'lossy-pipe guard: a launch after a wait loop that ran out of tries, and two false blocks'
status: Done
assignee:
  - Seyag
created_date: '2026-12-27T16:45:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 620000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From another session's weekly sweep, 2026-12-27; an engineering decision made there, not by the owner. The "gate verdict thrown away before a launch" check fired 311 times in the week. Their runs were on main 5a9b8acc, not re-checked here. Fix in this order.

- [x] A loop that runs out of tries and then launches anyway passes: block it (the real gap).
- [x] A launch word that only gets `--help` is wrongly blocked.
- [x] A bounded wait loop that exits on failure is wrongly blocked.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Extracted Rule 5b (`gate-discard`) into `plugins/seyag/hooks/lib/gate_discard.py` (keeping `plugins/seyag/hooks/lib/checks/lossy-pipe-guard.py` well under the 1500-line `homes-check` limit) and updated `plugins/seyag/hooks/lossy-pipe-guard.sh` and `plugins/seyag/hooks/lossy-pipe-guard.probe.sh`:

1. **Wait-loop exhaustion block:** tracks loops, `if`/`elif`/`else`/`fi` structure, paren depth, and loop-attributed gates. Only strictly unbounded `while ! <gate>` / `until <gate>` loops (single condition segment, unpiped or `pipefail`, no `break` exiting the loop) are exempt unconditionally; bounded loops block before a post-loop launch unless the body exits/returns outside the gate's success arm or the post-loop exits/returns at a non-deeper paren depth, test-guards the launch, or runs a fresh matching gate.
2. **Launch info-read fix:** checks `--help`, `-h`, and `--version` in the launch's own pipe stage before `--` for suite flag-runners, `long-job run`, and extra launch words (`.probe.sh` remains unexempt, and flags after `--` or in later pipe stages still block).
3. **Bounded wait loops exiting on failure pass:** handles `mem-gate && { ok=1; break; }` (single- and multi-line brace groups, including redirected closers), `|| exit 1` / `if [ ... ]; then exit 1; fi` / `[ ... ] && <launch>` post-loop guards, and `if ! mem-gate` / `! mem-gate || exit 0` negation polarity.
4. **Also handled:** `|| true` / `|| :` inside a loop is not treated as a wait-loop gate, and launches inside a `|| { ...; launch; }` brace group block immediately. Folded carried lows: alphabetized `shell_quotes` imports in `lossy-pipe-guard.py` and documented `MAX_WRAPPER_DEPTH` / `bash -c` known gap in `lossy-pipe-guard.sh`.
5. **Verification:** 50 new probe rows added to `plugins/seyag/hooks/lossy-pipe-guard.probe.sh`; all 166 `run_gate` rows and 8 extra edge cases pass via module + `cli_runner.py`, `event_bundle` parity passes (6/6), 7-day `replay-hook.sh lossy-pipe-guard --since 7` produced 0 `gate`/`gate-discard` blocks (97/9,192 across pre-existing git/gh/suite rules), `homes-check` passes (`fail: 0`), `store-lint.sh` passes, and `shellcheck -S warning` passes on both touched `.sh` files. Full probe suite runs via `cloud-test`.
<!-- SECTION:NOTES:END -->
