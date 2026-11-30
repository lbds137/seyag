---
id: TASK-310
title: 'pr-body-ref-gate: flag unfilled ALL-CAPS placeholder tokens in a PR body'
status: To Do
assignee: []
created_date: '2026-11-30T08:41:00Z'
labels:
  - hooks
  - lane-a
dependencies: []
priority: low
ordinal: 310000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Seyag B report (11-30): a PR body shipped with a literal GATE_RESULT placeholder because the sed that filled it sat in a command chain a hook cancelled (a block stops the whole && chain; the body file kept the template). pr-body-ref-gate already preflights body files; it could flag template-shaped tokens (ALL_CAPS words with an underscore, or {{...}}/<FILL...>) that are not env-var names the repo knows. Needs a positive control and a false-positive sample over recent merged PR bodies before choosing the pattern.
<!-- SECTION:DESCRIPTION:END -->
