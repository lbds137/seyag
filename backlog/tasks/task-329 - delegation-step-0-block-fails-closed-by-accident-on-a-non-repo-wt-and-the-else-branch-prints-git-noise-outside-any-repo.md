---
id: TASK-329
title: 'step-0 block fails closed by accident on a non-repo WT (rc 128, no STOP); else branch prints git noise outside any repo'
status: Done
assignee:
  - Seyag B
created_date: '2026-12-02T22:19:48Z'
updated_date: '2026-12-03T07:31:00Z'
labels:
  - skill
  - lane-b
dependencies: []
priority: low
ordinal: 329000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Filed from unit b326's final cross-family review (Fable round 3, findings R3+R4; reviewer
recommendation: file, don't fold). Both are message-quality gaps in the delegation step-0
block shipped in TASK-326 (PR #550, merge 3754a61); the block fails closed in both, so
neither blocked the unit. (Originally drafted as TASK-327; that id was taken on main while
the unit was in flight — renumbered at filing.)

R3 (filled WT at a non-repo directory): `cd` succeeds (a plain directory exists),
`git rev-parse HEAD` fails with three lines of git fatal output, rc 128, the heal is skipped,
and `git log -1` is what actually fails. No STOP line ever prints — the worker gets git noise
instead of the block's contract ("STOP: <reason>"). Fix shape: verify the cwd is a repo before
the base compare (e.g. check `git rev-parse --is-inside-work-tree` or guard the first
`rev-parse`), print a proper STOP naming the problem when it is not.

R4 (empty WT outside any repo): the else branch's two `git rev-parse --git-dir` /
`--git-common-dir` substitutions print git fatal noise plus `cd: null directory` before the
guard correctly stops. `2>/dev/null` on both substitutions quiets it — consistent with the
block's other guarded substitutions (`cat-file -e 2>/dev/null`, `cd "$WT" 2>/dev/null`).

Fix shape (for the fixer to ground): both are one-line-ish block changes; the probe
(tests/delegation-step0.probe.sh) has no scenario for either — a fix adds two (non-repo WT →
STOP text present, rc != 0; empty WT outside any repo → STOP text present and NO git noise on
stderr) plus the usual canary cycle. Probes pin the STOP strings; keep the pinned tokens
byte-exact.
<!-- SECTION:DESCRIPTION:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
2026-12-02 (Seyag B, filing): evidence — final review round quotes both repros from running
the extracted block in scratch fixtures (non-repo dir with filled WT; outside-repo cwd with
empty WT). The block survived the reviewer's other attacks (bare repos, submodules,
separate-git-dir, nested standalone repos, GIT_DIR overrides, path-resolution and case-glob
edges), so the fix must not regress those — the probe's 15 scenarios are the floor. Probe
line cites checked on the merged tree (3754a61): case-10a pin at :291, worktree-count
baseline/assertion at :147/:360, extraction at :48.
<!-- SECTION:NOTES:END -->

## Final Summary

<!-- SECTION:FINAL_SUMMARY:BEGIN -->
Fixed by #560 (merge 04ffb085), shipping in 0.3.265 (#561): the step-0 self-heal stops deliberately on a filled WT at a non-repo directory and outside any repo — proper STOP text, no git fatal noise — with new probe cases pinning both STOPs, the noise absence, and set -e safety. Flipped Done on the fleet WORK-UNTRACKED check.
<!-- SECTION:FINAL_SUMMARY:END -->
