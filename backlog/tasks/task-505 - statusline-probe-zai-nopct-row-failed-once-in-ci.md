---
id: TASK-505
title: statusline probe row 'matrix default zai-nopct' failed once in CI
status: To Do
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
