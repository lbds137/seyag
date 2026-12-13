---
id: TASK-423
title: >-
  Session-boundary vocabulary per harness (/clear, /compact, keep) for
  handoff-pick-check and session-pick
status: To Do
assignee: []
created_date: '2026-12-13T22:50:00Z'
labels:
  - hooks
  - agy
dependencies: []
priority: low
type: enhancement
ordinal: 423000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-404 audit (2026-12-13). handoff-pick-check's regex, core.md's Sessions and handoffs section and the pick command assume Claude Code's /clear and /compact. agy has no /compact, and its SessionStart arrives with source hard-coded 'startup' by the adapter, so compaction-recovery branches never run there. Make the boundary vocabulary a per-harness knob that the gate and the pick command read, and let the harness's resume/summary signal be configured or skipped.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A knob names the boundary verbs per harness; handoff-pick-check and the pick command read it, with defaults unchanged on Claude Code
- [ ] #2 On agy, a pick naming a verb the harness lacks is refused with the harness's own verbs listed; probe covers both harnesses
<!-- AC:END -->
