---
id: TASK-422
title: Config-fed command guard for harnesses without a permission classifier
status: To Do
assignee: []
created_date: '2026-12-13T22:50:00Z'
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
- [ ] #1 Inventory: each settings ask/deny entry is listed with its hook twin or none, positive-controlled
- [ ] #2 An opt-in guard family reads a generic config list (SYG_* knob or seyag.toml) of command patterns with ask or deny per entry, with its components.tsv toggle and probe
- [ ] #3 force_ask behaviour in a headless agy worker is measured once and recorded; if it hangs or auto-allows, the guard denies there instead
- [ ] #4 Classifier free-form judgment recorded Ruled Out (depends on the host's model-based permission classifier)
<!-- AC:END -->
