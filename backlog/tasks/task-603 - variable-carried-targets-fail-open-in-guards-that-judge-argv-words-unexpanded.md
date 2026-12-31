---
id: TASK-603
title: variable-carried targets fail open in guards that judge argv words unexpanded
status: In Progress
assignee:
  - Seyag B
created_date: '2026-12-26T01:57:00Z'
updated_date: '2026-12-31T17:06:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 603000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Class: several guards judge argv words as the walk hands them over (unexpanded). A literal one-item for-list (or a plain assignment) carrying the target through the variable leaves the judged word literally the variable reference, so the guard matcher misses and the command passes or lands on a weaker verdict, while the same command with the literal target blocks. Main's shared walk does not bind for-items: it sets a for/select loop variable to unknown at entry (lib/shell_state.py, read 2026-12-27), so re-run the recipes below against main before fixing. Observed (2026-12-25, driver-commissioned recipe runs on probe harness copies; each verdict compared to the same tree non-loop form): local-suite-guard --shard 1/1 denies unrolled, passes as for s in 1/1 (shard_full sees the raw word); pr-parity-gate -F body-file lints unrolled, skips with body-file-not-readable as a loop; backlog-priority-guard edit id denies unrolled, passes in a loop (the documented expansion fail-open); push-tree-guard git push origin HEAD denies in the tree-dependent context, passes as for X in HEAD (refspec judged unexpanded); live-checkout-guard checkout other denies in the live checkout, passes in a loop (branch arg judged unexpanded); discard-guard git restore f denies unrolled, lands on ask in a loop (weaker, still blocking). Not affected: private-term-guard (matches raw text, identical verdicts), publish-gate (unresolvable targets block either way, its documented surface), force-push-guard (expands the refspec from tracked state, so the loop form judges exactly like the pinned literal-assignment row, correct resolution behavior). Basis: pre-existing, not introduced by the tracked-literal-targets PR: these guards never expand the judged argv words from tracked state (code-reading basis, not a base-tree run). Fix direction: each guard expands or fail-closes on the words its verdict depends on, mirroring how the directory-resolving guards already expand what they resolve; keep the fail-closed surface. Filed from the coordinating session, 2026-12-25.

Stays open: PR 1 (the shared walk binding a one-item `for` list, and local-suite-guard expanding its judged words with a fail-closed rule), PR 2 (pr-parity-gate expanding its --body-file/--base/--head values and failing closed), PR 3 (backlog-priority-guard resolving its judged single-word whole-word expansions from the walk state, an IFS-bearing or unresolvable one leaving the command unjudged), PR 4 (push-tree-guard expanding its judged git words from the walk state, an unresolvable or IFS-bearing one dropping the word so the push judges refless/dependent, and a var-carried `--dry-run` commit no longer recording) and PR 5 (live-checkout-guard expanding its judged subcommand words from the walk state, an unresolvable or IFS-bearing one denying the command) have landed; one guard family stays unfixed until its own PR lands — discard-guard (with the TASK-403 note on var-carried subcommands) — because each expands or fail-closes on different words under its own verdict, so each needs its own red-first rows and review. On backlog-priority-guard, multi-item `for` lists, `${args[@]}`/`"$@"` shapes and quoted or multi-word (IFS-bearing) expansions remain unjudged by design (pinned probe rows). On push-tree-guard, #1048's review left four pins to fold at the next push-tree-area PR: the dropped-remote shift (undocumented, unpinned), a command-substitution refspec drop (unpinned, unlisted in docs), no push-side IFS-drop row, and no v3/v4 ack re-run rows.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each named guard's for-loop form of its deny shape lands the same verdict as the unrolled form
- [ ] #2 Unresolvable variables keep the documented fail-closed surface (no new false allows)
- [ ] #3 Probe rows pin each guard's loop form, red-first against the pre-fix tree
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
From TASK-403 (merged here 2026-12-27): discard-guard judges a variable-carried flag or subcommand as written, so it passes (not merely weaker). Whoever expands the judged argv there must expand _scan_reset_hard the same way in the same diff, or the step-0 allowance starts excusing a second reset. Rows: block + git $V asks (red first); block + git log $REF stays silent (TASK-395).
<!-- SECTION:NOTES:END -->
