---
id: TASK-428
title: 'fixup-push: --onto-base dead-ends when the base branch itself was rewritten'
status: Done
assignee: []
created_date: '2026-12-14T00:25:00Z'
updated_date: '2026-12-14T01:53:00Z'
labels:
  - bin
  - fixup-push
priority: low
type: bug
ordinal: 428000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Reported by a peer session 12-13. Observed: `fixup-push --onto-base` refused when the base branch itself had been rewritten under the feature branch; what rewrote the base was not observed. The refusal was safe, but the only way forward was a manual rebase outside the tool's proof. Related: TASK-148 (locally rebased branch) and TASK-43 (release re-cut, closed by `--resolved`) cover rebases onto an unchanged base, not a rewritten one.

Fix (B's lane, `plugins/seyag/bin/fixup-push`): first reproduce the refusal in a fixture to confirm which check fires. Then either (a) a shape that recovers the old base tip from the remote-tracking reflog (`git merge-base --fork-point`) and proves the branch's own commits keep an identical ordered patch-id list on the new base, or (b) at minimum a refusal that names the rewritten base (old fork point vs new base tip) and prints the `git rebase --onto <new-base> <old-fork-point>` recovery plus the follow-up fixup-push invocation.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 The rewritten-base case either pushes with a proof or refuses naming the rewritten base and the exact recovery command
- [x] #2 A probe row pins the rewritten-base case
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Shipped in PR #731 (merged `3ac7b1da`, `claude[bot]` PASS `3c612787`, cloud run `b428-3c612787c0-20261214T013715Z` green on tree `458d1ed3aa`).

- `plugins/seyag/bin/fixup-push`: recovers the rewritten base's old fork point from `refs/remotes/origin/<base>` (pre-fetch tip + reflog independent tips + `git merge-base --fork-point`), rebases with `--onto` and ordered `patch-id --verbatim` proof (or refuses naming old fork point, new tip, and exact `manual:` `--onto` recovery command on conflict), and also recovers the remote's old fork point in `rebased` and `--resolved` paths. Folded `#534` carried lows 1–5 and 7.
- `tests/fixup-push-shapes.probe.sh`: pinned rewritten-base `--onto-base` dry-run/push (`s20a`/`s20b`), fork from ancestor of earlier fetched base tip (`s21`), conflict + end-to-end `--resolved` recovery (`s22a`/`s22b`), already-rebased recovery including backwards base reset (`s23a`/`s23b`), absorbed-commit refusal (`s24`), security refusal when remote is already on new base (`s25`), and `#534` low 4 compositions (`s26a`–`s28c`).
<!-- SECTION:NOTES:END -->
