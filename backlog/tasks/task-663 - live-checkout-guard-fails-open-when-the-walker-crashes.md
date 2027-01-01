---
id: TASK-663
title: live-checkout-guard fails open when the walker crashes
status: Done
assignee:
  - seyag
created_date: '2027-01-01T06:46:00Z'
updated_date: '2027-01-01T08:53:00Z'
labels:
  - hooks
  - owner-decision
dependencies: []
priority: medium
ordinal: 663000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
The hook's two entries in plugins/seyag/hooks/events.json (lines 146 and 253 on 2027-01-01) carry no onFailure block, unlike discard, push-tree, force-push and push-bypass; lib/cli_runner.py returns rc 0 with no output on any exception, so a walker crash silently allows mutating git in the live checkout (observed on a broken scratch mirror during the 2027-01-01 advisor pass on TASK-659; installed-plugin repro would need an injected fault). Marking it fail-closed is an availability trade-off: a crashed walker would block each Bash call in a live-root session until fixed (other sessions unaffected; SYG_ALLOW_LIVE_CHECKOUT bypass remains). At minimum a probe row should pin the chosen verdict for a raised exception, whichever way the owner picks.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2027-01-01 (lane A, advisor pass on TASK-659): finding filed per the advisor report; the owner pick is the wait - fail-closed matches the fleet convention (the four sibling mutation guards all carry onFailure block) and the guard protects the one checkout every session loads, at the cost of blocking Bash calls in a live-root session until the walker is fixed.

Owner ruling 2027-01-01: fail-closed (block on walker crash). Verified fix shape in code: the decisive layer is hooks/lib/cli_runner.py, whose outer except Exception returns 0 - any guard crash becomes an allow before events.json is consulted, so adding onFailure block to the entries alone would never fire. Fail-closed means cli_runner turns an unexpected exception into a deny decision or non-zero exit, plus onFailure block on both live-checkout entries in hooks/events.json as the second layer (sibling shape: lines with runner python + onFailure block). Probe: nothing pins live-checkout wiring today (searched tests/ for onFailure pins; agy-adapter stub-fc-crash and cloud-guard assert their own guards - copy those shapes). The 2027-01-01 window hit the usage gate (z.ai 5h at 87 percent) right after the ruling, so implementation is the next window's first unit.

Second code read of origin/main, same day: the inner except at hooks/lib/cli_runner.py:57-62 already routes crashes through fail_closed.crash_result - rc 0 unless run.sh names the hook fail-closed, so a named-fail-closed route exists in cli_runner and the fix may largely be naming live-checkout-guard there. The outer except Exception: return 0 at :63-67 still allows every load failure (import/module errors) unconditionally, so the open question for the spec is whether fail_closed.names() coverage extends to the load-failure path or that path needs its own deny. Shape: name the hook fail-closed, cover the load path, keep onFailure block on both events.json entries as the second layer; probe rows per agy-adapter stub-fc-crash and cloud-guard wiring shapes.

CI round on PR #1066: ruled set and knob docs updated to 13 fail-closed guards; the card rides its claiming PR per card-fate.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Done in PR #1066: both live-checkout-guard entries in events.json carry onFailure block; lib/cli_runner.py and lib/event_bundle.py route load failures (missing module, unloadable module) through fail_closed.crash_result with a synthesized `ImportError: no check module for '<name>'`, byte-identical across runner modes; a load-time SyntaxError stays fail-open; the ruled fail-closed set in tests/hook-wiring.probe.sh and the knob docs now carry 13 guards. Follow-up filed as TASK-666 (run.sh single-hook mode still fails open on a missing module despite onFailure block; event mode unaffected).
<!-- SECTION:FINAL_SUMMARY:END -->
