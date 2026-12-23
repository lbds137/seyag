---
id: TASK-547
title: 'statusline: split the script before it grows'
status: To Do
assignee: []
created_date: '2026-12-23T05:33:05Z'
labels:
  - refactor
dependencies: []
priority: medium
ordinal: 547000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`plugins/seyag/bin/statusline` has exactly 1500 lines, the limit in `.github/homes.toml`, since #885. The next change that adds a line fails `homes-check`.

- Move one self-contained part (the reuse check, or the credit and z.ai readers) into a sourced file under `plugins/seyag/lib/`. A sourced file starts no process; it must join the reuse key, because an edit to it has to redraw.
- The start counts and the byte-for-byte output pinned by `tests/statusline-reuse.probe.sh` and `tests/statusline.probe.sh` stay as they are.
- From the #885 review, security: a `SYG_*`, `ZAI_*` or `LC_*` variable whose name holds `PRIVATE` or `COOKIE`, or ends in `_PWD`, still has its value in the saved line's key (a file with mode 0600). Mask those names too.
- The other #885 review lows ride along (the carried-lows file).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The script is well under the limit and `homes.toml` is unchanged
- [ ] #2 A probe row shows that an edit to the sourced file redraws
- [ ] #3 Probe rows show that no value of a `PRIVATE`, `COOKIE` or `_PWD` name reaches the cache directory
<!-- AC:END -->
