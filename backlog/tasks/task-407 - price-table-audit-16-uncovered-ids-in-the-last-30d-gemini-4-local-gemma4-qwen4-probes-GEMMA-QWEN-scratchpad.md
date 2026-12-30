---
id: TASK-407
title: >-
  price-table --audit: 16 uncovered ids in the last 30d (gemini-4-*, local
  gemma4/qwen4 probes, GEMMA/QWEN scratchpad)
status: To Do
assignee: []
blocked_on:
  - event:"runtime proof that a local gemma4/qwen4 session's status line shows the list-equivalent price (AC#1)"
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
price-table --audit (live run 2026-12-12 ~01:10 EST, 30d window) reports 16 uncovered ids in three families: (a) gemini-4-carbon / gemini-4-hydrogen / gemini-4-neon + google/gemini-4-* — Gemini-lane (agy-worker) sessions; (b) gemma4:26b-cc{32k,64k,96k,128k,256k} + qwen4:35b-a3b-cc{64k,128k,256k} — local-model probe repos (coordinator-driver probes; the cc<N>k suffix is a context-size variant); (c) bare GEMMA / QWEN — /tmp scratchpad cap-wd sessions (likely one-off probe noise). Decide per family: real rows (Gemini lane = AI Studio/GCP credit pricing; local ollama = $0 rows) vs a covered() rule for the cc<N>k suffix family vs ruling (c) out as noise. Found during TASK-320 part 2; that unit held scope (sync + #525 folds only) and filed this instead. Lane B (bin/**).

Owner ruling 2026-12-14 (relayed by the machine-management session), settles family (b): local-served model ids are priced at the same model's public hosted API rate (sourced like the OpenRouter rows), not $0, labelled in the table as list-price equivalents, so the status line shows the fair-market value of local work instead of the Opus fallback price. Family/tag-suffix matching lets the cc<N>k context variants share one row; --audit keeps flagging any new local tag. Raised to medium (user-visible: the status line shows fictional dollars today).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 gemma4 and qwen4 local tags (every cc<N>k variant) price at a labelled list-price-equivalent row sourced from the hosted rate; a probe row pins one suffixed id
- [x] #2 --audit still reports a local tag whose family has no row
- [x] #3 Families (a) and (c) each get a recorded disposition
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-14 (Seyag A, lane B parked). Merged as PR #765 (9e3d0fa1); AC#1 stays open until the machine knob is set, `--apply` has run and a status line shows the price. CC applies a non-built-in modelPricing key to that one id only (settings-reference docs, not runtime-confirmed), so a family row alone could never price `-cc<N>k` variants in the status line. The family rate tuple is now expanded into exact keys through the user/host knob `PRICE_TABLE_LOCAL_TAGS`. `--audit` hints at the family for an unconfigured tag (AC#2), and `--sync` checks each family against its OR source slug.
Dispositions (AC#3): (a) gemini-4-* got real rows: OR `google/gemini-4-*` rows from the OR feed, plus direct rows from the AI Studio pricing page. The direct rows' cacheWrite is the input rate until Google's cache-write pricing starts; that re-check is TASK-442. (c) GEMMA / QWEN / probe-main: ruled out. They are stub-server probe sessions (replies in about 150 ms, text "ok", fake `toolu_probe1` ids, no API spend). They get no rows, and the audit stays red on them until they leave the 30-day window. If such ids keep recurring, the trigger is an audit ignore knob.
Owed after merge: the machine config sets PRICE_TABLE_LOCAL_TAGS to the local tags in use, then the owner runs the `price-table --apply` sudo line. Runtime proof (a local session's status line showing the list-equivalent price) is owed after that.
2026-12-15 (Seyag, fleet CLAIM-STALE): released to To Do; only AC#1's runtime proof is open, nothing for the driver to build. Probed this session: a downstream task is Done (fecfa98b, shell/env.sh exports the 8 tags; `PRICE_TABLE_LOCAL_TAGS` is set in this shell), and `price-table --merge` output equals `/etc/claude-code/managed-settings.json`, which holds the `gemma4:26b-cc32k` key, so the `--apply` sudo line has run. Left: a local-model session's status line showing the list-equivalent price (runtime-observed, not code-read). Promote back to In Progress when such a session runs; then tick AC#1 and close.
<!-- SECTION:NOTES:END -->
