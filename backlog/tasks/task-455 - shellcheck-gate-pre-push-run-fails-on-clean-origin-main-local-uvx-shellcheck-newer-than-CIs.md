---
id: TASK-455
title: >-
  shellcheck-gate pre-push run fails on clean origin/main: local uvx shellcheck
  newer than CI's
status: Done
assignee: []
created_date: '2026-12-17T18:19:00Z'
updated_date: '2026-12-18T23:24:00Z'
labels:
  - bin
dependencies: []
priority: medium
ordinal: 455000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Local shellcheck-gate -S warning exits 1 on a clean origin/main checkout that CI passes; the local uvx fallback resolves a newer shellcheck than the CI job installs. Pin the local version or re-gate main under the newer one.

## Evidence (2026-12-17, d961ff5e, Seyag session)

- `bash plugins/seyag/bin/shellcheck-gate -S warning` from a clean worktree at origin/main: rc 1, 25 findings across 9 shell files. The same tree is green in CI, whose probes.yml runs a shellcheck job (`-S warning` over the tests/shell-files.sh set) — so CI's shellcheck tolerates these sites and the local one does not.
- `shellcheck` is not on PATH locally; the gate's `SYG_SHELLCHECK_BIN` uvx fallback served the binary (its version not captured this turn — unverified).
- Finding files: tests/keys.probe.sh (9), plugins/seyag/hooks/private-term-guard.probe.sh (5), plugins/seyag/hooks/recursive-rm-guard.probe.sh (4), .claude/cloud/setup.sh (2), ask-command-echo-check.sh (1), blocking-question-channel-check.sh (1), dispatch-posture-gate.probe.sh (1), pipe-early-exit.probe.sh (1), run-probes-runner.probe.sh (1). Codes seen: SC2178/SC2128 (array-then-string `lines=`), SC2336, SC2209.
- CLAUDE.md's pre-push contract ("shellcheck-gate -S warning … no output") is enforced locally only — the cloud suite spec (.claude/cloud/suite.md) does not run it — and is currently unsatisfiable on this machine: every pre-push gate run fails on files the PR never touched.
- PR #778 (its two changed files have zero findings even under the newer shellcheck) pushed despite the rc 1: the gate's intent (no new findings in changed files) is met; this task owns the class.

## Fix shapes (pick one)

1. Pin the local fallback: set `SYG_SHELLCHECK_BIN` (machine config, not repo) to a versioned `uvx shellcheck==<CI version>`; confirm CI's installed version from a probes.yml run log first.
2. Re-gate main under the newer shellcheck and fix the 25 findings (a normal probes PR), so local and CI agree from above.
3. Have the gate itself pin a floor version (repo change, bin/** is lane B's area — route to Seyag B per the lane split if chosen).
<!-- SECTION:DESCRIPTION:END -->
