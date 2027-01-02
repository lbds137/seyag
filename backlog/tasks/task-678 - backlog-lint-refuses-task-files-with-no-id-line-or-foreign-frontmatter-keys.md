---
id: TASK-678
title: backlog-lint refuses task files with no id line or foreign frontmatter keys
status: Done
assignee:
  - seyag
created_date: '2027-01-01T21:52:00Z'
updated_date: '2027-01-02T00:00:00Z'
labels: []
dependencies: []
priority: medium
type: bug
ordinal: 676000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Observed 2027-01-01: task-673 and task-674 (content from TASK-662's PR round-4 review) landed with frontmatter keys state/assigned/tags and no id line (backlog.md schema is id/status/assignee/labels), added by f461ab35 (673, 11:11 EST) and ca231a66 (674, 11:25 EST, updated by 98330554 12:36 EST). This lane first misattributed them to Seyag B commit 3b4f0277 - whose message claims to add 669/670/672/673/674 while its diff touches only task-662 and task-669. Misattribution caught by Seyag B, verified in this lane via git show --stat, git log --diff-filter=A and merge-base; the lane that owns the add commits is unverifiable in git (shared author identity) and the session-log corpus is empty on this lane, so it stands on Seyag B's word. The CLI rendered both ids empty (TASK-TASK-), one duplicate-id group, ID-based commands blocked store-wide; Seyag B repaired both frontmatters in 28dadb75 (id lines verified, id commands unblocked). store-lint exited 0 with no output on every push over the broken files, including the repair push, so the gap is real: backlog-lint should refuse a task file whose frontmatter lacks id or carries foreign keys; the pre-push task-id check cannot catch it (an empty id gives it nothing to compare).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped missing-id and foreign frontmatter key checks with SYG_BACKLOG_EXTRA_KEYS in plugins/seyag/bin/backlog-lint, knobs.tsv/config.md/tools.md, and backlog-lint.probe.sh cases 18q/18r/18q2/21a-e.
<!-- SECTION:NOTES:END -->
