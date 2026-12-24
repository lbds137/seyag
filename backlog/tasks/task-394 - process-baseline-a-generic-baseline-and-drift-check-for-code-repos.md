---
id: TASK-394
title: 'process-baseline: a generic baseline-and-drift check for code repos'
status: Done
assignee:
  - Seyag
created_date: '2026-12-10T15:41:00Z'
updated_date: '2026-12-24T09:09:24Z'
labels:
  - process
  - lint
dependencies: []
priority: medium
ordinal: 394000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Cross-project process consistency. A baseline lists the process files every code repo must have; a check reports missing items and unexplained differences between repos; a repo that is deliberately different carries a recorded exemption with a reason.

Seyag ships the mechanism only. The baseline content, the exemptions and the repo list are machine config, passed in by environment variable or argument. None of them is tracked text in this repo.

Spec:
- `plugins/seyag/bin/process-baseline`, Python 3 standard library only (`python3 -I -B`, `tomllib`). Opt-in: with `SYG_PROCESS_BASELINE` unset it prints "not configured" and exits 0.
- Baseline TOML. `[[item]]` has `path`, optional `required` (default true), and optional `template` (a file whose bytes the item must match). `[[watch]]` has `path`: a watched path present in some repos and absent in others is an unexplained difference unless an item or exemption explains it.
- Exemptions TOML (`SYG_PROCESS_EXEMPTIONS`). `[[exemption]]` has `repo` (directory name), `path`, and `reason`. A non-empty reason is required.
- Repos come from repeatable `--repo DIR` or `--repos-file FILE`.
- Checks per repo: (1) required item missing and not exempt is drift; (2) template mismatch is drift; (3) an unexplained watched difference is drift; (4) an exemption with no reason, or one that matches no item or watch, is a config error; (5) an exemption whose path now exists is a warning (stale exemption).
- Output: text by default, `--json` for machine consumers. Exit 0 clean, 1 drift, 2 config error.
- Probe: `tests/process-baseline.probe.sh`, with fixture repos under invented names only.
- Required item in every repo: `.claude/cloud/suite.md`. A repo with no suite carries a recorded `[[exemption]]` with reason "no suite yet" (owner ruling 12-10).
- Automerge gate in every repo, Dependabot's no-review path allowed (owner ruling 12-10: "automerge MUST pass Claude PR review ... only on clean approval"). The automerge job must `needs` the `claude-review` job and gate on the `VERDICT: PASS <head sha>` line. Lows still do not block. Decision: a repo on the shared review template byte-for-byte passes through the `template` item; an adapted workflow is checked structurally (the automerge job's `needs` includes `claude-review`, and its condition parses `VERDICT: PASS`). A missing automerge job is drift.
- `.github/change-class.toml` is watch-only, not a required item. agy `seyag.gates` probes are out of scope.
- No new always-loaded text in `rules/core.md`. The component is opt-in and gets its own toggle.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A missing required item is reported and the run exits 1.
- [x] #2 An exemption with a reason suppresses the missing report for that repo only.
- [x] #3 An exemption without a reason exits 2.
- [x] #4 A template mismatch is reported as drift.
- [x] #5 A watched path present in some repos only is reported as an unexplained difference, unless an item or exemption explains it.
- [x] #6 `--json` output is documented in the script header and covered by the probe.
- [x] #7 The probe passes. Tracked text names no machine-specific projects, paths or tools.
- [x] #8 A repo whose automerge job does not `needs` `claude-review`, or does not gate on `VERDICT: PASS`, is drift. A Dependabot-only automerge path passes.
- [x] #9 A repo with no `.claude/cloud/suite.md` and no "no suite yet" exemption is drift.
<!-- AC:END -->

## Notes

- 2026-12-14 (Seyag, fleet CLAIM-STALE): blocker dropped. Code merged in #678 (04c5998c), and the cloud gate is back: the recorded green full-suite run on a3593ad9 (TASK-437) ran this probe on a descendant tree. An exact-tree record of 04c5998c would add nothing. AC evidence (rows in `tests/process-baseline.probe.sh`): #1 :103; #2 :114, :120; #3 :131; #4 :146; #6 header :82-90, rows :218, :396; #7 probe green as above, fixtures invented (alpha/beta/gamma/delta-repo), no machine names (read-only check); #8 :187, :191, :195, :212; #9 :103 (suite.md is the baseline item), :114. Open: #5's "explained by an item" branch has no row (only the exemption branch, :168). Remaining work: add that row (red-first) on the next process-baseline touch, then Done. Back to To Do until then.
- Shipped in #951 (7fa16558): row 6c of `tests/process-baseline.probe.sh` pins the last case of #5, a watched path explained by an optional item. It fails when the item test is removed from the bin.
