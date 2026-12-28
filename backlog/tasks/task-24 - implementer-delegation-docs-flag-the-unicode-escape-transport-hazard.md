---
id: TASK-24
title: 'implementer/delegation docs: flag the unicode-escape transport hazard'
status: Deferred
assignee: []
created_date: '2026-11-19T14:24:00Z'
updated_date: '2026-12-28T12:52:00Z'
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
