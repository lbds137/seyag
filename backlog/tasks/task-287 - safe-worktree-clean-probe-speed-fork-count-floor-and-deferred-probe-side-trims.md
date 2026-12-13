---
id: TASK-287
title: 'safe-worktree-clean probes: per-call fork floor, deferred probe-side trims'
status: Done
assignee: []
created_date: '2026-11-29T12:30:00Z'
labels:
  - bin
  - safe-worktree-clean
  - test-speed
dependencies: []
priority: low
ordinal: 287000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Measured 2026-11-29 at load ~1.3. `tests/safe-worktree-clean-apply-hold.probe.sh` (106.4 s in the duration table) ran in 104.6 s real, with user 44.6 s and sys 52.1 s, so it is CPU- and spawn-bound. In an all-depth PS4/EPOCHREALTIME trace, bucketed by command, the tool's 163 calls take 75.9 s (plus about 7 s in the `pm_run`/`env` wrappers), about 80 percent of the run. Median per call is 0.35 to 0.65 s, whatever the mode; no mode is an outlier. Fixture git takes 11.5 s (80 `mk_repo` builds at about 98 ms each), and the per-assertion python helpers (`verdict`, `reason_msg`, `approvable_of`) take 7.3 s over 122 calls.

Per call, the tool is about 150 ms fixed plus about 116 ms per tree. In a 1-tree trace, the fixed part includes two python3 interpreters (about 70 ms together). Per tree, the `bash worktree-gitfile-check` spawn is 35 ms, git inside `z_list` process substitutions is about 35 ms, and three separate `for-each-ref` calls (one per namespace) are about 14 ms. The rest is dozens of forks at about 5 ms each.

Deferred, probe-side (trigger: the tool unit below lands, or these probes top the duration ranking again). Copy `mk_repo` from a template built once, then `remote set-url`: 15 ms instead of 98 ms, about 6.6 s here and about 1.6 s on the base probe. First check that no case depends on distinct SHAs across repos, or on commit time or mtime. Also collapse the python helpers into one parse per JSON blob (about 5 s). The ceiling is about 12 s of 104, so a mutation canary on both probes is needed.

Product-side, its own bin unit and not a test-speed fold, because this is the deletion judge: cut forks per tree. Options are merging the three `for-each-ref` namespace reads (each namespace's error hold must stay distinct) and folding the python emitters. The `worktree-gitfile-check` spawn stays a separate process unless review agrees otherwise, since it is the guard run before any `git -C` in the tree, and `worktree-transfer` calls it the same way. Acceptance: byte-identical stdout, stderr and rc for every tool invocation across both probes, before vs after, plus a recorded user+sys measured interleaved.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-13 (PR #711, merged `6ff5bb1f`, Seyag B): Product-side bin fork-floor unit shipped (batched `for-each-ref`, batched `ls-files -v -s`, batched `realpath -m -z`, hoisted `z_list`, deduplicated `backup_tree` `git status`, folded multi-repo `parse_repo_plan` Python calls, pure-bash startup/plumbing replacements; `worktree-gitfile-check` kept separate; also folded #683 low 9 and #709 lows 1–2). Verified byte-identical on 155/155 read-only probe invocations + 15/15 mutating/multi-repo/error cases; interleaved `user+sys` median cut `-24.5%` (2-tree text), `-20.7%` (2-tree JSON), `-30.9%` (5-tree mixed text), `-15.8%` (5-tree mixed JSON), `-25.9%` (2-repo JSON sweep), with external execs down `-30.6%` to `-34.2%`. Remaining here: deferred probe-side trims (`mk_repo` template copy + JSON helper collapse, with mutation canary; note `safe-worktree-clean-apply-hold.probe.sh` was already split into 4 files in the 13–20 s range).

2026-12-13 (PR #721, merged `e030a89d`, Seyag B): Deferred probe-side trims shipped in `tests/safe-worktree-clean-fixture.sh`, `tests/safe-worktree-clean-roots.probe.sh`, and `tests/safe-worktree-clean-keep.probe.sh` (lazy template `mk_repo` in separate `TPL` outside `$T` with pure-bash `.git/config` URL rewrite; single-parse NUL-delimited `jq` `_swc_load_json` cache + non-subshell `_swc_verdict_into` in `expect`; duplicate helpers dropped and probe-local helpers converted to `jq`). Verified: 4/4 `mutation-canary` baseline-green and CAUGHT (`roots` 11, `keep` 2, `safe-worktree-clean` 5, `apply-hold` 50 new FAIL lines), `shellcheck-gate -S warning` clean, interleaved `time -p` via `probe-red-check` cut `user+sys` on `safe-worktree-clean.probe.sh` (`72.98s -> 63.69s`, `-9.29s` / `-12.7%`), `safe-worktree-clean-eligible.probe.sh` (`28.39s -> 25.13s`, `-3.26s` / `-11.5%`), and `safe-worktree-clean-apply-hold.probe.sh` (`17.80s / 18.23s -> 17.36s / 18.18s`, `-0.25s` avg on the 16-repo post-split slice), cloud suite `b287-6ec55f1387-20261213T220542Z` green (`168/168`, tree `ee4e10162e`), and `claude[bot]` review PASS (`6ec55f13`, 5 lows recorded in carried-lows). Closing TASK-287.
<!-- SECTION:NOTES:END -->
