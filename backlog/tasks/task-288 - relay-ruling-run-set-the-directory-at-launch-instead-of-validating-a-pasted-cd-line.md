---
id: TASK-288
title: 'relay-ruling --run: set the directory at launch instead of validating a pasted cd line'
status: Deferred
assignee: []
created_date: '2026-11-29T14:34:00Z'
labels:
  - bin
  - owner-decision
  - deferred
dependencies: []
priority: medium
ordinal: 288000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
TASK-14 hardened the `--run` cd-line validator over three council (gpt-6.2-sol) review rounds. Each round found smaller bypasses that runtime checks confirmed: shlex glued punctuation, escaped operators, compound commands, `command -p cd`, `trap 'cd /' DEBUG`. A first-word denylist cannot fully guard arbitrary bash.
Structural fix: relay-ruling takes the directory and the command separately, and emits a line whose starting directory is set by construction (a trusted runner, or a generated wrapper), so no parse decides it. This changes the shape of every `!` line the owner is handed, so it is the owner's call.
<!-- SECTION:DESCRIPTION:END -->

## Disposition

<!-- SECTION:NOTES:BEGIN -->
Deferred 2026-11-29 (Seyag B), filed with TASK-14's PR. Promote when: the owner wants the `!` line shape changed, or a real wrong-directory run is traced to a line the validator accepted.
<!-- SECTION:NOTES:END -->
