---
id: TASK-38
title: >-
  replay-hook probe: two-var summary case flakes — an unarmed fixture hook is
  rarely counted as blocked (1/25 observed)
status: Done
assignee:
  - Seyag B
created_date: '2026-11-20T01:13:00Z'
updated_date: '2026-12-06T13:56:00Z'
labels:
  - probes
dependencies: []
priority: low
ordinal: 38000
---

<!-- SECTION:DESCRIPTION:BEGIN -->
Observed 2026-11-19 during the TASK-25 unit (replay-hook session_id injection), in
`tests/replay-hook.probe.sh`'s pre-existing "two-var field summary" case — untouched by
that unit's diff. One FAIL in the unit's full gate run, then 1 hit in 25 loop runs, 0 in
60 loop runs on a quiet machine:

```
FAIL: two-var field summary: replay-hook: fixture-two: 1/6 commands blocked across 2 files (INERT: FIXTURE_ARM_VAR unset or empty)
```

An unarmed fixture hook (must exit 0) was counted as blocked, inflating the count by one.
Hypotheses checked and cleared: pipe SIGPIPE under pipefail (0/1500 stress loop);
concurrent-shellcheck load overlaps the first hit but the loop hit is unattributed. Not
reproduced on a quiet machine; output of a hit not captured. The replay pipeline
(`printf | env ... bash hook` under pipefail) is unchanged from base. Probe
load-flake class (Lane B owned row). Next step: capture a failing run's full output
(loop until hit, tee to a file), then attribute — suspect ordering/interleave in the
`out=$(printf ... | env ...)` capture or a transient nonzero exit from the hook's env
prefix.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

- **Observed (deterministic):** `tests/replay-hook.sh` under `set -uo pipefail` piped each payload via `printf '%s' "$payload" | env ... bash "$HOOKS_DIR/$HOOK_NAME.sh"`, which deterministically exits 141 (`SIGPIPE`) and counts as a false block when an early-exit hook closes stdin before `printf` finishes writing a >64 KB payload (verified live and 4/4 red at base in `tests/replay-hook.probe.sh`).
- **Inferred (not directly reproduced on small payloads):** The original 1/25 flake on tiny `fixture-two` payloads is attributed by inference to the same `printf |` SIGPIPE race under CPU load (superseding the description's earlier 0/1500 quiet-loop clearing note); watch condition: if `two-var field summary` flakes again after this lands, re-open with full captured output.
- **Fix:** Added a single `run_hook()` helper in `tests/replay-hook.sh` (also folding `TASK-69` item #4's four duplicated `env -u ... bash hook` invocations) that writes `$payload` to `"$REPLAY_STATE/payload.json"` (failing fast on write error) and redirects stdin from that file (`< "$REPLAY_STATE/payload.json"`), preserving `PreToolUse` and `PostToolUse` hit/output semantics while eliminating the pipe.
- **Probe:** Added a hermetic >128 KB (`131,077`-byte Bash command and `131,074`-byte AskUserQuestion) early-exit regression section to `tests/replay-hook.probe.sh` covering all four `Bash`/`AskUserQuestion` × `PreToolUse`/`PostToolUse` dispatch paths plus `fixture-readlen` positive controls proving the full payload arrives intact on stdin.
