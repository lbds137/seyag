---
id: TASK-662
title: >-
  variable walk misses a name a loop body assigns after the body uses it
  (second-iteration reset)
status: Done
assignee:
  - Seyag B
created_date: '2027-01-01T01:24:00Z'
updated_date: '2027-01-01T23:21:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 662000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
In a loop whose body assigns a tracked name AFTER the body's judged stage uses it, the second iteration runs the rebound value, and neither the judgment walk nor the reset count sees it: V=log; for i in 1 2; do git $V --hard; V=reset; done runs git reset --hard on iteration two, while both readers take V=log at the body stage. judge_git never sees a reset - no ask, no deny - a silent pass of the same class the TASK-603 families close for straight-line texts.

Found during TASK-603's PR review as a walk-level gap outside that PR's diff (the PR's scan-side fix reads a rebound name as unknown in forked straight-line stages; a loop back-edge rebinds inside the body, after the judged stage). Measure the shape on main before fixing; expected today: silent pass.

Fix direction (to measure, not decided): when the walk enters a loop whose body assigns tracked names, bind those names unknown for the body's worlds - over-counting asks; alternatively model the back-edge with a second body world carrying the rebindings. Red-first probe rows per construct on the walk's own probe.

Related: TASK-603 (the silent-pass family this was found under), TASK-659 and TASK-660 (walk and guard shape cousins).

Follow-ons (each filed on its own card): TASK-669 (the walk judges for/select header words and the closing `done` as commands; the positional-less glue is a confirmed guard bypass), TASK-670 (a funcdef body's state leaks into the walk — this masks the def-spelling classifier gap until it is fixed), TASK-672 (no fork worlds at a braced and-or arm), TASK-673 (the shared walker merge with `shell_quotes._pipelines_context`; blocked on the `shell_quotes.py` ceiling), TASK-674 (the walk-side span fork — most two-view pins carry `TASK-674: flips when fixed`) — each follow-on is tracked independently on its own card.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Red-first rows on the walk's own probe: a loop body that assigns a tracked name after the body's judged stage turns the second iteration's rebinding into an ask (or a recorded ruled-out with evidence)
- [x] #2 The reset count agrees with the walk on the same shape (whichever semantics lands)
<!-- AC:END -->

<!-- SECTION:NOTES:BEGIN -->
Done 2027-01-01 (Seyag B): the loop-body rebind window ships in the judgment walk and the reset count — a body that assigns a tracked name after its judged stage re-judges the rebound value on the second iteration, and the reset reader agrees on the same shape. Fix round 7 (review round 8) completed the class: the third def spelling `function NAME ( ) { … }` now consumes its optional `( )` so a def body's assignment no longer closes the rebind window; case-pattern bodies spelling loop keywords (`done)`, `for)`) stay a known gap, captured on TASK-669. Final counts on the pushed tree: tests/shell-state.probe.sh 268 checks green; discard-guard suite 309 ALL PASS.
Canaries 2027-01-01 (Seyag B, driver-verified): purpose canary flips 44 rows, all t662; M-R7a (paren block) flips exactly row A; M-R7b (widest-done-tail) exactly row B; M-P 4 shell + 3 discard rows; M-Q 9 + 2 rows; M-I 2 env rows; `_CMD_POSITION_WORDS` membership flips zero rows (coverage note). New walk-side gap found in round 7, filed not fixed: in-loop def headers miss `_body_commands` recognition for all three spellings — captured on TASK-669 (a73d1983), masked by TASK-670 until its fix.
Review rounds 2027-01-01 (PR #1069): claude-review rounds 1-8 produced the findings rounds 1-7 fixed; the round-9 verdict is PASS with zero findings on both review endpoints.
Correction 2027-01-01 (PR #1069 round-11 review, PASS 769159ab, merged f8cadc03): (1) mechanism wording — the walk binds names the body uses before assigning unknown at loop entry so the dropped-word ask fires (it does not re-judge the rebound value on iteration two); (2) review history — round 9 (d29b2afb) passed with 3 low findings, round 10 (d631f2dc) with 5 low findings, and round 11 (769159ab) with 8 low findings (zero high/medium; the 4 code/probe lows are recorded in carried lows); (3) follow-up priority — TASK-669's positional-less bypass is first among the walk-side follow-ons.
<!-- SECTION:NOTES:END -->
