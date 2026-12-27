---
id: TASK-613
title: >-
  the #983 review lows (shell_quotes at its ceiling, unguarded neutralize call
  in root_sub_merge)
status: To Do
assignee:
  - Seyag
created_date: '2026-12-27T15:59:00Z'
labels:
  - review-lows
dependencies: []
priority: low
ordinal: 613000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Round-2 review of #983 (PASS on 780f5d02). Tick on the next touch of each area.

- [ ] plugins/seyag/hooks/lib/shell_quotes.py is at its homes ceiling of 3350: the next change there shrinks it first; the simple_commands docstring lines about the neutralized quotes can move to open_quote.py.
- [ ] pr-merge-review-check.py root_sub_merge: a raw-text fallback around neutralize_unbalanced_bodies, as long_job_chain has, or record that the current fail direction is intended.

The stray-backtick low was tested after the merge and did not reproduce: a merge after a data body holding it`s and it's, a lone backtick, or a backtick line then an apostrophe was still seen by command_pipelines. The function-local import needs no change.
<!-- SECTION:DESCRIPTION:END -->
