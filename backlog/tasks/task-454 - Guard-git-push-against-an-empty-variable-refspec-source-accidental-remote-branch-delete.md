---
id: TASK-454
title: >-
  Guard git push against an empty variable refspec source (accidental remote
  branch delete)
status: Done
assignee: []
created_date: '2026-12-17T17:23:00Z'
labels:
  - hooks
  - probes
dependencies: []
priority: medium
ordinal: 454000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
An unguarded chain runs git plumbing, an earlier step fails, the commit variable ends up empty, and `git push origin "$SHA:refs/heads/b"` degrades to `git push origin ":refs/heads/b"` — a remote branch delete. Relayed 2026-12-17 by the the coordinator session from another project on this machine: it happened today, the branch was restored from local objects straight away, nothing was lost. The coordinator searched origin/main (backlog, hooks, rules, bin) for empty refspec / empty sha / remote-branch-delete wording and found no guard or task; this filing re-verified the search from origin/main at ca211f29 with the positive control hitting (force-push-guard.sh:39 and force-push-guard.probe.sh:197 row 3m deliberately pass explicit --delete) and no hit for an empty refspec SOURCE.

Done 2026-12-22 in #853 (`0693741b`), AC #5 in #851. AC #1 shipped narrower than written, on evidence: a source passes when git refuses its empty form (`refs/heads/$C`, `$C^{commit}`, a lone `$C`), when it has a literal default, or when the destination empties with it (`"$b:refs/heads/$b"`). Replay of 14 days: 10,414 push commands, 39 denies, each with the hazard's form. Review lows are in the carried-lows file.
<!-- SECTION:DESCRIPTION:END -->

## Suggested shape (adjust freely)

Block a `git push` whose refspec source is a bare variable or a command substitution unless it is written `${VAR:?}`; the block message names the empty-source remote-branch-delete hazard. Natural home: a sibling check beside force-push-guard in the git-guard family (PreToolUse on Bash) or force-push-guard's own parser — the unit decides. Coverage boundary to settle: hook guards see session-typed commands only, so bin-internal pushes are out of their reach; plugins/seyag/bin/fixup-push:1137 pushes `"$NEW:refs/heads/$b"` internally and should gain the `${NEW:?}` form (AC5). Elsewhere the `$VAR:refs/heads` construction appears only in probe fixtures (tests/fixup-push-shapes.probe.sh:966, tests/git-hooks.probe.sh:178-182, force-push-guard.probe.sh:146) with guarded setup.

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A guard blocks `git push` where a refspec source is a bare `$VAR` (quoted or not) or a command substitution not written `${VAR:?}`, with a message naming the empty-source remote-branch-delete hazard
- [x] #2 The `${VAR:?}` form passes; literal sha, literal ref name, and `HEAD` sources pass
- [x] #3 Explicit `--delete` and literal `:branch` delete forms are unchanged — force-push-guard's deliberate passthrough (force-push-guard.sh:39, probe row 3m) stays intact
- [x] #4 Probe rows pin #1-#3, including the degraded reproduction `git push origin "$EMPTY:refs/heads/b"` (blocked, no push executed) and the `${VAR:?}` pass
- [x] #5 plugins/seyag/bin/fixup-push's internal push uses the `${NEW:?}` (or equivalent guaranteed-non-empty) form for its refspec source
<!-- AC:END -->
