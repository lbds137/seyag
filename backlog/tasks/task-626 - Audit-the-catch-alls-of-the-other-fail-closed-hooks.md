---
id: TASK-626
title: Audit the catch-alls of the other fail-closed hooks
status: To Do
assignee: []
created_date: '2026-12-27T19:36:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 626000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
0.12.19 lets an exception out of check() block for fail-closed hooks, and removed the catch-alls in the recursive-rm, discard, force-push and push-tree judges. The other fail-closed hooks' own catch-alls are unaudited. A missing module or a SyntaxError still fails open by design (lib/fail_closed.py).
<!-- SECTION:DESCRIPTION:END -->
