---
id: TASK-184
title: >-
  claude-usage gates file: hardening from #436 review (timeout -k, owner/mode
  check, fallback example)
status: In Progress
assignee:
  - Seyag B
created_date: '2026-11-26T01:50:00Z'
updated_date: '2026-12-03T14:53:00Z'
labels:
  - claude-usage
  - bin
dependencies: []
priority: low
ordinal: 183500
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The #436 claude-review (PASS, lows only) on apply_gates_file in plugins/seyag/bin/claude-usage: (1) `timeout 5` signals only its direct child, so a gates file that traps SIGTERM runs unbounded: pass `-k 1`; a backgrounded grandchild holding stdout keeps the `$(...)` open: document "don't leave background children holding stdout" in the header (and the same for the existing `_CMD` runners, which share the pattern). (2) Before running the gates file, check it is owned by the user (`-O`) and not group- or world-writable; on failure skip it with one note, like the not-executable case. (3) Add a docs/config.md or header example pairing a `_CMD` with its static, since a file-set `_CMD` that fails falls back to the default, not the env static (the accepted slot-rule behaviour). Probe rows for (1) a SIGTERM-trapping file and (2) a group-writable file. The project-scope exec-list entry (`_SYG_CFG_PROJECT_EXEC`, hooks lane) was sent to lane A, not tracked here.

Item (1) done 2026-11-29 in the FASTER TESTS 7/N PR (branch worktree-agent-bft7): all four helper sites run `timeout -k 1 "$cmd_timeout"`. The gates-file site's `-k 1` is pinned by the probe's timeout-argv shim row, and the TERM-trap KILL (exit 137) by a plan CMD row (same `timeout -k 1` form). The header documents the kill rule: TERM goes to the process group, the KILL reliably only to the helper (a forked TERM-ignoring grandchild outlived it on a CI runner, 2026-11-29), so a child that ignores TERM or leaves the group (setsid) can hold the capture open. Items (2) owner/mode check and (3) the `_CMD`+static fallback example stay open.
<!-- SECTION:DESCRIPTION:END -->
