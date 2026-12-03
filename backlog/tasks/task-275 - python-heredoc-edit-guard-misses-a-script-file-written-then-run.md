---
id: TASK-275
title: 'python-heredoc-edit-guard: misses a script file written then run'
status: Done
assignee:
  - Seyag
created_date: '2026-11-28T16:07:00Z'
labels:
  - hooks
  - guards
dependencies: []
priority: medium
ordinal: 275000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported 2026-11-28 by a peer session: a headless worker in another project did nearly every source edit of one round by writing a rewrite script to a file (`cat > /tmp/x.mjs <<'EOF' … EOF`) and then running it (`node /tmp/x.mjs`), in the same command or a later one. The guard's check 1 only matches inline shapes (`python -c`/`-`, a heredoc piped into python, `node -e`/`-p`/`--eval`), so the two-step form passes. The worker never set the override env var and reported the bypass itself. The current mitigation (worker specs say Edit/Write only) holds only as long as workers comply.

Shape (two halves, both stateless):
- Same command: a heredoc or redirect writing a script file (.py/.mjs/.js/.cjs/.pl) plus an interpreter call on that same path later in the command. Run checks 2 and 3 on the heredoc body.
- Later command: an interpreter run on an existing script file under a temp or scratch dir (`/tmp`, `$TMPDIR`, the session scratch dir). Read the file (size cap, fail-open) and run checks 2 and 3 on its content. The file exists by PreToolUse time, so no write ledger is needed.

Keep check 3's read-modify-write test, so generators that write derived output still pass. Before shipping, replay against local session logs (`tests/replay-hook.sh python-heredoc-edit-guard --since 7`) and sample the new blocks.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Same-command write-then-run of a read-modify-write script blocks; probe cases for node and python
- [x] #2 Later-command run of a temp/scratch script whose content is read-modify-write blocks; a generator script (reads A, writes B) passes
- [x] #3 Fail-open on an unreadable, oversized or missing file; the override env var still bypasses
- [x] #4 Replay over 7 days of session logs, blocked set sampled and recorded in the PR
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:IMPLEMENTATION_NOTES:BEGIN -->
Landed in PR #551 (51dcd21 + review-round commit 54f4b55, merge 52a5ae6). Both halves shipped per the Description's shape: same-command (heredoc/redirect body through checks 2+3) and later-command (existing /tmp/$TMPDIR script read on an fd, 262144-byte cap, fail-open), with check 3's RMW carve intact and the bypass env covering both. One review round (claude-review BLOCK, 9 findings) fixed same-command-written-path skips, one-liner opener runs, $TMPDIR/${TMPDIR} expansion, a lazy helper build, and probe hermeticity; 74 probe rows green. AC #4 replay of the final bytes ran post-merge — see the PR body's AC line for the numbers.
<!-- SECTION:IMPLEMENTATION_NOTES:END -->
