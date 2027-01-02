---
id: TASK-512
title: >-
  review template: a per-repo exclude list for vendored and generated files,
  and an unreadable-blob-only outcome that does not force BLOCK
status: Done
assignee: []
created_date: '2026-12-21T01:25:00Z'
updated_date: '2027-01-02T04:51:34Z'
labels:
  - ci
  - review-guard
dependencies: []
priority: medium
ordinal: 512000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Requested by the coordinator session (12-20): two hand merges past a BLOCK came from the template's diff filter. (a) Add a per-repo exclude list for vendored and generated files in the review diff filter (one repo hard-codes a single path today); the list lives in repo config, not in the shared template text. (b) Add an `unreadable-blob-only` outcome: when the only partial reads are blobs that are excluded or recorded as swept, the verdict is not forced to BLOCK; any other unreadable blob still blocks. Edge to pin with a probe: an unreadable blob that is neither excluded nor recorded stays a BLOCK, and an exclude pattern cannot match the workflow files or the review config itself. Rides the review-guard rollout PR (TASK-988) since it edits the same workflow file; weigh it against that PR's size gate.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

- Staged `.github/review-excludes` from `FETCH_HEAD` (base branch, regular file only) inside `Check the repository's Claude settings` in `.github/workflows/claude-code-review.yml`; symlinks and directories fail closed.
- Added `Filter the review diff` (`id: diff-filter`) right after `Check the repository's Claude settings`: parses `.review-context/review-excludes` (including `swept:` entries), validates and compiles POSIX globs, enforces two-layer refusal of workflow and review-config patterns/paths (load-time sentinel + basename + prefix check and filter-time normalized `is_protected`), parses raw-byte diff sections (handling C-quoted paths, renames, copies, and binary headers), omits excluded sections with `# [excluded by .github/review-excludes: N lines omitted]`, and classifies unreadable blobs (`Binary files ... differ`, `GIT binary patch`, NUL byte, invalid UTF-8) into `clean`, `unreadable-blob-only`, or `unreadable-blob-block`.
- Emits `.review-context/excluded-files.txt`, `.review-context/diff-summary.txt`, `.review-context/diff-filter.json`, and `$GITHUB_OUTPUT` keys (`outcome`, `excluded_count`, `covered_unreadable_count`, `uncovered_unreadable_count`); leaves `.review-context/diff.patch` byte-identical when nothing is excluded.
- Updated both reviewer prompts (Anthropic and z.ai fallback lanes) to judge new/broadened `.github/review-excludes` patterns under `Loosened limits:` and to read `.review-context/diff-summary.txt` so `unreadable-blob-only` does not force BLOCK while any other unreadable blob still blocks.
- Updated `Verify the review passed` and `Verify the dispatched verdict` to bind `DIFF_OUTCOME: ${{ steps.diff-filter.outputs.outcome }}` and refuse `VERDICT: PASS <sha>` whenever `DIFF_OUTCOME=unreadable-blob-block`.
- Added executable hermetic probe `tests/review-workflow-diff-filter.probe.sh`.
- Operational tightening: uncovered binary and non-UTF-8 diff sections now hard-block regardless of the reviewer until excluded or recorded as `swept:` in `.github/review-excludes` (from the base branch). Round-2 review hardening fixed preamble initialization ordering before checking unreadable preambles, changed `DIFF_OUTCOME` checks on `normal` and `workflow_dispatch` routes to fail closed on empty/unexpected values, escaped control characters in display paths written to `excluded-files.txt` and `diff-summary.txt`, tightened glob rejection (`pat.endswith("/")`, brackets `[`/`]`, inline `**` inside a segment) to match `change-class`, added residual-risk and inline `compile_glob` rationale comments, and expanded probe coverage (`I-refuse`, `P-filter-layer`, `F6`, `F7a`/`F7b`, `F8`, `U6a`/`U6b`, `U7`, `U8a`/`U8b`, `V1d`/`V1e`/`V2d`).
