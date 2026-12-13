---
id: TASK-376
title: 'claude-usage probe: the S4 bare-mode row races the minute boundary'
status: Done
assignee: []
created_date: '2026-12-08T15:00:21Z'
labels:
  - probes
  - flaky
dependencies: []
priority: medium
ordinal: 376000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
This is a flaky-probe finding from 2026-12-08, during a local single-probe run of `tests/claude-usage.probe.sh`. The row "bare mode ignores the switch (S4)" failed once. Its output and expected text differed only in the countdown minute: `in 631713h 2m` against `3m`. An immediate rerun passed with 0 FAILs.

The cause is in the probe. The expected line `bare_a` is captured near line 2420, then S4 compares a fresh bare run against it about 60 lines and several runs later. Both lines contain a countdown that is relative to the current time, so a minute rollover between the two captures fails the row. A search for `_NOW=` in the bin found no fixed-clock knob.

Fix shape, either of:
- capture the S4 run right next to a fresh `bare_a`;
- compare both lines with the `in …h …m` countdown masked;
- add a fixed-clock knob to the bin.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The S4 row compares two captures that cannot straddle a minute boundary, or compares them with the countdown masked
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #691 (`a78965c8`, TASK-405): `tests/claude-usage.probe.sh` now defines `normalize_spans()` (collapsing `in <N>h <M>m` and `in <N>d <H>h` to `in SPAN`, pinned by two self-test rows) and compares S4 (`$out` vs `$bare_a`, line 2515) through `normalize_spans`. Verified in tree `ad8d57c2` on 2026-12-13.
<!-- SECTION:FINAL_SUMMARY:END -->
