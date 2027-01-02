---
id: TASK-672
title: >-
  walk does not fork worlds at an and-or arm that is a braced group
status: In Progress
assignee:
  - seyag-b
created_date: '2027-01-01T15:05:00Z'
updated_date: '2027-01-02T05:43:32Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 672000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The walk forks worlds at `&&` for a simple command (two judged records for `false && V=x; git $V --hard`: the arm world and the fell-through world), but walks a braced-arm group straight-line in a single world: in `false && { V=status; V=other; }; git $V --hard` it applies BOTH group assignments to the one world before the use, so no judged record at the use ever carries the unknown world the rebind scan asked for. Runtime capture (2027-01-01, TASK-662 round-2 verification, after the scan-side arm-group fix): records `for→V:None, false→None, V=status→status, V=other→other, V=other→other, git→other, V=reset→reset, done→None/reset` — the scan fired (the `for` record carries the entry-null) and the walk's straight-line group application shadowed it before the use, so the guard stays silent on a real iteration-dependent rebind.

Same family as TASK-669 and TASK-670 (walk coarseness the rebind scan cannot compensate for). Found by TASK-662's round-2 row for the arm-group shape (a stop-condition counterexample: the scan-side fix alone cannot turn the row green). Fix shape (to measure): fork worlds at `&&`/`||` when the arm is a compound, mirroring the simple-command fork. Careful: TASK-662's re-pinned arm-group walk row pins today's shadowed records and flips to the forked wants when this lands; the withdrawn arm-group end-to-end ask row (removed because it asserted an ask the walk defect prevents) returns with this fix. Related: TASK-662, TASK-669, TASK-670.
<!-- SECTION:DESCRIPTION:END -->
