---
id: TASK-565
title: 'guards miss every $(…) in an unquoted heredoc body'
status: Done
assignee: []
created_date: '2026-12-23T16:44:34Z'
updated_date: '2026-12-23T19:01:43Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 565000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
In a heredoc with an unquoted marker, quotes in the body are plain text and bash runs every `$(…)` in it. The shared reader (`hooks/lib/shell_quotes.py`) treats `'…'` in the body as a single-quoted region, so the substitution inside counts as text. Found by random shapes against real bash during TASK-556; the behaviour is the same before and after that change.

Correction (at closing): quotes made no difference. Plain and double-quoted spans were missed too, by all ten guards tried, live-checkout included (with its checkout list set, its plain control blocks).

1. `cat <<E`, body line `'$(rm -rf X)'`, `E`: bash runs it. All nine guards that were tried exit 0, each with its own command in the substitution: env-print, broad-walk, recursive-rm, force-push, cache-rm-redirect, pr-merge-review-check, live-checkout, lossy-pipe, local-suite. The live-checkout row proves nothing, because its plain control did not block either.
2. A smaller one: an unclosed `$(` inside a quoted string hides a later substitution when the reader has fallen back to extract-everything, e.g. `echo 'a $('; echo "$(rm -rf X)" # it` (without the trailing comment it blocks).

A quoted marker (`<<'E'`) must stay unjudged: there the body is data.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Probe rows for shape 1, with `$(…)` and backticks, in recursive-rm-guard and pr-merge-review-check fail before the change and block after it
- [x] #2 The same body under a quoted marker still passes
- [x] #3 Shape 2 blocks, or is ruled out with its reason in the reader's docstring
- [x] #4 Old against new reader on logged commands: every new block is explained
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #916 (8811948b). `heredoc_body_spans` in `hooks/lib/shell_quotes.py` returns the inside of each `$(…)` and backtick span bash runs in an unquoted-delimiter body; the command splitter, `substitution_spans_matching`, `shell_state.walk` and lossy-pipe-guard read it. This reverses a gap the reader's docstring had accepted as needing deliberate construction: up to 144 distinct logged commands have a substitution in such a body.

- #1, #2: rows in recursive-rm-guard, pr-merge-review-check and lossy-pipe-guard failed before the change and pass after it; quoted markers (`'E'`, `\E`, `E"F"`) still pass.
- #3: shape 2 is ruled out in the `substitution_spans` docstring: ending an unclosed `$(` at the closing quote would cut a real span short where the quote is an apostrophe in a kept body.
- #4: old against new reader on 19,913 distinct logged commands with a heredoc: 94 read differently, none lost a command, and 12 guards gave no new block on those 94.

Not covered: a few malformed shapes with stray or glued backticks inside the body, and `long_job_chain.py`, which has its own reader. The review lows are carried for the next same-area PR.
<!-- SECTION:FINAL_SUMMARY:END -->
