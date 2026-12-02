---
id: TASK-321
title: >-
  Harness-aware shell-escape wording and check for clients without bang-command
  support
status: In Progress
assignee:
  - Seyag
created_date: '2026-12-02T01:24:00Z'
updated_date: '2026-12-02T02:38:00Z'
labels:
  - rules
  - skills
  - hooks
dependencies: []
priority: medium
ordinal: 321000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
plugins/seyag/rules/core.md:139 ('hand her a ready !-prefixed command') and :156 ('A ! line, recipe or URL handed to her') assume the host CLI supports a ! shell-escape, teaching sessions on harnesses without ! to offer !-prefixed commands the owner cannot run. Scope: (1) make rules/core.md:139 and :156 harness-aware (watch the 22957 B core.md byte ceiling — cut before adding): on harnesses without ! shell-escape, hand a plain one-line command for a separate terminal or satisfy the gate another way; (2) sweep seyag skills that mention ! handoffs (plugins/seyag/skills/going-public/SKILL.md:28, plugins/seyag/skills/session-mining/SKILL.md:124) and review ask-command-echo-check / ask-pretext-guard interactions; (3) consider an opt-in/configurable guard (e.g. PreToolUse/Stop check gated by a harness-capability knob) that flags AskUserQuestion option text or command handoffs starting with '! ' on harnesses configured without shell-escape.
<!-- SECTION:DESCRIPTION:END -->
