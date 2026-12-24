---
id: TASK-507
title: "delegation driver step: stage a unit's new files before running the tracked-file probes"
status: Done
assignee: []
created_date: '2026-12-21T00:30:00Z'
updated_date: '2026-12-24T09:09:24Z'
labels:
  - skill
dependencies: []
priority: low
ordinal: 507000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Probes that scan tracked files (doc-lint, config-env, hook-wiring and others) never see a unit's new, untracked files, so the driver's local acceptance run passes and the cloud run, which sees the committed tree, goes red. Seen on the TASK-504 part 1 unit (new bin tool and probe: doc-lint and config-env both red in the cloud run, both green locally before the commit). Fix: one sentence in the delegation skill's "When the worker reports" verification step: when the unit adds files, run `git add -N <new paths>` (or commit) before the acceptance and gate commands; and have the spec template's verification-gates section say the same to the worker. Check first whether `git add -N` is enough for `git ls-files` and `git grep` to see the files.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Shipped in #952: one sentence in the delegation skill and one in the spec template. Checked in a scratch repo first: after `git add -N`, `git ls-files` and `git grep` both see the file, and nothing is staged.
<!-- SECTION:NOTES:END -->
