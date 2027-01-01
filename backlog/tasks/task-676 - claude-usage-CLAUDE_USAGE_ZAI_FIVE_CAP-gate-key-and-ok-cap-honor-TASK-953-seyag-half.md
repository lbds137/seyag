---
id: TASK-676
title: >-
  claude-usage: CLAUDE_USAGE_ZAI_FIVE_CAP gate key and --ok cap honor (TASK-953
  seyag half)
status: To Do
assignee: []
created_date: '2027-01-01T18:00:00Z'
labels: []
dependencies: []
priority: medium
type: enhancement
ordinal: 674000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The seyag half of the coordinator's cross-repo TASK-953 (its repo's side owns the fleet config; filed at the coordinator's request, 2027-01-01 12:53 EST):
1. Add CLAUDE_USAGE_ZAI_FIVE_CAP to the key list of the gates file in claude-usage (apply_gates_file).
2. Let --ok use that cap when the caller passes a higher PCT — the z.ai 5-hour stop threshold becomes caller-tunable (ruling in force: work to 98; the week cap still stops).

Probe rows in tests/claude-usage.probe.sh: the new key parses from the gates file and --ok honors the higher cap on the zai-5h meter.
<!-- SECTION:DESCRIPTION:END -->
