---
id: TASK-77
title: 'architecture model: short intent map, generated structure snapshots, flow invariants, owned limits'
status: To Do
assignee: []
created_date: '2026-11-22T05:50:00Z'
labels:
  - architecture
  - skills
dependencies: []
priority: medium
ordinal: 77000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A skill and a small tool, per repo. It is shaped by a heavy consumer's report of what its existing tools miss: its boundary rules and byte-compared generated artifacts "never lied", while its long hand-written map was stale on arrival.

(a) **Intent map, kept short** (about 30 lines: component roles and main flows). It changes only with design decisions and carries an as-of line and a freshness check. Everything else is generated.

(b) **Generated structure snapshots**: module and boundary graph, public surfaces, dependency list. They are committed and byte-compared in CI, so a new surface is a one-line diff a reviewer must close.

(c) **Checked sequence invariants per flow** ("A must happen before B"). Structure tools can't express ordering. A real bug class, a check running after the step it should gate, got past every structural check.

(d) **Owned limits.** Any code comment that declares a known limit or "not verified" must cite a tracker id, enforced by a check. Unowned limits were re-fixed one probed shape at a time over three rounds.

(e) **A decision index per component**: each parameter or behaviour maps to the ruling that set it, with a link, so sessions stop re-deriving or reversing decisions.

(f) **A checkout-state probe for handoffs**:
- stale build outputs;
- generated code built from another branch;
- a shared checkout on another session's branch;
- a worktree removed mid-session.

(g) **Ties to TASK-74:** the scope-drift gate treats a snapshot diff as an architecture change that needs reviewer sign-off or an intent-map edit. Delegation specs and handoffs cite the map instead of re-describing structure.

Likely splits into one task per letter when it is promoted. (d) and (f) can ship first, since neither needs the map.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Owner direction (2026-12-20): architecture practice comes into this plugin, covering both decision time and periodic review, and a consuming project's architecture audit gets genericized and moved here. The concern: copy-paste checks buy little when one job is implemented slightly differently in several places. **Record only: wait for the design before building.** Sequence: architecture reviews of several codebases, then an audit of which project tooling belongs here, then one design for the whole practice (tested against the real cases the reviews find), then the list of moves.

Inputs so far:
- `reuse-scout` already says copy-paste detectors cannot see drifted duplicates, but a grep of `plugins/seyag/skills/delegation/` on 2026-12-20 found no spec step asking for that search, so it depends on a session remembering the skill.
- Reported by a consumer, not checked here: its audit had a 30-day cadence since 2026-09 and no recorded run, so a reminder alone did not get it run.

**Design approved (2026-12-20), relayed by a peer session with the design file.** Two questions on every change, one blocking check with one file per repo, one monthly report by timer that reaches the owner only on a problem. Build in steps: TASK-502 (step 0), TASK-503 (step 1), TASK-504 (step 2), all after TASK-501. It covers (a), (e) and (g) above with one file; (c), (d) and (f) got no verdict.

Not filed yet: twin rows and the open-tasks lister (step 3), the monthly report (step 4), the reviewer hook (step 5).

Not to build: a copy-paste ratchet as the answer, a ported audit registry or collector, a session-start reminder for architecture passes, a comment-phrase lint, a long hand-written map, trip wires on commit shares, a block on growth of already-large files, a meaning-based duplicate scanner (until the two questions have run three months), a diagram generator, a second repo-standard checker, empty homes files, one reviewer definition per review type, another shell lexer.
<!-- SECTION:NOTES:END -->
