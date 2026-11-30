---
id: TASK-316
title: >-
  Adopt cloud tests: a .claude/cloud/suite.md spec and the probe suite 100%
  green on a cloud VM
status: To Do
assignee: []
created_date: '2026-11-30T19:49:00Z'
labels:
  - ci
  - testing
dependencies: []
priority: high
ordinal: 316000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner ask 2026-11-30 (relayed): the local probe suite is the bottleneck (one gate ran 3 h under CPU load, jobs clamped 4->1). Adopt the machine's per-repo cloud-test path, as other repos on the machine already have: write .claude/cloud/suite.md (generic: no private paths or terms; the cloud guard is already vendored, TASK-285), run the probe suite on the cloud VM until it is 100% green, after which a recorded green cloud run on the exact pushed tree counts as the push-gate stamp (owner's per-repo cloud adoption rule). Known VM traps from earlier adopters: root vs non-root user; the worker sandbox needs tun and a sandbox scratch override; the checkout path the probes expect. Probes that genuinely cannot run there get split out, and the owner rules on what the stamp then covers. Coordinate lane A/B on who takes it; ranked next for lane A after TASK-305 and release 0.3.255.
<!-- SECTION:DESCRIPTION:END -->
