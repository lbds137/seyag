---
id: TASK-466
title: >-
  shellcheck-gate: pin the shellcheck binary — the unpinned uvx fallback reds
  untouched files
status: Done
assignee: []
created_date: '2026-12-18T16:22:00Z'
updated_date: '2026-12-18T23:24:00Z'
labels:
  - bin
  - tests
dependencies: []
priority: medium
ordinal: 466000
---

## Description

`bash plugins/seyag/bin/shellcheck-gate -S warning` exits 1 with findings on
2026-12-18 at base 655f374b AND at the TASK-438 PR 6 tree (6d0993cd) with
BYTE-IDENTICAL finding profiles — every finding in a file that diff never
touched (ask-command-echo-check.sh, blocking-question-channel-check.sh,
dispatch-posture-gate.probe.sh, private-term-guard.probe.sh,
recursive-rm-guard.probe.sh, tests/keys.probe.sh,
tests/pipe-early-exit.probe.sh, tests/run-probes-runner.probe.sh,
.claude/cloud/setup.sh; codes SC2337, SC2336, SC2128, SC2178, SC2209).

Cause: shellcheck is not installed locally, so the gate falls back to
`uvx --from shellcheck-py shellcheck` (bin's `SYG_SHELLCHECK_BIN` default +
uvx fallback, ~:61 and ~:79-80). That floats to the latest published
shellcheck, and each release adds codes that fire on old, previously-clean
files. The repo gate contract ("no output" before push, per CLAUDE.md) is
currently unsatisfiable on ANY tree of this repo.

Evidence the diff itself is clean: the eight shell files changed in PR 6
pass `uvx --from shellcheck-py shellcheck -x -S warning` with rc 0 and no
output under the same floating version.

Fix shape: pin the shellcheck version (a version-pinned uvx spec as the
gate's fallback default, or an installed/pinned `SYG_SHELLCHECK_BIN`), and
bump that pin only with a whole-repo re-run whose findings are dispositioned
in the same change. Not folded into PR 6 — a gate change is outside that
unit's scope; PR 6's body documents the drift and the driver judgment
(changed-files clean + identical-at-base profile).
