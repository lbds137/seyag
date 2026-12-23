---
id: TASK-554
title: >-
  mutation-canary: recognise a FAIL line with a bare label
status: To Do
assignee: []
created_date: '2026-12-23T09:46:31Z'
labels:
  - tooling
dependencies: []
priority: low
type: bug
ordinal: 554000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The default `FAIL_PATTERN` in `plugins/seyag/bin/mutation-canary` matches `FAIL:`, `FAIL` with two spaces, and `FAIL [`. `tests/shell_quotes_cases.py` prints `FAIL <label>: got ... want ...`, so a mutation that only its cases catch is reported INCONCLUSIVE. Seen on a real run: two cases failed as intended and the verdict was inconclusive. Same class as TASK-325.

Either change the test's line to a form the pattern knows, or widen the pattern. Check which other tests print a bare label before choosing.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A mutation caught only by `tests/shell_quotes_cases.py` is reported as caught
- [ ] #2 A search over the probes and tests lists every FAIL form, and each one is matched by the default pattern
<!-- AC:END -->
