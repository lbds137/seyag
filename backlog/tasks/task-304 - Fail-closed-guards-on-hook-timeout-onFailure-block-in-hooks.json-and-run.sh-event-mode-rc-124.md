---
id: TASK-304
title: >-
  Fail-closed guards on hook timeout: onFailure block in hooks.json and run.sh
  event mode rc 124
status: Done
assignee:
  - Seyag
created_date: '2026-11-30T03:07:00Z'
updated_date: '2026-12-02T15:07:00Z'
labels:
  - security
  - hooks
  - lane-a
dependencies: []
priority: medium
ordinal: 304000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
From TASK-299 grounding. Claude Code docs (hooks.md: timeout default 600 s; a timed-out PreToolUse command hook does not block; 'onFailure': 'block' makes failure or timeout block, requires v2.1.295+). TASK-299 bounds private-term-guard's own work below its limit, but any guard that hangs or crashes still fails open, and run.sh event mode ignores rc 124 for every hook. Candidate class fix: a per-hook fail-closed marker (opt-in toggle) that sets onFailure block in hooks.json and makes run.sh event mode treat rc 124 / crash of a marked hook as a block. Needs: host-version floor probe (claude --version vs 2.1.295), and a decision on which guards are fail-closed (security ones: private-term-guard, push-tree-guard, publish-gate) vs fail-open by design.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Host-version floor verified by probe before onFailure lands
- [x] #2 run.sh event mode blocks on timeout/crash of a hook marked fail-closed; probe pins it
- [x] #3 The fail-closed set is a toggle, documented in knobs.tsv / docs
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
#506 review low 1 (security-touching, so filed here, not carried): in private-term-guard, an early sys.exit(0) inside the try (no terms, no items, bypass message, invalid regex) unwinds into finally; a one-shot alarm landing before finally's DONE[0]=True raises HookDeadline out of finally -> python exit 1 -> wrapper allows (on bypass/invalid-regex the block text is already printed). Microsecond window. Fix: set DONE / disarm before each early exit, or make on_alarm check a flag set before any exit. Folds into this task's fail-closed work (a python crash = allow is the class).

2026-11-30 from TASK-305 council round 3 (in scope here, not there): TASK-305 caps every git call in private-term-guard and session-url-gate by one deadline, but (a) session-url-gate's deadline covers only git calls, not bypass evaluation or matching after the last call, so a kill by the run.sh event-mode timeout (rc 124 = allow) is still possible in principle; (b) a git log -p read stopped at the 4 MiB cap is scanned as a prefix (documented gap); (c) an uncaught python error with an empty git record still allows. A fail-closed marker (this task) is the structural answer to all three.

2026-12-02 owner ruling (default fail-closed set, overrideable via toggle knob): 9 PreToolUse hooks — `private-term-guard`, `session-url-gate`, `publish-gate`, `upstream-submission-guard`, `env-print-guard`, `recursive-rm-guard`, `push-tree-guard`, `pr-merge-review-check`, and `pr-body-ref-gate`. Host floor probe verified Claude Code `2.1.334` (>= `2.1.295`) supports `"onFailure": "block"` on individual command hooks in `hooks.json`.

2026-12-02 shipped: added onFailure: "block" to the 9 ruled PreToolUse Bash guards in hooks.json (plus timeout: 600 on session-url-gate, #517 low 1); wired event-mode and single-hook-mode fail-closed handling (rc 124/137/crash) with host-scoped SYG_FAIL_CLOSED_HOOKS toggle in run.sh, knobs.tsv, docs/config.md, and README.md; folded #506 low 1 (disarm ITIMER_REAL / done_exit() before early sys.exit(0) in private-term-guard.sh), council R3 (c) (propagate non-zero python exit mapped 2->1 in private-term-guard.sh and session-url-gate.sh), and #517 lows 2-4 (gate unarmed commit_diff._log_patch post-EOF wait on armed, document start_new_session SIGKILL orphan residual, and add except Exception + unarmed _log_patch probes). Verified by probe-red-check, 4/4 mutation-canary catches, shellcheck-gate -S warning, cross-family council review (mistralai/mistral-medium-3-5 PASS), and full probe suite.
<!-- SECTION:NOTES:END -->
