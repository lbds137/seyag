---
id: TASK-588
title: 'keys: missing probe rows and loose wording (TASK-18 review)'
status: To Do
assignee: []
created_date: '2026-12-24T21:22:00Z'
labels:
  - probes
  - review-lows
dependencies: []
priority: low
ordinal: 588000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the 2026-12-24 cross-family pass (TASK-18); no correctness defect found. bin lane.

- [ ] tests/keys.probe.sh rows: no NAME for get/env (exit 2); a multi call mixing a stored NAME and a legacy-file NAME with one decrypt; `env` output eval'd back for hostile values (command substitution, backtick, semicolon, line break); a multi call under the retry costs two decrypts, not one per NAME.
- [ ] The not-set message also prints when the source exists but is empty: say "empty or unset".
- [ ] `keys delete` does not say when the NAME still resolves from the opt-in legacy file.
- [ ] "from one store decrypt at most" (usage text, README) predates the single retry; say so.
<!-- SECTION:DESCRIPTION:END -->
