---
id: TASK-379
title: SessionStart names the project file that turned off the security component
status: Done
assignee: []
created_date: '2026-12-08T18:03:00Z'
updated_date: '2026-12-08T23:55:00Z'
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

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Owner ruling 2026-12-08 (AskUserQuestion): option (c). A project's seyag.toml may keep disabling `security` via SYG_DISABLE, but SessionStart prints one line naming the project file that did it, so it is never silent. Acceptance: a probe where a project seyag.toml disables security shows that line with the file path; a user-scope or env disable does not print it (or prints its own source; decide at build).

Shipped in PR #659 (merged 2026-12-08T23:36:51Z, release 0.3.311): env and user-scope disables print nothing; the probe rows `project-select:` in plugins/seyag/hooks/session-start.probe.sh pin it. Review PASS with 5 lows, carried in the carried-lows file under #659.
<!-- SECTION:NOTES:END -->
