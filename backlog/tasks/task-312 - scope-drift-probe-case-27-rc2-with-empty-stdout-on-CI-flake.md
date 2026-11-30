---
id: TASK-312
title: 'scope-drift probe case 27: rc=2 with empty stdout on CI (flake)'
status: To Do
assignee: []
created_date: '2026-11-30T12:16:00Z'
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
