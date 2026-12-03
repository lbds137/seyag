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

The owner approved (via Deck, 2026-12-03 17:25): "Yes, draft the table (Recommended)". Draft the per-project versioning table for her review; for each project give: the scheme, why, what triggers a change (e.g. Machloket's January launch), and where the notes live. Context: she likes consistency, but some projects may need to version differently — the table is where the nuance lands.

## Split (seyag is public)

- Generic part — the shared default (semver; the PR completing each batch bumps the version and writes the notes, per the versioning skill) plus how to record a one-line written exception per differing project — goes in the versioning skill (seyag).
- The per-project table names private projects: draft it in dev-docs, NOT seyag.
- The owner reviews the table before any repo changes.

## Inventory (Deck, 2026-12-03 17:25; package.json/pyproject/plugin.json + tag counts)

- tzurot: 3.0.0-beta.255, 341 tags
- leket: 0.20.48, 61 tags
- seyag: 0.3.267, 0 tags, has a CHANGELOG
- etzah-mcp-server: 4.0.0 -> 5.0.0, first tag v5.0.0 (ruled 2026-12-03), has a CHANGELOG
- machloket-server 1.0.0 / machloket-client 0.2.0: 0 tags
- deck-platform: unversioned
- yagpdb-custom-commands: 1 tag

Priority: medium, after TASK-344 (or during a 342A PR-wait gap).
