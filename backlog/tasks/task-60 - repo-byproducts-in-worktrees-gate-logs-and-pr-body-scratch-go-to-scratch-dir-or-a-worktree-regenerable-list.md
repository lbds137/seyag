---
id: TASK-60
title: >-
  Repo byproducts in worktrees: gate logs and PR-body scratch go to scratch-dir
  or a worktree-regenerable list
status: Done
assignee:
  - seyag
created_date: '2026-11-21T06:30:00Z'
updated_date: '2026-12-12T07:32:00Z'
labels:
  - worktrees
  - peer-ask
dependencies: []
priority: medium
ordinal: 60000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Peer ask (machine-management session, 2026-11-21): this repo's own byproducts left in unit worktrees (gate logs, PR-body scratch) make the cleaner HOLD trees as untracked-new.

Either:
- write them to the `scratch-dir` location instead (preferred: the delegation skill's and the gate's documented output paths change), or
- add a `.claude/worktree-regenerable` listing their globs.

Sweep first: the delegation skill, the `tests/run-probes.sh` output options and the pr-body tooling, for in-tree writes. Record which path each byproduct takes.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
RESOLVED 2026-12-12 (seyag, closed by sweep — no code change): the byproduct paths the ask describes no longer exist. Recorded path per surface: (1) probe/gate runs are hermetic — every probe builds a mktemp fixture and trap-cleans it; `tests/run-probes.sh` writes only a caller-named `--durations-out` file (normally the tracked `tests/probe-durations.tsv`, committed deliberately); (2) the delegation flow keeps everything out of trees — reviewer scratch and the transfer patch go under `scratch-dir` output (session scratch, `/tmp/seyag-scratch-1000/<session>/…`), unit specs live in the main checkout's gitignored `.claude/dispatch/`; (3) PR bodies — `pr-open --body-file` is caller-directed; convention is job-tmp//tmp, never the worktree; (4) option (b) needs no file: nothing regenerable is left in trees, and the mechanism already exists probe-pinned (`tests/safe-worktree-clean.probe.sh:150`) should any repo ever need it. Evidence: 2026-12-12 sweep of all 7 parked unit worktrees — 0 untracked byproducts (the one exception, task344's throwaway `fpverify/` repo, is fixture trash on the owner's pending trash list, not a routine byproduct). The 11-21 complaint predates the 12-02 cloud adoption (local suite logs) and the scratch-dir/hermetic discipline; both shipped since.
<!-- SECTION:NOTES:END -->
