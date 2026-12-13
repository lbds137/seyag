---
id: TASK-398
title: 'probe hermeticity audit: sandbox or explicit knobs for every probe whose bin reads seyag config'
status: Done
assignee: []
created_date: '2026-12-10T00:00:00Z'
updated_date: '2026-12-13 14:27'
labels:
  - tests
dependencies: []
priority: medium
ordinal: 398000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Filed from the seyag PR #678 review round 5 (medium) and the driver's class sweep of that finding.

The leak class: a probe whose bin calls `config_env.syg_config_env` leaves an exercised knob unset; the loader refills it from the user's (or project's) seyag config, and an adopter with that knob set floods the sanctioned local canary with config errors. The cloud VM has no user config, so CI stays green and cannot catch the class. Observed live for `tests/process-baseline.probe.sh` (`SYG_PROCESS_EXEMPTIONS`): every case exited 2 under a user config holding a bogus knob path; fixed in #678 by sandboxing the probe (`export XDG_CONFIG_HOME="$T/xdg" HOME="$T/home"; unset CLAUDE_PROJECT_DIR SYG_CONFIG` right after the fixture dir is created).

Audit numbers at filing (seyag session, 2026-12-10): `git grep -l 'syg_config_env' -- plugins/seyag/bin/` names 50+ bins; `git grep -l 'export XDG_CONFIG_HOME' -- tests/` names 10 test files. Most other probes set the knobs they exercise explicitly per call, so absence of a sandbox is not by itself a defect — but whether each probe's unset knobs are covered has never been checked per probe.

Fix shape: one pass, batch by defect class. For each probe whose bin reads seyag config: either export the sandbox form above (mirroring the process-baseline/backlog-lint shape) or record that every knob its bin reads is set explicitly per call. Then spot-prove: run a sample of the sandboxed probes with `XDG_CONFIG_HOME` pointed at a fixture config setting a bogus knob — each stays green.

Tests: the audit table itself is the record; poisoned-environment runs (fixture config with a bogus `SYG_*` value) stay green for the sampled probes.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The audit table exists: for every test file whose bin calls config_env — its bin's read knobs, and covered-by-sandbox / covered-by-explicit-per-call / uncovered
- [x] #2 Every uncovered probe gets the sandbox form (fixture XDG_CONFIG_HOME/HOME, unset CLAUDE_PROJECT_DIR/SYG_CONFIG), matching the process-baseline probe's shape
- [x] #3 A poisoned-environment run (fixture config with a bogus SYG_* knob) stays green for a representative sample of the sandboxed probes
- [x] #4 The convention is stated once (a line in the testing docs or the first sandboxed probe) so new probes copy it
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in PR #714 (merged `8d5cbe40`, cloud run `b398-8ee4ab4578-20261213T191044Z`, tree `c127373a69`, `167 passed, 0 failed`, `claude-review` PASS).

- **Complete audit (54 config-reading bins / 69 probes; full 69-row table in PR #714 body):** pre-PR -> post-PR: `13` uncovered -> `0`, `15` partial-sandbox (across 10 files) -> `0`, `7` covered-by-explicit-per-call (`api-credit`, `config-env`, `context-audit`, `keys`, `resource-profile`, `scratch-dir`, `usage-sweep`) -> `7`, `34` covered-by-sandbox -> `62`.
- **Convention documented once:** `tests/process-baseline.probe.sh` carries the canonical top-of-file sandbox comment (`XDG_CONFIG_HOME` + `HOME` under `mktemp`, `unset CLAUDE_PROJECT_DIR SYG_CONFIG`).
- **13 uncovered probes sandboxed:** `agy-extract`, `claude-usage` (keeps `XDG_CONFIG_HOME` unset and exports `HOME="$tmp"` for its `$HOME/.config/seyag/config.toml` fallback test), `lines-check`, `mining-coverage`, `parity-matrix-lint`, `pin-actions`, `pr-ci-wait`, `price-table`, `railway-ops`, `run-probes-runner`, `security-sweep`, `whitespace-only-diff`, `zai-usage`.
- **10 partial-sandbox files completed (`+HOME` / `unset SYG_CONFIG`):** `backlog-lint`, `brief-fields`, `long-job-chain-check`, `long-job`, `pr-closeout`, `safe-worktree-clean-fixture.sh` (covers all 6 `safe-worktree-clean*.probe.sh` files), `scope-drift`, `store-lint`, `test-tiers`, `worktree-transfer`.
- **Poisoned-env verification:** under poisoned `XDG_CONFIG_HOME` + `CLAUDE_PROJECT_DIR` + `SYG_CONFIG=0`, all 24 edited probes pass (`rc=0`, 0 `FAIL` lines, 0 `seyag config:` stderr leaks), vs. failures/leaks on `main` across `agy-extract`, `whitespace-only-diff`, `parity-matrix-lint`, `security-sweep`, `zai-usage`, `price-table`, `lines-check`, `pin-actions`, and `railway-ops`.
<!-- SECTION:NOTES:END -->
