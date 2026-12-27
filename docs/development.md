# Development

How to run seyag's tests, and where issues go.

## Tests

The suite runs through `.claude/cloud/suite.md`: a recorded green run there is the gate, and local full runs are refused by `local-suite-guard` in this adopted repo (`SYG_ALLOW_LOCAL_FULL_SUITE=1` bypasses the guard for a cloud outage). Single probes stay local (run the probe file directly). `--shard I/N` runs shard I of N — one slice of the suite; only `N == 1` (`--shard 1/1`, leading zeros included) is the whole suite and counts as a full run for `local-suite-guard` (CI splits it this way, balanced by `tests/probe-durations.tsv`, which `--durations-out FILE` refreshes from a full cloud run or a bypassed local run).

`tests/replay-hook.sh <hook-name> [--since N]` replays one Bash-matching hook against the Bash commands recorded in local Claude Code session logs and reports what it would have blocked, without changing anything. A hook whose arming env var is unset can only allow, so that replay exits 2 at once unless `--allow-inert` is given; `--max-calls N` caps a long replay (newest files first) and `--progress N` prints a stderr line every N calls. `tests/replay-stop-hook.sh <hook-name> [--since N]` does the same for a Stop hook: it rebuilds the transcript as it stood at every turn end and reports which turn ends the hook would have blocked, next to the blocks the logs actually record.

Runtime dependencies for the hooks: bash, `jq`, `python3` and GNU grep. Without `jq` every hook is skipped and tool calls go through, and each session start says so.

## Issues

GitHub issues are for outside reporters. This repo's own work is tracked in `backlog/`, and a valid issue gets a card filed there and linked from the issue.
