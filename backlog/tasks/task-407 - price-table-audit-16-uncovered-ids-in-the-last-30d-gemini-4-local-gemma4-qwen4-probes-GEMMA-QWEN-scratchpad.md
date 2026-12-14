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
  - paper-cut
dependencies: []
priority: medium
ordinal: 407000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
price-table --audit (live run 2026-12-12 ~01:10 EST, 30d window) reports 16 uncovered ids in three families: (a) gemini-4-carbon / gemini-4-hydrogen / gemini-4-neon + google/gemini-4-* — Gemini-lane (agy-worker) sessions; (b) gemma4:26b-cc{32k,64k,96k,128k,256k} + qwen4:35b-a3b-cc{64k,128k,256k} — local-model probe repos (deck-driver probes; the cc<N>k suffix is a context-size variant); (c) bare GEMMA / QWEN — /tmp scratchpad cap-wd sessions (likely one-off probe noise). Decide per family: real rows (Gemini lane = AI Studio/GCP credit pricing; local ollama = $0 rows) vs a covered() rule for the cc<N>k suffix family vs ruling (c) out as noise. Found during TASK-320 part 2; that unit held scope (sync + #525 folds only) and filed this instead. Lane B (bin/**).

Owner ruling 2026-12-14 (relayed by the machine-management session), settles family (b): local-served model ids are priced at the same model's public hosted API rate (sourced like the OpenRouter rows), not $0, labelled in the table as list-price equivalents, so the status line shows the fair-market value of local work instead of the Opus fallback price. Family/tag-suffix matching lets the cc<N>k context variants share one row; --audit keeps flagging any new local tag. Raised to medium (user-visible: the status line shows fictional dollars today).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 gemma4 and qwen4 local tags (every cc<N>k variant) price at a labelled list-price-equivalent row sourced from the hosted rate; a probe row pins one suffixed id
- [ ] #2 --audit still reports a local tag whose family has no row
- [ ] #3 Families (a) and (c) each get a recorded disposition
<!-- AC:END -->
