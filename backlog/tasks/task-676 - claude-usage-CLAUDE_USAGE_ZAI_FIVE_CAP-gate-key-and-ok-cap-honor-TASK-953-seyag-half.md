---
id: TASK-676
title: >-
  claude-usage: CLAUDE_USAGE_ZAI_FIVE_CAP gate key and --ok cap honor (TASK-953
  seyag half)
status: Done
assignee:
  - seyag-a
created_date: '2027-01-01T18:00:00Z'
updated_date: '2027-01-01T20:00:00Z'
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

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2027-01-01 13:35 EST (Seyag A): claimed. Deck brief grounded against the code: the --ok cap honor ALREADY ships (plugins/seyag/bin/claude-usage:669 caps the caller PCT; tests/claude-usage.probe.sh:690-691 pin it; green suite ran it) — the seyag half is the gates-file key (apply_gates_file gate_keys lacks ZAI_FIVE_CAP) plus the re-parse that lets a file-set value reach the gate (zai_five_cap parses at load only, outside parse_week_statics, so apply_gates_file:409 re-run never refreshes it), plus sibling-parity validation/note in the moved block and probe pins. Deviation from the DP TASK-953 brief goes to Deck post-merge.

2027-01-01 14:55 EST (Seyag A): Done — this PR completes the card. The gates-file key + re-parse land in the PR that carries this change; the DP-brief deviation (--ok cap honor already shipped) was told to Deck via queued peer-send; PR number cited post-merge per the #819 convention.

2027-01-01 15:01 EST (Seyag A): merged as #1073 (20bf54ab), all checks green first pass (parity-drift pre-cited in the body). PR cited per the #819 convention.
<!-- SECTION:NOTES:END -->
