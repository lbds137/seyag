---
id: TASK-547
title: 'statusline: split the script before it grows'
status: Done
assignee: []
created_date: '2026-12-23T05:33:05Z'
updated_date: '2026-12-23T11:46:35Z'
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
- [x] #1 The script is well under the limit and `homes.toml` is unchanged
- [x] #2 A probe row shows that an edit to the sourced file redraws
- [x] #3 Probe rows show that no value of a `PRIVATE`, `COOKIE` or `_PWD` name reaches the cache directory
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #898. The vendor lanes and their cache writers moved unchanged into `plugins/seyag/lib/statusline_lanes.sh`; the script went from 1500 to 1044 lines and `homes.toml` did not change. The reuse check stayed in the script, because it runs before the script knows its real path. The file is in the snapshot, and without it a lane shows its label alone.

All six #885 lows are done: a path outside the snapshot gets its own stat; a render that rewrites its credit cache saves no line; the second git start outside a repository stays, with the reason in a comment and a row for the count; the `iso_epoch` sign; the `ver_after` comment; a symlinked ledger row. The lows of the #898 review are in the carried-lows file.
<!-- SECTION:FINAL_SUMMARY:END -->
