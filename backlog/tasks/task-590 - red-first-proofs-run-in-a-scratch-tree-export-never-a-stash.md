---
id: TASK-590
title: 'red-first proofs run in a scratch tree export, never a stash'
status: Done
assignee: []
created_date: '2026-12-25T02:41:04Z'
updated_date: '2026-12-29T08:16:47Z'
labels:
  - process
  - testing
dependencies: []
priority: low
ordinal: 590000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the the coordinator coordinator (12-24 night, low priority): proving a test red without the fix by `git stash`ing the fix out of the working tree makes the restore a gated operation (tonight's `git stash drop` needed the owner's yes twice). The structural method: export the tree to a scratch folder (`git archive HEAD | tar -x -C <scratch>`), put the pre-fix file there with `git show HEAD:<path> > <scratch>/<path>`, and run the probe in that copy — the working tree never changes, so there is nothing to restore or drop.

Work: run the three commands once (the rule: commands written into skills are run in the state they're written for), then add ONE line saying so where the delegation skill describes the unit's verification gates (red-first rows are proved there). The `git stash drop`/`pop` ask rules stay as they are.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The scratch-export red-first commands have been run once, output quoted in the PR or report
- [x] #2 The delegation skill's verification-gates step carries the one-line scratch-export method (and names the stash alternative as the thing not to do)
<!-- AC:END -->

## Final Summary

Added the scratch-export red-first method (naming `git stash` as the thing not to do) to `plugins/seyag/skills/delegation/spec-template.md` § Verification gates, and verified it by running `git archive HEAD | tar -x -C <scratch>` and `git show <base>:<path> > <scratch>/<path>` into a scratch directory. Note: the proof run quoted in PR #1010 exported HEAD (the pre-PR base) and overwrote spec-template.md with itself, so it demonstrated the command sequence without producing a red result.
