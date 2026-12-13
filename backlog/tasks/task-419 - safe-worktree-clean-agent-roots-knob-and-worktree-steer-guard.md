---
id: TASK-419
title: 'safe-worktree-clean: configurable agent worktree roots (SYG_WORKTREE_ROOTS) and an opt-in steer guard for git worktree add'
status: To Do
assignee: []
created_date: '2026-12-13T15:20:00Z'
updated_date: '2026-12-13T15:20:00Z'
labels:
  - bin
  - hooks
  - safe-worktree-clean
  - worktree
dependencies: []
blocked_on:
  - "cloud-test outage (cloud gate down; the unit cannot push until a green cloud run on its exact tree)"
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
- [ ] #1 SYG_WORKTREE_ROOTS parsed as specified (absolute, `~/`, relative, `{repo}`, `*`), warn-and-ignore on unsafe entries, unset output byte-identical
- [ ] #2 A single `in_agent_root` predicate replaces every hardcoded `.claude/worktrees` site in safe-worktree-clean; the remaining hits in the plugin are listed with a reason each
- [ ] #3 worktree-branch-guard judges branch names under configured roots; SYG_WORKTREE_STEER=1 denies adds outside `<main>/.claude/worktrees/` with the full corrected command in the Fix line; fixture repos under the temp dir are exempt
- [ ] #4 Probes cover each root shape (including `{repo}` inside an absolute entry and a shared root holding trees from two repos, each counted only for the repo that lists it), the detached-outside hold, the prefix boundary, a prunable volatile-root tree, the unset-identity check, and steer deny/allow/off
- [ ] #5 Both knobs registered in knobs.tsv and docs/config.md; probe-suite gate green on a recorded cloud run of the exact tree
<!-- AC:END -->
