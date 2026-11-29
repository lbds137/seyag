---
id: TASK-288
title: 'relay-ruling --run: set the directory at launch instead of validating a pasted cd line'
status: Done
assignee:
  - Seyag B
created_date: '2026-11-29T14:34:00Z'
updated_date: '2026-11-29T20:03:00Z'
labels:
  - bin
  - owner-decision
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

Promoted 2026-11-29 by the owner (AskUserQuestion, over "narrow and document" and "fresh implementer"), after PR #490's sixth review round. That round found the validator still bypassed: under bash 5.3, `"${ cd /; }"` runs a cd in the current shell, and `mapfile -C 'cd / #'` evaluates a quoted string (both reproduced locally on bash 5.3.15). Rework #490 (draft, branch worktree-agent-b14) so relay-ruling sets the directory by construction (e.g. `--run-in DIR -- CMD`, printing a line that cannot start elsewhere), keeping #490's reusable parts: one `bash -lc` word check with a nonce, and the bash oracles in the probe.

Done 2026-11-29 in #495 (merge e5c5197): `--cwd DIR --run CMD` prints `cd DIR && eval CMD`, each part shlex-quoted; the old cd form is refused with migration text. Reviews: three same-family Sonnet rounds and claude-review PASS; a cross-family pass is still owed. The carried lows in #495's body, plus claude-review's two (help says "runs only in DIR" for "starts in DIR"; `--any-cwd` no longer checks a leading cd target), ride the next relay-ruling PR.
<!-- SECTION:NOTES:END -->
