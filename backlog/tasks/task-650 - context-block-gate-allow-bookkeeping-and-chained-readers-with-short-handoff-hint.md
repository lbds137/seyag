---
id: TASK-650
title: >-
  context-block-gate: allow task-list tools and chained readers, add
  configurable short-handoff size hint
status: Done
assignee: []
created_date: '2026-12-29T16:07:51Z'
updated_date: '2026-12-29T16:10:50Z'
labels:
  - hooks
dependencies: []
priority: high
ordinal: 650000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
When `context-block-gate` arms before a handoff write, it should not block lightweight bookkeeping calls or force avoidable size-guard refusals on the handoff itself:

1. Allow the task-list tools (`TaskCreate`, `TaskUpdate`, `TaskList`, `TaskGet`) while armed or stopped, like `TaskStop`, without counting as the handoff.
2. Allow Bash commands composed solely of allowed readers joined by `;` or `&&` (no redirects, pipes, substitutions, backgrounding `&`, `;;`, or ANSI-C/locale quoting).
3. Lead the armed text in both `context-block-gate.sh` and `context-size-reminder.sh` with a short-handoff instruction and an optional configurable size hint (`SYG_CONTEXT_BLOCK_SIZE_HINT`) so the first handoff write fits.

Also folds carried low `#840 (3)` by updating the `SYG_CONTEXT_BLOCK_STOP` knob description within its 220-character cap.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 `TaskCreate`, `TaskUpdate`, `TaskList`, and `TaskGet` pass while armed or stopped (and on self-arm) without creating or modifying the done marker
- [x] #2 Bash commands made only of allowed readers joined by `;` or `&&` pass when parsed safely (no redirects, pipes, substitutions, single `&`, `;;`, `$'...'`/`$"..."`, unclosed quotes, trailing backslash, or empty segments), while non-readers and unsafe forms remain blocked
- [x] #3 Armed text states up front that the handoff should be short, with optional single-line `SYG_CONTEXT_BLOCK_SIZE_HINT` reflected in both `context-block-gate.sh` and `context-size-reminder.sh`, registered in `knobs.tsv` and documented in `docs/config.md` and `docs/hooks.md`
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Shared helpers in `plugins/seyag/hooks/lib/context-block.sh`: added `block_size_hint` (single-line check rejecting `\n`/`\r`, trims `[[:blank:]]`) and `block_short_sentence`.
- `plugins/seyag/hooks/context-block-gate.sh`:
  - Allowed `TaskCreate`, `TaskUpdate`, `TaskList`, `TaskGet` beside `TaskStop` (armed, stopped, and self-arm; never writes/alters the done marker).
  - Added pure-bash `split_reader_chain` (8192-char cap; rejects unclosed quotes, trailing backslash, `$'...'`/`$"..."`, single `&`, `;;`, `;&`, `&&&`, `&&;`, and empty segments) and extracted `allow_single_reader` (strips `'`, `"`, and `\` using literal char variables before checking `rg --pre*`, `find` acting flags, `git diff/log/show/status/stash list --output*`).
  - Updated armed `block()` text to lead with `block_short_sentence` and size-refusal fallback before `Handoff file paths: ...`.
- `plugins/seyag/hooks/context-size-reminder.sh`: inserted `$(block_short_sentence).` in `block_emit()`.
- `plugins/seyag/config/knobs.tsv`: raised `user-ceiling` `306 -> 307`, added `SYG_CONTEXT_BLOCK_SIZE_HINT` (`scope=user`, `group=session`), and folded carried low `#840 (3)` into `SYG_CONTEXT_BLOCK_STOP` (218 chars <= 220). Regenerated `docs/config.md`; updated `docs/hooks.md`.
- Note: caught a bash bracket-expression bug during verification (`"${W//[$qchars]/}"` failed to strip `\`/`'`/`"`); replaced with sequential `"${W//"$sq"/}"` / `"$dq"` / `"$bs"` expansions and verified directly.
- Machine note: local execution of `plugins/seyag/hooks/context-block-gate.probe.sh` was denied by `agy-command-guard` (`TASK-1144` false positive on `'$TMPDIR_PROBE/err'`); full probe verification runs via `cloud-test` and CI.
- Round-1 review fixes (PR #1019, `claude[bot]`): added `TaskCreate`, `TaskUpdate`, `TaskList`, `TaskGet` to `NEUTRAL_TOOLS` in `blocking-question-channel-check.sh` (with comment + probe rows); documented unmodelled brace/parameter expansions and Python splitter siblings in `context-block-gate.sh`; set `local LC_ALL=C` inside `split_reader_chain` for O(n) byte indexing; updated stale Case 4 probe comment; added probe rows for `$"..."`, `&&;`, `git branch -D x; date`, `git stash drop && date`, >8192-char chain, and CR hint in `tests/context-block.probe.sh`; added `host` flag on `SYG_CONTEXT_BLOCK_SIZE_HINT` and tidied `SYG_CONTEXT_BLOCK_STOP` description (214 chars <= 220).
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Allowed `TaskCreate`, `TaskUpdate`, `TaskList`, and `TaskGet` while `context-block-gate` is armed or stopped, added quote-aware `;`/`&&` chaining for allowed read-only Bash commands, and added up-front short-handoff wording with configurable single-line `SYG_CONTEXT_BLOCK_SIZE_HINT` across `context-block-gate.sh` and `context-size-reminder.sh`. Folded `#840 (3)` into `SYG_CONTEXT_BLOCK_STOP`.
<!-- SECTION:FINAL_SUMMARY:END -->
