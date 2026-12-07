---
id: TASK-103
title: 'lossy-pipe-guard: a test runner''s --help piped into head is blocked as a suite run'
status: Done
assignee: []
created_date: '2026-11-22T22:30:00Z'
labels:
  - guard-friction
priority: low
dependencies: []
ordinal: 103000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Observed 2026-11-22: `npx vitest --help 2>&1 | grep ... | head -8` was blocked as "check-suite output truncated".

A `--help`/`-h` or `--version` invocation runs no tests, so the suite family should exempt it. Reading a runner's flags is the way to learn them, and the guard makes that read harder.

Fix with a probe pinning both sides: help piped to head passes, while a real `vitest run | head` stays blocked.
<!-- SECTION:DESCRIPTION:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
`SUITE_INFO_READ` (`--help`, `-h` or `--version` as a whole flag; `--helpful-plugin` and `--help=x` do not match) lets `pipeline_block` skip the suite rule for a stage holding a flag read. Every other rule is unchanged. Six probe cases: three reads pass, and three controls stay blocked (`vitest run | head`, `--helpful-plugin`, `git push --help | head`). On the unfixed hook exactly the three read cases FAIL; on the fix, 0 FAIL of 234. Drafted by the local Gemma worker lane as a test run (693 s, 24 turns). Its final message showed an invented diff; the driver reviewed the real worktree diff and fixed the indent and header wording. Follow-up in 0.3.283 (#628 review lows 1-2): the exemption now needs the stage itself to name a flag-honouring runner (pytest, vitest, jest, run-probes, cargo test, go test) and no `.probe.sh` script, so a probe script with `--help` and a span-carried suite beside `--version` both still block; three more probe rows (two red on 0.3.282).
<!-- SECTION:FINAL_SUMMARY:END -->
