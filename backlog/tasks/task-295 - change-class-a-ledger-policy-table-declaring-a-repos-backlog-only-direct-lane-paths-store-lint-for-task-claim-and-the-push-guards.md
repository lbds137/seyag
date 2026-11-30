---
id: TASK-295
title: >-
  change-class: a [ledger] policy table declaring a repo's backlog-only direct
  lane (paths, store lint) for task-claim and the push guards
status: To Do
assignee: []
created_date: '2026-11-30T00:16:00Z'
labels:
  - change-class
  - bin
  - lane-b
dependencies: []
priority: medium
ordinal: 295000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by the machine platform session for its task-claim protected-branch path (its TASK-211 slice 4b). Owner ruling as relayed by that session (recorded on its TASK-211 d93adf5d; relayed, not given here): the owner, 2026-11-29 19:15 EST answered 'Yes, opt-in bypass (Recommended)' to: may task-claim push one-file backlog claim commits straight to the integration branch via the ruleset admin bypass, only where a repo opts in through its tracked change-class policy, after its store lint passes and a check that the commit touches exactly one task file.

Design (agreed in the cross-session thread): no claims branch. The declaration lives in the tracked change-class policy (.github/change-class.toml), read at a ref via --policy-ref, so task-claim, TASK-292's backlog-only exemption and the change-lanes lane-2 pre-push guard all read one declaration. Checked 2026-11-29: bin/change-class has no ledger/store-lint key; neither this repo nor the platform's other consumer repo carries a change-class.toml yet (each opt-in adds one). bin/** is lane B.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Frozen [ledger] key shape documented in the change-lanes skill: path globs, store_lint argv (run from the classified tree's root; pass = exit 0 and no output), and optionally the allowed ruleset rule types
- [ ] #2 change-class classify --base B --head H --policy-ref R reports a ledger-lane verdict for a diff touching only ledger paths, with a named verdict field in --json output
- [ ] #3 Distinct exit codes: policy present without a [ledger] table vs policy unreadable/invalid
- [ ] #4 Probes pin each case; knobs/docs updated; the frozen shape is messaged to the platform session before release
<!-- AC:END -->
