---
id: TASK-593
title: >-
  push-tree leftover replay records replay-sourced commits as real; needs the
  deferral-state tag from shell_state (and its argv-dedup can drop a real
  recurrence)
status: Done
assignee: []
created_date: '2026-12-25T04:30:00Z'
updated_date: '2026-12-25T19:18:23Z'
labels:
  - hooks
dependencies: []
priority: high
ordinal: 593000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From review round 1 on PR #970 (claude-review medium finding, adversarially checked by the strong-lane advisor, who provided counter-shapes). push_tree's judge() treats every commit event as real: `sim` is set by the LAST commit event's tree (lib/push_tree.py:292-296), and leftover-replay events arrive after real events. Leftover spans replay against every visited state in lexical sort order, and since every argv change starts a new group, a replay walk in a world the command never runs in can become the last commit event — the persistent state record is rewritten to a phantom world's HEAD (fail-open + record corruption), or, sort-order depending, a false block with a stale record.

The reviewer's shape: a real `git commit -m x` in wt-a, then a cap-depth span repeating the identical argv with no cd; replayed from a lexically later state (wt-b), the fresh event sets sim=wt-b, and a later `git push` in wt-b is excused while the record is rewritten to wt-b's HEAD. PR #970's judgment-exact dedup made this reachable; the pre-fix argv-only dedup had its own defect (member below).

Fix direction (advisor-recommended, order-independent, right on all seven checked shapes): tag each leftover span's replay walks with whether they start from the span's DEFERRAL state — the State in hand where the walk stopped descending. Deferral-state walks are real (set sim, may rewrite); other walks are hypothetical (may flag, never excuse, never rewrite). Requirements from the advisor's analysis:

