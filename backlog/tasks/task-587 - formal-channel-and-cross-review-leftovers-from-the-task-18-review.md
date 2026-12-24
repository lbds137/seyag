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
priority: low
ordinal: 587000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Leftovers from the 2026-12-24 cross-family pass (TASK-18). All read from code, none reproduced; check each against the code first. Tick a line when it ships (add the PR) or is declined (add the reason).

- [ ] blocking-question-channel-check: on a lane listed in SYG_BQ_NO_RC_LANES, a turn that used the ask tool still passes silently, although the hook's own banner says the owner cannot see that tool there. Decide whether the hook should say so, and pin the case in its probe.
- [ ] core.md: "names the ONE decision" reads against "never park them for a batch" when several decisions are pending. Scope "ONE" to a blocked turn, or say several pending go as one ask with a question each.
- [ ] core.md: a turn that finishes requested work and asks a question reads as owing two push notifications. Say one may carry both.
- [ ] core.md, owner's call: "retry it hard" versus "a policy denial is never retried" when the ask tool itself is refused. Suggested: "has failed (not been refused) before".
- [ ] session-start.sh cross-family review line: "when a review is due" predates the rule that an automated PR review satisfies the gate; scope it to a local review (the probe pins the text).
- [ ] session-start.sh: SYG_CROSS_REVIEW_CMD is skipped only when empty or multi-line; also skip whitespace-only and carriage-return values as SYG_POSTURE_CMD does, with probe rows for both and for the `clear` source.
- [ ] claude-code-review.yml, owner's call: the same-family-risk label asks for a cross-family review that nothing queues and automerge does not wait for. Suggested: keep it advisory, say so in the label, name who queues it.
<!-- SECTION:DESCRIPTION:END -->
