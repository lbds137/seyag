---
id: TASK-609
title: >-
  Role-file size guard: stop a write that would push a role file over its
  session-start limit
status: To Do
assignee: []
created_date: '2026-12-27T14:02:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 609000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A hook that refuses a write which would take a role file over its limit, measured as claude-role --size measures it, with the limit a setting. It covers edit-tool writes and writes made through the shell (sed -i, redirects). claude-role already caps the writes it makes itself; no hook found that judges direct ones (check before building). Ships with its own toggle.
<!-- SECTION:DESCRIPTION:END -->
