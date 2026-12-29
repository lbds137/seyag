---
id: TASK-24
title: 'implementer/delegation docs: flag the unicode-escape transport hazard'
status: Done
assignee: []
created_date: '2026-11-19T14:24:00Z'
updated_date: '2026-12-29T08:16:47Z'
labels:
  - skills
dependencies: []
priority: low
ordinal: 24000
trigger: 'after:2027-01-25'
trigger_note: 'review date; else the next edit of plugins/seyag/skills/delegation'
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The implementer agent doc and the delegation spec template gain one line: `\uXXXX` escapes in
written content can decode in transport, so authored strings must be probed at runtime or
built via character codes. Own small PR.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
W53 review 2026-12-28: still open (agents/ and skills/delegation/ carry no escape-transport line). Deferred to the next delegation-skill edit; rides with TASK-590.
<!-- SECTION:NOTES:END -->

## Final Summary

Added the `\uXXXX` escape-transport hazard warning to `plugins/seyag/agents/implementer.md` (§ Execution contract) and `plugins/seyag/skills/delegation/spec-template.md` (§ Landmines, pointing to `harness-facts.md`), riding the `TASK-624` PR 2 delegation-skill edit.
