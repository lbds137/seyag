---
id: TASK-503
title: 'architecture practice step 1: a reviewer agent definition and three checklists'
status: Done
assignee: []
created_date: '2026-12-20T16:45:00Z'
updated_date: '2026-12-20T23:40:00Z'
labels:
  - architecture
  - agents
dependencies:
  - TASK-501
priority: high
ordinal: 503000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`agents/reviewer.md` plus three checklists beside it (architecture, security, correctness), from the approved design's draft. Small PR, with an Opus review.

- The reviewer reads committed state, writes one findings file and nothing else. Tools: Read, Grep, Glob, Bash, Write, Edit; no model line, so the launch call picks it.
- The definition carries the evidence rules (observed / code-reading / inference, a positive control for every absence claim, "if you would write 'not checked', check it") and a fixed findings format.
- The per-review brief keeps scope, refs, folder, private areas, siblings and which checklist.
- Checklists and body are plain text, so other harnesses can paste them.

The shell limit is by instruction only at this step. A hook that enforces it is a later step, after three probes (the `agent_type` string for a plugin agent; whether the hand-back tool survives a `tools:` list; whether a limited agent still gets the deferred connector list).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

Shipped: #812 (0.3.353) and fix-up #814 (0.3.355: description matches its tools, injection rule allows the brief, no-network, private marker, scratch fallback, pinning probe). Eight review lows carried (scratch name per run, probe pins, durations row, checklist wrap, hook enforcement of the shell and network limits).
