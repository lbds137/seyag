---
id: TASK-475
title: A held live checkout refuses a fast-forward
status: Done
assignee: []
created_date: '2026-12-19T22:20:00Z'
updated_date: '2026-12-23T21:15:23Z'
labels:
  - guards
dependencies: []
priority: medium
ordinal: 475000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A hold on the live checkout (do not pull until told) exists only as prose in a role note, and the live-checkout guard allows `git pull --ff-only`, so one command deploys the held releases to every running session. It happened once: `git pull --ff-only -n` was taken for a dry run, but `-n` is `--no-stat`. Wanted: a hold that can be set and lifted explicitly (a marker carrying a reason), and while it is set, a pull or merge that would move the live checkout is refused with that reason. Cover a pull from a plain terminal if a git hook can do it (check which hook can stop a fast-forward; a PreToolUse guard alone sees only session commands). Ships with its toggle.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 With the hold set, `git pull --ff-only` (with and without extra flags) on the live checkout is refused and names the reason
- [x] #2 With no hold set, pulls behave as before
- [x] #3 Probe rows cover both, and the refusal is seen red first
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #922 (97091ef0). `checkout-hold set REASON` holds a repo's main working tree, `lift` releases it and `status` prints it. The hold is opt-in per checkout; `SYG_ALLOW_LIVE_CHECKOUT=1` still bypasses.

- #1: `live-checkout-guard` refuses a pull or merge in an agent session, and a `reference-transaction` hook refuses it in a plain terminal; both print the reason. The hook refuses the `ORIG_HEAD` update, because by the time the branch ref moves the new files are already written.
- #2: the 237 earlier guard rows pass unedited, and a control row pulls normally with no hold.
- #3: rows cover both, seen red first; refusal rows check file content, status and HEAD.

Known gaps, in the tool's header: an up-to-date pull is refused too; a plain terminal's `reset --hard`, `checkout` and `rebase` are not stopped; a repo-local `core.hooksPath` skips the hook. The review lows are carried for the next same-area PR.
<!-- SECTION:FINAL_SUMMARY:END -->
