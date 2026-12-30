---
id: TASK-492
title: >-
  local-suite guard blocks bash -n on the suite runner
status: Done
assignee: []
created_date: '2026-12-20T11:46:08Z'
updated_date: '2026-12-22T07:33:00Z'
labels:
  - hooks
  - mining
dependencies: []
priority: low
ordinal: 492000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Weekly mining row w1220-17, approved by the owner on 2026-12-20 (relayed by the the coordinator session). Counts and probes are the sweep's, not re-checked here. bash -n only checks syntax (reproduced; 3 trips). Exempt it. Guard logic: the strong-tier model builds it, with a probe row showing the true catch still blocks.

Reply to the coordinator with "w1220-17 SHIPPED <sha>", "RULED-OUT <reason>" or "JUDGMENT <question + recommendation>".
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
A file-form shell with noexec set (`bash -n`, `-xn`, `-o noexec`) is not judged, directly or as a job-runner payload. The same option scan let `bash -euo pipefail` and `bash -O extglob` hide the runner; both now block.
<!-- SECTION:FINAL_SUMMARY:END -->
