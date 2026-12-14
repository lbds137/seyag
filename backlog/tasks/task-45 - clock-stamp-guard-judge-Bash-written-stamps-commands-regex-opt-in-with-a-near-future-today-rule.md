---
id: TASK-45
title: >-
  clock-stamp-guard: judge Bash-written stamps (commands-regex opt-in) with a
  near-future-today rule
status: Done
assignee: []
created_date: '2026-11-20T19:42:00Z'
updated_date: '2026-12-14T22:08:34Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 45000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
clock-stamp-guard known gap 1: notes written through Bash (a task-tracker CLI's --append-notes, printf >>, sed -i) never reach the Edit|Write|MultiEdit hook, and its future rule only judges line-leading stamps. Measured on one machine in one day: 4 of 4 unread clock stamps were written through Bash, all dated today and 2-8 min ahead of the real clock; 2 were mid-line (behind a `~` or a few words). The hook saw none.

Mechanism:
1. Bash branch, opt-in by config. New file SYG_CLOCK_STAMP_COMMANDS_FILE (default ${XDG_CONFIG_HOME:-$HOME/.config}/seyag/clock-stamp-commands): one Python regex per line, `#` comments. Missing or empty file = Bash branch off. A Bash call is judged when any simple command in it matches a regex (example line: `^(pnpm -s )?backlog task (edit|create)\b`). Optional: also judge a call whose write redirect, tee or sed -i targets a path in the existing paths file.
2. In a judged Bash call, every stamp in the command text counts, line-leading or mid-line (no old text to subtract; heredoc bodies included). Inline code spans stay exempt.
3. Rule "near-future today": block a stamp dated today (local) whose time is more than 60 s and at most SYG_CLOCK_STAMP_NEAR_SECS (default 10800) ahead of now. Other days and same-day times further ahead pass. A `~` or `ca.` prefix still makes it a stamp. The x-placeholder rule applies unchanged.
4. Optional, same knob: apply near-future-today to mid-line stamps in the Edit|Write branch too.
5. Message as today: each stamp, its rule, current local time, SYG_CLOCK_STAMP_HINT.

Must pass: a stamp at or behind now; `due 11-22 06:30` read on 11-20; `resets Sun 11-22 01:00`; same-day 18:00 read at 14:00; a stamp in an inline code span; a command no regex matches; any call with the commands file missing.
Must block (via SYG_CLOCK_STAMP_NOW): line-leading `11-20 11:13` at 11:10; mid-line `... ~10:40` at 10:35; mid-line `... 14:40` at 14:33; `11-20 14:45` at 14:39; x-placeholder stamps in a matched Bash command.

2026-12-06 replay measurement (7-day all-slug corpus): Edit 89/20,525 blocked (0.43% across 1,274 files) + Write 4/1,995 blocked (0.20% across 1,273 files) = 93/93 (100% true positives, 0% false positives; every block caught an x-placeholder clock stamp). Bash-written stamps remain unguarded until this task lands.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Evidence 2026-12-13 (Seyag A): a guessed mid-line clock ('23:25:' written when the clock read 23:20) reached a role file through `claude-role --note` (Bash path) while the Edit path blocked the same stamp. Bash-written stamps stay unjudged until this lands.
Evidence 2026-12-14 (Seyag A), second bite in two days: a guessed line-leading stamp ('12-14 15:45' at 15:25) reached a role file through `claude-role --set --handoff FILE`; the stamp sat inside FILE (written by Write to an unguarded scratch path), so the command-text regex of mechanism 1 would miss it too. The Edit path blocked the same stamp minutes later. Proposed extra mechanism: claude-role itself refuses a line-leading stamp more than 60 s ahead of now on every write path (--note, --handoff FILE, --next, --need), reusing clock-stamp-guard's stamp parser — one check at the one writer, no regex config. Queued next after TASK-407 as the top paper cut.
Done 2026-12-14 via PR #767 (9ad391d6): claude-role judges every --set write (--note, --next, --need, --handoff FILE) with clock-stamp-guard's checker under the same paths file; an added future or x-placeholder stamp is refused with nothing written. The two recorded bites are both claude-role writes. Mechanisms 1-4 (generic Bash branch, mid-line, near-future-today) move to TASK-445; a bare time with no date stays a known gap there.
<!-- SECTION:NOTES:END -->
