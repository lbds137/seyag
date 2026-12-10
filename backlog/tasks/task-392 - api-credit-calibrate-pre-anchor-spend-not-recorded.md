---
id: TASK-392
title: 'api-credit calibrate: ledger estimate ignores spend before the first anchor (pre_anchor_day_usd)'
status: To Do
assignee: []
created_date: '2026-12-09T00:00:00Z'
labels:
  - api-credit
dependencies: []
priority: medium
ordinal: 392000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Filed from a Deck session (11-28) and re-filed 12-09 by the Seyag session, which found no backlog entry for it.

Context: `plugins/seyag/bin/api-credit` § Anchor (calibrate) says the ledger estimate is the grants minus ledger spend, and that a calibrate records `pre_anchor_day_usd` on each anchor (`api-credit:217-223`). The pre-anchor spend is the part of the ledger that predates the first anchor.

Open question, to be re-grounded before any change: the original Deck note only says "calibrate ledger pre-anchor spend" (medium). The exact defect (estimate drift, double count, or a missing day) was not recorded. First step is to reproduce it against a fixture ledger with two anchors and a spend day before the first anchor, then state the observed balance against the expected one.

Status: not yet reproduced. Code-reading only.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A fixture ledger with spend before the first anchor reproduces the drift (observed vs expected balance stated with numbers)
- [ ] #2 The estimate uses pre-anchor spend once, with a probe that pins the balance for the two-anchor case
- [ ] #3 The api-credit usage text describes how pre_anchor_day_usd is applied
<!-- AC:END -->
