---
id: TASK-658
title: 'role-file-size-guard does not judge a w command in a non-in-place sed'
status: To Do
assignee: []
created_date: '2026-12-31T20:50:00Z'
labels:
  - hooks
dependencies: []
priority: low
ordinal: 658000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`sed 's/a/b/w roles/x.md' f` and `find … -exec sed -n 'w roles/x.md' {} \;` write a role file and pass the guard (run at af381642: exit 0 for both, exit 2 for the same `find` with `-i`). Without `-i` the guard does not read the `sed` script on any path: the writer path, `find -exec` and `xargs`. The guard is a size limit, so the cost is an oversized role file, and the shape is unusual.

Fix shape: a non-in-place `sed` whose script `--sandbox` rejects and whose text names a role folder is unverifiable. Keep `r` and `e` on other files allowed. Surfaced by the #1047 review.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A `w` or `s///w` into a role file blocks on all three paths without `-i`
- [ ] #2 A non-in-place `sed` that writes no role file still passes
<!-- AC:END -->
