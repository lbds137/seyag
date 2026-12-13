---
id: TASK-408
title: >-
  Writer self-clean for ~/.cache/claude-statusline litter (statusline ctx-*/tmp,
  claude-usage fetch tmp/fail/lock, api-credit mkstemp tmp)
status: Done
assignee:
  - Seyag B
created_date: '2026-12-12T06:26:00Z'
updated_date: '2026-12-13T09:50:00Z'
labels:
  - bin
  - lane-b
dependencies: []
priority: low
type: bug
ordinal: 408000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
DP TASK-550's seyag side (handed over by Seyag A 12-12; the DP store marks Done pending 'the seyag lane's writer-cleanup PR'; landing it also closes DP PR #16's lows row 'cache TTL & prune ctx-*' — cite both in the PR body). Every litter writer is a seyag plugin bin writing ~/.cache/claude-statusline/ (HYPHENATED path — trust the writers' code, not the DP comment's ~/.cache/claude/statusline). Writers self-clean (safe-clean ruled out: ~/.cache is outside any repo). Retention classes (DP task-550 comment 12-04, verified against the writers 12-12): statusline render path, throttled daily — ctx-* >30d + .tmp.$$ residue >1h; claude-usage fetch path — usage.json.tmp.$$ (+ .hdr residue) >1h, refreshing >1h, usage.json.fail >24h with PAST mtime (future mtime = live backoff marker, never delete), lock >30d; api-credit — mkstemp .api-credit.*.tmp / .api-credit-live.*.tmp >1h (a kill leaves them behind). Litter measured 12-12 by Seyag A: 7.6M, 1753 ctx-* files, 203 .tmp files. Probes statusline/claude-usage/api-credit .probe.sh all exist — extend each. Lane B (bin/** + their probes).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Implemented+verified 2026-12-12 (overnight arc 2): ONE daily janitor (`sweep_writer_litter`) on the statusline render path covers the whole dir — all writers' tmp residue, ctx-*, the frozen .fail case, refreshing, lock — throttled by a `.writer-swept` marker, `SYG_STATUSLINE_SWEEP=0` opt-out; plus zai-usage `write_json` fixed to name its mkstemp residue (`.zai-usage.*.tmp`) and unlink on exception (CACHE + STATE; STATE litter under XDG_STATE_HOME gets the writer fix only — the sweep stays cache-dir per this task's scope). Grounding found the DP classes map exactly: the frozen .fail marker is claude-usage's pre-fetch return when the token is gone (L407). claude-usage/api-credit writers need NO code change (crash-window residue only; janitor owns it) — hence no edits to their probes. Commit `13797e19` on `worktree-agent-b-task408` (base 42e22ea5); driver-verified (full diff read, statusline probe 179 ok ×2, zai-usage 68 ok ×2, purpose + C2/C3 CAUGHT, C1 shape-grep, scope-drift/shellcheck/parity clean); push parked for the 2026-12-13 stamp-wall batch — PR opens then, cites DP TASK-550 + DP PR #16 lows row, and closes this task.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #700 (head `2e162279`, merged 2026-12-13): `statusline` daily `sweep_writer_litter` janitor (throttled by `.writer-swept`, `SYG_STATUSLINE_SWEEP=0` opt-out, knob registered in `knobs.tsv` + `docs/config.md`) and `zai-usage` `write_json` named mkstemp residue + unlink on exception. Cloud suite green (`task408r2-2e162279fe-20261213T091911Z`; the first run caught a pipe-early-exit lint row, fixed in `2e162279`), CI green, claude-review PASS (3 lows carried).
<!-- SECTION:FINAL_SUMMARY:END -->
