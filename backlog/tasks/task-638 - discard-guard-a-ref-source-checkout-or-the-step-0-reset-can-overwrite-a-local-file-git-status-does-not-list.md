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
- PR #1088 Round 1 review fixes (Review rounds: 1):
  - Finding 1 (`[high]`): fixed `_parse_pathspec` in `discard_git.py` to strip the leading `:` for signature-less short magic (alphanumeric and `.`, e.g. `:p/q`, `:./p/q`) while keeping ASCII punctuation magic opaque; added deny rows `R638g2` and `R638g3`.
  - Finding 2 (`[low]`): changed `target_overwrites_ignored` to return `None` (fail closed to `ask`) when the target ref does not resolve to a tree; updated `skill_cmd`/`skill_cmd2` to take an optional `REQ` arg, gave `R45` `$R44`'s real HEAD SHA, updated `R638u` to expect `ask`, and documented the hook-time stale-ref gap in `discard-guard.sh` and `docs/ask-to-block-audit.md`.
  - Finding 3 (`[low]`): documented the clean-tracked non-dir ancestor over-deny alongside the ignored-file over-deny and pinned it with `R638v`.
  - Finding 4 (`[low]`): trimmed `_reset_target` value flags to `("--pathspec-from-file",)` (note: `git reset -h` on 2.98.0 does list `-U`/`--unified`/`--inter-hunk-context` for `-p`, trimmed since they are patch-only).
  - Finding 5 (`[low]`): dropped the dead `R`/`C` branch in `target_overwrites_ignored` and named `_STATUS_CHUNK_MAX_ITEMS = 200` / `_STATUS_CHUNK_MAX_BYTES = 64_000`.
  - Finding 6 (`[low]`): removed `skill_cmd2_req` in `discard-guard.probe.sh` and folded optional `REQ` into `skill_cmd`/`skill_cmd2`.
  - Finding 7 (`[low]`): added probe rows `R638g2`, `R638g3`, `R638l2` (`:!p/q`), `R638l3` (`:(exclude)p/q`), `R638l4` (abs path inside worktree), `R638u`, and `R638v`.
<!-- SECTION:NOTES:END -->
