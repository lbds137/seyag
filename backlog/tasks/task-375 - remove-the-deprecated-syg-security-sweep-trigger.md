---
id: TASK-375
title: >-
  Remove the deprecated SYG_SECURITY_SWEEP trigger (and the
  SYG_SECURITY_SWEEP_REPOS-alone opt-in)
status: To Do
assignee: []
created_date: '2026-12-08T05:40:00Z'
updated_date: '2026-12-17T20:08:00Z'
labels:
  - config
dependencies: []
priority: low
ordinal: 375000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
In 0.3.295 (TASK-369 U3b), the `security` component became opt-in: a `@optin` line in `hooks/components.tsv` keeps it off until `SYG_ENABLE=security` turns it on. For one release, `session-start.sh` still runs the sweep on the old triggers and prints a deprecation line. The old triggers are `SYG_SECURITY_SWEEP=1`, or a non-empty `SYG_SECURITY_SWEEP_REPOS` without `SYG_ENABLE=security`.

Trigger: the first release after 0.3.295. Remove these:
- the legacy branch and its deprecation line in `session-start.sh`
- the matching rows in `session-start.probe.sh`
- the `SYG_SECURITY_SWEEP` row in `config/knobs.tsv` (regenerate `docs/config.md`)
- the deprecation mentions in the README and the security-sweep skill

Before removing, check that no machine settings or config file still sets `SYG_SECURITY_SWEEP`.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 `git grep SYG_SECURITY_SWEEP\b` finds no live reader (CHANGELOG history excepted)
- [ ] #2 A config key `syg_security_sweep` warns as unknown (config-env probe case)
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L075.1 session-start: Optionally honour SYG_HEADLESS_OFF component names in _syg_open when TASK-375 touches the components path. [entry item 2: _syg_open honouring SYG_HEADLESS_OFF component names, deferred to TASK-375's legacy-trigger removal; not re-verified in components.sh this run]
<!-- SECTION:NOTES:END -->
