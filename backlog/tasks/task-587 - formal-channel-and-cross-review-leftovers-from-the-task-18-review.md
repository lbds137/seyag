---
id: TASK-587
title: 'formal channel and cross-review line: leftovers from the TASK-18 review'
status: Done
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

- [x] blocking-question-channel-check: on a lane listed in SYG_BQ_NO_RC_LANES, a turn that used the ask tool still passes silently, although the hook's own banner says the owner cannot see that tool there. Decide whether the hook should say so, and pin the case in its probe. (#974 round 1, 46b3431f: decided yes — SendMessage credits as that lane's formal channel (`bqcc.sh:243`); banner, QBLOCK and start-it advice name it; probe pins the credit and the lanes)
- [x] core.md: "names the ONE decision" reads against "never park them for a batch" when several decisions are pending. Scope "ONE" to a blocked turn, or say several pending go as one ask with a question each. (#974 round 1: scoped to a blocked turn; several pending non-blocking decisions go as one ask, `core.md:16`)
- [x] core.md: a turn that finishes requested work and asks a question reads as owing two push notifications. Say one may carry both. (#974 round 1: one notification may carry that turn's completion and its question, `core.md:10`)
- [x] core.md, DECIDED by the owner 2026-12-24 (ask tool): a refused ask is excluded from "retry it hard"; wording "has failed (not been refused) before". Needs a matching byte cut. (shipped in #968, 9e112a1f — wording landed with the four micro-cuts; core.md 23994/24000)
- [x] session-start.sh cross-family review line: "when a review is due" predates the rule that an automated PR review satisfies the gate; scope it to a local review (the probe pins the text). (#974 round 1: "a local review is due (an automated PR review satisfies the gate)"; probe updated to the if/else style in round 3)
- [x] session-start.sh: SYG_CROSS_REVIEW_CMD is skipped only when empty or multi-line; also skip whitespace-only and carriage-return values as SYG_POSTURE_CMD does, with probe rows for both and for the `clear` source. (#974 round 1: POSTURE's shape applied to MEM_GATE/LONG_JOB/CROSS_REVIEW; CR/whitespace rows red at base, replay 0/40)
- [x] claude-code-review.yml, DECIDED by the owner 2026-12-24 (ask tool): the same-family-risk label stays advisory and never holds a merge; make its text say so and name who queues the cross-family pass. (#974 round 1: `.github/workflows/claude-code-review.yml:23` — explicitly advisory, never holds a merge; the session driving the merge queues the cross-family pass)

From #967's own review (PASS with five lows), all on the same `core.md` bullets; take them with the decided wording above:

- [x] The no-RC sentence names only the ask tool; the hook banner says PushNotification is unseen there too ("the formal channel is invisible"). (#974 round 3: the sentence names PushNotification invisible too, `core.md:8`)
- [x] The next bullet ("use it ... retry it hard") reads against the no-RC sentence; qualify it for those lanes. That sentence is the owner's own and the ruling above did not cover lanes: ask before changing it. (#974 round 2, bff9dda2: resolved by the coordinating session's engineering ruling — its call, not the owner's, recorded in the PR body: on a no-RC lane the coordinating session is messaged first, not a fallback, no retry, since a successful emit reaches no one; lanes where the ask tool reaches the owner keep retry-it-hard, `core.md:8-9`)
- [x] "(`blocking-question-channel-check` enforces)" overstates the hook, which only blocks a question-ending turn with neither tool. (#974 round 1: "blocks a question-ending turn with neither", `core.md:8`)
- [x] "requested work" is broader than the old "work the owner explicitly asked for"; say owner-requested. (#974 round 1: "owner-requested work", `core.md:10`)
- [x] The no-RC sentence names `SendMessage` with no other-harness equivalent; decide whether it needs one. (#974 round 1: decided yes — "SendMessage (or the harness's equivalent)", `core.md:8`)
<!-- SECTION:DESCRIPTION:END -->
