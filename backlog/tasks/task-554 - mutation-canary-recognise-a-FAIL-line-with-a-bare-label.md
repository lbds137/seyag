---
id: TASK-554
title: >-
  mutation-canary: recognise a FAIL line with a bare label
status: Done
assignee: []
created_date: '2026-12-23T09:46:31Z'
updated_date: '2026-12-23T10:20:57Z'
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
- [x] #1 A mutation caught only by `tests/shell_quotes_cases.py` is reported as caught
- [x] #2 A search over the probes and tests lists every FAIL form, and each one is matched by the default pattern
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in #895. Both `mutation-canary` and `probe-red-check` now count `FAIL` followed by a colon or a space at column 0 (`^FAIL[: ]`). An indented `FAIL:` and `FAILED` still do not count. This reverses the one-space negative pinned under TASK-155.

AC #1: a cloud run removed the comment reader in `shell_quotes.py`; only `tests/shell_quotes_cases.py` caught it, and the verdict was CAUGHT with four new failing lines.

AC #2, forms found over the probes and tests: `FAIL:`, `FAIL [`, `FAIL` with two spaces, and `FAIL <label>` (eleven files) are printed at column 0 and all match. `FAIL|` and `FAIL` plus a tab are passed between a probe's own functions and printed again as `FAIL [` or `FAIL` with two spaces, so they need no match. The open review lows are in the carried-lows file.
<!-- SECTION:FINAL_SUMMARY:END -->
