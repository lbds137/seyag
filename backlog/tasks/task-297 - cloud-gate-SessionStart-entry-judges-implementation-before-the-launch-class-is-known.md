---
id: TASK-297
title: >-
  cloud-gate: the SessionStart entry judges --class implementation before the
  launch class is known (test-only launches told to stop)
status: Done
assignee: []
created_date: '2026-11-30T01:10:00Z'
updated_date: '2026-12-27T21:11:00Z'
labels:
  - cloud
  - lane-a
dependencies: []
priority: medium
ordinal: 297000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported 2026-11-29 by a consumer project session (it hit the same layout in its own repo and fixed it there). Checked here: `.claude/settings.json:15` registers `cloud-gate.sh --session-start` beside cloud-guard's SessionStart entry (TASK-285, #491).

The SessionStart entry always judges `--class implementation`, because the launch class is recorded only later, at UserPromptSubmit. On a test-only cloud launch above the 75% wind-down it prints "USAGE GATE STOP: ... Do not start the task ... end"; cloud-guard's first PreToolUse then allows the session as test-only, but the model has already been told to stop. It also fetches the usage meter twice per session.

The consumer's fix: drop the cloud-gate SessionStart entry and leave enforcement to cloud-guard at PreToolUse. The upstream answer (drop the entry, or soften the stop text) belongs to the machine platform session that owns the canonical cloud-gate; match its ruling. `.claude/**` is lane A.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A test-only cloud launch above the wind-down is not told to stop at SessionStart (entry dropped or text softened, per the upstream ruling)
- [x] #2 One usage-meter fetch per session start, not two
- [x] #3 The cloud-gate / cloud-guard probes cover the chosen shape
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-11-29 ~20:15 EST, upstream ruling relayed by the consumer project session (from the machine platform session's lane A via its lane B; relayed, not given here): DROP the cloud-gate SessionStart entry; do not soften the stop text. The `--session-start` mode stays in the gate body. Upstream drops its own copy after its TASK-211 slice 5a lands. So AC #1 means deleting the `.claude/settings.json` SessionStart entry that runs `cloud-gate.sh --session-start`, with the vendored gate body left byte-identical.
2026-11-29 ~20:45 EST, the platform session confirmed directly: upstream dropped its own entry in its commit 535bc10b (pushing once green), and cloud-guard's PreToolUse stays the real judge.

2026-12-27 (Seyag): SessionStart registration of cloud-gate.sh dropped from .claude/settings.json per the upstream ruling; vendored scripts unchanged. AC2: cloud-guard --session-start acts only on compact, resume and clear, so a startup fetches the meter once, at the first tool call. AC3: tests/cloud-gate.probe.sh checks that no hook runs cloud-gate and that cloud-guard stays on SessionStart.
<!-- SECTION:NOTES:END -->
