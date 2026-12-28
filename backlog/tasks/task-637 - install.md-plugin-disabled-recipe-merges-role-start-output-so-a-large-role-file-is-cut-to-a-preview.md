---
id: TASK-637
title: >-
  install.md plugin-disabled recipe merges role-start output, so a large role
  file is cut to a preview
status: To Do
assignee: []
created_date: '2026-12-28T14:01:00Z'
labels:
  - hooks
  - docs
dependencies: []
priority: medium
ordinal: 637000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
PR #998 review low 2. docs/install.md wires run.sh --event SessionStart as one command. A project using that recipe with SYG_ENABLE=role-start gets the role text merged with the other SessionStart output; claude-role measures only its own, so Claude Code can cut the merged output to a 2 KB preview. Show the two-command form hooks.json uses: --event SessionStart --exclude role-start, plus run.sh role-start. The agy build merges it the same way (bin/agy-plugin-build); whether agy has such a cap is unchecked.
<!-- SECTION:DESCRIPTION:END -->
