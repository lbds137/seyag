---
id: TASK-195
title: >-
  probe run leaves .cache/mise and .local/state in the worktree root; mise go
  resolve noise fails silence asserts
status: In Progress
assignee:
  - Seyag
created_date: '2026-11-26T03:10:00Z'
updated_date: '2026-12-02T20:04:23Z'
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

Seyag B 2026-12-02 (routed to Seyag; mechanism RUNTIME-CONFIRMED, culprit NOT in the current suite): the trigger is HOME fully UNSET (not empty, not temp) at a mise-shim invocation — passwd fallback resolves the shim fine AND mise writes `.cache/mise` + `.local` cwd-relative. Repro: `env -u HOME PATH=<stub-git-dir>:$PATH gh --version` from a scratch cwd pollutes; `HOME=` and `HOME=<temp>` make mise refuse the shim instead (`not a valid shim` — harmless, no pollution), which is why the original `HOME=` repro never reproduced it. The 11-26 go@1.27 WARN is the cold-cwd-cache variant (fuzzy pin → git ls-remote → probe's stub git → exit 64). Dead candidates, verified at d20f4ba: `pr-merge-review-check` `CASE_HOME=''` is a driver init default, not an env; `run.probe.sh` has temp XDG_CACHE_HOME since 11-10; `route-check:126` `env -i HOME=` is the set-empty shape. Live HOME-unset sites `hook-wiring:393` + `dispatch-spec-ledger-gate:60` are innocent (their trees invoke only jq/bash/stub hooks; of the suspects only gh/node/pnpm are mise shims on this deck). Suite gh is stubbed or /usr/bin-qualified; node/pnpm matches are fixture strings. Conclusion: no current in-repo site explains 11-26 — either a probe since changed, or an out-of-suite shim call from the driving session. Structural fix regardless of culprit: a `run-probes.sh` post-run check that the repo root gained no new untracked dirs (catches recurrence; bisects via `-j 1`). No local suite rerun per the owner's 12-02 cloud-test ruling — static + arm-repro route.
<!-- SECTION:NOTES:END -->
