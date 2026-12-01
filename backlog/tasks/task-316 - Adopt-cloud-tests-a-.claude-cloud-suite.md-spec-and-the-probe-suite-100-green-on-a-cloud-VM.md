---
id: TASK-316
title: >-
  Adopt cloud tests: a .claude/cloud/suite.md spec and the probe suite 100%
  green on a cloud VM
status: Done
assignee: []
created_date: '2026-11-30T19:49:00Z'
updated_date: '2026-12-01T21:55:24Z'
labels:
  - ci
  - testing
dependencies: []
priority: high
ordinal: 316000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Owner ask 2026-11-30 (relayed): the local probe suite is the bottleneck (one gate ran 3 h under CPU load, jobs clamped 4->1). Adopt the machine's per-repo cloud-test path, as other repos on the machine already have: write .claude/cloud/suite.md (generic: no private paths or terms; the cloud guard is already vendored, TASK-285), run the probe suite on the cloud VM until it is 100% green, after which a recorded green cloud run on the exact pushed tree counts as the push-gate stamp (owner's per-repo cloud adoption rule). Known VM traps from earlier adopters: root vs non-root user; the worker sandbox needs tun and a sandbox scratch override; the checkout path the probes expect. Probes that genuinely cannot run there get split out, and the owner rules on what the stamp then covers. Coordinate lane A/B on who takes it; ranked next for lane A after TASK-305 and release 0.3.255.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-11-30 probe inventory (lane B, on a8d0723; 144 probes = hooks 48 + tests 96, globs at tests/run-probes.sh:115). (1) ROOT: nothing needs root; the risk is a VM running AS root. Under unshare -r (positive-controlled), 7 probes FAIL because a denied-permission fixture does not deny root: pr-merge-review-check-review (5 cases, chmod 444 ack file ~:1022/:1039), push-tree-guard (fo1 + control, chmod 555 ~:165), config-env (n1, n2, chmod 000 ~:427/:439), session-start ('failed relink line', chmod 555 ~:93), pr-open (case18c, chmod 000 ~:326), replay-stop-hook (crash safety, chmod 000 ~:164), worker-tree-check ('a directory the check can't read', outside its id -u guard ~:164). Already guarded with an id -u skip: cwd-drift-guard, pr-body-ref-gate, route-check, claude-role, cloud-guard, session-stalled, worktree-gitfile-check (price-table self-detects). Fix: the same skip-as-root guard on the 7, or run the cloud suite as a non-root user (userns root approximates real root on DAC only). (2) SANDBOX: only gate-sandbox and worker-sandbox need bwrap + pasta + /dev/net/tun + userns; without them they SKIP (tests/sandbox-capable.sh:21) unless SYG_PROBE_REQUIRE_SANDBOX=1 (GitHub CI sets it, probes.yml:77-79): decide explicitly for the cloud run (the owner rules what the stamp covers). (3) FIXED PATHS: none; the gate passes from a linked worktree and CI runs it under /home/runner as non-root. With HOME = an empty dir, 16/17 HOME-reading probes PASS; gate-sandbox failed only because PATH kept mise shims that need the real HOME (a VM whose node comes from mise would see the same).
2026-12-01 done (PR #521, merge commit 2eb6a5a): adopted .claude/cloud/{setup.sh,step0.md,suite.md}, tests/cloud-setup.probe.sh, and CLAUDE.md Gate update; fixed Ubuntu 24.04 bugs in bin/safe-worktree-clean and bin/gate-sandbox plus 7 probe portability issues. Full 145/145 probe suite passed on Ubuntu 24.04.5 LTS cloud VM (non-root cloudtest, SYG_PROBE_REQUIRE_SANDBOX=1, bwrap=ok pasta=ok, rc=0).
<!-- SECTION:NOTES:END -->
