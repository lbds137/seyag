---
id: TASK-622
title: 'clock-stamp-bash-guard: redirect-paths ignores the default paths file'
status: To Do
assignee:
  - Seyag
created_date: '2026-12-27T16:25:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 622000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported by another session, 2026-12-27, seen on 0.12.15: with `redirect-paths` configured and the paths file in its default place, an append carrying a time 40 minutes ahead returned rc=0 (their run; not re-run here). Reading the code agrees: `hooks/clock-stamp-bash-guard.sh:70` passes only the commands file on, while `hooks/clock-stamp-guard.sh:137` fills in the default paths file.

- [ ] Fill in the same default for the paths file as clock-stamp-guard.sh does.
- [ ] A probe row with SYG_CLOCK_STAMP_PATHS_FILE unset.
<!-- SECTION:DESCRIPTION:END -->
