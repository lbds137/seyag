---
id: TASK-310
title: 'pr-body-ref-gate: flag unfilled ALL-CAPS placeholder tokens in a PR body'
status: To Do
assignee: []
created_date: '2026-11-30T08:41:00Z'
labels:
  - hooks
  - lane-a
dependencies: []
priority: low
ordinal: 310000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Seyag B report (11-30): a PR body shipped with a literal GATE_RESULT placeholder because the sed that filled it sat in a command chain a hook cancelled (a block stops the whole && chain; the body file kept the template). pr-body-ref-gate already preflights body files; it could flag template-shaped tokens (ALL_CAPS words with an underscore, or {{...}}/<FILL...>) that are not env-var names the repo knows. Needs a positive control and a false-positive sample over recent merged PR bodies before choosing the pattern.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-02 (Seyag B): false-positive sample taken (40 most-recent merged PR bodies at d20f4ba). The ALL_CAPS-with-underscore shape matches ~60 distinct tokens across them and every one is a real identifier (SYG_* knobs dominate; also CLAUDE_PROJECT_DIR, GITHUB_OUTPUT, GIT_DIR, BASH_SOURCE, FENCE_AWK_LIB, DEFAULT_PROSE_RE...) — a naive flag would fire on nearly every PR body. The {{...}} form appears only as legit quoted GitHub workflow expressions ({{ github.event.pull_request.number }}); the <CAPS> angle form appears twice (<N>, <OLD>) as prose notation. No unfilled template token ever shipped in the sample window. Viable design given the sample: flag an ALL_CAPS_UNDERSCORE token only when it resolves to nothing known in the repo (knobs.tsv row, or a git grep hit for the token as an env name); that admits all observed FPs while still catching the one observed true positive (the 11-30 GATE_RESULT placeholder). Positive control available: reconstruct the unfilled #541 body template. Area note: pr-body-ref-gate is hooks/pr-body-ref-gate.sh + probe (lane A's), so the fix is A's when picked up.
<!-- SECTION:NOTES:END -->
