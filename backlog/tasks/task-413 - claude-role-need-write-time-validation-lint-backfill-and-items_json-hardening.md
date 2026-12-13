---
id: TASK-413
title: >-
  claude-role: --need write-time validation, --lint format check, and
  items_json parser hardening
status: Done
assignee:
  - seyag-b
created_date: '2026-12-13T01:38:00Z'
updated_date: '2026-12-13T09:50:00Z'
labels:
  - bin
  - claude-role
  - guards
dependencies: []
priority: high
ordinal: 413000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Companion bin-side hardening to TASK-396 (`section-write-guard`, single-writer enforcement on CLI-managed markdown sections). Once `section-write-guard` directs all writes to protected role-file sections through `claude-role --need` / `--need-done`, `plugins/seyag/bin/claude-role` should enforce canonical item formatting at write time, provide a read-only `--lint` verb to flag malformed legacy items across role files, and harden `items_json` parsing so malformed or quirky bullets cannot render broken fields.

Strictly generic and public-safe: no private names, personal paths, or downstream repo names in code, probes, or docs.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 `claude-role --need` validates item text at write time: rejects embedded newlines, duplicate `(added ...)` or `(due ...)` tags, malformed `--due` dates, or unparseable/empty descriptions with a clear stderr message and non-zero exit (no file mutation)
- [x] #2 `claude-role --lint [--file F]` inspects configured role file(s)' protected owner-needs and in-person sections and reports format violations (undated bullets, short `MM-DD` dates instead of `YYYY-MM-DD`, stray non-bullet prose, wrapped/indented sub-bullets, trailing text after `(added YYYY-MM-DD)`) with file/line context and non-zero exit when any violation is found
- [x] #3 `items_json` parsing in `plugins/seyag/bin/claude-role` handles malformed bullets, missing em-dash/unblocks separators, and repeated `unblocks` prefixes cleanly without crashing or emitting garbled fields
- [x] #4 Dedicated probe rows in `tests/claude-role.probe.sh` cover `--need` rejection cases, `--lint` pass and failure shapes, and `items_json` edge cases; `shellcheck-gate -S warning` clean
<!-- AC:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Shipped in PR #701 (head `579b6144`, merged 2026-12-13): `--need` write-time validation, `--lint [--file F]` format check, `items_json` hardening, probe rows. Cloud suite green (`task413r2-579b6144af-20261213T091916Z`; the first run caught a missing `-B` bytecode guard, fixed in `579b6144`), CI green, claude-review PASS. Follow-up TASK-415 (user-visible tag-matcher false positive); review lows carried.
<!-- SECTION:FINAL_SUMMARY:END -->
