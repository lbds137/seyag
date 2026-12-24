---
id: TASK-574
title: launch-record warns about mixed families on provider-prefixed Claude ids
status: To Do
assignee: []
created_date: '2026-12-24T01:01:00Z'
labels:
  - hooks
dependencies:
  - TASK-571
priority: medium
ordinal: 574000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`family_of` in `hooks/launch-record.sh` knows a Claude id only by a leading `claude-` or by the text before a `/`. An id such as
`us.anthropic.claude-…` (the Bedrock form) comes out as `unknown`.

Run on 2026-12-23 at 5b5bf01b, no base URL set, two cases:
- both slots `us.anthropic.claude-…`: `hybrid: true`, and the warning "This session's model slots mix provider families: haiku (unknown), model (unknown)";
- one slot `claude-…`, one `us.anthropic.claude-…`: the same warning for the prefixed slot.

The control with two `claude-…` ids is silent. So a session set up with such ids gets a false warning at every start.

TASK-571 adds `hooks/lib/model_id.py`, which recognizes these forms; launch-record could use it.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Slots that all name Claude models, in any documented provider form, give family `anthropic` and no warning
- [ ] #2 A real mix still warns, and the rows of launch-record's probe pass unchanged
<!-- AC:END -->
