---
id: TASK-379
title: 'Decide: may a project''s seyag.toml switch off the security component?'
status: To Do
assignee: []
created_date: '2026-12-08T18:03:00Z'
labels:
  - security
  - config
dependencies: []
priority: medium
ordinal: 379000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From #652 review low 2 (claude[bot] PASS be45296d). SYG_DISABLE and SYG_ENABLE carry no knobs.tsv flag (plugins/seyag/config/knobs.tsv:121,137), so a repo's .claude/seyag.toml can put `security` in SYG_DISABLE and the SessionStart security-sweep line disappears for every session in that repo. This is by design for components in general (a project picks what it needs). The open question is whether `security` is an exception. Context for the ruling: a repo's own .claude/settings.json can already set env and hooks, so a hostile checkout has stronger levers than seyag.toml. Options: (a) keep as is and record the reasoning; (b) refuse `security` in a project-scope SYG_DISABLE, with a warning; (c) allow it but print one line naming the project file that turned it off. Owner's call (security dimension); asked 2026-12-08.
<!-- SECTION:DESCRIPTION:END -->
