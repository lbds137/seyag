---
id: TASK-578
title: 'backlog-md: a Merged status for a task folded into another, with merged_into'
status: Done
assignee: []
created_date: '2026-12-24T02:28:00Z'
updated_date: '2026-12-24T05:43:00Z'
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
- [x] #1 The core rule on dispositions and the backlog-md skill name the state beside shipped, obsolete, ruled out and deferred
- [x] #2 backlog-lint: a Merged task names a parent that exists in the same store (live, completed or archived), and the chain does not loop; a store that does not declare Merged is unaffected
- [x] #3 Readers that ask whether a blocker is finished follow the parent and do not take Merged as finished; a missing parent or a loop never clears a blocker
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in #939 (bb7837d0). Criterion 3: no code in the plugin asks whether a blocker is finished (searched bin and hooks for blocked_on and merged_into, and read each script that opens the store), so it is met by the backlog-md skill's rule for waits and by follow_merged in plugins/seyag/bin/backlog-lint, which a reader can import. A store with no statuses list counts as not declaring Merged.
<!-- SECTION:NOTES:END -->
