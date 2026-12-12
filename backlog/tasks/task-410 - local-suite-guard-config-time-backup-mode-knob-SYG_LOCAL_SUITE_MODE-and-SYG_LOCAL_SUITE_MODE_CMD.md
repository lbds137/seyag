---
id: TASK-410
title: >-
  local-suite-guard: config-time backup-mode knob (SYG_LOCAL_SUITE_MODE and
  SYG_LOCAL_SUITE_MODE_CMD)
status: In Progress
assignee:
  - seyag
created_date: '2026-12-12T23:09:00Z'
labels:
  - hooks
  - guards
  - testing
dependencies: []
priority: high
ordinal: 410000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Add formally sanctioned config-time backup-mode knobs to plugins/seyag/hooks/local-suite-guard.sh so cloud-first repos can run local full suites cleanly when cloud runs are unavailable without injecting an inline per-command bypass env var into the command string. Cloud runs remain preferred when available.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 SYG_LOCAL_SUITE_MODE (user + project config or env; values cloud, local, auto; default cloud) allows normal full-suite commands without inline bypass when set to local, enforces cloud-first when set to cloud, and delegates to SYG_LOCAL_SUITE_MODE_CMD when set to auto or unset/empty; unrecognized values fail closed to cloud with a diagnostic note in the block output
- [ ] #2 SYG_LOCAL_SUITE_MODE_CMD (user config or env only; refused from project .claude/seyag.toml as a _CMD knob) runs only after a command matches as a full-suite violation in an adopted repo (zero forks on non-suite commands), bounded by SYG_LOCAL_SUITE_MODE_CMD_TIMEOUT (internal, default 5 s): exit 0 with trimmed stdout equal to local allows the command; cloud, empty/other output, non-zero exit, or timeout keeps blocking (with a concise diagnostic line on failure or unrecognized output)
- [ ] #3 Block message mentions config-time backup mode alongside SYG_ALLOW_LOCAL_FULL_SUITE=1 while preserving existing pinned hint strings; SYG_ALLOW_LOCAL_FULL_SUITE inline bypass remains intact
- [ ] #4 knobs.tsv (user-ceiling updated with rationale) and regenerated docs/config.md list the new knobs; probes cover all mode/cmd/timeout/precedence/config-scope cases plus the three same-file carried lows
<!-- AC:END -->
