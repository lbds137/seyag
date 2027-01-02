---
id: TASK-250
title: session-mining re-checks a shipped closure before it stays closed
status: Done
assignee:
  - seyag
created_date: '2026-11-26T11:20:00Z'
updated_date: '2027-01-02T00:52:00Z'
labels:
  - skills
  - session-mining
dependencies: []
priority: medium
ordinal: 250000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A mining finding's closure row marked "shipped" counts as closed when the fix lands, not when the problem stops. A fix that covers only part of the pattern therefore never resurfaces: later mining runs treat the finding as done. Seen on one finding (raw role-file edits causing overflow): the shipped fix covered one write path, the main path (direct edits) kept producing the same overflow for about 18 more days, and no later mining week raised it again.

Mechanism (generic, in the seyag:session-mining skill and any helper it uses): a shipped closure row carries a re-check date (shipped + 7 days) and the finding's original signal (the count or query that raised it). On the first mining run after that date, re-count the signal on transcripts newer than the ship date. If the rate has not dropped materially (threshold stated in the skill), reopen the row as "partial", with both rates, and report it in that run's output. A row stays "shipped" only after a re-check passes.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The closure-row format has a re-check date and the original signal (query or count recipe)
- [x] #2 The mining procedure re-counts every row past its re-check date before new findings are reported
- [x] #3 A row whose rate did not drop materially reopens as "partial" with before/after rates in the run report
- [x] #4 The threshold for "materially" is stated in the skill with its reasoning
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Done 2027-01-01: added plugins/seyag/skills/session-mining/closure-recheck.md (closure-row format with shipped_at/recheck_after (+7d)/baseline/signal, Step 0 re-check procedure before new findings with sample-sufficiency floor, reopening as partial with before/after rates and tracking, and >= 75% rate-drop / <4-hit 0-hit threshold with reasoning); updated SKILL.md Step 0 and Step 4 (body 23626/24000, headroom 374, frontmatter unchanged), anti-patterns.md, and docs/skills.md. All 6 local checks passed (skill-body-cap, lines-check, docs-coverage, coupling-lint, homes-check, store-lint).
<!-- SECTION:NOTES:END -->
