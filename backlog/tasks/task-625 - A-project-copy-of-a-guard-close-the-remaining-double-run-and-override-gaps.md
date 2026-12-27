---
id: TASK-625
title: 'A project copy of a guard: close the remaining double-run and override gaps'
status: To Do
assignee: []
created_date: '2026-12-27T19:36:00Z'
updated_date: '2026-12-27T20:27:00Z'
labels: []
dependencies: []
priority: low
ordinal: 625000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From the review of the 0.12.19 guard batch (read of the change, not reproduced). run.sh now stands down only for a project copy that the settings wire. (1) A project copy run from a git commit hook is not seen as wired, so the plugin copy runs too and the advice is doubled. (2) bin/pr-ci-wait still treats any project copy as an override, wired or not; five comments near it describe the old rule.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
#987 review L6: syg_project_wires is a substring test on the two settings files, so a permissions entry, another folder, another event or disableAllHooks still switches the plugin copy off. A jq check of .hooks[][].hooks[].command would close it.
<!-- SECTION:NOTES:END -->
