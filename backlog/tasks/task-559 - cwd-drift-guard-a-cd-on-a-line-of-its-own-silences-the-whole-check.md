---
id: TASK-559
title: >-
  cwd-drift-guard: a cd on a line of its own silences the whole check
status: To Do
assignee: []
created_date: '2026-12-23T12:34:16Z'
labels:
  - guard
dependencies: []
priority: medium
type: bug
ordinal: 559000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The `check` function in `plugins/seyag/hooks/lib/checks/cwd-drift-guard.py` reads the `cd` target from the whole command, line by line, and joins the lines again. With more than one line the target holds the other lines too, blanks included, and the "cannot read this target" branch allows the command. Seen at 0.9.0 in a subfolder of a repo with `docs/x.md`:

- `git add docs/x.md` and `cd . && git add docs/x.md` block (control)
- `cd .` on one line and `git add docs/x.md` on the next passes
- `git add docs/x.md` with a `cd /tmp` on the line after it passes, although the `cd` runs later
- `cd SUB && git add docs/x.md` with an `echo a` on the line after it passes

Of 111,421 different logged git commands with paired quotes, 15,225 have a `cd` at the start of a line in a command of several lines; in 14,243 of them it is the first line. All of those skip the check today, so replay the fix before it ships: it will judge many commands for the first time.

live-checkout-guard walks the command in order and follows each `cd`; reuse that reading instead of a second one if it fits.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each of the three passing shapes above blocks, pinned by a row that is red before the fix
- [ ] #2 A `cd` on its own line to a folder where the path is right still passes, pinned by a row
- [ ] #3 A target the guard cannot read (a variable, a substitution) still allows
- [ ] #4 A replay of logged multi-line commands with a `cd` line counts the new blocks, with a sample of them read
<!-- AC:END -->
