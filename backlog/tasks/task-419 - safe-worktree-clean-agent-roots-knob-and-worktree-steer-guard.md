---
id: TASK-419
title: 'safe-worktree-clean: configurable agent worktree roots (SYG_WORKTREE_ROOTS) and an opt-in steer guard for git worktree add'
status: Done
assignee: []
created_date: '2026-12-13T15:20:00Z'
updated_date: '2026-12-15T23:05:00Z'
labels:
  - bin
  - hooks
  - safe-worktree-clean
  - worktree
dependencies: []
blocked_on: []
priority: high
type: enhancement
ordinal: 419000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
External platform request (12-13, high priority, owner ruling in that session): cut the repeated "can I delete this worktree" asks. Measured by the requester over the swept repos: about 24 agent trees under `.claude/worktrees/`, about 25 under a hand-typed sibling directory (`../<repo>-wt/`, from `git worktree add ../<repo>-wt/X`), and about 20 elsewhere. The sweep only recognises `.claude/worktrees/`, so most of these are held for `branch-name` or `detached-outside` purely because of their location.

Owner ruling: the sweep should also clean agent trees outside `.claude/worktrees/`, keeping every existing check (dirty, live-cwd, unmerged without a merged PR, keep list, backup first). New trees should be steered into `.claude/worktrees/`. Platform-specific paths stay in the platform's own settings; seyag only gets generic knobs.

Addendum (12-13 15:16, same external request): the root shapes in use include `~/.cache/{repo}-wt`, a per-agent scratch folder under the agy CLI's brain directory (`~/.gemini/antigravity-cli/brain/*/scratch`), a fixed shared folder (`~/Projects/<name>-scratch`), and the Claude scratchpad (`/tmp/claude-1000/s/*/scratchpad`). Two consequences: `{repo}` must expand inside absolute entries as well as relative ones; and a root can hold trees from several repos, so a tree counts only for the repo whose `git worktree list` lists it (the per-repo judging already does this; the probe must pin it with a shared-root fixture holding two repos).

Four items:

1. **`SYG_WORKTREE_ROOTS`** in `safe-worktree-clean`: colon-separated extra agent roots. An entry is absolute, `~/`-relative, or relative to the main checkout. `{repo}` expands to the main checkout's basename. `*` matches within one path segment. Examples: `.worktrees`, `../{repo}-wt`, `/tmp/claude-1000/s/*/scratchpad`. Compare after realpath on both sides, keeping the strict `root/?*` boundary (a root `x-wt` must not match `x-wt-2`). Warn and ignore an entry that is empty, `/`, `$HOME`, or equal to or an ancestor of the main checkout. Unset: output byte-identical to today.
2. **One predicate, `in_agent_root`**, for every site that hardcodes `"$WT_ROOT"/?*`: default tree selection, `detached-outside`, `approvable`, the `--only` error text, and the header docs. Grep the plugin for the other `.claude/worktrees` assumptions (worktree-transfer, live-checkout-guard, worktree-branch-guard) and record why each one stays.
3. **worktree-branch-guard**: (a) judge branch names for adds under the configured roots too; (b) opt-in `SYG_WORKTREE_STEER=1` denies `git worktree add` whose target is outside `<main>/.claude/worktrees/`. The Fix line prints the whole corrected command: `git -C <main> worktree add -b <branch matching SYG_WORKTREE_BRANCH_RE> <main>/.claude/worktrees/<slug> <base>`. Exempt throwaway fixture repos (a main checkout under the system temp dir).
4. **Probes**: one removal and one hold per root shape (relative, `{repo}` sibling, absolute glob); a tree outside every root with the knob set stays `detached-outside` and not approvable; the prefix boundary; a prunable tree under a volatile `/tmp` root; knob unset gives identical output on an existing fixture; steer guard deny, allow, off switch. Register both knobs in `knobs.tsv` and `docs/config.md`.

Ownership split (lane rule, repo CLAUDE.md): `bin/safe-worktree-clean` and its probes are Lane B (`bin/**`); `hooks/worktree-branch-guard.sh` and the knobs-registry rows are Lane A (`hooks/**`, shared `knobs.tsv`). Lane B's bin change lands first; Lane A's guard follows and consumes the same root definition.

