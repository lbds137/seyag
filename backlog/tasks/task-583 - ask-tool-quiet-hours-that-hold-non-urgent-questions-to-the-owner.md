---
id: TASK-583
title: 'ask tool: quiet hours that hold non-urgent questions to the owner'
status: Done
assignee: []
created_date: '2026-12-24T14:00:00Z'
updated_date: '2026-12-25T04:52:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 583000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
A session that asks a question while the owner sleeps stops there until morning, even when the question could have waited and other work was open. The owner has approved holding non-urgent questions during a nightly window (example: 00:00 to 08:00).

Work:

- One setting for the window, a start and an end in the machine's local clock (for example `00:00-08:00`). Unset means off. A window may cross midnight. A malformed value gives one notice and leaves the feature off.
- A PreToolUse hook on the ask tool. Inside the window it denies the question and says what to do instead: write it down in the project's tracking surface or the session's status file, carry on with other work, and ask after the window ends. The message names the end time.
- A way through for something urgent, which needs a stated reason. Pick a form the ask tool's input can carry, and check it against the tool's real schema first.
- No deny when the owner typed in this session recently. Only text the owner typed counts: not peer messages, task notifications or scheduled prompts. The length of "recently" is a setting with a default.
- The turn-end checks must not fight it. `hooks/blocking-question-channel-check.sh` demands a formal question and tells the session to retry with the ask tool. Inside the window it accepts a closing that says the question is written down until the window ends. Check the other turn-end hooks, and the rule in `rules/core.md` that a blocked turn asks through the ask tool, for the same conflict.
- PushNotification reaches the owner's phone too: decide whether the window covers it, and record why.
- Its own component, so it can be switched off alone.

If it can be done simply: inside the window, warn about a command that matches an `ask` permission rule, since that prompt stops a session for just as long. `hooks/command-rules-guard.sh` already answers `ask` for the user's own list, so start there. If it is not simple, file it separately and say so here.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 With the window unset, no ask is denied and no turn-end check changes (#968: replay 421/9841/802, trip rate flat at ~4.2%, 0 live blocks)
- [x] #2 Inside the window a non-urgent ask is denied with the end time and the write-it-down instruction; outside it passes; a window across midnight works (#968, ask-quiet-hours.probe.sh 42 rows)
- [x] #3 An ask with a stated urgent reason passes, and so does any ask when the owner typed in the session recently (#968: urgent-prefix + bypass-minutes knob rows)
- [x] #4 A turn that ends inside the window with the question written down passes every turn-end check, pinned by a probe (#968, blocking-question-channel-check.probe.sh 108 rows incl. 11 parser-parity rows)
- [x] #5 The ask-permission warning ships, or is filed separately with the reason (#968: command-rules-guard appends the in-window warning line on an ask verdict; deny verdicts never warn)
<!-- AC:END -->
