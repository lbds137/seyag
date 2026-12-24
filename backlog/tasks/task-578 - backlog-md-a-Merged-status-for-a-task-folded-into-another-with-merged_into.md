---
id: TASK-578
title: 'backlog-md: a Merged status for a task folded into another, with merged_into'
status: To Do
assignee: []
created_date: '2026-12-24T02:28:00Z'
labels:
  - skills
  - bin
  - rules
dependencies: []
priority: medium
ordinal: 578000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Asked for by another session on this machine. A task folded into another task of the same store is neither done nor ruled out. Proposed: status `Merged` plus a frontmatter line `merged_into: TASK-N`. The asking session has a reference implementation with tests and offers its case list.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 The core rule on dispositions and the backlog-md skill name the state beside shipped, obsolete, ruled out and deferred
- [ ] #2 backlog-lint: a Merged task names a parent that exists in the same store (live, completed or archived), and the chain does not loop; a store that does not declare Merged is unaffected
- [ ] #3 Readers that ask whether a blocker is finished follow the parent and do not take Merged as finished; a missing parent or a loop never clears a blocker
<!-- AC:END -->
