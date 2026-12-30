---
id: TASK-589
title: >-
  blocking-question-channel-check: an answered ask still credits a later closing
  question
status: Done
assignee: []
created_date: '2026-12-25T02:16:02Z'
updated_date: '2026-12-25T06:56:00Z'
labels:
  - hooks
  - stop-hook
dependencies: []
priority: high
ordinal: 589000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found the night of 12-24, reported by the the coordinator coordinator session (owner-found; her ruling: a hook should have caught it). A session's turn ended with "Next unit: TASK-N. Want me to start it now?" and nobody was told for 20 minutes. A replay of that transcript, cut at the turn end, through the hook on main: exit 0, no output. The transcript shows one `AskUserQuestion` and one `PushNotification` earlier in the same stretch of work. Code reading: `used_formal_channel` credits formal-channel use across the whole turn since the last genuine user message, so an ask that was answered long before still clears a question written after it.

Sibling: PR #968's review round 1 fixes the refused-ask variant of the same stale-credit class (a denied `AskUserQuestion` no longer credits in-window). This task is the answered-ask variant, out-of-window too.

Work (from the report):

- An `AskUserQuestion` that already has its answer gives no credit to a question written after that answer. A `PushNotification` counts only if it was sent after the last answered ask and after the last work step before the closing text, or if its text carries the same question.
- Keep the lenient path for a missing turn boundary, but do not let it apply when the last records clearly show an answered ask followed by more work.
- A closing "Want me to start it now?" about the session's own next queued unit should get different advice: don't ask, start it. The Momentum rule (rules/core.md) already says so.
- Check that both cases fire on lanes matched by `SYG_BQ_NO_RC_LANES` too, where the advice is to message the coordinating session.
- Red-first probe rows: answered ask, then work, then a closing question → fires. Ask with no work after its answer and a plain statement → silent. Push of the same question right before the close → silent.
- Replay over a sample of past transcripts and report how many more turns the new firing would flag, so it does not become noise (the number goes in the PR body).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 An answered `AskUserQuestion` no longer credits a closing question written after its answer, and a `PushNotification` credits only under the timing/same-question rule (#969, 7a458f80: staleness rule + push timing/same-question with the ≥12-char floor; errored/denied asks never credit both windows — the spec's generalization, called out in the PR body)
- [x] #2 The no-boundary lenient path survives, minus the answered-ask-then-work shape (#969: boundary-less scan still lenient; the staleness rule applies on the scanned window; round-2 low 1 carries the stale "lenient" comment)
- [x] #3 A next-queued-unit closing question gets start-it advice instead of re-ask advice, including the `SYG_BQ_NO_RC_LANES` variant (#969: start-it block both lanes, NO_RC rows fire with SendMessage advice; round-2 low 2 carries the NO_RC-precedence pin)
- [x] #4 The three red-first probe rows land (answered+work fires; answered+idle statement silent; same-question push silent) plus a NO_RC lane row for each new firing (#969: 21 new rows total, reds quoted before the fix; probes 129 rows ALL PASS)
- [x] #5 The transcript replay noise number is in the PR body (#969: old 430/9905/805f vs new 475/9946/811f over `tests/replay-stop-hook.sh --since 7`, ≤45 new trips ≤0.45% with the corpus-drift caveat, 0 live blocks both)
<!-- AC:END -->
