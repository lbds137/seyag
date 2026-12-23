---
id: TASK-559
title: >-
  cwd-drift-guard: a cd on a line of its own silences the whole check
status: Done
assignee: []
created_date: '2026-12-23T12:34:16Z'
updated_date: '2026-12-23T15:38:31Z'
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
- [x] #1 Each of the three passing shapes above blocks, pinned by a row that is red before the fix
- [x] #2 A `cd` on its own line to a folder where the path is right still passes, pinned by a row
- [x] #3 A target the guard cannot read (a variable, a substitution) still allows
- [x] #4 A replay of logged multi-line commands with a `cd` line counts the new blocks, with a sample of them read
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #906 (3c316a04). The guard takes one leading `cd`, only as the first command, from the start of the quote-stripped view it scans; blank and comment lines before it do not count. A later `cd` still stops the scan, after the git steps before it are judged. The ordered walk of live-checkout-guard did not fit: it removes quotes this guard needs to see, and sends an unreadable `cd` back to the payload folder, where this guard must allow.

Replay of 30 days (about 115,000 git commands, 16,650 of several lines with a `cd` line): two new blocks, both read. One was a real silent miss (`git ls-tree` with a root path from a package folder, exit 0 and an empty list), one a harmless read the one-line form also blocks. The count is a floor, since commands in folders that are gone pass. The review lows are carried for the next change to this guard.
<!-- SECTION:FINAL_SUMMARY:END -->
