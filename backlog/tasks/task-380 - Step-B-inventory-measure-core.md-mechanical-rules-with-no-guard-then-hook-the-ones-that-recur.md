---
id: TASK-380
title: >-
  Step B inventory: measure core.md mechanical rules with no guard, then hook
  the ones that recur
status: To Do
assignee: []
created_date: '2026-12-08T20:55:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 380000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
core.md rules with a mechanical trigger and no blocking guard (2026-12-08 sweep of `plugins/seyag/hooks/*.sh` and the user settings ask/deny lists):

1. a `sed` replacement containing a literal `&&` (§ Presence-then-test);
2. `git push --force` / `--force-with-lease` outside `fixup-push` (§ Safety);
3. ask-first `git reset` / `restore` / `clean` / path checkout (the global ask-first list; also an unasked `reset --soft` in a stale-based worktree that silently reverted an index);
4. `git add -A` / `commit -a` in repos other sessions also write (§ Safety; needs a configurable shared-repo list);
5. `PIPESTATUS[0]` read after a multi-stage pipe (§ Lossy steps).

`git stash pop` is already a settings ask rule.

The sweep is not yet positive-controlled: guards written as regexes, `bin/` wrappers and project settings were not searched. Do that first. Then count each trigger shape in a 7-day replay corpus, with the build threshold fixed BEFORE counting (status-claim-cite's 0/4,988 is the precedent for not building).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each candidate has a positive-controlled guard search and a 7-day replay count against a threshold recorded before counting
- [ ] #2 Each candidate over the threshold ships as its own PR: hook, components.tsv toggle, probe, sampled replay FP rate in the body, and a core.md cut of only the prose it enforces (net negative bytes)
- [ ] #3 Each candidate under the threshold is recorded as ruled out with its count
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Design traps: a reset guard must pass the delegation step-0 `git reset --hard`; a force-push guard must pass `fixup-push`; decide what an ask-type hook does in a headless worker.
<!-- SECTION:NOTES:END -->
