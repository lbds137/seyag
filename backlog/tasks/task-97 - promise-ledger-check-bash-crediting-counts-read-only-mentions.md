---
id: TASK-97
title: >-
  promise-ledger-check: Bash crediting counts read-only mentions with stderr
  redirects
status: Done
assignee: []
created_date: '2026-11-22T18:25:00Z'
updated_date: '2026-12-20T09:32:00Z'
labels:
  - stop-hook
dependencies: []
priority: medium
ordinal: 97000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`promise-ledger-check.sh`'s `BASH_WRITE_RE` matches `>>?` inside `2>&1` and `2>/dev/null`, so a read-only Bash mention of a ledger path with a stderr redirect credits as a filing.

Fix: switch `promise-ledger-check.sh` to `turn_scan.bash_write_targets` and add a probe case in `plugins/seyag/hooks/promise-ledger-check.probe.sh`. Found by the TASK-58 grounding.

Also: its `TRACKER_CLI_RE` scans the raw command, so `grep -rn "backlog task create" …` or a `git commit -m` mentioning it credits as a filing. Switch it to `lesson-claim-check.sh`'s `is_tracker_filing` over `turn_scan.command_argvs`, which checks command position after runner unwrap.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
First half shipped at 66c25c47 (gemma unit sy-97 via PR #729): promise-ledger-check no longer credits a stderr redirect as a ledger write. Open: the second half — TRACKER_CLI_RE still scans the raw command (promise-ledger-check.sh:110/:154); switch to is_tracker_filing over turn_scan.command_argvs.
2026-12-15 (Seyag, fleet CLAIM-STALE): released to To Do, not resumed: medium priority, and the owner's 12-15 run scope is highs only. Premise re-checked on origin/main 6d009cbf: `plugins/seyag/hooks/promise-ledger-check.sh` still defines `TRACKER_CLI_RE` (L110) and `is_ledger_write` still calls `TRACKER_CLI_RE.search(cmd)` on the raw command (L154), so the second half is open. Fix shape unchanged; `is_tracker_filing` lives in `lesson-claim-check.sh` (L120), so moving it into `hooks/lib/turn_scan.py` beside `command_argvs` lets both hooks share one copy. Resume = delegation-skill unit, cloud gate (cloud-test is up as of 12-15).

12-20 (Seyag): second half shipped in #803 (0.3.346). The fix shape above was rejected by measurement: is_tracker_filing over command_argvs rejects 3581 of 5400 commands the old regex matched in 30d of logs (any backslash or #). Shared turn_scan.has_tracker_filing searches the quote/heredoc-stripped view instead (rejects 184). Review lows carried in docs/local/next-pr-lows.md.
<!-- SECTION:NOTES:END -->
