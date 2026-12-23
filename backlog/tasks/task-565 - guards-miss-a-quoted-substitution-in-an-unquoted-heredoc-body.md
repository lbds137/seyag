---
id: TASK-565
title: 'guards miss a quoted $(…) in an unquoted heredoc body'
status: To Do
assignee: []
created_date: '2026-12-23T16:44:34Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 565000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
In a heredoc with an unquoted marker, quotes in the body are plain text and bash runs every `$(…)` in it. The shared reader (`hooks/lib/shell_quotes.py`) treats `'…'` in the body as a single-quoted region, so the substitution inside counts as text. Found by random shapes against real bash during TASK-556; the behaviour is the same before and after that change.

1. `cat <<E`, body line `'$(rm -rf X)'`, `E`: bash runs it. All nine guards that were tried exit 0, each with its own command in the substitution: env-print, broad-walk, recursive-rm, force-push, cache-rm-redirect, pr-merge-review-check, live-checkout, lossy-pipe, local-suite. The live-checkout row proves nothing, because its plain control did not block either.
2. A smaller one: an unclosed `$(` inside a quoted string hides a later substitution when the reader has fallen back to extract-everything, e.g. `echo 'a $('; echo "$(rm -rf X)" # it` (without the trailing comment it blocks).

A quoted marker (`<<'E'`) must stay unjudged: there the body is data.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Probe rows for shape 1, with `$(…)` and backticks, in recursive-rm-guard and pr-merge-review-check fail before the change and block after it
- [ ] #2 The same body under a quoted marker still passes
- [ ] #3 Shape 2 blocks, or is ruled out with its reason in the reader's docstring
- [ ] #4 Old against new reader on logged commands: every new block is explained
<!-- AC:END -->
