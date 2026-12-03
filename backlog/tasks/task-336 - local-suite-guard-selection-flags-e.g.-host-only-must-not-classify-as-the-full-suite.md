---
id: TASK-336
title: >-
  local-suite-guard: selection flags (e.g. --host-only) must not classify as the
  full suite
status: To Do
assignee: []
created_date: '2026-12-03T14:09:00Z'
labels: []
dependencies: []
priority: high
type: bug
ordinal: 336000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported 2026-12-03 by the peer session that owns the cloud+host-only split-stamp flow (its PR #46 ships `tests/run --host-only` as the sanctioned local half of the split stamp): local-suite-guard classifies `tests/run --host-only` as the full suite and refuses it, so producing a split stamp needs SYG_ALLOW_LOCAL_FULL_SUITE=1 — which the auto-mode classifier then denies without an authorizing user message. Verified against the classifier source this session: not-full is only "a no-op flag, or probe names" (plugins/seyag/hooks/local-suite-guard.sh classifier docstring, ~line 304; --shard has the subset precedent, ~line 314).

Fix (generic mechanism, opt-in): new knob SYG_LOCAL_SUITE_SELECTION_FLAGS — comma-separated flags that mark a probe selection rather than the full suite; a repo pins its own runner flag (the split-stamp repo pins --host-only). Unset or empty keeps behavior byte-identical. The guard stays a static classifier: it does not read probe files to count markers — a flagged run is by definition a selection even if the selection is empty (an empty selection is the runner's concern, not a local full suite).

Probe rows to pin: flag present -> passthrough; flag absent -> unchanged refusal; flag + probe names -> still not-full; flag inside a payload/subshell -> command-wide match, same as the other families. Accepted over-block to document: the flag named in prose beside an unflagged pipeline.
<!-- SECTION:DESCRIPTION:END -->
