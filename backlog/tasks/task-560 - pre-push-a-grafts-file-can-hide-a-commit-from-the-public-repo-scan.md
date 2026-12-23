---
id: TASK-560
title: 'pre-push: a grafts file can hide a commit from the public-repo scan'
status: Done
assignee: []
created_date: '2026-12-23T13:18:00Z'
updated_date: '2026-12-23T15:17:56Z'
labels:
  - hooks
  - security
dependencies: []
priority: medium
ordinal: 560000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`hooks/lib/prepush_scan.py` lists the pushed commits with `git rev-list` under GIT_ENV, which copies the environment and sets GIT_NO_REPLACE_OBJECTS but leaves grafts on. A line in `.git/info/grafts` (or GIT_GRAFT_FILE) that gives a pushed commit another parent can drop a commit from that list, so its private terms and session links go unread.

Evidence: found while building TASK-538. Its scan uses the same rev-list, and with its graft setting removed a push whose key sat in a grafted-out commit passed the scan (the remote then refused it for missing objects). The public-repo scan itself was not tried; that is from reading the code.

Fix used in TASK-538 (`prepush_secrets.py`, NO_GRAFTS): GIT_GRAFT_FILE set to a path that cannot exist, /dev/null/none. Plain /dev/null makes git print a deprecation hint. Putting it in GIT_ENV covers every caller, and the copy in prepush_secrets.py can then go.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A public-repo push whose private term sits in a commit that a grafts file hides is refused
- [x] #2 The setting lives in one place, GIT_ENV, and the TASK-538 graft rows still pass
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #904 (6e731641). `hooks/lib/prepush_env.py` sets the git environment (no replace refs, no grafts) for all four pre-push checks, so the shared home is that module and not GIT_ENV, which now calls it. The TASK-538 graft rows still pass.

Measured on local bare repos: a grafted-out commit the remote lacks is left out of the pack and the remote refuses the push, so no way was found to leak an unread commit through the public-repo scan. Code commits already on a side branch did reach main behind a backlog-only tip; the direct-push check now refuses that. The #900 review lows went in with it.
<!-- SECTION:FINAL_SUMMARY:END -->
