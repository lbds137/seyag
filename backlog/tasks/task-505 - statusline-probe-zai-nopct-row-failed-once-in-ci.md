---
id: TASK-505
title: statusline probe row 'matrix default zai-nopct' failed once in CI
status: Done
assignee: []
created_date: '2026-12-20T23:40:00Z'
labels:
  - flaky-probe
dependencies: []
priority: low
ordinal: 505000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
On PR #814 (a change that touches no statusline file) CI shard 2/3 failed the statusline probe row `matrix default zai-nopct` (`starts=0`, rendered line shows a z.ai 5h reset time); a rerun of the failed job passed, and the cloud-test run of the same tree was green. Cause not found: the row may depend on the wall clock (the reset time shown) or on timing of the detached sibling start. Next step: replay the row at varied clock times and under load to see which input flips it; if neither, record it as environment flake. Failed log is not kept; the next occurrence should save the full probe output first.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

Same family as TASK-440, reproduced. With no cache, one render started two refreshes: its own, and a second from the `--line` fallback. When the second landed late, it overwrote the cache this row had just written, giving the reported `starts=0` with a reset time. A render now starts at most one refresh, and the probe waits until every refresh has exited before it changes the cache.