Sequencing: after the release batch in flight; the cloud gate is currently down, so no push before a green cloud run on the exact tree.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 SYG_WORKTREE_ROOTS parsed as specified (absolute, `~/`, relative, `{repo}`, `*`), warn-and-ignore on unsafe entries, unset output byte-identical
- [x] #2 A single `in_agent_root` predicate replaces every hardcoded `.claude/worktrees` site in safe-worktree-clean; the remaining hits in the plugin are listed with a reason each
- [x] #3 worktree-branch-guard judges branch names under configured roots; SYG_WORKTREE_STEER=1 denies adds outside `<main>/.claude/worktrees/` with the full corrected command in the Fix line; fixture repos under the temp dir are exempt
- [x] #4 Probes cover each root shape (including `{repo}` inside an absolute entry and a shared root holding trees from two repos, each counted only for the repo that lists it), the detached-outside hold, the prefix boundary, a prunable volatile-root tree, the unset-identity check, and steer deny/allow/off
- [x] #5 Both knobs registered in knobs.tsv and docs/config.md; probe-suite gate green on a recorded cloud run of the exact tree
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- **Lane B half shipped (2026-12-13, PR #720, merge `bf100884`, cloud run `b419-3087cb5851-20261213T212626Z` 168/168):**
  - Implemented `SYG_WORKTREE_ROOTS` parsing (`root_pat_to_re`, `init_extra_roots`) and single `in_agent_root` predicate in `plugins/seyag/bin/safe-worktree-clean`, replacing every hardcoded `"$WT_ROOT"/?*` check and fixing multi-repo sweep text paths for external roots.
  - Registered `SYG_WORKTREE_ROOTS` in `plugins/seyag/config/knobs.tsv` (`flags = path`, user-only) and regenerated `docs/config.md`.
  - Added `tests/safe-worktree-clean-roots.probe.sh` (`R1`–`R10`) covering all AC #4 root/boundary/prunable/shared-multi-repo/unset-identity/config-scope cases.
  - Recorded `.claude/worktrees` inventory across `plugins/seyag/` (AC #2): `bin/worktree-transfer` (no hardcoded `.claude/worktrees`), `hooks/worktree-branch-guard.sh` + `hooks/lib/worktree_{add,branch}.py` (Lane A half below), `hooks/live-checkout-guard.sh` (Fix steers to canonical dir), `hooks/dispatch-posture-gate.sh` (scoped to dispatched worker trees), `hooks/{cache-rm-redirect.sh,recursive-rm-guard.sh}` + `hooks/lib/delete_commands.py` (advisory redirect), `bin/driver-retire` (in-clone retirement), `bin/driver-busy-hours` + `bin/session-log` + `lib/agy_discovery.py` (cwd-to-repo normalization), `skills/{delegation,rename-recovery}/*` (canonical layout docs).
- **Back to To Do 2026-12-14 (fleet claim-stale):** lane B half shipped; the lane A half below is unstarted and waits for the next Seyag A build slot (Anthropic week past its 50% wind-down on 12-14). High: pick it up first after the 0.3.325 release.
- **Remaining for Lane A (done 2026-12-15, PR #769, merged as rebased commits 3f3e05e7 + 2044580a, tip 692385d1):** shipped by an agy 3p worker spec, full diff read by the driver. `safe-worktree-clean --print-roots` is the single root source; `worktree-branch-guard` judges adds under `SYG_WORKTREE_ROOTS` (only calls it when the knob is set) and `SYG_WORKTREE_STEER=1` denies adds outside `<main>/.claude/worktrees/` with the full corrected command; both knobs joined `_PROJECT_SECURE` / `_SYG_CFG_PROJECT_SECURE` / `SECURE_REFUSED_EXTRA`; `SYG_WORKTREE_STEER` registered (user-ceiling 258) with docs/config.md. Gate: cloud run `t419b-2044580ac6-20261215T224553Z` green on the exact tree (171/172 on the first commit; R10 pinned the old `(path knob)` refusal label, fixed in 2044580a). Automated review: no blockers; six lows carried in docs/local/next-pr-lows.md (invalid-RE drops an earlier steer deny; steer Fix overrides a valid -b; commit-ish/--detach semantics; unquoted Fix paths; --print-roots header; two probe gaps). Original plan text follows.
- **Remaining for Lane A:** `hooks/worktree-branch-guard.sh` + `SYG_WORKTREE_STEER=1` (AC #3, steer portion of AC #4, `SYG_WORKTREE_STEER` registration in AC #5), plus adding `SYG_WORKTREE_ROOTS` alongside `SYG_WORKTREE_STEER` in `_SYG_CFG_PROJECT_SECURE` / `_PROJECT_SECURE` / `SECURE_REFUSED_EXTRA` (PR #720 low #3 defense-in-depth).
<!-- SECTION:NOTES:END -->
