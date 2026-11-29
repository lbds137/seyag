---
id: TASK-283
title: >-
  test-tier mechanism: suffix classifier, doc/classifier sync guard,
  tier-distribution command
status: In Progress
assignee:
  - Seyag B
created_date: '2026-11-29T08:48:00Z'
labels:
  - skills
  - bin
dependencies:
  - TASK-281
priority: medium
ordinal: 283000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Split from TASK-281 item 6 on 2026-11-29: TASK-281's doc half ships in the testing-discipline batch; the mechanism is bin/** (lane B) and needs its own probes.

What: (1) a pure suffix check mapping each test file to its tier through a configurable map, one suffix per tier (unit default for a plain test file); (2) a guard that the tier table between the <!-- test-tiers:start --> / <!-- test-tiers:end --> markers in a project's testing doc (seyag's own copy: plugins/seyag/skills/testing-discipline/references/test-tiers.md) and the classifier's tier list stay in sync; (3) a command printing the per-package tier distribution (the pyramid's shape), report-only. Opt-in toggle, generic config (env var or config file), invented fixture names, probes.

Plugin-boundary check (CLAUDE.md, run 2026-11-29): no own release cadence, no own owning session; one per-repo config surface (the suffix map), the same shape as suite-time's per-project budget knob, which already lives with testing-discipline. Verdict: stays in seyag. Re-run the check if it grows a ratchet or per-language plugins.

Promote when: lane B picks it up after TASK-281's doc half merges; tell the TASK-281 requester the version.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 classifier, sync guard and distribution command ship generic, configurable and toggled (opt-in), with probes
- [ ] #2 the sync guard reads the marker-delimited table in references/test-tiers.md without a doc rewrite
- [ ] #3 probes green; coupling lint clean
- [ ] #4 TASK-281's requester told the version
<!-- AC:END -->
