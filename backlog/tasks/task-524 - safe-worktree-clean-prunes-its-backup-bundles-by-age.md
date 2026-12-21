---
id: TASK-524
title: >-
  safe-worktree-clean: age-based retention for its backup bundles
status: Done
assignee: []
created_date: '2026-12-21T17:50:00Z'
labels:
  - seyag
  - bin
  - cleanup
dependencies: []
priority: medium
type: enhancement
ordinal: 524000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Request from a downstream consumer. Backups written under `SYG_WORKTREE_BACKUP_DIR` (default `~/.local/state/seyag/worktree-backups`) are never pruned; one machine reached 7.4 GB in about a month. Add a prune step with a knob (`SYG_WORKTREE_BACKUP_KEEP_DAYS`, default 7), dry-run by default with an explicit apply, and a hook point so a timer or the cleanup run itself can call it automatically. Never touch a backup newer than the window. The deletion-protocol decision (7 days, automatic) was already made by the owner of the consuming machine.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Prune dry-run lists what would go and deletes nothing; explicit apply deletes only backups older than the window
- [x] #2 Hermetic probe rows: a backup inside the window survives apply; one outside is removed; the default is 7 days
- [x] #3 The hook point is documented and callable from a timer and from the cleanup run
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
New `bin/worktree-backup-prune` (dry run by default, `--apply`, repeatable `--exclude DIR`, `SYG_WORKTREE_BACKUP_KEEP_DAYS` default 7, strictly-older-than rule, run dirs matched by name and never by mtime, symlinks and foreign names untouched). `safe-worktree-clean` calls it once at the end of a successful `--apply-hold` or `--apply-eligible` run (a single repo from its tail, a multi-repo sweep from the parent once backups were written), excluding the run dir it just wrote, passing the backup root explicitly, raising a zero-day window to 1 and printing only `pruned:` lines, unless `SYG_WORKTREE_BACKUP_PRUNE=0`; a prune failure only warns. Both knobs are project-refused (a project config cannot shorten the recovery window). Probe `tests/worktree-backup-prune.probe.sh` rows 1-15: boundary on both sides, exit 3, single-repo and sweep for both triggers, the 0-to-1 raise and the failure warning; the sweep, eligible-sweep and raise rows were mutation-checked. No known bounds.
<!-- SECTION:FINAL_SUMMARY:END -->
