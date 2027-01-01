---
id: TASK-667
title: run.probe.sh agy Stop ask-question row is environment-dependent
status: To Do
assignee: []
created_date: '2027-01-01T09:52:00Z'
labels:
  - hooks
dependencies: []
priority: low
ordinal: 667000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The row 'agy Stop: (a) closing question after an ask_question call in the same turn passes' fails deterministically on one machine (two driver runs at the 666-unit base and every run since) while the identical tree is green on the cloud VM: FAIL [rc 0, got block want pass, stderr '' want empty]. Suspect environment sensitivity in the probe's agy Stop fixture (transcript conversion or ask-question detection), not the guards: units touching run.sh stay green everywhere else. Disposition owed: find the input or environment that flips it and pin it in the probe.
<!-- SECTION:DESCRIPTION:END -->
