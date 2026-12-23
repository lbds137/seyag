---
id: TASK-546
title: 'statusline: an unchanged redraw starts close to zero processes'
status: Done
assignee: []
created_date: '2026-12-23T01:59:57Z'
updated_date: '2026-12-23T05:33:05Z'
labels:
  - perf
dependencies: []
priority: high
ordinal: 546000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`plugins/seyag/bin/statusline` starts about 57 processes on every redraw. With many open sessions that is a large share of all process starts on the machine.

Reported measurements (one traced redraw, Anthropic plan lane, caches in place; not re-measured here):
- 57 process creations, 27 program starts. The rest are subshells, so replacing programs alone won't halve it.
- Programs: jq 7, readlink 4, date 3, stat 2, git 2, and one each of tr, tail, sort, sed, ls, dirname, cat, awk, plus the script itself.
- With a 5 s refresh, 16 open sessions made 3.9 redraws a second, mostly from idle sessions.
- In an idle session on Claude Code 2.1.356, two consecutive redraws got the same JSON except for `cost.total_duration_ms`.

Target:
1. A redraw where nothing changed starts close to zero processes, for example by reusing the last output and updating only the elapsed time.
2. A full redraw costs far less: one jq for all fields, bash built-ins for time, paths and file reads, one stat for all cache files, results returned in variables instead of command substitution.

A reuse path must keep:
- Any JSON change other than the duration fields redraws at once.
- The reuse key also covers what is not in the JSON: `COLUMNS`, the `SYG_STATUSLINE_*` and lane settings, whether an admin key is set (never the key itself, in the cache or its name), the script itself, and every cache file the line reads. Leaving out `usage.json` would bring TASK-523 back.
- Git branch and dirty state, countdowns and "as of" text can't be keyed cheaply: they get a short maximum age, stated in the docs.
- The background refreshes (usage, z.ai, OpenRouter, credit) still start on time.
- A failed or empty render is never cached. Writes are atomic, files are 0600, and `session_id` is checked before it becomes part of a file name.
- Reused output is byte-identical apart from the elapsed time.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A probe counts helper starts with logging stand-ins on PATH, for an unchanged redraw and a full one, and fails when either count grows
- [x] #2 One probe row per part of the reuse key shows that a change to it redraws
- [x] #3 The maximum age of a reused line is stated in the docs
<!-- AC:END -->
