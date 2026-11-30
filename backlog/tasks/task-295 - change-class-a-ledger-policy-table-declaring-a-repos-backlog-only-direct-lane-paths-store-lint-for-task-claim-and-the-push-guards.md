---
id: TASK-295
title: >-
  change-class: a [ledger] policy table declaring a repo's backlog-only direct
  lane (paths, store lint) for task-claim and the push guards
status: Done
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
- [x] #2 change-class classify --base B --head H --policy-ref R reports a ledger-lane verdict for a diff touching only ledger paths, with a named verdict field in --json output
- [x] #3 Distinct exit codes: policy present without a [ledger] table vs policy unreadable/invalid
- [x] #4 Probes pin each case; knobs/docs updated; the frozen shape is messaged to the platform session before release
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in PR #499 (merge 46502e7).
- What shipped:
  - a top-level `[ledger]` table: `paths` and `store_lint` required; `allow_delete` and `bypass_rules` optional;
  - `classify --json` gains `ledger`, `ledger_reason`, `store_lint` and `bypass_rules`;
  - a `change-class ledger` subcommand: exits 0 match, 1 no-match, 2 usage (`--help` included), 3 no-table, 4 no-policy, 5 error.
- Probe: 54 → 89 ok.
- AC #1 (the skill text) is lane A's file, so it moved to TASK-298 with the drafted text. The frozen shape went to the platform session, which confirmed the consumer contract.

Decision reversed from TASK-130/132. They planned a validator picked by ID, with no repo shell command; the table carries a `store_lint` argv instead. Why that is acceptable:
- the policy is read only at a trusted ref, under `.github/**`, which change-class always hard-denies, so changing the lint command needs a reviewed PR;
- an ID registry in the plugin would have had to carry every repo's lint.

Review:
- round 1: council (OpenAI) plus a same-family Plan review;
- round 2: fixes, including `ledger --help`, which used to exit 0 (fail-open);
- CI claude-review: 4 lows. Lows 2 and 3 went into TASK-298. Lows 1 and 4 ride the next change-class PR (carried on the role file):
  - low 1: a `cat-file` failure at a ref that resolves, such as `--policy-path` naming a tree or a blob missing in a partial clone, reports exit 4 instead of 5;
  - low 4: no probe for the timeout to `ledger=error` path.
- A cross-family review is still owed, queued on the role file.
<!-- SECTION:NOTES:END -->
