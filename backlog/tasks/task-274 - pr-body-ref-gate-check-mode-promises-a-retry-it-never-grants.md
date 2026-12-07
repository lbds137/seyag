---
id: TASK-274
title: 'pr-body-ref-gate: --check mode promises a retry it never grants'
status: Done
assignee: []
created_date: '2026-11-28T15:20:00Z'
labels:
  - hooks
  - pr
dependencies: []
priority: low
ordinal: 274000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found 2026-11-28 opening PR #473 through `pr-open`. The claim-scan block prints "A retry proceeds once this body's text is unchanged, within the same UTC day." (plugins/seyag/hooks/pr-body-ref-gate.sh:1212-1213 on befdbe1) in every mode, but `--check` deliberately never reads or writes ack state (:1116-1118). So `pr-open`'s preflight tells the reader a retry will pass, and the unchanged retry blocks again. Fix: print the retry sentence only when CHECK_MODE is 0; in check mode, say the preflight never acks and the lines must be cited or hedged. Then update the probe that pins the block text.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 `--check` block output carries no retry-proceeds sentence and names cite-or-hedge as the only way through
- [x] #2 Hook-mode block output is unchanged
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
The retry sentence now prints only when `CHECK_MODE` is 0. In `--check` mode the block says "--check never acks a body: cite or hedge each line above, then check again." Hook-mode text is byte-identical: the two existing `echo` lines moved, unchanged, into the `CHECK_MODE -eq 0` arm. The probe pins both sides: hook mode still contains "A retry proceeds", and `--check` lacks it and contains the new line. Against the unfixed hook it prints one FAIL; against the fix, 0. Drafted by the local Gemma worker lane as a test run (482 s, 12 requests, peak context 31.5k), reviewed by the driver.
<!-- SECTION:FINAL_SUMMARY:END -->
