---
id: TASK-51
title: 'run.sh event mode: printf into jq can EPIPE when hooks.json is unparsable'
status: Done
assignee: []
created_date: '2026-11-21T03:26:00Z'
labels:
  - hooks
  - flake
dependencies: []
priority: low
ordinal: 51000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
CI flake on #361 (probe-shard 1/3, run 44860788711): run.probe.sh case ev-badjson failed on stderr 'hooks/run.sh: line 202: printf: write error: Broken pipe'. Mechanism (code-reading, not runtime-confirmed): in event mode run.sh pipes printf '%s' "$PAYLOAD" into jq --slurpfile hj hooks.json; with an unparsable hooks.json jq exits before reading stdin, and when it wins the race the printf builtin reports EPIPE, so the probe's empty-stderr assertion fails intermittently. Passed locally (112/112) and on #358-#360 CI. Fix: feed jq from a here-string (as memory-route-gate does since #358) or validate hooks.json before the pipe; add a probe case with a large payload against a bad hooks.json so the race is forced.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary
<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in 0.3.280 (#626). Event mode feeds `jq` from a here-string (fix drafted by a local Gemma worker, landed as-is). New probe case: a 1 MB payload against an unparsable `hooks.json` with SIGPIPE ignored (`trap '' PIPE`), so the old `printf | jq` form writes `printf: Broken pipe` to stderr every run: red 3/3 on the unfixed `run.sh`, green 2/2 with the fix.
<!-- SECTION:FINAL_SUMMARY:END -->
