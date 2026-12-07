---
id: TASK-367
title: 'delegation: every acceptance criterion in the brief template names its proof'
status: Done
assignee: []
created_date: '2026-12-07T16:08:55Z'
labels:
  - delegation
dependencies: []
priority: medium
ordinal: 367000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
In the delegation skill's brief template, require each acceptance criterion to name its proof: the exact command to run and the rows or output that show it passed. A runner can then re-run those commands and check the named rows mechanically instead of trusting the worker's report. Motivating case: a worker reported a probe as passing when its new rows were trapped in an unterminated heredoc and never ran; a named "rows X, Y, Z print ok" proof would have failed on re-check.

Scope widened 2026-12-07 for a model-free result checker: every brief also carries a machine-readable `~~~brief-fields` block (schema 1: allowed_paths, proof_commands, red_rows), validated by a new `brief-fields` bin (`--json` for the runner, `--allowlist FILE` for the runner's command allowlist, duplicate red_row labels rejected), with tracked valid/invalid fixtures as the cross-repo contract. Enforcement stays opt-in: no hook requires the block.
<!-- SECTION:DESCRIPTION:END -->
