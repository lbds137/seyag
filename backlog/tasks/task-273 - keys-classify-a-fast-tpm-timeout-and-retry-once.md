---
id: TASK-273
title: 'keys: classify a fast TPM device timeout as TPM busy and retry once'
status: Done
assignee:
  - Seyag B
created_date: '2026-11-28T15:00:00Z'
updated_date: '2026-11-30T10:42:00Z'
labels:
  - bin
  - keys
dependencies: []
priority: medium
ordinal: 273000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported 2026-11-28 by the machine's ops session (4 occurrences in 11 h; one killed a headless worker's key read at startup). `systemd-creds decrypt` exits 1 within ~2 s with "Failed to decrypt: io.systemd.System" while the kernel logs "tpm tpm0: Operation Timed out" and systemd-creds logs "Tss2_Tcti_Device_Init() … errno 62: Timer expired". `keys get` treats it as a hard decrypt failure: its hint (plugins/seyag/bin/keys:336-337, read on befdbe1) names a SYG_KEYS_NAME mismatch, a TPM reset or another user, which points the reader the wrong way. Only a slow call reaches the wall-clock timeout path (:301-325).

Fix shape: when the systemd-creds stderr carries the TPM-timeout signature (errno 62 / "Timer expired" from the TCTI init, "Operation Timed out"), classify it as "TPM busy/timed out", retry once after a short backoff, and on a second failure say that in the message instead of the name/reset/user hint. Decide whether it should also set the stall marker the slow-timeout path sets.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A stubbed SYG_KEYS_CREDS_CMD that exits 1 with the TPM-timeout stderr once, then succeeds, makes `keys get` succeed after one retry
- [x] #2 A stub failing that way twice yields a "TPM busy/timed out" message, not the SYG_KEYS_NAME/reset/user hint
- [x] #3 A plain decrypt failure (other stderr) keeps today's hint and is not retried
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Premise correction: the TSS "errno 62: Timer expired" and kernel "Operation Timed out" lines go to the journal, not to the client. Real-world `keys` stderr carries only "Failed to decrypt: io.systemd.System" (checked in session logs and the journal). So the classifier matches that generic error, with the timeout phrases kept as extra matches. A wrong name ("Name in credential doesn't match expectations.") and a corrupt file ("Failed to read encrypted credential data: Invalid argument") print their own text and are not retried.

Design: a generic failure is retried once, after SYG_KEYS_RETRY_S (default 1 s), but only when the first attempt failed in under half of SYG_KEYS_TIMEOUT_S. That keeps a caller budgeting keys at 30 s (lock 10 + timeout 10) within its budget: worst case 10 + 5 + 1 + 10 = 26 s. A second generic failure names "TPM busy/timed out", points to `journalctl -k`, and keeps the old hint for the case without the kernel line. It writes no stall marker; only the wall-clock timeout path writes one. Encrypt gets the same retry. Probe tests/keys.probe.sh cases i–vii pin all of this; mutation canaries on the pattern, the half-timeout bound, the second-failure branch and decrypt-only retry each go red.
<!-- SECTION:FINAL_SUMMARY:END -->
