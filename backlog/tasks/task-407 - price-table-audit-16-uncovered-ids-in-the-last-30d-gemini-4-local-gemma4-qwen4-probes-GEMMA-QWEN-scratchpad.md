---
id: TASK-407
title: >-
  price-table --audit: 16 uncovered ids in the last 30d (gemini-4-*, local
  gemma4/qwen4 probes, GEMMA/QWEN scratchpad)
status: To Do
assignee: []
created_date: '2026-12-12T06:26:00Z'
labels:
  - bin
  - price-table
  - lane-b
dependencies: []
priority: low
ordinal: 407000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
price-table --audit (live run 2026-12-12 ~01:10 EST, 30d window) reports 16 uncovered ids in three families: (a) gemini-4-carbon / gemini-4-hydrogen / gemini-4-neon + google/gemini-4-* — Gemini-lane (agy-worker) sessions; (b) gemma4:26b-cc{32k,64k,96k,128k,256k} + qwen4:35b-a3b-cc{64k,128k,256k} — local-model probe repos (deck-driver probes; the cc<N>k suffix is a context-size variant); (c) bare GEMMA / QWEN — /tmp scratchpad cap-wd sessions (likely one-off probe noise). Decide per family: real rows (Gemini lane = AI Studio/GCP credit pricing; local ollama = $0 rows) vs a covered() rule for the cc<N>k suffix family vs ruling (c) out as noise. Found during TASK-320 part 2; that unit held scope (sync + #525 folds only) and filed this instead. Lane B (bin/**).
<!-- SECTION:DESCRIPTION:END -->
