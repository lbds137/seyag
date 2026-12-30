---
id: TASK-292
title: >-
  Guard: block a git push to a branch whose rules require a pull request (admin
  bypass lands it silently)
status: Done
assignee: []
created_date: '2026-11-29T20:26:00Z'
labels:
  - guard
  - hook
dependencies: []
priority: medium
ordinal: 292000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Handed over from the machine platform session (its TASK-422; generic, so it belongs here). GitHub accepts a push to a ruleset-protected branch from an account with an admin bypass, printing only 'Bypassed rule violations ... Changes must be made through a pull request', so a session can skip a repo's PR rule without noticing. Live probe (2026-11-29, relayed): this repo's main carries pull_request + required_status_checks + linear history from ruleset 'Repo standard'.

Design inputs (relayed, verify against code before building): resolve each refspec's destination ref (no refspec: upstream / push.default); lib/push_tree.py and lib/shell_state.py exist and already walk pushes (checked: both tracked). Rules via 'gh api repos/O/R/rules/branches/B', cached per (repo, branch); any rule with type == pull_request is a hit. Skip deletes, tag-only pushes, -n/--dry-run, and the cloud-test/* scratch-branch prefix (make the skip list configurable). Fail direction on gh/network error: lean fail-open with a one-line note (the server ruleset is the backstop); decide and record. Premise correction: the push that prompted the ask (b20e41d, one backlog-only commit to main) was the sanctioned path, so the exemption below must pass it.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A push whose destination branch has a pull_request rule is blocked with a message naming the branch, the rule source and the bypass
- [x] #2 Exempt: every commit in remote..local touches only backlog/** (owner ruling 2026-11-19, CLAUDE.md How changes ship); decide whether it also re-runs the store lint and record why
- [x] #3 Bypass: SYG_ALLOW_DIRECT_PUSH=1 in the environment of the push (git-hooks/pre-push; a hook cannot tell a prefix from an export, so both count; env only, never config; reworded 2026-12-19 for the pre-push layer per the coordinator review)
- [x] #4 Silent: unprotected branch, the scratch-branch prefix, delete, tag-only, dry-run; gh failure follows the recorded fail direction
- [x] #5 Ships with its toggle and knobs.tsv rows; probe covers each case above with real pushes to a local bare remote; a read-only run over the last 14 days of direct commits to the default branch of each protected repo lists what would have blocked, sent to the coordinator (reworded 2026-12-19: no replay-hook at this layer)
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #792 (merge 92e804b3, release 0.3.335) at the git pre-push layer, not as a PreToolUse hook (the coordinator review): `plugins/seyag/hooks/lib/prepush_direct.py`, called from `git-hooks/pre-push`. Dispositions: AC#2 exemption reuses `change-class ledger` (TASK-295) as the single declaration (policy read at the advertised remote tip; synthetic `backlog/**` default when a repo has no [ledger] table); the store lint is not re-run by this guard, the pre-push backlog lint already runs ahead of it. AC#4: `--dry-run` is judged too (a hook cannot tell it apart; recorded as a known bound); fail direction = block on the default branch when rules are unreadable, pass with a note elsewhere. AC#5: probe `tests/prepush-direct.probe.sh` (39 rows, real pushes); the 14-day false-positive run was sent to the coordinator: only one other repo on this machine would have blocked (21 of 37 direct commits), resolved by a [ledger] table in that repo. Review: round 1 BLOCK (force-push rewind/rewrite took the exemption) fixed in 759700b2; round 2 PASS with six lows carried in docs/local/next-pr-lows.md. Follow-ups: TASK-470 (--no-verify / core.hooksPath tampering), TASK-471 (husky repos); TASK-132 overlap left alone.
<!-- SECTION:FINAL_SUMMARY:END -->
