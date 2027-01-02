---
id: TASK-68
title: >-
  env-print-guard: a jq filter whose output is redirected to a file is not an
  env print
status: Done
assignee: []
created_date: '2026-11-21T15:23:00Z'
updated_date: '2027-01-02T01:41:00Z'
labels:
  - guards
dependencies: []
priority: low
ordinal: 68000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`env-print-guard` blocked `jq '.hooks.PreToolUse[0].matcher="X"' settings.json > s2.json && …`, a filter rewriting a scratch hook-settings file with no `env` key. It was blocked as "bulk jq filter … exposes secret/environment values in the transcript". The guard's stated remedy, "sink both fds", requires redirecting stderr as well. A stdout redirect to a file already keeps the values out of the transcript.

Fix: treat a jq stage whose stdout is redirected to a file, with no later pipe, as not printing. Keep the block when stdout reaches the terminal, and add probe cases for both.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-14 (lane A, GPU-feeder triage): the Fix line above contradicts the guard's deliberate jq-stderr rule (the "jq stderr" bullet in the `plugins/seyag/hooks/env-print-guard.sh` header). jq error text from a `.K|tonumber` or `fromjson` failure can quote values on fd 2, so a stdout-only file sink does not keep values off the transcript. Do not implement the Fix line as written: it would loosen a secret-exposure guard (security dimension, so the owner's call). Remaining in-bounds option: when the guard blocks a jq file sink whose only gap is fd 2, make the block message name the exact remedy (`2>/dev/null` or `2>file`).

2027-01-01 (lane A): implemented the in-bounds option only; the jq-stderr block was kept intact (stdout-only file sinks on jq still exit 2). Extracted `_eval_stdout_sink` and added `_jq_file_sink_missing_fd2` in `plugins/seyag/hooks/lib/checks/env-print-guard.py` so blocked non-stderr-builtin jq file sinks missing only fd 2 advise `2>/dev/null` or `2>file`, while bare jq, `>/dev/null`, stderr builtins, and multi-statement relative targets keep their existing clauses. Added 7 probe rows in `plugins/seyag/hooks/env-print-guard.probe.sh`.
<!-- SECTION:NOTES:END -->
