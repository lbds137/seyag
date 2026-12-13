---
id: TASK-424
title: Hook message text names Claude Code-only tools without the agy path
status: To Do
assignee: []
created_date: '2026-12-13T22:50:00Z'
labels:
  - hooks
  - agy
dependencies: []
priority: low
type: enhancement
ordinal: 424000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-404 audit (2026-12-13). Block and reminder text tells the session to call tools agy lacks, with no alternative: handback-live-task-gate.sh (load TaskStop via ToolSearch, then TaskStop) and dispatch-posture-gate.sh (the Agent tool with subagent_type seyag:implementer). pr-monitor-reminder already has a PATH B for reduced toolsets; follow that shape. Probes pin message text, so each wording change carries its probe edit.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Each listed message names the agy equivalent (manage_task kill; invoke_subagent) or a toolset-neutral instruction, under --harness agy or in both
- [ ] #2 Probe rows pin the new text; a git grep for Claude-only tool names in hook message text is recorded with the remaining hits dispositioned
<!-- AC:END -->
