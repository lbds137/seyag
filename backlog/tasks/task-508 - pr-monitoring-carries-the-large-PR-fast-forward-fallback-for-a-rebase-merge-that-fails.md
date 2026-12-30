---
id: TASK-508
title: >-
  pr-monitoring carries the fast-forward fallback for a rebase merge that fails
  with "can't be rebased"
status: Done
assignee: []
created_date: '2026-12-21T01:15:00Z'
updated_date: '2026-12-23T06:53:00Z'
labels:
  - skill
  - generalization
dependencies: []
priority: medium
ordinal: 508000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by the the coordinator session (owner's ruling relayed second-hand, 12-20): a fallback another project documents in its own git-workflow skill belongs in the shared `pr-monitoring` skill. When the rebase merge of a PR fails with `GraphQL: This branch can't be rebased (mergePullRequest)` (seen on very large PRs): (a) the rebase merge is tried first, so the review gate has already fired; (b) `git fetch`, check the base is an ancestor of the head (`git merge-base --is-ancestor`), and use `--ff-only`; (c) push the head to the base as a fast-forward, never a force, and GitHub then closes the PR as merged. The same error has a second cause: a merge commit in the head's history (see TASK-264); the fallback does not apply there, so the skill names how to tell the two apart (look for merge commits in `base..head` first). Repo-specific release steps stay in the source project. Source for the wording: that project's git-workflow skill, section on large PRs (the the coordinator session has the pointer).

Probe: a skill-text probe pinning the new section's anchors, as the other skill probes do; run the fallback commands once in a scratch repo (a head that has the base as an ancestor fast-forwards; a head with a merge commit is refused by the ancestor check) before the text ships.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in #888. Two premises in the description were wrong. The ancestor check does not refuse a head that merged the base in, because the base is an ancestor of that head too; the count of merge commits in `base..head` is what stops it. And the push is a plain `git push`, with no `--ff-only`: the server refuses a push that is not a fast-forward. The push also bypasses a base rule that requires a pull request, so the block reads the base's rules, stops on such a rule, and goes on only with the owner's yes (`SYG_ALLOW_DIRECT_PUSH=1`). The guard's remaining gaps are TASK-548.
<!-- SECTION:NOTES:END -->
