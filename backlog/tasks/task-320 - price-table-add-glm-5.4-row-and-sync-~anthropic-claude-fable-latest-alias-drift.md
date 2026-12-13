---
id: TASK-320
title: >-
  price-table: add glm-5.4 row and sync ~anthropic/claude-fable-latest alias
  drift
status: Done
assignee:
  - Seyag B
created_date: '2026-12-01T22:24:00Z'
updated_date: '2026-12-13T03:21:09Z'
labels:
  - bin
  - price-table
  - lane-b
dependencies: []
priority: low
ordinal: 320000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Found during TASK-44 (2026-12-01): (1) live price-table --audit reports 1 remaining uncovered id in the last 30d: glm-5.4; verify z.ai pricing and add the glm-5.4 row(s); (2) live OpenRouter /api/v1/models (2026-12-01) reports ~anthropic/claude-fable-latest at 8/40/0.20/10 (matching claude-fable-5-2), whereas TABLE still has 10/50/0.25/12.5 from 2026-10-02 — run price-table --sync and update drifted OR rows and probe fixtures. Lane B area (bin/**).
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Part (1) lands in the glm-5.4 rows PR (2026-12-10): glm-5.4[1m] + glm-5.4 z.ai-direct rows ($1.40/$4.40/$0.26/0, z.ai pricing page — identical to 5.3) and z-ai/glm-5.4 OR row ($1.40/$4.40/$0.26/1.40 from the live models feed; no input_cache_write published, cacheWrite = prompt-rate assumption); probe counts 35 → 38 rows, 18 → 19 OR keys, with rate pins. Remaining: part (2), the ~anthropic/claude-fable-latest alias sync. New finding for that sync run (OR feed re-read 2026-12-10): the stored z-ai/glm-5.3 row (0.05/6.00/0.049/0.05, last re-synced 2026-10-02) is stale against the live feed (prompt 0.0000000697, completion 0.0000014, input_cache_read 0.0000000689), and the GLM aliases likely moved with it — the part (2) --sync should re-check the z-ai rows too, not only the anthropic alias.

Stale In Progress claim (empty assignee, idle since the 2026-12-10 part-1 commit) released back to To Do 2026-12-11; re-claimed and part (2) implemented+verified 2026-12-12: the full 2026-12-12 OR drift report applied (11 rows, incl. the four refreshed prompt-rate-assumption cacheWrites), plus carried lows #525(3) (fable-5-2 list-price confirmation comment) and #525(4) (bare-dotted claude-x.y covered() pin). Commit `878eeabe` on `worktree-agent-b-task320`, driver-verified (probe 48 ok ×2, canaries CAUGHT, scope-drift/shellcheck/parity clean); push parked for the 2026-12-13 stamp-wall batch — PR opens then and closes this task.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Part 2 (11 drifted OpenRouter rows re-synced to 2026-12-12 feed + #525 items 3–4) shipped and merged in PR #695 (`1eb870f1`, automerged 2026-12-13). Post-merge owner sudo `price-table --apply` tracked in `## Needs`.
<!-- SECTION:FINAL_SUMMARY:END -->