- ctx.leftovers currently carries `(span, depth)` only — the deferral State must be recorded at defer time (a shared lib/shell_state.py walk change; all seven walkers' probes re-run after).
- Drop tagged (hypothetical) candidates BEFORE resolve(), not in judge(); a group emptied by the drop must be skipped, not reduced (reducing it yields `("commit", None)` → sim="" → every later push excused).
- Probe rows with the stored-record assertion, not only the decision: the reviewer's shape, its mirrored sort order, a different-argv variant, a legitimate-event shape (false-block check), a multi-command span (wrong-tree check), a phantom replay push, the round-2 span-only shapes (an at-cap push after a cross-tree commit must block; an at-cap-only commit must be recorded), and #970's reverted rows re-landed (the round-2 revert removed them).

Member defects:

- [x] Deferral-state tag (the fix above). (#971: rounds r0-r4; merged as `9324996c` shipping 0.12.6 — `ctx.deferral_states` recorded at defer time, both consumers replay only deferral-state walks, multi-anchor disagreement folds; round ledger with cites in the PR body)
- [x] Pre-existing (present before #970, found by the advisor): the argv-only dedup drops a real recurrence — same-argv commit in wt-a, a commit in wt-b, the same argv again inside a span; the dedup hit drops the real last commit and a push from wt-b is excused. (#971: replay-time dedup removed entirely; a real recurrence is re-judged, outcome-identical, and the member-defect rows pin it red-first)
- [x] Advisor falsification checks 6-7 if touched: self-relocating wrappers (env -C, make -C) that change directory at a walked depth should mark the state unknown; if the tag lands in the shared replay loop, run the other six walkers' probes — keep it push_tree-local if any depends on phantom-world detections. (#971: check 6 landed — `env -C`/`sudo -D` honored via shared `effective_state`; `make -C` verified NOT a runner in `unwrap_runners` (PR body hazard note) and moved to TASK-594; the tag landed in the shared walk and all seven walkers' probes ran green per round)

Riders from #970's merge review (round 3, all low, none blocking):

- [x] Flip the upstream-submission-guard r3 known-over-block row back to exit 0 once the deferral-state/span-identity design lands: `PR=$(gh pr create --fill); cd ../fork` pins exit 2 though the real call runs in OWN (documented in the probe as erring closed; the 3000-call replay found no real-traffic hits). (#971 round 0: row flipped)
- [x] CHANGELOG 0.12.5 wording, rides this unit's PR (it edits the file for its own bullet): drop "every" (only six of seven walkers are fixed), stop describing the lib walkers as "keyed on argv alone" (they stored rich keys and matched only the argv part), and drop the internal TASK-593 reference from the user-facing entry. (#971 round 0)
- [ ] Shared judgment-key helper next to `State.snapshot()` — four lib sites still hand-build `(argv, cwd, unknown, sorted env[, worktrees])`, and stored-key/lookup drift is the #970 bug class; rides the next PR touching those four files, not necessarily this one.

Done by PR #971 (review rounds r0-r5: r1 entry-only fallback, r2 containment-coincidence + multi-anchor grouping, r3 same class below-cap, r4 order-determinism regression in the r3 fix fixed by the ordered-list extend, r5 PASS; merged `9324996c`, shipping 0.12.6; the full round ledger with cites is in the PR body). The dual replay over session logs (`--since 7`, uncapped) finished after close; its result is below.

Replay result (2026-12-25, `tests/replay-hook.sh HOOK --since 7`, uncapped): push-tree-guard 0 of 156,579 commands blocked, passed. upstream-submission-guard 2 of 154,838 blocked, both false blocks on the owner's own repos ("an unverifiable -R/--repo/GH_REPO value"), so that half is not passed yet.

Deck rerun on the first fix head (`4efab724`, 7-day window): upstream-submission-guard 0 of 152,419 commands blocked, all 75 project folders exit 0 (totals differ from the 12-25 run because the window moved on; not checked). The box below stays open for the rerun on the review-round-1 head — round 1 changed all three guard files (the env fallback went off, so the criterion reruns there).

Decision for the upstream-submission-guard fix (option a, extended to every false-block shape found): every byte of the -R/--repo/GH_REPO value derives from literals in the same command or tracked state; anything else stays UNVERIFIABLE and blocks. No owner-prefix shortcut (`OWNER/$r` accepted on its literal owner alone): the variable could carry an extra slash and change what the slug means. Shapes covered:

1. a variable set to a plain literal earlier in the command: `export GH_REPO=OWNER/REPO; gh pr edit N -R $GH_REPO` (replay hit)
2. a literal for-list, every item checked: `for r in a b; do gh pr create --repo OWNER/$r; done` (replay hit; short form confirmed exit 2)
3. a variable inside a mixed slug: `r=a; gh pr create --repo OWNER/$r` (short form confirmed exit 2; the slug written out exits 0)

- [x] Red-first probe rows: both replay hits, the mixed slug, and one unresolvable variable that must stay blocked (round 1 adds the env-only row pinning the expansion's off env fallback)
- [ ] Replay criterion: rerun the upstream-submission-guard half on the fixed sha with 0 false blocks

How the decision was implemented (PR #976, after review round 3): "tracked state" means a name written exactly once in the whole command, by a literal assignment or literal for-list, with no eval, source, `.`, trap, function definition or nested shell in the command. An exported GH_REPO is also unverifiable beside those same-shell forms. Known gap, unchanged from main: a literal `export GH_REPO=` rewritten later in a loop body is judged by its first value.

Promote trigger: FIRED 2026-12-25 (coordinating session's ruling: the residual choice is an engineering call, decided as the fail-closed stopgap; review round 2 then found that stopgap fail-open for span-only events - an at-cap push after a cross-tree commit passes where main blocks, an at-cap-only commit loses its record - and #970 reverted push_tree entirely, back to main's exact bytes). This is the promoted next unit: push_tree meanwhile carries only the pre-existing argv-dedup defect below, and the deferral-state tag resolves every replay-recording shape including the round-2 ones.
<!-- SECTION:DESCRIPTION:END -->
