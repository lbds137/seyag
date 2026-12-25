---
id: TASK-587
title: 'formal channel and cross-review line: leftovers from the TASK-18 review'
status: To Do
assignee: []
created_date: '2026-12-24T21:22:00Z'
labels:
  - hooks
  - review-lows
dependencies: []
priority: medium
ordinal: 587000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Leftovers from the 2026-12-24 cross-family pass (TASK-18). All read from code, none reproduced; check each against the code first. Tick a line when it ships (add the PR) or is declined (add the reason).

- [ ] blocking-question-channel-check: on a lane listed in SYG_BQ_NO_RC_LANES, a turn that used the ask tool still passes silently, although the hook's own banner says the owner cannot see that tool there. Decide whether the hook should say so, and pin the case in its probe.
- [ ] core.md: "names the ONE decision" reads against "never park them for a batch" when several decisions are pending. Scope "ONE" to a blocked turn, or say several pending go as one ask with a question each.
- [ ] core.md: a turn that finishes requested work and asks a question reads as owing two push notifications. Say one may carry both.
- [x] core.md, DECIDED by the owner 2026-12-24 (ask tool): a refused ask is excluded from "retry it hard"; wording "has failed (not been refused) before". Needs a matching byte cut. (shipped in #968, 9e112a1f — wording landed with the four micro-cuts; core.md 23994/24000)
- [ ] session-start.sh cross-family review line: "when a review is due" predates the rule that an automated PR review satisfies the gate; scope it to a local review (the probe pins the text).
- [ ] session-start.sh: SYG_CROSS_REVIEW_CMD is skipped only when empty or multi-line; also skip whitespace-only and carriage-return values as SYG_POSTURE_CMD does, with probe rows for both and for the `clear` source.
- [ ] claude-code-review.yml, DECIDED by the owner 2026-12-24 (ask tool): the same-family-risk label stays advisory and never holds a merge; make its text say so and name who queues the cross-family pass.

From #967's own review (PASS with five lows), all on the same `core.md` bullets; take them with the decided wording above:

- [ ] The no-RC sentence names only the ask tool; the hook banner says PushNotification is unseen there too ("the formal channel is invisible").
- [ ] The next bullet ("use it ... retry it hard") reads against the no-RC sentence; qualify it for those lanes. That sentence is the owner's own and the ruling above did not cover lanes: ask before changing it.
- [ ] "(`blocking-question-channel-check` enforces)" overstates the hook, which only blocks a question-ending turn with neither tool.
- [ ] "requested work" is broader than the old "work the owner explicitly asked for"; say owner-requested.
- [ ] The no-RC sentence names `SendMessage` with no other-harness equivalent; decide whether it needs one.
<!-- SECTION:DESCRIPTION:END -->
