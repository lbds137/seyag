---
id: TASK-562
title: 'local-suite-guard: know the mode word held (suites wait for the usage reset)'
status: To Do
assignee: []
created_date: '2026-12-23T15:03:11Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 562000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
`SYG_LOCAL_SUITE_MODE_CMD` can print `local` or `cloud`. A third state exists: the shared usage limit is reached, so neither route may run a full suite until the reset. Printed as `held`, the guard takes it for an unknown word (`hooks/lib/checks/local-suite-guard.py`, the "unrecognized mode" note), enforces cloud mode and refuses the local suite. That is safe, but the message then sends the reader to the cloud route, which would be refused too.

Asked for by a peer session on 2026-12-23; not urgent.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 With `held` from the mode command, a local full suite is refused with a message that says suites are held until the reset, with no cloud command and no bypass hint
- [ ] #2 Single test files stay allowed, as in cloud mode
- [ ] #3 A probe row for `held` sits beside the unknown-word row in `hooks/local-suite-guard.probe.sh`
- [ ] #4 The setting's documentation (`config/knobs.tsv`, `docs/config.md`) names the word; whether `SYG_LOCAL_SUITE_MODE` itself takes it is decided and stated
<!-- AC:END -->
