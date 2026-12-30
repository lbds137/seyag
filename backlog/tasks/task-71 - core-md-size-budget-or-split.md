---
id: TASK-71
title: >-
  core.md: budget or split it so consumers stay under their instruction-file
  limits
status: Done
assignee: []
created_date: '2026-11-22T05:50:00Z'
updated_date: '2026-12-12T06:19:00Z'
labels:
  - rules
  - context
dependencies: []
priority: medium
ordinal: 71000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
core.md (always loaded) is 169 lines and 22,093 bytes on main. It pushes at least one consuming project over that project's own instruction-file line limit.

Options:
- (a) Set a hard byte/line budget for core.md, enforced by a probe, and cut it under the budget.
- (b) Split it: keep hard constraints in core, and move procedures into skills and domain detail into `paths:`-scoped rules, each behind a component toggle so a consumer loads only what it uses.

Choose by measurement: which sections each consumer actually needs, and what each consumer's limit is.

Done when: a probe pins the budget, and the measured consumers are under their limits.

Related: TASK-70.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Priority high → medium 2026-11-27 (owner priorities, relayed by the coordinator; triage pass 11-27, score 0.88, suggested "later"): core.md is 22,916 B on origin/main and still growing, under the lines-check cap of 22,957. It pushes at least one consumer past its limit, but that is not counted. Measure first, then pick option (a) probe + cut or (b) split with toggles.

---

author: seyag
created: 2026-12-12T01:30:00Z

---

- 12-12 closed by measurement (seyag): Done-when met. (1) Probe: shipped — `plugins/seyag/bin/lines-check` + checked-in `.github/baselines/lines-baseline.json` gate rules/claude-md/descriptions on lines+bytes with grace margins (12-12 run: rules 23,928/25,356 B gap 1,428; claude-md gap 34 B; descriptions lines 24/24 gap 0). (2) Consumers measured (current official Claude Code docs, v2.1.346): session-start content incl. always-loaded user rules is never truncated — 40,000-char/file warning threshold, 4 MiB skip; 200-line soft guidance; combined aggregate threshold undocumented. core.md = 23,890 chars / 23,928 B / 176 lines: under every documented limit (~40% headroom to the warning, 24 lines under the soft guidance). The 11-22 "pushes at least one consumer over its limit" premise named no consumer in the store and is unverifiable at the tip; measurement shows none over any documented limit. Option (b) split ruled out: no cap pressure justifies it; revisit trigger = core.md crosses 200 lines or a consumer names a real limit. Deferred: core.md economy pass (doc-audit Step 3), same trigger. agy lane is a second live consumer (`agy-plugin-build` ships core.md as `always_on`).
<!-- SECTION:NOTES:END -->
