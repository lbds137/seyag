---
id: TASK-663
title: live-checkout-guard fails open when the walker crashes
status: To Do
assignee: []
created_date: '2027-01-01T06:46:00Z'
updated_date: '2027-01-01T06:46:00Z'
labels:
  - hooks
  - owner-decision
dependencies: []
priority: medium
ordinal: 663000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The hook's two entries in plugins/seyag/hooks/events.json (lines 146 and 253 on 2027-01-01) carry no onFailure block, unlike discard, push-tree, force-push and push-bypass; lib/cli_runner.py returns rc 0 with no output on any exception, so a walker crash silently allows mutating git in the live checkout (observed on a broken scratch mirror during the 2027-01-01 advisor pass on TASK-659; installed-plugin repro would need an injected fault). Marking it fail-closed is an availability trade-off: a crashed walker would block each Bash call in a live-root session until fixed (other sessions unaffected; SYG_ALLOW_LIVE_CHECKOUT bypass remains). At minimum a probe row should pin the chosen verdict for a raised exception, whichever way the owner picks.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2027-01-01 (lane A, advisor pass on TASK-659): finding filed per the advisor report; the owner pick is the wait - fail-closed matches the fleet convention (the four sibling mutation guards all carry onFailure block) and the guard protects the one checkout every session loads, at the cost of blocking Bash calls in a live-root session until the walker is fixed.
<!-- SECTION:NOTES:END -->
