---
id: TASK-39
title: 'probes: readme-coverage probe (promoted from TASK-26)'
status: Done
assignee: []
created_date: '2026-11-20T02:59:00Z'
updated_date: '2026-12-27T17:16:00Z'
labels:
  - probes
dependencies: []
priority: medium
ordinal: 39000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner promoted 2026-11-19 (AUQ, the seyag session, from the TASK-26 candidate list): a probe asserting every shipped bin, skill and rule file has README or docs coverage; failures name the uncovered paths. Was parked in TASK-26 as a readme-coverage probe.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
tests/docs-coverage.probe.sh: every shipped bin, skill, rule and hook script must be named in README.md or a hand-written docs file.
<!-- SECTION:FINAL_SUMMARY:END -->
