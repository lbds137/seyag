---
id: TASK-444
title: >-
  price-table --apply silently drops existing modelPricing overrides missing
  from the candidate
status: Done
assignee: []
created_date: '2026-12-14T21:06:00Z'
labels:
  - bin
  - price-table
dependencies: []
priority: medium
type: bug
ordinal: 444000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`merged_content()` (`plugins/seyag/bin/price-table:293`) does `merged.update(candidate())`, which replaces the managed file's whole top-level `modelPricing` object. Any override row in the installed file that the current candidate lacks is removed without a word. After TASK-407 this matters in practice: a run of `--apply` without `PRICE_TABLE_LOCAL_TAGS` set drops every local-model row that an earlier run installed. The same goes for a hand-added row.

The fix shape is open. Options: print the keys being removed (stderr, plus a count beside the tmpfile path) and require a flag to drop them; or merge at the overrides level so that only table keys are replaced. Either way, a probe pins that an existing non-table override either survives or is reported.

The audit has the same root problem (the coordinator found it on 2026-12-14, after the first apply with the 8 local tags). `--audit` checks coverage against the candidate built from the env knob, not against the installed managed file. Run without `PRICE_TABLE_LOCAL_TAGS`, it flags all 8 installed local tags as uncovered. That is accurate for the next apply, which would drop them, but it reads as though CC prices them wrong today. AC#2 gives the audit a separate verdict for an id that is installed but missing from the candidate, one that names the knob.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 --apply/--merge never drops an installed override row silently: a probe row covers an installed key absent from the candidate
- [x] #2 --audit tells an id that is installed but missing from the candidate apart from one that is not covered at all, naming the knob; a probe row covers both
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`--merge` and `--apply` now rebuild `modelPricing` row by row: table rows replace the installed ones, and an installed row the table lacks is kept verbatim and named on stderr. `--prune` drops such rows instead, also by name. Kept local tags get a second line that names `PRICE_TABLE_LOCAL_TAGS`. `--audit` reads the managed file and prints `installed only:` for an id that only that file prices, with the fix (the knob for a local tag, a table row otherwise); such ids alone exit 0, uncovered ids still exit 1, and an unreadable managed file is noted without stopping the audit. This reverses the older pinned behaviour of replacing `modelPricing` wholesale, which was the bug. Probe rows in `tests/price-table.probe.sh`, red at base. Known bound: rates of a kept row are never refreshed by the table.
<!-- SECTION:FINAL_SUMMARY:END -->
