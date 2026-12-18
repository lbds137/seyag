---
id: TASK-463
title: >-
  descriptions surface byte diet: trim the largest skill description rows
status: To Do
assignee: []
created_date: '2026-12-18T00:35:00Z'
labels:
  - seyag
  - skills
dependencies: []
priority: low
ordinal: 463000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The `descriptions` surface of `lines-check` (one frontmatter description row per shipped skill, paid in every session) outgrew its baseline between its last re-stamp (2026-11-19) and 2026-12-17: rows for skills added or reworded in that window (testing-discipline 2026-11-22, change-lanes 2026-11-23, and the TASK-462 skill) tipped the surface past grace on the first TASK-462 cloud run. That PR (#783) re-stamped the baseline (22 → 25 rows, 9066 → 9892 bytes in `.github/baselines/lines-baseline.json`) as the gate's review-gated loosening; the residue is byte headroom, not row count — row count grows by one per new skill by design, and each new-skill PR re-stamps when it lands.

Diet targets (bytes at the 2026-12-17 `lines-check --breakdown`): `review-response` 818 B, `session-mining` 779 B, and `eval` 631 B lead the surface against a ~300–350 byte norm. Trim them toward the norm while keeping each description's invocation triggers intact — descriptions are what the model matches skills on; do not gut them. If a trim changes row shape, `lines-check update-baseline --surface descriptions` re-stamps; tightening is free, loosening is review-gated.

Non-goal: the #783 reviewer's suggested standing lint comparing `plugin.json`'s description against the skills directory — a standing lint for what a per-PR completeness check already covers adds a component for no new coverage (TASK-462 round 1 established the per-PR check).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance criteria
<!-- AC:BEGIN -->
- [ ] #1 `bash plugins/seyag/bin/lines-check --check` green after the trims; descriptions surface bytes strictly below the 9892 stamp (`2026-12-17`, `.github/baselines/lines-baseline.json`).
- [ ] #2 Every trimmed description keeps a use-when trigger sentence naming its invocation contexts.
- [ ] #3 Ships through the standard PR flow (review + probes green).
<!-- AC:END -->
