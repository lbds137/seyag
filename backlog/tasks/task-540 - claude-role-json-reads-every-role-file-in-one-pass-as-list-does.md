---
id: TASK-540
title: claude-role --json reads every role file in one pass, as --list does
status: To Do
assignee: []
created_date: '2026-12-22T19:10:00Z'
labels:
  - bin
  - perf
dependencies: []
priority: high
ordinal: 540000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
One claude-role --json call starts 438 processes at main 74399e63 (289 awk, 82 jq, 44 cat, 18 sed; 22 roles, 64 unmarked files, counted with strace on execve) and took 2.4 s wall, while --list took 0.15 s. Health checks and dashboards poll it, so on a loaded machine it is a large share of the load. Cause, by reading the --json arm: each role pays one field call per frontmatter field, two item extractions, and its own jq. The second loop over every file is already gone (#858). Do for --json what TASK-178 did for --list: one awk pass (or a single process) over the marked files, then one jq. Same family, smaller: --size --file is called once per role by pollers (0.45 s each when reported); a form that takes every role in one call removes that loop.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 --json output is identical to the old version apart from syncedAt, with the same stderr lines and exit codes, compared on fixtures: CRLF, fenced headings, quoted and escaped fields, no items, unreadable file, unmarked file
- [ ] #2 A probe fails when the process count of --json grows with the number of role files
- [ ] #3 One call reports --size for every role, with the same numbers as the per-file form
<!-- AC:END -->
