---
id: TASK-348
title: >-
  claude-role: role files identified by a positive template marker, not suffix
  blocklists
status: Done
assignee: []
created_date: '2026-12-04T00:02:00Z'
updated_date: '2026-12-09 01:05'
labels:
  - claude-role
dependencies: []
priority: medium
ordinal: 347000
---

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 a file counts as a role only when the role-file template/claude-role write path marked it as one (a reserved frontmatter key the tool writes; hand-copied frontmatter does not produce it)
- [x] #2 the role listing reads the marker; every current role file carries it after one migration pass
- [ ] #3 the suffix exclusion list (archive variants etc.) is retired once the marker covers all non-role files
- [x] #4 a reference/traps file with role-shaped frontmatter does NOT register as a role (probe)
<!-- AC:END -->

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Today the role listing infers role-ness from a filename glob plus role-shaped frontmatter, with a suffix blocklist excluding known non-role variants (archive suffixes). Two failure modes, both observed in one evening on a fleet running this pattern:

1. A reference file (a "traps" companion created beside a real role file) hand-copied the role frontmatter shape - `role:`, `status:`, `updated:` - and immediately registered as a real role: the role listing showed it, and the fleet status page displayed it as a stopped role with a guessed lane. The file was never a role; nothing in the tooling could tell the difference.
2. Every new class of non-role file needs another suffix exclusion, so the blocklist grows open-endedly (archive variants already have two; reference/traps/notes files are next).

Fix: a file counts as a role only when the role-file template (or the claude-role write path) marked it as one - a reserved frontmatter key the tool itself writes and hand edits do not produce. The listing reads the marker. One migration pass stamps every current role file; then the suffix blocklist retires.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Filed by a fleet session 12-03 after its own trim created exactly the reference file in failure mode 1 (fixed by hand: frontmatter dropped; the structural fix is this task). Probe for #4: a fixture reference file with role-shaped frontmatter must not appear in the listing; a real role fixture must.

Two-phase rollout plan:
- Phase 1 (additive only): stamp reserved bare YAML boolean `syg_role: true` at the `role:` line's indentation on every `claude-role` write path (`--set`, `--stamp`, `--handoff`, `--need`, `--need-done`, `--note`, `--next`) and in `driver-clone`'s generated role file stub; add `claude-role --migrate [--dry-run] [--file F]` to stamp existing confirmed role files without altering timestamps, line endings, trailing newlines, or body sections. Read verbs (`--board`, `--in-person`/`--deck`, `--json`, `--list`) and hook mode keep existing `role:` discovery and dated-archive suffix checks until every role directory has been migrated.
- Phase 2 (cutover, after migration pass completes): switch read-verb discovery (`--board`, `--in-person`/`--deck`, `--json`, `--list`) to require `syg_role: true`, retire the dated-archive suffix exclusion list, and add the reference/traps non-role probe for AC #4.

2026-12-07 state check (CLAIM-STALE): back to To Do. Phase 1 shipped in `de416093`. The migration pass is complete on this machine: `claude-role --migrate --dry-run` reports "would stamp 0, already marked 17, skipped 33". Phase 2 has no blocker left and is queued in the seyag lane after the current Gemma work order. Before cutover, confirm that the 33 skipped files are all non-roles.

2026-12-08 closed: phase 2 shipped in #662 (0.3.313). The read verbs require `syg_role: true` (AC #1, #2); a role-shaped reference file, `syg_role: false` and a quoted "true" are not listed on any read verb (AC #4, tests/claude-role.probe.sh). AC #3 ruled out on merit (#662 review round 1): a byte `cp` of a marked role to `<stem>-archive-YYYY-MM-DD.md` carries the marker, so the marker can never cover that case and the dated-archive name skip stays beside it. It is the only suffix check left; no other suffix classes were added.
<!-- SECTION:NOTES:END -->
