---
id: TASK-586
title: 'review workflow: bind the verdict to the run, note the skip route, tighten the hand-merge hook'
status: Done
assignee:
  - seyag
blocked_on: []
created_date: '2026-12-24T20:43:00Z'
updated_date: '2026-12-30T05:11:50Z'
labels:
  - ci
  - review-guard
dependencies: []
priority: medium
type: enhancement
ordinal: 586000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Follow-ups from the 2026-12-24 cross-family review of #860 (glm-5.4, findings file .claude/dispatch/t511-crossreview-findings.md; verdict NOTHING SERIOUS, filed per the reviewer's D3 rather than blocking the merge flip). F1 (medium): the review verdict is advisory text — a claude[bot] comment whose VERDICT line the verify step greps — not bound to the run that produced it; a comment edited or replayed out of band could in principle stand in for a run. Bind it (e.g. a commit status the review run writes and verify reads), and stop calling `merge` a security control until then. F2 (medium): since CLAUDE_REVIEW_MAIN_COPY=merge, a workflow-edit PR on the skip route (fork head, non-default base) goes green with a "Review skipped" notice where it used to go red — acceptable in this repo because the automerge job holds it and pr-ci-wait names the hold (plugins/seyag/bin/pr-ci-wait:963-964), but the workflow header should say so, and the hand-merge hook should tighten to name the hold too. F3 (low): a `**/` path pattern in the route classification loses its slash and errs toward extra workflow — cosmetic.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The verdict verify step reads a run-bound signal (commit status or equivalent) instead of trusting comment text alone, or the residual risk is documented in the workflow header
- [x] #2 The workflow header states what the skip route does under `merge`, and pr-ci-wait/the skill row name the hold
- [x] #3 The `**/` pattern finding is fixed or dismissed with its reason recorded
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
- Source: TASK-511's cross-family review (2026-12-24). Filed at medium per the reviewer's D3 (file now, bind later; the flip added no exposure).
- The extra-mutants script the reviewer left (scratch reviewer/ev/) covers the route-table's uncovered cell if a probe round wants it.
- Carried low from #966's own claude-review PASS (2026-12-24): the header line "This merge path was live-proved by the comment-only PR #966" is a dated history note in an operational header — reviewer suggests dropping it after the proof or moving it to the backlog entry. Rider for the F2 header edit (same file, `claude-code-review.yml`).
- Proof update 2026-12-24 20:56Z: #966 merged as 40c0c946 through its own pipeline (ROUTE=main-copy, MODE=merge, claude-review PASS, automerge job) — the merge-mode proof is live; the history-note rider above stays for the F2 pass to weigh.
- 2026-12-30: Implemented all three items: (1) F1 — `post-review` records exact posted bytes (`$marks/posted.md`) and numeric comment id (`$marks/posted-id`) after `gh pr comment` succeeds (cleared before z.ai fallback); `Verify the review passed` (normal route) and new `Verify the dispatched verdict` (`workflow_dispatch` route) verify `$MARKS/posted.md` and bind `fresh` to `posted-id` when present, with zero new job permissions; (2) F2 — workflow header documents the skip route under `merge` (and removes the dated `#966` proof rider, keeping it in this card), `pr-merge-review-check.py` names the `Review skipped` hold and fresh-context review requirement (`pr-ci-wait` and `pr-monitoring` already name the hold); (3) F3 — `Pick the post-merge workflows` converts allowlisted patterns to ERE preserving `**/` slash boundaries and escaping dots. Folded carried lows from `#864` (per-lane `P1` prompt pins) and `#1036` (`::warning::` on `OPEN|CLOSED`, defense-in-depth fork comment, `RT13d` mutant comment).
- 2026-12-30 (PR `#1037` round 2): Moved the approved-body record write out of `post-review` (bubblewrap sandbox keeps `$RUNNER_TEMP/review-guard` read-only) into `review-guard.py` (`$MARKS/approved.md` alongside `$MARKS/approved`), cleared both before z.ai fallback, reverted `post-review` to read-only `$marks`, checked standing `all` BLOCK first in both verify steps, matched fresh `claude[bot]` comments against `$MARKS/approved.md` via `jq --rawfile` (CRLF/trailing-newline normalized), and made the `pr-merge-review-check.py` skip-check wording generic for any adopter repo.
<!-- SECTION:NOTES:END -->
