---
id: TASK-3
title: 'rm-guard: reduce plain-word false positives and document known parser limits'
status: Done
assignee: []
created_date: '2026-11-19T14:22:00Z'
updated_date: '2026-12-07T01:27:44Z'
labels:
  - hooks
  - deferred
dependencies: []
priority: medium
ordinal: 3000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deferred; trigger: next recursive-rm-guard or delete_commands touch. Owner ruling: the
exemption bar is guardrail against careless deletes, not hostile agents.

- Allow `2>/dev/null`, `>/dev/null`, `2>&1` as plain words, and split `;`/`&&`/`||`/`|`
  without surrounding spaces (16/1154 historical job-tmp cleanups block under the current
  plain-word gate). The block message should name the plain-word rule.
- Document the known parser limits in the guard's own comments or docs: `IFS=` prefix,
  `VAR+=`/`VAR[0]=` prefix assignments hiding cd/rm from analysis, abbreviated runner flags
  (`sudo --chd=`/`-nD`, `parallel ::::+`/`--workd`/`--arg-f`, `env -iu`/`--un`, `xargs -0a`,
  `cp --sym`), `parallel rm` plus the cache-dir heuristic.

Promoted 2026-11-19 (prioritization pass): trigger fired - recursive-rm-guard was touched by PR #335.

2026-12-06 replay measurement (7-day all-slug corpus, 73,061 Bash commands across 1,291 files): 114 total blocks (0.16%), of which 29/114 (25.4%) are session scratch deletes over-blocked because the command uses a single-assignment variable, quotes, or a redirect such as 2>/dev/null (pairs with TASK-2).

Done 2026-12-06 via PR #620 (`8b8249c8`): allowed unspaced `;`/`&&`/`||`/`|` and exact unquoted `2>/dev/null`/`>/dev/null`/`1>/dev/null`/`2>&1`, updated the block message to name the plain-word rule, and documented the known parser limits in `recursive-rm-guard.sh` and `delete_commands.py`.
<!-- SECTION:DESCRIPTION:END -->
