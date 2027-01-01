---
id: TASK-675
title: Retro-tag seyag's changelog versions (traceable commits only)
status: Done
assignee:
  - seyag
created_date: '2027-01-01T18:00:00Z'
updated_date: '2027-01-01T21:49:00Z'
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

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Done 2027-01-01 (Seyag): 269 annotated tags v0.1.0..v0.15.0 pushed to origin in one push. Each tag sits at the commit that first set its version line in plugins/seyag/.claude-plugin/plugin.json, or before the R093 rename at 6d0db9ad in plugins/harness/.claude-plugin/plugin.json; GIT_COMMITTER_DATE = that commit committer date. Dry-run before push diffed the local tag list (name + peeled commit + iso date) against the expected 269-row map: clean. Skips: 0.3.163 has a changelog section but no commit in either path history ever set it (walk jumps 0.3.162 to 0.3.164) - untraceable, method step 2. 0.3.359 is a numbering hole (no section, no commit). 131 traceable versions below 0.3.129 are out of scope: the changelog starts at 0.3.129 and the card scopes to changelog versions. Workflows re-checked 01-01: no tag trigger; only tags hit is a --no-tags fetch flag (claude-code-review.yml:456). Refreshed evidence vs card: 379 commits touch the new path (card said 246 on 12-03), 0 tags existed before this unit, changelog holds 270 version sections.
<!-- SECTION:NOTES:END -->
