---
id: TASK-555
title: >-
  claude-usage: reuse a recent reserve when its helper command fails
status: Done
assignee: []
created_date: '2026-12-23T10:20:57Z'
updated_date: '2026-12-23T14:38:20Z'
labels:
  - tooling
dependencies: []
priority: medium
type: bug
ordinal: 555000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
When `CLAUDE_USAGE_WEEK_RESERVE_CMD` fails or times out, `claude-usage --ok` falls back to the static week reserve (default 75) with one stderr note (`resolve_plan_week_reserve` in `plugins/seyag/bin/claude-usage`). Early in the week a helper that follows the pace gives a lower line than that, so one slow helper call loosens the gate. By code reading, the z.ai reserve (`resolve_zai_week_reserve`) and the week stop (`resolve_week_stop`, read by `--posture` only) fall back the same way. Not yet seen at runtime.

Suggested: keep the last good value per helper and reuse it while it is recent (about 6 hours), naming its age in the note; otherwise fall back as today. A value saved before a weekly reset, or by a different helper command, must not be reused.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 With a recent good value saved, a failing or timed-out helper gives that value, and the stderr note names its age
- [x] #2 With no saved value, an old one, one from before the weekly reset, or one from another command, the static fallback applies as today
- [x] #3 The plan reserve, the z.ai reserve and the week stop all behave this way, each pinned by a probe row
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #902 (9b2d0472). `gate_helper` in `plugins/seyag/bin/claude-usage` runs the plan reserve, z.ai reserve and week stop helpers. A helper that fails or times out gives its last good value when that is at most 6 hours old, from the same command and lane, and saved in the same plan week; the note names its age. Otherwise the static fallback applies as before.
<!-- SECTION:FINAL_SUMMARY:END -->
