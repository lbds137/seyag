---
id: TASK-183
title: >-
  #434 review lows: knobs row order, home-relative runner paths, gh timeout
  ceiling, probe header
status: Done
created_date: '2026-11-25T20:00:00Z'
updated_date: '2026-12-13T15:50:00Z'
labels:
  - hooks
  - review-lows
dependencies: []
priority: low
ordinal: 183000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The Claude review of PR #434 passed (merge 42952bb, 0.3.227) and raised four lows. Each needs a fix or a recorded ruling:

1. `plugins/seyag/config/knobs.tsv`: the `SYG_PR_MONITOR_GH_TIMEOUT` row sits after `SYG_PR_OPEN_UPSTREAM_CHECK`. In C-locale order it belongs before `SYG_PR_MONITOR_SEEN_FILE`. Two older inversions exist as well (`LIVE_CHECKOUT_AUTO`/`LIVE_CHECKOUTS`, the `SESSION_CONTEXT_THRESHOLD_FABLE` block). Decide whether to add a probe that pins the order.
2. lossy-pipe-guard: the optional path prefix in `JOB_TARGET`, `(?:[A-Za-z0-9._/-]+/)?`, cannot start with `~` or `$`. So `~/bin/long-job run x -- y | tail` and `$HOME/bin/long-job run … | grep X` are not blocked. `SUITE_TARGET` has the same gap. Fix both (`~/`, `$HOME/`, `${HOME}/`) with probe cases, or list the miss in the header the way rule 3 lists its misses.
3. pr-monitor-reminder: `SYG_PR_MONITOR_GH_TIMEOUT` has no ceiling, so a value such as 600 brings back the hung-gh stall the bound exists to prevent. Clamp it (30?), or say so in the knob text.
4. `pr-monitor-reminder.probe.sh` header: it says case 16 "re-pins the default". Case 16 actually sets the knob to 2, and the unset path is covered only through 16c's fallback branch. Fix the wording and rewrap the long line.

blocked_on: owner:"Queue held (fleet wind-down, owner ruling 2026-12-04); this task sits 7th in the held queue behind the cut/sweep/550/348/70/71 items". Stale In Progress claim (empty assignee) released back to To Do 2026-12-11.

Disposition 2026-12-13 (CLAIM-STALE, owner's ruling; the coordinator check-in): stale In Progress claim with no activity for 33h released to To Do; claim removed. Blocker unchanged: the held queue (owner ruling 2026-12-04). Promotion trigger: the owner lifts the held queue. Worktree `t183prmon` is still on disk; removing it needs the owner's yes.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

2026-12-12 (unit t183prmon — closes items 1 and 3):

- Items 2 (home-relative runner prefixes) and 4 (probe header rewording) shipped pre-unit: 791bbe05, a1305bca, c731a46f.
- Item 3 closed: `SYG_PR_MONITOR_GH_TIMEOUT` is clamped at 30 in `pr-monitor-reminder.sh` (the knob text in knobs.tsv and docs/config.md names the clamp); pinned by the new probe row `SYG_PR_MONITOR_GH_TIMEOUT=600 is clamped to 30` (case 16d, `pr-monitor-reminder.probe.sh`), which PATH-mocks `timeout` to record the bound the hook hands it.
- Item 1 closed: knobs.tsv within-block order is fixed and pinned by the new within-component order check in `tests/config-reference.probe.sh` (scope-blind: it resets at component change only, so within-component name order is pinned file-wide across the user/internal scope mix). The description's named `SESSION_CONTEXT_THRESHOLD_FABLE` block inversion is obsolete as written: rows 104-106 were already in C-locale order at the tip, and the check confirms. The check names seven base sites of the class, all fixed here with whole-line moves within component blocks: `CLAUDE_USAGE_GATE_MAX_AGE`/`CLAUDE_USAGE_GATES_FILE`, `SYG_OPTIN_FALLBACK`/`SYG_HOOK`, `SYG_LIVE_CHECKOUT_AUTO`/`SYG_LIVE_CHECKOUTS`, the pr block (`SYG_PR_PARITY_BUDGET_S`/`SYG_PR_OPEN_UPSTREAM_CHECK`/`SYG_PR_MONITOR_GH_TIMEOUT`), `SYG_SCRATCH_RM_EXEMPT`/`SYG_SCRATCH_EDIT_EXEMPT`, and `SYG_SCRATCH_ROOT`/`SYG_HARNESS_SCRATCH_ROOT`.
- Scope note (round 2 adjudication): the check first shipped resetting at every scope (field 2) or component (field 3) change, per the unit spec; that clause masked the pr-block fix the description names (that block mixes user and internal scopes). The clause is dropped: component is the real block boundary in this file, and the check is scope-blind. The fixed check cannot name a cross-component pair by construction; any future cross-component ordering observation stays out of its class and would be noted, not moved, by this check's convention.

Shipped in PR #754 (merged dce792d6, 2026-12-14; claude-review PASS, lows carried).
