---
id: TASK-331
title: 'hook fail-open is invisible to replays: transient internal failures read as clean ALLOWs (replay A/B noise band)'
status: To Do
assignee:
  - Seyag
created_date: '2026-12-03T03:07:21Z'
labels:
  - hooks
  - tests
dependencies: []
priority: low
ordinal: 331000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during TASK-330's replay A/B (tests/replay-hook.sh python-heredoc-edit-guard --since 7, same logs through the pre-change and post-change hook): ~14 of ~700 hits differed between the two runs on long commands (≥200 chars) carrying no bypass token — the same input, blocked in one run and allowed in the other. Verified cause: the guard's fail-open paths (check-3 python spawn or grep -P failure → EDITED empty → allow; documented fail-open) are silent, so a transient failure under load (here: the post-window-reset fleet resume) reads as a clean ALLOW — in replays, in before/after comparisons, and live. Runtime control: the sampled command blocks deterministically (3/3 post-change hook, 2/2 pre-change hook) once the box is calm.

Fix shape (candidate): each internal-failure path in the hook writes one observable marker (a line in a counter file under the hook's state dir — replays already give each JSONL a fresh SYG_STATE_DIR, so the count is readable per run; stderr on an ALLOW is discarded, so state, not stderr). replay-hook.sh (and the probe runner) then report "N commands allowed by internal failure" in their summaries, so a replay reader can tell a clean run from a noisy one. Constraint: observability only — the allow-on-failure behavior itself stays (a broken gate must not block real work).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 Every fail-open path in the guard emits the marker (grep -P error, python3 nonzero/empty, helper build failure); the allow behavior is unchanged
- [ ] #2 replay-hook.sh summaries distinguish clean ALLOWs from fail-open ALLOWs with a per-run count
- [ ] #3 A fixture proves the marker: injecting an internal failure (e.g. PATH without python3) shows the marker and the replay count; a normal replay shows zero
<!-- AC:END -->
