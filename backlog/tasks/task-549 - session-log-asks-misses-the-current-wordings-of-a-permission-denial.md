---
id: TASK-549
title: >-
  session-log asks misses the current wordings of a permission denial
status: Done
assignee: []
created_date: '2026-12-23T07:01:00Z'
updated_date: '2026-12-23T08:14:35Z'
labels:
  - usage
dependencies: []
priority: medium
type: bug
ordinal: 549000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`session-log asks` lists a permission or classifier denial as kind `deny`, but its `DENY` pattern in `plugins/seyag/bin/session-log` looks for `denied by the (auto-mode )?classifier`. The harness now writes other sentences. Counted on 2026-12-23 over all local transcripts, errors that open with each sentence:

| Opening | Listed by asks | Missed |
|---|---|---|
| `Permission for this action was denied by the Claude Code auto mode classifier` | 88 | 173 |
| `Permission for this command was denied by a built-in Claude Code ...` | 0 | 19 |
| `Permission to read <path> has been denied.` | 0 | 8 |

The 88 match only because another part of the pattern happens to occur in the same text. The archive shows the same split for the first sentence (57 listed, 359 missed). So the count of asks per merged PR is too low, and it moves with wording that has nothing to do with asks.

`error_class` in `plugins/seyag/lib/session_stats.py` already knows the classifier sentences (`classifier-denied:<reason>`), so the two commands disagree about the same line. Prefer one shared recogniser.

To settle: `The server-side auto mode classifier gave no verdict` (21 local) is an unavailable classifier, not a decision, so it probably stays out like the other availability wordings. The number of asks jumps when this lands; say so in the release line, so that weekly counts are not compared across it.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Each missed sentence in the table gives one `deny` row, pinned by a fixture with that wording and nothing else that matches
- [x] #2 A classifier that gave no verdict gives no row, pinned
- [x] #3 `asks` and `stats` agree on every classifier denial over the local transcripts
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Done in #893. `refusal()` in `plugins/seyag/lib/session_stats.py` recognises the current wordings for both `asks` and `stats`. It matches only where the error opens, so quoting one of these sentences no longer counts. A classifier that gave no verdict gives no row in `asks` and counts as `classifier-unavailable` in `stats`.

One comparison over the local transcripts: 225 classifier denials, each a deny row in `asks`, no mismatch. The deny count jumps with this version, so weekly counts are not comparable across it.
<!-- SECTION:FINAL_SUMMARY:END -->
