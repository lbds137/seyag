---
id: TASK-327
title: 'context-block-gate probe case 9 can flake on 1-second mtime granularity (armed and done markers in the same mtime unit)'
status: Done
assignee:
  - Seyag
created_date: '2026-12-02T20:55:00Z'
labels:
  - hooks
  - lane-a
  - flake
dependencies: []
priority: low
ordinal: 327000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found 2026-12-02 (Seyag, release run r261-d3a0a5072b-20261202T204331Z): the 149-probe cloud suite FAILed exactly one probe — context-block-gate, assertion `FAIL [exit=2 want=0]: done marker newer than armed: gate lifted` — and the identical isolated re-run on the same tree was green (rc=0), so it is a timing flake, not a regression (the release tree changed only plugin.json + CHANGELOG text). Mechanism: probe case 9 (`plugins/seyag/hooks/context-block-gate.probe.sh:288-292`) arms a session (writes the armed marker, `arm()` at :61-64) and then `touch`es the done marker in the next line; the hook lifts the gate on `"$DONE" -nt "$ARMED"` (:113), and the hook itself documents the bound at :51-53 — on a filesystem with 1-second mtime granularity a done marker written within the same second as the armed marker reads as not-newer, so `assert_allow` sees the gate still armed (exit 2). Under suite load the two writes can land in one tick on the cloud VM. Fix shape (small, deterministic): case 9's done-marker touch becomes `touch -d '1 second' "$(done_file cleared2)"` — case 10 already uses an explicit `touch -d '1 hour ago'` and is deterministic, so only case 9 needs it; the hook's comment at :51-53 can then note the probe pins around the bound. Probe is plugins/seyag/hooks/ (lane A). Cost when it bites: a full suite re-run (~10 min) plus a falsifying isolated run before a release push can proceed.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-02 (Seyag): evidence — suite.out on branch cloud-test/r261-d3a0a5072b-20261202T204331Z shows the single FAIL with `[exit=2 want=0]`; one-off spec run r261cbg-d3a0a5072b-20261202T205135Z (same tree, probe alone) returned rc=0 with no FAIL lines; the t195r2 suite run 40 minutes earlier on a near-identical tree was 149/149. Hook bound quote: `plugins/seyag/hooks/context-block-gate.sh:51-53`.
2026-12-31 (Seyag): shipped in `e9619ad4` (2026-12-03). Case 9 stamps the done marker `now + 1 hour`, so the two writes cannot tie.
<!-- SECTION:NOTES:END -->
