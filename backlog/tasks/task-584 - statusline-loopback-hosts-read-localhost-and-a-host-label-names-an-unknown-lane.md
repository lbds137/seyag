---
id: TASK-584
title: 'statusline: loopback hosts read localhost; a host label names an unknown lane'
status: In Progress
assignee: []
created_date: '2026-12-24T20:13:40Z'
updated_date: '2026-12-24T20:13:40Z'
labels:
  - bin
  - statusline
dependencies: []
priority: medium
type: enhancement
ordinal: 584000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Deck-reported statusline gaps on an unknown lane. First: an ANTHROPIC_BASE_URL pointing at a loopback address (127.0.0.1 or [::1], any port) shows the raw address in the lane spot; wanted `localhost` there — display only, lane detection and quota reads keep the raw address, localhost itself and lookalike hosts unchanged. Second: a launcher that knows its endpoint should be able to name the lane for that one session — an optional environment setting showing a cleaned, length-capped label in place of an unknown lane's host, never relabelling a known lane (Anthropic, z.ai, OpenRouter) and never touching detection or quota data.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 An exact loopback host (127.0.0.1 or [::1], any port) renders `localhost`; a localhost base URL and a lookalike host (127.0.0.1.example.com) show unchanged; detection and quota reads keep the raw address
- [x] #2 The label setting names an unknown lane's host instead; known lanes keep their names; control characters are stripped and the value capped at 64 characters
- [x] #3 A host-less base URL still shows the label (the launcher's chosen name is the point), and no escape sequence in the value can reach the terminal through the echo -e render (backslashes escaped at the label site, as the model-name path already does)
- [x] #4 Probe rows cover the four host cases, the label, the known-lane pass-through, the cleaning and cap, and the escape path; knobs.tsv and docs/config.md mirror the setting
- [ ] #5 On main (merged via #964); the status flips Done at that merge
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- On #964 (review rounds; the knob's review asked for the `host` config flag so a project config file cannot set it — accepted, closing the cloned-repo injection vector).
- The escape hole was found by the PR's claude-review: `clean` strips control bytes but `echo -e` renders escape-sequence text; the fix doubles backslashes at the lane_label assignment, covering the pre-existing $vendor path too.
<!-- SECTION:NOTES:END -->
