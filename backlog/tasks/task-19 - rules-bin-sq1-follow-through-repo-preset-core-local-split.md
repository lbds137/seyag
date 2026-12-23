---
id: TASK-19
title: 'rules/bin: sq1 follow-through, repo-preset, core-local split'
status: Done
assignee: []
created_date: '2026-11-19T14:23:00Z'
updated_date: '2026-12-23T01:18:00Z'
labels:
  - rules
  - bin
  - owner-decision
dependencies: []
priority: medium
ordinal: 19000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
- sq1 follow-through: pr-body argv work (details in the private customization ledger).
- cfg3 repo-preset: needs an owner decision on merge rules (ask recorded privately).
- core-local: move machine-specific lines out of the always-loaded core rules into a
  user-level rules file (rules budget: cut before adding).

Needs owner: the repo-preset merge-rules ruling (ask recorded in the private customization ledger, routed via the machine-management session).

Owner ruled 2026-11-19 (AUQ): build the cfg3 repo-preset table next (a named-repo section in USER config presetting knobs before project config; loader refusals respected, probe-pinned like the rest of the config surface). sq1 and core-local ride the same batch when it dispatches.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
State checked 2026-12-22 against main:
- core-local: shipped in the repo (9b87f5b8, 06bbe0ee). A search of core.md for machine terms finds none; the same search finds four lines in the version before 2026-11-09.
- sq1 and prbody-argv: the shell-fed heredoc case is fixed; the open rest is TASK-544.
- cfg3: in progress. First unit: bin/repo-preset reads its merge methods, update-branch, wiki and strict-check values from user config or the environment, with today's values as defaults. The per-repo section in user config named in the 2026-11-19 ruling is not built; it needs a change to both config loader twins, and its scope is being confirmed with the owner.

Owner ruled 2026-12-22 (AUQ): house rules only. The per-repo section in user config from the 2026-11-19 ruling is ruled out as not needed; reopen if a repo needs different merge rules. Evidence: a read of merge settings on all 27 live repos found every actively used one on the house values, the rest on GitHub defaults. This task closes when the repo-preset unit merges.

2026-12-22, closed with #874 (1dff28d3): `repo-preset` reads its merge rules from user config or the environment. The open rest of sq1 is TASK-544.
<!-- SECTION:NOTES:END -->
