---
id: TASK-544
title: >-
  shell_quotes: heredoc note blocked when another command pipes to bash; su, sg,
  runuser, script -c and find -exec sh -c unseen
status: To Do
assignee: []
created_date: '2026-12-22T23:16:00Z'
labels:
  - hooks
  - guards
dependencies: []
priority: medium
ordinal: 544000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The open rest of the 2026-11-09 parsing review's sq1 and prbody-argv units, split from TASK-19. Each line was run on 2026-12-22 on main 11ba28f2; the su and quoted-flag rows also through hooks/run.sh.

False block:
- A quoted heredoc written to a notes file whose body holds a recursive delete, followed by an unrelated echo piped to bash, is blocked by recursive-rm-guard. Any stdin-reading shell in the text turns every heredoc body into commands. Fix: attribute each body to the command that opened it.

Misses (exit 0, should block):
- recursive-rm-guard: a recursive delete inside su -c, sg GROUP -c, runuser -c, script -c, and find -exec bash -c. The last form is named as unseen in the hook's header.
- pr-body-ref-gate: a PR create whose -b flag is itself quoted, and one with a tab between gh and pr. The su/sg/script forms are in its KNOWN GAPS.

Fixed since the review: recursive-rm-guard reads a shell-fed heredoc body, and catches find -exec rm.
Ruled out in the review: ssh and tmux send-keys (the command runs on another host or in another session).

Related: TASK-152 and TASK-189 (same scanner), TASK-510 (merge words in a heredoc body; check whether attributing bodies closes it).
The false-block fix loosens a guard: pin both directions and replay with tests/replay-hook.sh before and after.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The notes-heredoc case passes, and a heredoc fed to a shell still blocks
- [ ] #2 Each listed miss blocks, or its disposition is in the hook's gap list
- [ ] #3 A 7-day replay of both hooks shows no new false block
<!-- AC:END -->
