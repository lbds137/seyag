---
id: TASK-11
title: 'versioning/pr-monitoring: close the draft-then-cite race'
status: Done
assignee: []
created_date: '2026-11-19T14:23:00Z'
updated_date: '2026-12-02T11:26:00Z'
labels:
  - skills
dependencies: []
priority: medium
ordinal: 40
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The draft-then-cite flow (open draft, push the changelog cite, flip ready) raced once: push
and ready within ~1s left the surviving review run on the push's draft payload, so automerge
skipped; close/reopen fixed it. Fix in the versioning or pr-monitoring skill: after the cite
push, flip ready only once that push's review run has started — or open non-draft with the
cite predicted from the newest issue/PR number (the flow that worked since). Also: the
post-merge watcher should report "automerge skipped on a green PR" as its own sentinel rather
than a generic CI-complete state.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in 00c1108 (0.3.186): plugins/seyag/skills/versioning/SKILL.md:29-30 documents both predicting the PR number to open non-draft and waiting for the cite push's review run before `gh pr ready`; plugins/seyag/bin/pr-ci-wait and plugins/seyag/skills/pr-monitoring/SKILL.md:90 emit and document the `CI_GATE_AUTOMERGE_SKIPPED` sentinel with tests in tests/pr-ci-wait.probe.sh. Verified 2026-12-02 (Seyag B).
<!-- SECTION:NOTES:END -->
