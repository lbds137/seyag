---
id: TASK-386
title: 'force-push-guard: lease-only mode for SYG_FORCE_PUSH_ALLOW branches'
status: Done
assignee: []
created_date: '2026-12-08 22:53'
labels:
  - hooks
dependencies: []
priority: high
ordinal: 386000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A branch matched by `SYG_FORCE_PUSH_ALLOW` passes a bare `--force`/`-f` and a `+refspec`, not only `--force-with-lease`. A bare force can drop commits a concurrent worker pushed to the same branch, so a consumer holds its allowlist adoption until the guard can require a lease.

Add `SYG_FORCE_PUSH_ALLOW_MODE=lease`: on allowed branches, `--force-with-lease` (with or without an expected sha, with or without `--force-if-includes`) passes; bare `--force`, `-f`, a short bundle holding `f`, and a `+refspec` still ask. The default mode (`any`) keeps today's behaviour.

Size: S (the allowed path in `hooks/lib/force_push.py`, one knob row, about 8 probe rows). Ships in 0.3.314 (PR #664) with TASK-380 AC#2.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 With `SYG_FORCE_PUSH_ALLOW_MODE=lease`, an allowed branch passes `--force-with-lease`, `--force-with-lease=<ref>:<sha>` and `--force-with-lease --force-if-includes`, and asks on `--force`, `-f`, a bundle holding `f`, and `+refspec`; probe rows for each form
- [x] #2 Unset or `any` keeps current behaviour (existing probe rows unchanged); an unknown mode value fails closed (treated as `lease`)
- [x] #3 Knob documented (config knobs table, docs/config.md, guard header) and the CHANGELOG 0.3.314 entry names it
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped 2026-12-08 in #664 (c74d1c56, merged as d39997f4, release 0.3.314). `parse_push` returns `hard` (non-lease force: `-f`, `--force`, an `f` bundle, `+refspec`) separately; any `SYG_FORCE_PUSH_ALLOW_MODE` other than empty or `any` is lease mode. Probe rows 4q–4ac; 7 fail against the pre-change lib. knobs.tsv user ceiling 239 → 240.
<!-- SECTION:NOTES:END -->
