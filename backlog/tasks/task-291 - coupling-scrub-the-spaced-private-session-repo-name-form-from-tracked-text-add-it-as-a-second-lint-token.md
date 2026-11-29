---
id: TASK-291
title: >-
  coupling: scrub the spaced private session/repo name form from tracked text;
  add it as a second lint token
status: Done
assignee: []
created_date: '2026-11-29T18:20:00Z'
updated_date: '2026-11-29T18:36:00Z'
labels:
  - coupling
  - lane-a
dependencies: []
priority: medium
ordinal: 291000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #493 claude-review low 1: TASK-289 scrubbed the hyphenated repo-name token, but the space-separated form (the owner's private session name, same words) still appears in tracked backlog text, and coupling-lint's fixed-string grep cannot match it. Token kept off this public store: the filing session's gitignored fold ledger records it (TASK-291 line). Sites at filing (11-29): backlog tasks 177, 263, 264, 266 (git grep -i, positive-controlled by the count at filing). Filed rather than carried: it names a private session, which the repo's CLAUDE.md forbids in new tracked text.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Every tracked mention rewritten to a neutral phrase (e.g. 'the canonical upstream's session')
- [x] #2 coupling-lint flags the spaced form, positive-controlled on a fixture; any vendored hit licensed by path
- [x] #3 bash tests/store-lint.sh and the coupling probe green
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in the TASK-291 PR: 7 mentions in tasks 177/263/264/266 rewritten to the canonical upstream's (lane-B) session; the spaced token joins coupling-lint TOKENS (-F -i, so any case); store-lint.probe case f positive-controls it with a capitalized hit. No vendored hit, so no allowlist line.
<!-- SECTION:NOTES:END -->
