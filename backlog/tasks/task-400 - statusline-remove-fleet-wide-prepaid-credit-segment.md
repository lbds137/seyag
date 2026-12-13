---
id: TASK-400
title: 'statusline: remove fleet-wide prepaid credit segment'
status: To Do
assignee: []
created_date: '2026-12-10T22:12:00Z'
updated_date: '2026-12-10T22:24:00Z'
labels:
  - statusline
dependencies: []
priority: low
ordinal: 400000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner ruling 12-10 (AUQ, relayed): the gray label-plus-balance segment in plugins/seyag/bin/statusline (block commented Fleet-wide prepaid API credit) goes. It renders on every lane except the API-key lane when the plan week is at 75% or more, or when the credit expires within 7 days; introduced in commit 3c314495 (0.3.36). Reverse rationale, recorded here where the old decision lived: a status line is the wrong surface for a fleet-wide prepaid balance - it repeats the lane usage page and is noise on every session once the balance is near empty. Reason principle (owner addendum, same day): symmetry, and not surfacing information that is not useful or relevant, especially if it can be found elsewhere - each client's status line shows only the credit its own session can spend. The monthly grant refuses interactive Claude Code sessions (headless is accepted), so that balance never matters inside one; the API-key lane's own label and balance stays, for a session that can spend it. Scope: that segment, its tests and its doc lines. Known references: docs/config.md, plugins/seyag/bin/api-credit, plugins/seyag/config/knobs.tsv, tests/api-credit.probe.sh, tests/statusline.probe.sh - re-grep before editing. Stays: the API-key lane's own label and balance (lane identity, like the other vendor labels), the credit_balance_json helper it uses, the api-credit-ledger hook, and api-credit statusline --json. The agy renderer has no credit segment - nothing to remove there. Scheduling (same ruling): build behind TASK-395 when the gate allows; does not extend any active lane exception. Ping the coordinating session when the PR is up.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The fleet-wide prepaid credit segment no longer renders on any lane except the API-key lane, which keeps its own label and balance
- [ ] #2 The segment's tests and doc lines are removed in the same diff (docs/config.md, knobs.tsv row, probe rows), each reference re-grepped before editing
- [ ] #3 credit_balance_json, api-credit-ledger hook and api-credit statusline --json keep working; their probes stay green
- [ ] #4 Probe expectations pinning the removed render are updated red-first
- [ ] #5 tests/store-lint.sh exits 0 with no output on the PR branch
- [ ] #6 PR body generic; version bump + CHANGELOG ride the PR (own batch)
<!-- AC:END -->
