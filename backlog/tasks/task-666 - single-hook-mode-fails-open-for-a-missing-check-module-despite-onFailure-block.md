---
id: TASK-666
title: single-hook mode fails open for a missing check module despite onFailure block
status: In Progress
assignee:
  - seyag
created_date: '2027-01-01T08:39:00Z'
updated_date: '2027-01-01T09:19:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 666000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Single-hook mode fails open for a missing check module even when events.json marks onFailure block. Found during TASK-663 (2027-01-01, worker report): run.sh's single-hook path requires checks/<n>.py to exist before consulting the manifest for onFailure, so a missing module never sets SYG_HOOK_FAIL_CLOSED and the fail-closed rule cannot fire there. Event mode (the production consolidated wiring) is unaffected - its fc_name/BUNDLE_FC come from the manifest regardless. Territory: the task-620/task-626 hook-wiring audit family. Fix shape: consult the manifest for the mark before the module-existence gate, or fold single-hook launches into the same fc_name computation event mode uses; add a run.probe.sh row pinning a marked-but-missing module in single-hook mode.
<!-- SECTION:DESCRIPTION:END -->
