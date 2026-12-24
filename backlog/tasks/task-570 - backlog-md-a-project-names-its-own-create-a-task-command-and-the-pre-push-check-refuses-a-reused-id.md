---
id: TASK-570
title: >-
  backlog-md: a project names its own create-a-task command, and the pre-push
  check refuses a reused id
status: Done
assignee: []
created_date: '2026-12-23T23:18:00Z'
updated_date: '2026-12-24T04:46:00Z'
labels:
  - skills
  - hooks
dependencies: []
priority: medium
ordinal: 570000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Asked for by another session on this machine. `backlog task create` numbers a new task from the files in its own checkout, so two clones, or two worktrees with unpushed tasks, hand out one id twice. That session reports about ten renumberings in 30 days (its count, not checked here). The skill's § *Preventing ID collisions across parallel lanes* covers this with prose only, and says a stale branch still passes the pre-push lint.

Two parts:

1. **A setting**, suggested name `SYG_TASK_NEW_CMD`, the twin of `SYG_TASK_CLAIM_CMD` (TASK-258): called as `CMD "TITLE" [create options]`, it prints the new id and the file. When set, the skill says to file tasks with it instead of `backlog task create`, and SessionStart advertises it beside the claim line. Unset: today's text.
2. **A push check** in the plugin's own `pre-push` hook: refuse a push that adds a task file whose id the integration branch already holds under another file name. This closes the stale-branch gap the skill names.

Not in this task: the create command itself. The requesting session has one, not merged yet: it fetches origin, takes the highest id over every branch and working tree of every clone on the machine, reserves it under one lock in a ledger outside the clones, and lets the CLI write the file. Whether the plugin should ship it is decided once it is merged and has run for a while; they will send the commit. It also prints open tasks that name the same tool, and never stops on that list (reported right in 35 of 102 cases).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 With the setting set, SessionStart prints one line naming the command, and the skill says to use it; unset, the output is unchanged; a value with a line break is ignored, as for the claim command
- [x] #2 The setting has its rows in `knobs.tsv` and `docs/config.md`
- [x] #3 A push that adds a task under an id the integration branch holds under another file name is refused, naming both files; a retitled task (same id, old file removed) passes
- [x] #4 The push check has an off switch
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in #937 (main 274f060b). A new id is looked up on the integration branch the remote names, after a fetch; a task main merged and then renamed passes, because main's history held the branch's file name. SYG_PRE_PUSH_TASK_ID_CHECK=0 turns the check off. The create command stays out of the plugin until it has run for a while, as the description says. Known gaps are in the hook's header.
<!-- SECTION:NOTES:END -->
