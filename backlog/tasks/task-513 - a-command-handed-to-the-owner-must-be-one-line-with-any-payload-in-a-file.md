---
id: TASK-513
title: >-
  a ready command handed to the owner must be one line, with any payload in a
  file: enforce it
status: Done
assignee: []
created_date: '2026-12-21T01:25:00Z'
updated_date: '2026-12-29T11:35:43Z'
labels:
  - hook
  - owner-experience
dependencies: []
priority: medium
ordinal: 513000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by the the coordinator session (12-20): the core rules already say a command handed to the owner is one short line with payloads in a file, but nothing enforces it, and a multi-line paste failed today. Build a Stop-time check (own toggle, opt-in profile first, message the coordinator before it is default-on): in the final message, a fenced block that is introduced as something for the owner to run (a `!` line, or text such as "run this") and has more than one command line, or contains a heredoc, is flagged with the fix (write the payload to a file, hand a one-line command that reads it). Design questions: how to tell a command meant for the owner from an example or output block (marker words plus a fence language of bash/sh; err toward not blocking); a multi-line block of code that is output, not a command, must pass. Probe: replay over local logs (`tests/replay-stop-hook.sh <hook> --since 7`), sample the blocks, and include a true-catch row (multi-line paste handed to the owner) and a pass row (a quoted log excerpt).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Implemented opt-in Stop hook `owner-command-shape-check` (`plugins/seyag/hooks/owner-command-shape-check.sh` + `plugins/seyag/hooks/lib/owner_command_shape.py`) and probe `plugins/seyag/hooks/owner-command-shape-check.probe.sh`.

- Opt-in component `owner-command-shape` (`@optin` in `plugins/seyag/hooks/components.tsv`, headless-off, fallback kept off in `lib/components.sh` and `session-start.sh`). Enable with `SYG_ENABLE=owner-command-shape` or `SYG_ENABLE=owner-command-shape-check`; disable with `SYG_DISABLE=owner-command-shape`.
- Triggers on closed fences that either start with `! <cmd>` (untagged or shell-tagged) or are shell-tagged right after a run/paste/execute/type intro sentence, when the fence body has >1 non-blank, non-comment command line or a live heredoc opener (`lib/shell_quotes.py`). Errs toward not blocking on non-shell fences, untagged non-`!` fences, negative intros (example/output/log excerpt/do-not-run), blockquotes, inline mentions, unclosed fences, and signed-empty closings.
- Local replay (`tests/replay-stop-hook.sh owner-command-shape-check --since 7`): `0/515 turn ends tripped across 60 files (0/0 inferred in 0 files without Stop records); 0 live blocks in the logs`.
- Folded carried lows: `docs/hooks.md` (`#985` r2 (1)-(2): Components table rows for `lesson-claim`, `unchecked-admission`, `backlog-priority`, `local-suite`; `SYG_DISABLE` on `live-checkout-guard` and `backlog-priority-guard`) and `plugins/seyag/config/knobs.tsv` (`#998`: `SYG_OPTIN_FALLBACK` default synced).
- Default-on promotion awaits the coordinator confirmation (per card description).
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped opt-in Stop hook `owner-command-shape-check` (`plugins/seyag/hooks/owner-command-shape-check.sh`), judge `plugins/seyag/hooks/lib/owner_command_shape.py`, and probe `plugins/seyag/hooks/owner-command-shape-check.probe.sh`.

- Wired opt-in component `owner-command-shape` (`@optin` in `plugins/seyag/hooks/components.tsv`, headless-off, fallback kept off in `lib/components.sh` and `session-start.sh`, `events.json`, `knobs.tsv`, regenerated `docs/config.md` and `docs/harness-coverage.md`, updated `docs/hooks.md`, `docs/harness-parity.md` `SYG-11`, and `tests/hook-wiring.probe.sh` `optin-fb-drift` + `headless-drift`).
- Local replay (`tests/replay-stop-hook.sh owner-command-shape-check --since 7`): `0/515 turn ends tripped across 60 files (0/0 inferred in 0 files without Stop records); 0 live blocks in the logs`.
- Folded carried lows: `#985` r2 (1)-(2) in `docs/hooks.md` and `#998` (`SYG_OPTIN_FALLBACK`) in `plugins/seyag/config/knobs.tsv`.
- Default-on promotion awaits the coordinator confirmation (per card description).
<!-- SECTION:FINAL_SUMMARY:END -->
