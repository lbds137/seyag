---
id: TASK-581
title: 'statusline: show a readable model name from a user-set table'
status: To Do
assignee: []
created_date: '2026-12-24T07:13:18Z'
labels:
  - bin
  - statusline
dependencies: []
priority: medium
type: enhancement
ordinal: 581000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
plugins/seyag/bin/statusline shows .model.display_name, else .model.id, as it comes. On a lane that serves other models the id can be long, a file path or a bare hash, and a path can hold private folder names. Wanted: an optional table, a file named by an environment setting, that maps a model id to the name shown. Display only: the effort lookup and usage figures keep the exact id. The colour case folds the shown name, so it has to switch to the id (the shown name when the id is empty), or a table name without the family word loses its colour.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 With the setting unset, or the file missing, unreadable or not valid, the shown model name and its colour are what they were
- [ ] #2 An id in the table shows the table name, in the colour its id gives
- [ ] #3 With a table set, an id not in it shows as before, except that an id that looks like a file path or a bare hash shows "local model"
- [ ] #4 The effort lookup and usage figures read the exact id; a row with a table name proves it
- [ ] #5 Card, docs and tests use public model names and made-up paths only
<!-- AC:END -->
