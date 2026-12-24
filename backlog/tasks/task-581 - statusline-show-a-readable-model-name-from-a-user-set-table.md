---
id: TASK-581
title: 'statusline: show a readable model name from a user-set table'
status: Done
assignee: []
created_date: '2026-12-24T07:13:18Z'
updated_date: '2026-12-24T08:04:00Z'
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
- [x] #1 With the setting unset, or the file missing, unreadable or not valid, the shown model name and its colour are what they were
- [x] #2 An id in the table shows the table name, in the colour its id gives
- [x] #3 With a table set, an id not in it shows as before, except that an id that looks like a file path or a bare hash shows "local model"
- [x] #4 The effort lookup and usage figures read the exact id; a row with a table name proves it
- [x] #5 Card, docs and tests use public model names and made-up paths only
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Shipped in #947 (6856b8e1): SYG_STATUSLINE_MODEL_NAMES names a JSON object that maps ids to names. The exact id is looked up first, then the id without its bracket tags.
- `local model` needs a table: with the setting unset, or the file damaged, a path id shows as it came.
- A path-like display name shows `local model` too, even when the id is ordinary.
- Also fixed: a backslash in a shown name printed the colour code after it as text.
- The review lows are carried in the lows file.
<!-- SECTION:NOTES:END -->
