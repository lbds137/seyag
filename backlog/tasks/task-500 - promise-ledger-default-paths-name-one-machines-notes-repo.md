---
id: TASK-500
title: >-
  promise-ledger-check: the default ledger path regex names one machine's notes
  repo
status: To Do
assignee: []
created_date: '2026-12-20T15:12:00Z'
labels:
  - hooks
dependencies: []
priority: low
ordinal: 500000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The default of SYG_LEDGER_PATH_RE (promise-ledger-check.sh, knobs.tsv, docs/config.md) includes a machine-specific role-file folder, licensed in tests/coupling-allowlist.txt by TASK-37. Make the default generic and set the old path in the owner's settings in the same rollout, so the hook's behaviour on that machine does not change. The licence lines then go.
<!-- SECTION:DESCRIPTION:END -->
