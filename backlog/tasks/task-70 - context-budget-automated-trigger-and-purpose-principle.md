---
id: TASK-70
title: >-
  context-audit: an automated trigger for the always-loaded budget, plus the
  purpose principle
status: Done
created_date: '2026-11-22T05:50:00Z'
updated_date: '2026-12-13T15:50:00Z'
labels:
  - context
  - rules
dependencies: []
priority: medium
ordinal: 70000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Measured on one heavy consumer: about 48k tokens are loaded up front. The shared base is about 15k of that: core rules about 5.5k, the memory index about 4.7k, and about 37 skill descriptions about 3.7k.

Already shipped (checked against the code): `context-audit weigh` counts SessionStart hook output from the newest transcript, and `--budget BYTES` / `CONTEXT_AUDIT_BUDGET` exit 1 past a budget (815463c; `plugins/seyag/bin/context-audit:16-18`). doc-audit names a manual trigger: run it before a PR that grows the up-front set (`plugins/seyag/skills/doc-audit/SKILL.md:38`).

Missing: a trigger that fires without anyone remembering it.
1. A SessionStart warning (its own component, off by default or warn-only) when the folder's up-front set exceeds a configured budget, and/or a CI check for repos that set a budget.
2. Restate the rule in the warning or CI message text itself, not as new rule text: always-loaded text holds hard constraints and pointers; procedures go to skills; domain detail goes to `paths:`-scoped rules. core.md:147 and doc-audit already carry it; do not add a third copy or grow core.md.
3. The owner's principle that complexity must serve a purpose: keep a piece only where it earns its place, and show each piece next to its purpose. core.md:146 already carries the first half. Add "show each piece next to its purpose", for example as a purpose column in weigh's output or doc-audit's table, without growing core.md (see TASK-71).

Disposition 2026-12-13 (CLAIM-STALE, owner's ruling; the coordinator check-in): stale In Progress claim with no activity for 33h released to To Do; claim removed. Blocker: the held queue (owner ruling 2026-12-04); this sits behind the cut/sweep/550/348 items. Promotion trigger: the owner lifts the held queue or ranks it up. Worktree `t70ctx` is still on disk; removing it needs the owner's yes.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Priority high → medium 2026-11-27 (owner priorities, relayed by the coordinator; triage pass 11-27, score 1.12, suggested "later"): about 48k up-front tokens measured but no friction count, and `weigh --budget` (815463c) already covers part of the need. What remains is the SessionStart warn component, the purpose column and a probe.

Disposition 2026-12-12 (unit t70ctx, worktree branch worktree-agent-t70ctx): the automated trigger shipped as a session-start `context-budget` component (registered in `full`; `SYG_DISABLE=context-budget` and `SYG_STABLE_PROMPT=1` skip it) — when `CONTEXT_AUDIT_BUDGET` is a positive integer and `context-audit weigh <session-dir>` exits 1, the hook appends weigh's own `OVER BUDGET` line prefixed `seyag context budget: ` (rule text stays in weigh: one copy, no drift). The purpose-beside-piece half shipped in doc-audit's Report line: each proposed move, cut or deletion now states the piece's purpose in one clause, and a piece with no statable purpose is a cut candidate. Pinned by five new rows in `tests/context-audit.probe.sh`; the weigh-output purpose-column alternative was ruled out in TASK-71's 12-12 closure (no purpose metadata exists to show; doc-audit's Report is where purpose is statable).

Shipped in PR #754 (merged dce792d6, 2026-12-14; claude-review PASS, lows carried).
<!-- SECTION:NOTES:END -->
