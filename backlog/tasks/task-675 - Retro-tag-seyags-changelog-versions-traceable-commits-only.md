---
id: TASK-675
title: Retro-tag seyag's changelog versions (traceable commits only)
status: In Progress
assignee:
  - seyag
created_date: '2027-01-01T18:00:00Z'
updated_date: '2027-01-01T21:43:00Z'
labels: []
dependencies: []
priority: medium
type: chore
ordinal: 673000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
One annotated tag per seyag version whose commit can be traced from plugin.json's history. Scope answer (owner pick via the coordinator, 2027-01-01 12:42 EST): seyag only — the other never-tagged candidates' old numbers predate the owner's projects.

Method (the coordinator, 12:53 EST; full recipe in the private notes repo's versioning plan):
1. Walk plugin.json's version-line history (git log -p) and map each version string to the commit that set it; make the list first.
2. Skip versions whose commit cannot be traced.
3. Annotated tag vX.Y.Z at that commit, dated to the commit itself (GIT_COMMITTER_DATE taken from the commit).
4. Dry-run the tag list against the history before any push; check .github/workflows/ has no tag-triggered workflow (a retro push would fire one); push in one go.

Evidence 2026-12-03: seyag had 0 tags with 246 plugin.json-touching commits; no tag-triggered workflows in the candidate repos. Verify nothing here assumes a tag count of zero.
<!-- SECTION:DESCRIPTION:END -->
