---
id: TASK-669
title: >-
  walk judges a for/select header's words and the closing done as commands
status: Done
assignee:
  - seyag-b
created_date: '2027-01-01T13:45:00Z'
updated_date: '2027-01-02T10:45:04Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 669000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
shell_state.walk judges a for/select loop's header words as a command named `for` (or `select`) with the loop variable, `in` and the raw list items as arguments, and judges the closing `done` as a bare command: `for i in $V; do echo $i; done` records `('for', 'i', 'in', '$V')` and `('done',)` as judged commands (runtime capture 2027-01-01, during TASK-662's round-1 driver verification). bash runs neither: the header is consumed by the loop itself and `done` is syntax. Whatever a judge surface does with an unknown `for`/`done` command, the records are noise at best and false judgments at worst — for the in-list header shape. The positional-less shape below is worse than noise: a confirmed guard bypass.

Runtime capture (2027-01-01, TASK-662 review round 6 driver verification): the positional-less header glues onto the body's first command. `set -- a; for i do git reset --hard; done` records one judged argv headed by `for` — `('for', 'i', 'do', 'git', 'reset', '--hard')` — and the discard judge matches on the argv head, so it never sees `git reset --hard`: the hook passes SILENTLY while bash runs the reset. Same for `set -- a; for i do rm -rf x; done` (silent; `rm -rf` inside the glued argv). The in-list control (`set -- a; for i in a; do git reset --hard; done`) asks as expected. A scan-side entry would not fix this: `_loop_body_tokens` returns `None` for the positional-less form (no entry, no rebind — separately verified), but the judged argv stays glued either way, so the fix is walk-side and/or judge-side. Two candidate homes, to measure: un-glue the positional-less header in the walk's record emission (the header binder already special-cases the bare-`do` adjacency when scanning items, so the form is recognized there), or teach the judge to look past leading loop keywords in a judged argv. The scan side needs the same recognition so the loop entry lands (`_loop_body_tokens` do-opens-body) — TASK-662's round-4 `_body_after_header` do-cut is kept for exactly that and is currently unreachable.

Found while verifying TASK-662's review round: `_loop_body_tokens` hands the header words to the walk's consumers and the walk's piece loop judges them; TASK-662's fix slices the header for the rebind scan only (`loop_rebinds._body_after_header`), not for the walk. Fix shape (to measure): stop emitting the header words and the matching `done` as judged commands, and un-glue (or judge past) the positional-less form's glued body command. Careful: probe rows and consumers may pin today's records — grep for `('for'`-shaped and `('done',)` judged-record wants in tests before changing anything, and re-pin those rows in the same diff. The glued silent pass is currently UNPINNED in `plugins/seyag/hooks/discard-guard.probe.sh` (no row covers it) — add ask rows when the fix lands.

Related: TASK-662 (found during its review), TASK-670 (the other walk-side defect found in the same verification).

Runtime capture (2027-01-01, TASK-662 review round 8 driver verification): a case arm whose PATTERN spells a loop keyword mis-tracks under the command-position rule. `V=log; for i in 1 2; do case $x in a) :;; done) :;; esac; git $V --hard; V=reset; done` — the second arm's `done` sits at head after the `;;` and ends the OUTER body scan there: the use judges the stale entry value (`log`) and the scan finds no rebinds (`[]`) — a silent pass (bash runs `reset` on iteration two). The `for)` spelling is worse: the pattern pushes depth and turns on header mode, the body never closes, `_loop_body_tokens` returns `None`, and no entry scan runs at all (use judges stale, no scan records). Control (`b)` pattern) judges None via the entry bind and asks. Contrived spellings, pre-existing at base (reviewer-verified in round 8; driver observed at head only). Disposition: a known-gap sentence lands in the tokenizer docstring via TASK-662's round-7 fix; the structural home for case-arm-aware position tracking is this card's walker work (or TASK-673's merge) — add rows only when the fix lands.

Runtime capture (2027-01-01, TASK-662 fix round 7 driver verification): a function definition INSIDE a loop body misses `_body_commands`' def-header recognition for all three spellings — the header words emit as a command argv (`function f`; runtime-observed records `(P['function f'],True,False,False)` / `(P['f'],True,False,False)` at the post-fix tree, round-8 harness shapes s-A/s-B), the def body's assignment is judged as a plain command write, and the scan's rebinds come out `[]`. Judged `status` throughout (masked walk-side by TASK-670), so it stays latent. The round-8 ledger's in-loop matrix (s-A/s-B `[]`, s-C `['V']`) was this gap, not the third-spelling defect fix round 7 repaired — that one is flat-level only (`function NAME ( )` at a true command position; its row pins the flat property). Mechanism (code-reading, not verified in isolation): the header follows the body's leading `do`, and the words fall through to the word-glue path instead of either recognition branch. Not fixed in round 7 (position-axis, beyond finding 1's class); the fix belongs with this card's walker work or a future round.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
needs Opus read before release
Driver model: `gemini-pro-orchestrator-neon` (plan: Gemini Neon High, exec: Gemini Helium High); worker model: `gemini-4-neon-high` (`agy-worker`). Review rounds: 0 (in progress).
PR #1087 (`worktree-agent-b669`, code commit `6a76d33f`).
Review rounds: 1 (PASS on `6a76d33f`; 6 lows filed in `docs/local/next-pr-lows.md`).
Cloud test: `b669-6a76d33f98-20270102T101357Z` (green, tree `337d6d9f5b`).
Review round 2 (BLOCK on `4dc7defe`: case subject spelled `in` fail-open) fixed in round 3 alongside review lows #2, #3, #4, #6, #8; remaining lows (#5, #7) filed in `docs/local/next-pr-lows.md`.
<!-- SECTION:NOTES:END -->
