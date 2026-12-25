---
id: TASK-598
title: 'the #975 review lows (resolution rows: timeout pin, explicit test-only row, R6 ceiling, probe reuse, upstream notes)'
status: To Do
assignee:
  - Seyag
created_date: '2026-12-25T23:06:00Z'
labels:
  - review-lows
dependencies: []
priority: low
ordinal: 598000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Round-2 review lows from #975 (claude[bot] VERDICT: PASS on `3c578a2986`; the PR merged `a21296d4` with the verdict; nine lows, none blocking). The vendored body itself is pinned byte-identical to the canonical upstream — rows marked upstream-first change there first, then re-vendor. Tick on the next touch of each area.

- [ ] tests/cloud-gate.probe.sh: pin the TIMED-OUT lookup, not just the failed one (low 2) — the `slowgit` stub (L64-67) intercepts only `fetch`; a variant that makes `ls-remote` sleep would pin both the implementation fallback and the 5 s bound. May belong upstream with the ported rows first.
- [ ] tests/cloud-gate.probe.sh: add the explicit `--class test-only` on `--session-start` row (low 3) — an ordinary branch, the class kept, no resolution note. Pins `class_set=1` in both directions.
- [ ] tests/cloud-gate.probe.sh: export `GIT_CEILING_DIRECTORIES="$t"` for R6 (low 6/7) — if `TMPDIR` sits inside a checkout, `$t/plain` resolves to that repo and the pinned "not a git repository" line fails.
- [ ] tests/cloud-gate.probe.sh: the two `newmeter`/`newclone` redundancies from low 8 (the reviewer names them in the PR comment body) — per-row origins are needed, keep the upstream shape; dedupe only what parity allows.
- [ ] Upstream-first, note-only here: (low 1) the class resolution loosens a session with a base ref from implementation's fresh-only rule to the 98% stop — judged proportionate for a self-budget control; any change is an upstream change first. (low 4) every non-`cloud-test/*` session start now spends one bounded network lookup (≤5 s); an upstream short-circuit when `--file` is given would trim it. (low 5) `git rev-parse --short=10` can lengthen on ambiguous prefixes; upstream could cut the full sha to 10 on both sides. (low 6, second copy) a missing `timeout` binary turns resolution silently implementation-only — strict side, Linux-only block.
- [ ] Note-only, recorded: low 9 — the 0.9.0 Chores pointer and the 0.10.0 compact-streak reword edit released sections; both are signposted in 0.12.9's Chores and traceable. Accepted; a future pointer like #896's can live only in the newest section instead.
<!-- SECTION:DESCRIPTION:END -->
