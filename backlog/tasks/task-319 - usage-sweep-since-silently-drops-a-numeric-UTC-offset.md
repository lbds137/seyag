---
id: TASK-319
title: usage-sweep --since silently drops a numeric UTC offset
status: In Progress
assignee:
  - Seyag B
created_date: '2026-11-30T21:55:00Z'
updated_date: '2026-12-02T01:39:00Z'
labels:
  - bug
  - bin
dependencies: []
priority: medium
ordinal: 319000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found 2026-11-30 (relayed): plugins/seyag/bin/usage-sweep --since 'YYYY-MM-DDT15:00-05:00' is read as 15:00Z, shifting the window 5 h with no warning (a silently wrong answer). Expected: honour the offset, or refuse the input with a clear error. Add a probe row in tests/usage-sweep.probe.sh for an offset timestamp (red first). Cheap riders for the same PR if they fit: (a) no session filter (e.g. --session ID); (b) symlinked transcript dirs are not followed. A caller currently works around both by copying a session's files into a temp projects dir. Lane B area (bin/**).
<!-- SECTION:DESCRIPTION:END -->
