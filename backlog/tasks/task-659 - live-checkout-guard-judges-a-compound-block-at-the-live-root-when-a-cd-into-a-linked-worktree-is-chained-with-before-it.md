---
id: TASK-659
title: >-
  live-checkout-guard judges a compound block at the live root when a cd into a
  linked worktree is chained with || before it
status: Done
assignee:
  - seyag
created_date: '2026-12-31T22:31:00Z'
updated_date: '2027-01-01T05:51:53Z'
labels:
  - guard
dependencies: []
priority: medium
ordinal: 659000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A command whose first statement is `cd <repo>/.claude/worktrees/<wt> || exit 1`, followed by the delegation skill's step-0 base-check block (an if/then compound containing `git reset --hard "$REQ"`), is refused with `git reset in live checkout` (rc 2) when the session's cwd is the live plugin checkout. The same prefix followed by a bare `git reset --hard HEAD` instead of the compound is allowed (rc 0).

The walk carries the cd into a following simple command but loses it once the next statement is a compound block, so the reset is judged at the live root instead of the linked worktree. This blocks the delegation skill's sanctioned step-0 self-heal for any session driving from the live checkout, while the same command from a non-live cwd passes.

Runtime evidence (hook-JSON probes on the current main, matching across two independent sessions): compound step-0 payload gives rc 2 with `git reset in live checkout`; the bare-reset control on the identical prefix gives rc 0.

Fix direction: the walk carries a `||`-chained cd into the following compound block, so block bodies are judged at the walked directory the way a simple command after the cd is. Related: TASK-23 (Deferred, trigger: next live-checkout-guard touch) holds review leftovers for this guard.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Red-first probe rows in plugins/seyag/hooks/live-checkout-guard.probe.sh: a compound block after a ||-chained cd into a linked worktree is judged at the walked worktree (allowed), with the bare-command control row, from a live-root cwd
- [x] #2 The delegation skill step-0 base check passes when the session cwd is the live checkout: replaying the reported shape no longer blocks
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2027-01-01 (lane A, instrumented walk traces, repro under /tmp/lc659-repro): the card's Fix direction is contradicted by evidence - the walk carries the chained chdir fine (a bare reset in a plain if/then after the same prefix passes, rc 0; a then-branch-only block judges the reset at the walked worktree). True mechanism: the step-0 block's ELSE branch (empty-WT isolation check) runs an assignment whose substitution chdirs into $(git rev-parse --git-dir 2>/dev/null) before pwd -P; that chdir target is statically unresolvable, so resolve_cd marks the world unknown and its directory falls back to the payload cwd (the documented cwd-drift baseline, hook header); driven from the live checkout, the payload cwd IS the live root, so that world reaches git reset --hard $REQ and the judge blocks (rc 2). Bisect: then-branch-only -> wt only; else-branch-only -> wt + live. Consequence: AC1's abstract shape (simple compound after the chdir) already passes on main; the red-first rows must pin the true shape instead. Fix options: (A) judge/walk contract change - judge mutating git in unknown-cwd worlds somewhere other than the payload cwd; loosens the unknown-world fallback of a safety guard (security dimension, owner's call; blast radius covers every shell_state consumer incl. the TASK-603 family). (B) skill-side: rewrite the empty-WT branch without a chdir-in-substitution (naive gd=$(git rev-parse --git-dir) is NOT equivalent - from a main-checkout subdir --git-common-dir prints relative ../.git and the comparison would wrongly pass; a realpath-normalized variant preserves semantics). Decision pending owner.

Built in PR #1064 (lane B) — resolves the option (A)/(B) fork parked above with a third fix neither option framed: the walk's `$(...)` frame semantics. Mechanism correction: the description's claimed mechanism (the `||`-chained cd, compound-vs-simple carrying) is superseded — bisecting the walk showed a plain `cd` inside a dead else-branch command substitution triggers it too, matching the lane A trace, and the real leak is the `)` after-merge: the substitution's after-worlds (payload-cwd fallback from its unresolvable cd) survived the close and were judged onto every later command past `fi`. Fix: the walk's frame push marks `$(...)`-opener pieces `(subst` and the `)` pop restores those frames entry-only, so a child shell's after-worlds never merge back (plain `( )` keeps the entry+after merge, and `<(...)`/`>(...)` deliberately keep it too — conservative). Not option (A): the unknown-cwd fallback of every surviving world is untouched; what changes is only that a child shell's after-worlds stop surviving the close, which matches bash. The automated review's security pass found no way around the guard through `$()` — interior commands stay judged during the interior walk. The step-0 compound row and its bare-reset control are pinned in the probe (the true shape, as the lane A note asks); both deny and allow behavior verified. The option (A)/(B) decision is moot for this card.
<!-- SECTION:NOTES:END -->
