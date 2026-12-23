---
id: TASK-548
title: >-
  pr-monitoring's fast-forward block: close the three gaps in its PR-rule guard
status: Done
assignee: []
created_date: '2026-12-23T06:53:00Z'
updated_date: '2026-12-23T08:14:35Z'
labels:
  - skill
dependencies: []
priority: medium
ordinal: 548000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the round 2 review of #888 (TASK-508), three lows. They are filed, not carried, because each can let the push past a rule that requires a pull request without the owner's yes. The block is in `plugins/seyag/skills/pr-monitoring/SKILL.md`, § Merge mechanics; its probe is `tests/pr-fast-forward.probe.sh`.

1. An inherited `SYG_ALLOW_DIRECT_PUSH=1` passes the guard. Unset it as the first line inside the subshell, and tell the reader to add the export on the line after it for the one approved push.
2. `gh` resolves `{owner}/{repo}`, while the git half uses `origin`. In a fork checkout the rules can come from another repository than the one pushed to. Derive the slug from `origin`, or stop when the two differ.
3. The rules call reads one page (30 rules). Add `--paginate`. `fetch_rules` in `plugins/seyag/hooks/lib/prepush_direct.py` has the same limit and needs the same fix.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 With the variable exported by the caller and a pull-request rule on the base, the block stops, pinned by a row
- [x] #2 The rules are read from the repository that `origin` pushes to, or the block stops, pinned by a row
- [x] #3 A pull-request rule on the second page stops the block and the pre-push hook, pinned by a row each
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Done in #892. The fast-forward block unsets an inherited `SYG_ALLOW_DIRECT_PUSH`, reads the rules of the repository that `origin` pushes to, and reads every page. `fetch_rules` in the pre-push hook has the same two fixes. Rows in `tests/pr-fast-forward.probe.sh` and the pre-push probe pin each gap.
<!-- SECTION:FINAL_SUMMARY:END -->
