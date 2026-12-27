---
id: TASK-195
title: >-
  probe run leaves .cache/mise and .local/state in the worktree root; mise go
  resolve noise fails silence asserts
status: Deferred
assignee:
  - Seyag
created_date: '2026-11-26T03:10:00Z'
updated_date: '2026-12-27T21:00:00Z'
labels:
  - probes
  - tests
dependencies: []
priority: medium
ordinal: 195000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Observed 2026-11-26 (Seyag B). A full `tests/run-probes.sh -j 4` in a linked worktree left untracked `.cache/mise/` (subdirs rclone, node, go, lockfiles, uv, aqua-*) and `.local/state/` in the worktree root, both timestamped 01:31, during that run; a later run in a sibling worktree left none. In the same run, `pr-merge-review-check.probe.sh` and `pr-merge-review-check-review.probe.sh` failed their "expected silence" asserts on stderr `mise WARN Failed to resolve tool version list for go: [~/.config/mise/config.toml] go@1.27: git ls-remote ... failed: exit code 64;git shim: unexpe...`; the same probe on main a few minutes later printed no mise warning. Inference, not yet confirmed: a probe runs a mise shim with an empty or relative HOME/XDG_CACHE_HOME, so mise uses a cwd-relative cache, finds it empty, and tries `git ls-remote` for the fuzzy `go = "1.27"` pin through the probe's git shim. Candidates (git grep for empty HOME): `pr-merge-review-check*.probe.sh:225-226` (`CASE_HOME=''`), `run.probe.sh:102,130` (`HOME=`), `route-check.probe.sh:126` (`env -i ... HOME=`). A quick repro (`HOME= XDG_CACHE_HOME= node --version` from an empty dir) created nothing, so the trigger is narrower. Fix shape: find the probe that writes the dirs (run each candidate with cwd in an empty dir and check for `.cache`), give it a temp HOME/XDG_CACHE_HOME (or MISE_CACHE_DIR), and add a suite-level check that run-probes leaves no new untracked dirs in the repo root.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Evidence 2026-11-26, read before the b177 worktree was removed. Every file in `.cache/mise/` and `.local/state/mise/` is timestamped 01:31:15. `.local/state/mise/tracked-configs/8d5e27e53a24b34f` is a symlink to an ABSOLUTE path, the user's real `~/.config/mise/config.toml`. Cache files present: go, node and java remote_versions, pipx-git-filter-repo, and a lockfile. Inference, not confirmed: mise resolved its config dir absolutely (from XDG_CONFIG_HOME or MISE_CONFIG_DIR) while its state and cache dirs came out relative. That fits a probe that empties or unsets HOME but keeps an absolute XDG_CONFIG_HOME, since mise derives the state dir from HOME when XDG_STATE_HOME is unset. When searching for candidates, look for a probe that keeps XDG_CONFIG_HOME but blanks HOME.

2026-12-02 (Seyag B): mechanism runtime-confirmed, culprit not found in the current suite; routed to lane A (run-probes.sh + hooks probes are A's). Five repro arms (real `gh` mise shim + a stub `git` first on PATH, cwd = scratch): HOME fully unset (with or without real XDG_CONFIG_HOME) -> gh resolves via the passwd fallback, runs fine, and mise writes `.cache/mise` / `.local` CWD-RELATIVE (pollution reproduced both arms); HOME set-but-empty or set-to-temp -> mise refuses the shim outright ("gh is not a valid shim" — data dir resolves under the bogus HOME, no installs), harmless, no pollution. So the original "empty HOME" theory was wrong and the task's `HOME=` quick repro could never reproduce it; the trigger is HOME UNSET, and the 11-26 WARN (cold cwd-cache -> fuzzy `go = "1.27"` ls-remote through the probe's stub git) is the cold-cache variant of the same shape. Candidate sweep at d20f4ba: the task's three named sites are dead (`CASE_HOME=''` at pr-merge:225 is a driver init default, not an env; run.probe.sh has had temp XDG_CACHE_HOME since 11-10; route-check:126 `env -i HOME=` is the set-empty shape, which mise refuses). Live HOME-unset sites: tests/hook-wiring.probe.sh:393 (sy_nocache) and dispatch-spec-ledger-gate.probe.sh:60 — both innocent by binary check: their trees invoke only jq/bash/stub hooks, and of the suspect binaries only gh/node/pnpm are mise shims here (62-shim list checked; jq/timeout/git/bash/date/tmux/python3 are not). Suite-wide gh is stubbed or path-qualified (/usr/bin/gh bypasses mise), node/pnpm matches are fixture strings. Conclusion: no current in-repo site invokes a shim under unset HOME; the 11-26 pollution was either a probe since changed or an out-of-suite tool call from the driving session's own work (any shim call with HOME unset from cwd = worktree root pollutes). Structural fix regardless of culprit (lane A): a run-probes.sh post-run check that the repo root gained no new untracked dirs — catches any recurrence and bisects the culprit via -j 1; the pr-merge expected-silence asserts already capture the WARN stderr when it fires inside a probe.
2026-12-02 (Seyag): structural fix SHIPPED — PR #546 merged as 485b4c13 (base 65d16c8 + review fixup 69d2dc4; claude-review round-1 BLOCK fixed: comm under LC_ALL=C — GNU comm's strcoll misaligns C-sorted inputs under a locale collation, reproduced on en_US.utf8; CI's uutils comm compares bytes so CI cannot catch it — plus header/cwd-assumption/skip-path comment fixes). run-probes.sh now fails the run on new untracked root dirs since a pre-run baseline (SYG_PROBE_POLLUTION_CHECK=0 disables; -j 1 bisects the polluter); runner probe carries fires/pre-existing/opt-out cases. Task stays OPEN for culprit attribution on the next UNTRACKED-DIRS firing.
2026-12-09 (Seyag, backlog sweep): deferred, not active. Guard shipped (#546); trigger: the next run-probes UNTRACKED-DIRS failure, which names the new dirs. Run `-j 1` on that tree to find the polluting probe.
<!-- SECTION:NOTES:END -->
