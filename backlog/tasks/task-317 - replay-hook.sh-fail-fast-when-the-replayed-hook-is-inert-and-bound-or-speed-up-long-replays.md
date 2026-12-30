---
id: TASK-317
title: >-
  replay-hook.sh: fail fast when the replayed hook is inert, and bound or speed
  up long replays
status: Done
assignee: []
created_date: '2026-11-30T19:56:00Z'
updated_date: '2026-12-14T01:56:00Z'
labels:
  - testing
  - hooks
dependencies: []
priority: medium
ordinal: 317000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
2026-11-30 (the coordinator report + measured): a gate step 'tests/replay-hook.sh private-term-guard --since 7' ran about 3 h on a CPU-clamped machine after printing 'private-term-guard is inert without SYG_PRIVATE_TERMS_FILE' (every replayed call can only allow, so the run proves nothing). With the terms file set, a --since 1 replay of the same hook did not finish within a 300 s timeout (user 59 s, sys 27 s). Fix: (1) an inert hook exits non-zero at once with the warning (or a --allow-inert flag for callers that want the old behaviour); (2) measure where the time goes (per-call process spawn?) and add a sample cap (e.g. --max-calls N) and progress output, so the CLAUDE.md gate step is affordable. Then reword the CLAUDE.md gate line if its recipe changes.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-13: PR #724 (`35032cac`) landed the `tests/replay-hook.sh` and `tests/replay-hook.probe.sh` implementation (plus PR #603 carried lows 1-2):
- Measured root cause: per-call hook process spawn dominates (50 synthetic calls: 16.0 ms/call on `lossy-pipe-guard`, 73.8 ms/call on `private-term-guard` with 1/5 `git commit`; local log corpus at 10,784 Bash calls in `--since 1` and 63,622 Bash calls in `--since 7` across 966 of 4,519 JSONLs).
- Inert fail-fast: `# REPLAY-ARMED-BY:` check now runs before `mktemp` / log discovery and aborts with exit 2 unless `--allow-inert` is passed.
- `--max-calls N` (default 0 = unlimited) with batched `find ... -exec stat`, numeric cutoff filter, newest-first deterministic sort (`mtime desc`, `LC_ALL=C` path tie-break), parameter-expansion `sess_id`, and ` (capped at --max-calls N)` summary suffix.
- `--progress N` (default 100, 0 disables) emitting periodic stderr progress lines without touching stdout.

Remaining to close: update the `CLAUDE.md` § Gate recipe (and `README.md` replay-hook description) to reflect inert fail-fast (`--allow-inert`) and `--max-calls` / `--progress`.

2026-12-13: CLAUDE.md gate recipe and README replay-hook paragraph updated in PR #730 (a8ee0c52); CLAUDE.md kept to the --max-calls cap under its lines-check budget. Review lows carried to the next README touch.
<!-- SECTION:NOTES:END -->
