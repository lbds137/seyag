---
id: TASK-292
title: >-
  Guard: block a git push to a branch whose rules require a pull request (admin
  bypass lands it silently)
status: To Do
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
- [ ] #1 A push whose destination branch has a pull_request rule is blocked with a message naming the branch, the rule source and the bypass
- [ ] #2 Exempt: every commit in remote..local touches only backlog/** (owner ruling 2026-11-19, CLAUDE.md How changes ship); decide whether it also re-runs the store lint and record why
- [ ] #3 Bypass: a SYG_ALLOW_DIRECT_PUSH=1 assignment in the push's own command prefix
- [ ] #4 Silent: unprotected branch, the scratch-branch prefix, delete, tag-only, dry-run; gh failure follows the recorded fail direction
- [ ] #5 Ships with its toggle and knobs.tsv rows; probe covers each case above; replay-hook.sh blocked set sampled
<!-- AC:END -->
