---
id: TASK-346
title: >-
  Draft per-project versioning table for owner review (generic default in
  versioning skill, table in dev-docs)
status: To Do
assignee: []
created_date: '2026-12-03T22:20:00Z'
labels: []
dependencies: []
priority: medium
ordinal: 346000
---



## Ask (owner-approved draft)

The owner approved (via Deck, 2026-12-03 17:25): "Yes, draft the table (Recommended)". Draft the per-project versioning table for her review; for each project give: the scheme, why, what triggers a change (e.g. a scheduled launch window), and where the notes live. Context: she likes consistency, but some projects may need to version differently — the table is where the nuance lands.

## Split (seyag is public)

- Generic part — the shared default (semver; the PR completing each batch bumps the version and writes the notes, per the versioning skill) plus how to record a one-line written exception per differing project — goes in the versioning skill (seyag).
- The per-project table names private projects: draft it in dev-docs, NOT seyag.
- The owner reviews the table before any repo changes.

## Inventory (Deck, 2026-12-03 17:25)

Deck's message carries the per-project inventory (installed version + tag count for each project, read from package.json/pyproject/plugin.json and git tags). Private project names stay out of this public store: read the data from Deck's message or the dev-docs draft table; this task tracks the work, not the data.

Priority: medium, after TASK-344 (or during a 342A PR-wait gap).
