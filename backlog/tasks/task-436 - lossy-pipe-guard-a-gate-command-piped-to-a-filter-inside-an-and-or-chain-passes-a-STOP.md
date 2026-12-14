---
id: TASK-436
title: 'lossy-pipe-guard: a gate command piped to a filter inside an &&/|| chain passes a STOP'
status: Done
assignee: []
created_date: '2026-12-14T15:14:41Z'
updated_date: '2026-12-14T16:54:50Z'
labels:
  - hooks
  - lossy-pipe-guard
  - paper-cut
priority: high
type: bug
ordinal: 436000
---

## Description

Factory paper cut (owner priority 2026-12-14). A gate command (one whose exit code is the verdict, e.g. the memory gate named by `SYG_MEM_GATE_CMD`, `claude-usage --ok`, or a machine's combined gate) piped into `tail`/`head`/`grep`/`sed` inside an `&&` or `||` chain without `pipefail` hands the chain the filter's exit code (0), so the guarded step runs past a gate STOP. Observed in the field: `<gate> | tail -1 && <launch>` launched past a CPU-gate STOP. `plugins/seyag/hooks/lossy-pipe-guard.sh` blocks lossy pipes on commit/push/suite output but has no gate family.

Fix: block a gate command piped to a filter when the pipeline's exit status feeds `&&`, `||` or `if`, unless `set -o pipefail` is in effect for that command; the message names the safe shapes (run the gate unpiped, or `set -o pipefail`). The gate command list is configurable (a new knob, with the plugin's own gate bins as the default), so no machine-specific tool name enters tracked text. Ships with its toggle.

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 `<gate> | tail -1 && <cmd>` and `<gate> | grep -q go || exit` shapes are blocked with a message naming the safe shapes, red before the fix
- [x] #2 Allowed: the gate unpiped in a chain; a piped gate whose status feeds nothing; the same chain under `set -o pipefail`
- [x] #3 The gate command list is a documented knob (docs/config.md, knobs.tsv) with a generic default
<!-- AC:END -->

## Final Summary

Shipped in PR #761 (merge 831a0fa0): lossy-pipe-guard rule 5 `gate`. A gate listed in `SYG_LOSSY_PIPE_GATE_CMDS` (default `mem-gate load-gate gate-run claude-usage`; set-but-empty = none) piped into tail/head/grep/sed/awk blocks when the pipeline feeds `&&`/`||`, an if/elif/while/until condition, or a `{ …; }` group followed by `&&`/`||`; `set -o pipefail` earlier in the command exempts it; `SYG_LOSSY_PIPE_GATES=0` disables. AC1/AC2/AC2b/AC3 pinned in `plugins/seyag/hooks/lossy-pipe-guard.probe.sh` (286 PASS); cloud suite green on 98b6e4e9. Six review lows (newline after `|`, other compound commands, text-search pipefail exemption, `|| true` over-block, missing rows, header wrap) carried to the next lossy-pipe-guard PR. Sibling shape `cmd | filter; $?` remains TASK-387.
