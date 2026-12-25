---
id: TASK-595
title: >-
  heredoc-body span anchors: opener-owning-piece precision over the union
  fallback
status: Deferred
assignee: []
created_date: '2026-12-25T15:31:00Z'
updated_date: '2026-12-25T16:29:00Z'
labels:
  - deferred
  - hooks
dependencies: []
priority: low
ordinal: 595000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found in the TASK-593 review round 1 (PR #971), deferred there as precision-only. Heredoc-body substitution spans (`heredoc_body_spans`, plugins/seyag/hooks/lib/shell_quotes.py) always anchor at the fail-closed fallback of `_unplaced_anchor` (plugins/seyag/hooks/lib/shell_state.py) — the union of every walked piece's worlds plus the entry states — because heredoc body text never survives tokenization into a word piece, so no containment tier can attribute the span to the piece that owns it (the one carrying the `<<` opener).

Cost today is precision, not correctness: the fallback is a superset of the worlds where the span can run and replay judges each state independently, so nothing real is missed — more states are replayed than needed. A tighter anchor would link each heredoc-body span to its opener-owning piece instead of falling through.

Deferred. Trigger: replay cost from fallback-heavy spans shows up in probe timing, or the next touch of shell_state deferral logic. Guard: the `deferral_states tier 4` rows in tests/shell-state.probe.sh pin the union — a narrowing keeps them green or consciously replaces them.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
TASK-593 review round 3 (#971): a push inside a heredoc body after any cd drops as ambiguous when the anchor worlds disagree (resolve()'s documented push rule showing through the union anchors). This task's opener-piece anchoring closes it.

TASK-593 review round 5 (#971, PASS lows carried here): repeat the `t593r4 two-span heredoc order` row under 2–3 fixed `PYTHONHASHSEED` values (CI runs the row under the hook's random seed, so a reintroduced set-order span list fails unreliably; the red-first evidence used seeds 2/3 at 388c9cd8, recorded in the #971 body). Rides this task's PR — it touches the same probe.
<!-- SECTION:NOTES:END -->
