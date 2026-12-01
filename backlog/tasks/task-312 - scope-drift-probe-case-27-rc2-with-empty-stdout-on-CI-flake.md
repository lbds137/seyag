---
id: TASK-312
title: 'scope-drift probe case 27: rc=2 with empty stdout on CI (flake)'
status: Deferred
assignee:
  - Seyag B
created_date: '2026-11-30T12:16:00Z'
updated_date: '2026-12-01T21:43:00Z'
labels:
  - probes
  - flaky
  - lane-b
dependencies: []
priority: medium
ordinal: 312000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
CI probe-shard 1/3 on PR #512 (run 46416248712, job 141839563792, 2026-11-30) failed: `FAIL case 27: rc=2 out=` (61 passed, 1 failed). The release diff touched only plugin.json and CHANGELOG.md; the case has been unchanged since #427, and 5 local runs passed 62/62. rc 2 is scope-drift's own error exit (not timeout's 124), and the FAIL line omits stderr, so the cause is not visible. Fix: print $(err) in the probe's bad lines (at least case 27), then find which git call exits 2 under CI load. Lane B (bin/** probes).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-11-30 (Seyag B): step 1 shipped in the b312 PR: the probe's `bad()` now prints the most recent run()'s stderr under every FAIL line (38 of 59 FAIL lines omitted it). Not reproduced locally (bash 5.3.15, git 2.55.0): 400 runs of case 27's exact invocation under 4 busy loops, 25 full probe runs under the same load, and 3000 bare `mapfile < <(...); wait $!` iterations all came back clean. Code-reading: rc 2 with empty stdout fits only scope-drift's `git diff failed` / `git ls-files failed` exits (the `wait $!` guards after the diff/ls-files process substitutions) or an earlier argument/base check; not runtime-confirmed. Hypotheses not yet tested: a `wait $!` race on the CI image, or detached auto-maintenance after case 26's commit. Deferred until the trigger: the next CI FAIL of any scope-drift case will show its stderr; then fix the named git call and close this task.

2026-12-01 (Seyag B): step 2 shipped in the b312 PR: replaced all 3 < <(git ...); wait $! process-substitution waits in plugins/seyag/bin/scope-drift with set +m; shopt -s lastpipe pipelines and PIPESTATUS/pipefail checks (eliminating the Bash 4.4-5.2 wait $! process-substitution reaping race class), added (exit N) to git diff/ls-files failure stderr, added case 54 (SHELLOPTS=monitor), and folded #515's two carried lows in tests/scope-drift.probe.sh. Kept Deferred (not Done) because run 46416248712's stderr was never captured and the flake was not runtime-reproduced locally; trigger remains any future CI failure of tests/scope-drift.probe.sh.
<!-- SECTION:NOTES:END -->
