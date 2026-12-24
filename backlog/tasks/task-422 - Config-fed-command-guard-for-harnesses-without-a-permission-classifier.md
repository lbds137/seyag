---
id: TASK-422
title: Config-fed command guard for harnesses without a permission classifier
status: Done
assignee: []
created_date: '2026-12-13T22:50:00Z'
updated_date: '2026-12-24T05:03:00Z'
labels:
  - hooks
  - agy
  - guards
dependencies: []
priority: medium
type: enhancement
ordinal: 422000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found by the TASK-404 audit (2026-12-13). Claude Code's auto-mode classifier judges ask/deny entries (e.g. path checkout, force push) that agy has no equivalent for. force-push-guard and discard-guard (TASK-380) already reach agy through the run_command->Bash mapping, so the remainder is: (1) static deny/ask entries in the user's settings with no hook twin, and (2) what an 'ask' decision (adapter: force_ask) does in a headless agy worker, which is unmeasured. The classifier's free-form judgment (e.g. noticing a blocked action re-done another way) is not portable and is out of scope; record it as ruled out with that dependency named.

Weekly fleet mining (2026-12-13 run) shows a blocked action re-done through a harness that has no classifier; that incident class is the trigger evidence.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Inventory: each settings ask/deny entry is listed with its hook twin or none, positive-controlled
- [x] #2 An opt-in guard family reads a generic config list (SYG_* knob or seyag.toml) of command patterns with ask or deny per entry, with its components.tsv toggle and probe
- [x] #3 force_ask behaviour in a headless agy worker is measured once and recorded; if it hangs or auto-allows, the guard denies there instead
- [x] #4 Classifier free-form judgment recorded Ruled Out (depends on the host's model-based permission classifier)
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
AC 1, measured 2026-12-23 by sending example commands through run.sh --event PreToolUse. Guard answers ask: git push --force and -f; control: git clean -fd asks, git status passes. No guard: git stash pop, drop and clear; git log, diff and show with --output; git -c core.hooksPath=...; a project tool's own --force flag. git checkout -- PATH is denied on a dirty path (discard-guard) and passes on a clean one, where nothing is lost. Path-scoped Edit denies were not run.

AC 3, measured the same day with agy 1.6.3: under toolPermission always-proceed, force_ask runs the command without a prompt, in agy -p and in an interactive session; under request-review an interactive session prompts. The adapter now turns every ask into a deny unless SYG_AGY_ASK=ask (TASK-575, #936), so an ask entry of this guard gets that for free.

AC 2: shipped in #938 (9a7ce271). `command-rules-guard` reads `SYG_COMMAND_RULES_FILE` (default `~/.config/seyag/command-rules`), one `ask PATTERN` or `deny PATTERN` per line; component `command-rules`. It does nothing until the file exists. Replayed over a week of local commands (141,676) with a real list: 53 matches, and the 40 read were all real uses.

AC 4, Ruled Out: noticing that a blocked action is being done another way depends on the host's model-based permission classifier. A pattern list cannot judge intent. What stays portable is each listed command, matched behind `sudo`, `bash -c`, a substitution or git global options.
<!-- SECTION:NOTES:END -->
