---
id: TASK-47
title: >-
  claude-usage --posture prints 'extra pass on' from CLAUDE_USAGE_EXTRA_OK
  alone, ignoring extra_usage state
status: Done
assignee:
  - Seyag B
created_date: '2026-11-21T01:17:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 47000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported 11-20 by a peer session. bin/claude-usage --posture sets pextra from CLAUDE_USAGE_EXTRA_OK=1 alone and never reads extra_usage, so it disagrees with --ok. Repro on one cache: --json extra_usage = {enabled:false, spend_limit_reached:false, disabled_reason:out_of_credits}; CLAUDE_USAGE_EXTRA_OK=1 --ok FAILs 'extra=off (out_of_credits)' (correct); CLAUDE_USAGE_EXTRA_OK=1 --posture prints 'extra pass on (past the wind-down while extra usage is under its limit)' (wrong). Fix: derive the clause from the same extra_state classifier the --ok week branch uses (ok / off:spend_limit_reached / off:<disabled_reason> / off:stale / off:no budget); print 'extra pass on' only for ok, else 'extra pass off (<reason>)'. Probe case: enabled:false + disabled_reason. Update the --posture header doc line.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #488 (b97aea0): `classify_extra_usage` shared by `--ok` and `--posture`; posture prints `extra pass off (<reason>)` unless the pass would apply; probe rows for each reason, stale, opt-out and no cache. README row + release line sent to Seyag (A) as a spec (#488 review lows).
<!-- SECTION:FINAL_SUMMARY:END -->
