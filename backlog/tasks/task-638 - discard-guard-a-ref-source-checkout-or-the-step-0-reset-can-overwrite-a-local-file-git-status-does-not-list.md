---
id: TASK-638
title: >-
  discard-guard: a ref-source checkout or the step-0 reset can overwrite a local
  file git status does not list
status: Done
assignee: []
created_date: '2026-12-28T14:55:00Z'
labels:
  - discard-guard
  - security
dependencies: []
priority: medium
ordinal: 638000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-434 review (same result before and after that change), reproduced on git 2.98.0. (1) HEAD has file p, branch other has p/q, p is edited or ignored locally: 'git checkout other -- p/q' passes, git replaces p with a directory and the content is lost (path status and ls-files are both empty for p/q). Fix idea: for a source other than HEAD/index, deny when a proper ancestor of a path word inside the tree exists and is not a real directory. (2) The step-0 heal's status call has no --ignored, so 'reset --hard other' overwrites an ignored file that other tracks. Adding --ignored=matching would over-deny trees holding node_modules; comparing against the target tree is better.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Both repros deny, pinned red-first in discard-guard.probe.sh
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- needs Opus read before release
- Driver: Gemini Neon (High)
- Review rounds: 0
- `plugins/seyag/hooks/lib/discard_git.py`: added `_git_run_bytes` (with `literal_pathspecs`), delegated `_git_bytes` to it, added `_parse_pathspec` and `non_dir_ancestor` (catches edited/ignored/symlink non-directory proper ancestors and trailing `/`, `/.`, `/..`, supports `:/` and `:(top)` magic, fails closed to `ask` on unsupported magic like `:(icase)`), and added `target_overwrites_ignored` (compares `HEAD^{tree}` vs `<target>^{tree}` with `diff-tree -r -z --no-renames --name-status`, `lstat`s added paths/ancestors while allowing clean tracked file<->dir swaps, and runs chunked `--literal-pathspecs status --ignored=matching -z` for real directories on disk; unknown refs return `False` to preserve `R45`).
- `plugins/seyag/hooks/lib/discard.py`: dropped 7 unused `discard_git` imports (folds `#1086` low 3), added `_reset_target`, threaded `target` through `heal_tree_verdict`/`step0_heal`/`wt_literal_verdict`, updated `_paths_porcelain` to return `(verdict, porcelain, cause)` and check `non_dir_ancestor` on empty-porcelain non-HEAD/index sources, and emitted `pv_cause` on non-dir ancestor denies.
- Updated `plugins/seyag/hooks/discard-guard.sh`, `docs/hooks.md`, and `docs/ask-to-block-audit.md` for both checks.
- Added `$R638`/`$WT638`/`$WT638_CLEAN` fixture and rows `R638a`–`R638t` to `plugins/seyag/hooks/discard-guard.probe.sh` (verified red-first via scratch Python harness: 14/21 repro diffs at base -> 21/21 passing after edit, incl. unknown-ref control).
<!-- SECTION:NOTES:END -->
