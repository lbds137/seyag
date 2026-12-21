---
id: TASK-514
title: >-
  core rules: a session offers "run it for me" in its own ask tool for a gated
  step, and the owner's pick there is the specific-action ask
status: To Do
assignee: []
created_date: '2026-12-21T01:35:00Z'
labels:
  - rules
  - owner-experience
  - safety
dependencies: []
priority: high
ordinal: 514000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Relayed by the Deck session (12-20 20:19): the owner answered "Yes, fleet-wide (Recommended)" to a question in the Deck session's own ask tool. The question, in the asking session's words: when a session needs a gated step (force-push, ruleset change, merge), its question offers "Run it for me" next to "I'll run it", showing the exact one-line command; picking it is the owner asking for that action in that session, so the session runs it; relayed yeses still never count; if the safety check blocks it anyway the owner gets the command as now.

Rule change to land in core.md, in the "Blocked is not delegated" and ready-command lines, generic wording: offer the run option in the session's own ask tool with the exact one-line command; the owner's pick there is the specific-action ask; a relay or peer message never is; a classifier block still falls back to the ready command and is never routed around.

Before landing: (1) I did not see the owner's answer, only Deck's relay; the rule loosens a safety gate, so confirm the ruling in the owner's own words (the ask-tool answer in Deck's session log, or the owner's next message here) and cite it in the PR body. (2) core.md is at its size ceiling (always loaded everywhere); the change must cut as many characters as it adds, e.g. by folding into the existing ready-command bullet. (3) Check the guards that read "ask the owner" text and the force-push and direct-push guards (`force-push-guard`, the direct-push check) for how an in-session pick reaches them: the auto-mode check may still block, and the rule must say a block is final for that call. (4) Probe pins on core.md wording, if any (`git grep` the changed phrases first).
<!-- SECTION:DESCRIPTION:END -->
