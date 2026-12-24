---
id: TASK-582
title: 'knobs: SYG_PR_BODY_DOC_PATHS and SYG_PR_BODY_TASK_PATHS carry the path flag but hold repo-relative paths'
status: To Do
assignee: []
created_date: '2026-12-24T11:25:00Z'
updated_date: '2026-12-24T11:25:00Z'
labels:
  - config
  - pr
dependencies: []
priority: low
ordinal: 582000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found while measuring TASK-78. In plugins/seyag/config/knobs.tsv both rows carry the `path` flag, which means the value selects a filesystem path on this machine, so a project's .claude/seyag.toml may not set them. Their only use is as path arguments to `git ls-tree` on SYG_PR_BODY_BASE_REF (hooks/lib/checks/pr-body-ref-gate.py, hooks/pr-body-ref-gate.sh), so they name folders inside the repo and are per-project by nature. Two project settings files on one machine set them in their env block instead.

Work: drop the flag from both rows, regenerate docs/config.md, and add a probe row showing that a project file can set each one. Check the other `path` rows for the same mistake first.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A project .claude/seyag.toml can set both knobs, and pr-body-ref-gate uses the values
- [ ] #2 Every other row with the path flag is checked, and any other repo-relative one is fixed or listed here
<!-- AC:END -->
