---
id: TASK-591
title: >-
  guard walkers: ctx.judged dedup keys on argv alone - a cap-depth span's gh is
  skipped when an identical argv was judged earlier
status: Done
assignee: []
created_date: '2026-12-25T05:21:00Z'
updated_date: '2026-12-25T13:09:00Z'
labels:
  - hooks
dependencies: []
priority: high
ordinal: 591000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From GitHub issue #69 (outside reporter, 7c step-2 review of PR #68; the issue closes with a pointer here once this card exists). Both submission guards dedupe judgments with the same argv-only key, so a leftover-replayed occurrence of an identical gh argv is skipped as already judged even though it runs in a different directory: upstream-submission-guard in plugins/seyag/hooks/lib/checks/upstream-submission-guard.py:472-478, publish-gate inline in plugins/seyag/hooks/publish-gate.sh:861-866 (its python lives in the hook heredoc; no lib/checks module - checked 2026-12-25). The dedup fires before judge(), so the replay judges against every visited state but never sees the skipped occurrence.

Runtime-confirmed shape from the issue: gh pr create --fill; then a triple-nested bash -c containing the same gh pr create --fill after cd ../other-repo - the nested occurrence is not judged. Code reading confirms the same suppression can hit below-cap leftover spans (inner-quote shapes); runtime-confirmed only for the at-cap shape.

Class sweep (TASK-591 unit, 2026-12-25): the same argv-only lookup `any(k[0] == tuple(argv) for k in ctx.judged)` against already-rich stored keys sits in five more leftover-replay walkers - lib/force_push.py:436, lib/discard.py:928, lib/live_checkout.py:1073, lib/worktree_branch.py:322, lib/push_tree.py:190 (git log -S shows key and lookup landed together in the TASK-380-cohort commits; no later narrowing decision). `state.unknown` stays a stored key component: replay states always have unknown=False, so the judgment-exact lookup only adds judgments, never skips one - at six of the seven sites. push_tree is the exception: its judge() records persistent state from replay events, so a fresh replay world can overwrite the stored commit tree with a phantom world's HEAD (review round 1, medium); the fail-closed stopgap this PR shipped for it was itself fail-open for span-only events (review round 2, high - an at-cap push after a cross-tree commit passes, an at-cap-only commit loses its record), so the PR reverted push_tree entirely and its fix ships via TASK-593's deferral-state tag. The other three leftover_mode walkers (lib/checks/pr-parity-gate.py, lib/checks/backlog-priority-guard.py, lib/checks/local-suite-guard.py) carry no ctx.judged dedup and are out of scope.

Fix shape (from the issue, for the unit that takes this): key the dedup on (argv, directory) instead of argv alone, or judge leftover-replayed occurrences unconditionally (the replay exists because the position is uncertain). Either changes guard behavior: probe-pinned unit, old-red cases first at BOTH sites, dual replay against session logs after. Fail-open direction: a skipped judgment is an ungated gh command, which for publish-gate means an ungated publish.

Acceptance sketch:

- [x] #1 Red-first rows at both sites: the issue's runtime shape (identical gh argv judged at a real position, then a cap-depth leftover span repeating it after a cd) fails before the fix and fires/passes correctly after, pinned in both probes (#970: both rows red before the fix and fire/pass after, in the PR body's red-first table; each site also pins the same-directory dedup non-regression)
- [x] #2 The chosen dedup key change is pinned by probe rows for the same-argv-same-directory case (dedup still applies) and the same-argv-different-directory case (judged again) (#970: same-dir pins green, different-directory rows judged again; publish-gate's row also asserts the message text)
- [x] #3 Dual replay against session logs shows no new firings on ordinary traffic (the number goes in the PR body) (#970: dual replay over session logs showed no new firings — numbers in the PR body's replay table)
- [x] #4 Four lib sites fixed with the same one-line judgment-exact lookup (force-push, discard, live-checkout, worktree-branch), red-first rows where a discriminating shape exists (all four got one: upstream-allowed/denying second repo for force-push, clean/dirty worktree for discard, non-repo/live checkout for live-checkout, branch-exists/missing for worktree-branch; each also pins the same-dir dedup non-regression). push-tree was dropped from this unit in review round 2 (its stopgap was fail-open for span-only events; reverted to main's exact bytes) and moves to TASK-593 (#970: all four lookups landed with their discriminating reds; the revert is verified byte-identical to main in the PR body)
- [x] #5 Replay across all seven hooks (both card sites plus the five lib guards) before/after, with numbers in the PR body (#970: the PR body's dual-replay table carries the numbers — the push-tree row is annotated pre-revert, and the final tree's push_tree is byte-identical to main, so no post-revert run is meaningful)
<!-- SECTION:DESCRIPTION:END -->
