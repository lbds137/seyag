---
id: TASK-37
title: 'coupling-lint: widen TOKENS toward the CLAUDE.md private-name rule'
status: Done
assignee: []
created_date: '2026-11-19T21:46:00Z'
updated_date: '2026-12-20T15:40:00Z'
labels:
  - tests
dependencies: []
priority: medium
ordinal: 50
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
tests/coupling-lint.probe.sh pins six tokens (the array lives in that probe), but the repo CLAUDE.md rule is broader: new tracked text never names the owner private sessions, private projects, personal paths or machine-only tools. A review round (PR #349, 2026-11-19) caught personal-docs paths, a machine-job wrapper, the machine-management session name, a model-alias reviewer name and a bare session id passing the lint while violating the rule; all were fixed by hand in text, the lint itself was not widened. WIDEN: add the classes (machine tool names, personal docs paths, cross-session role names beyond the store claim convention, bare session ids) as tokens or as a pattern check, keep the allowlist shrinking not growing, and decide the assignee-claim exemption explicitly (store claim names are role names, currently allowed). Trigger: next coupling-lint touch or next de-naming incident.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L251.3 coupling-lint: Fold the settings.local.json note (or .gitignore entry) and the comment rewrap into TASK-37's coupling-lint probe edit. [per entry (#725 lows: settings.local.json linting note or gitignore entry, parallel-run awareness, the ~100-col comment at tests/coupling-lint.probe.sh:27); item 2 is awareness-only; TASK-37 (open) edits this same ...]

2026-12-20 (seyag): shipped in 0.3.350. Private names are not listed in the public lint; they stay in the machine-side terms list. Store claim names are not tokens, so need no exemption. Follow-up: TASK-500.
<!-- SECTION:NOTES:END -->
