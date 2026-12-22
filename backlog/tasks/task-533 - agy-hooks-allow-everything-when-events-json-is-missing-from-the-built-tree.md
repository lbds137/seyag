---
id: TASK-533
title: >-
  agy hooks allow everything when events.json is missing from the built tree
status: Done
assignee: []
created_date: '2026-12-22T05:16:22Z'
labels:
  - agy
  - hooks
dependencies: []
priority: medium
type: bug
ordinal: 533000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`hooks/run.sh --harness agy --event PreToolUse` answers `{"decision":"allow"}` when neither `hooks/events.json` nor `hooks/hooks.json` exists. The agy build no longer carries `hooks/hooks.json` (#836), so losing `events.json` from an installed tree turns every guard off without a word. Before that change the same loss was refused, because `hooks.json` with `--event` entries and no `events.json` counts as a manifest failure.

Run on a fresh build: a bulk `env` call is denied with `events.json` in place and allowed after it is renamed. Only a damaged tree is affected; the build copies the file and a probe row pins that.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 with `--harness agy` and no manifest at all, PreToolUse goes through `syg_manifest_fail` like an unreadable `events.json` does
- [x] #2 without `--harness agy`, a missing manifest still exits 0 (the existing `run.probe.sh` row stays as it is)
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
With `--harness agy` and neither manifest, `hooks/run.sh` calls `syg_manifest_fail`: PreToolUse is denied with a reason, other events allow, and `SYG_FAIL_CLOSED_HOOKS=none` still lets the call through. Three rows in `run.probe.sh` cover those; the deny row failed before the fix with an allow. Not run in a live agy session.
<!-- SECTION:FINAL_SUMMARY:END -->
