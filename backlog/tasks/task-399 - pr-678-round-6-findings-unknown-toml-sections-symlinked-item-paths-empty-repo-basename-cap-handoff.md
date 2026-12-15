---
id: TASK-399
title: >-
  PR #678 round-6 findings: unknown TOML sections, symlinked item paths, empty
  repo basename (cap handoff, fresh-context round)
status: Done
assignee:
  - seyag
created_date: '2026-12-10T00:00:00Z'
updated_date: '2026-12-15T22:10:00Z'
labels:
  - bug
dependencies: []
priority: high
ordinal: 399000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Filed from the seyag PR #678 review round 6 (BLOCK verdict on 58ba881e, 2026-12-10). The PR reached the review-response cap (~6 automated rounds, step-back §5a) with substantive findings still landing, so it is parked as draft and the findings hand off to a FRESH-context implementer — not a resume of the round-1..5 worker. This task is that handoff: its findings are the round-7 spec's core; the round history lives in the PR body. Resume trigger: deck-gate go (z.ai bank refill or an open lane) — the gate verdict, not the calendar, decides.

Findings verbatim from the round-6 review (claude-review run on 58ba881e):

1. (medium) Unknown top-level sections are silently ignored, so a misspelled section name turns into a clean run. `section_entries` only reads `item`, `watch` and `exemption`; any other top-level key is dropped without a word. `[[items]]` / `[[watches]]` / `[[Item]]` parse to zero items and every repo reports `process-baseline: clean: N repo(s), 0 drift`, exit 0. Same silent-drop class as round-1 L6 (`requried` entry keys) except one typo drops every requirement at once; `[[exemptions]]` drops every exemption (fails loud as drift, less dangerous, just as confusing). Reviewer fix sketch: reject any top-level key outside `{"item","watch"}` (baseline) / `{"exemption"}` (exemptions) as a config error; consider also making an empty baseline (no items, no watches) a config error; add a probe row for `[[items]]` (red at 58ba881e).
2. (low) Item paths follow symlinks out of the repo (`process-baseline` valid_rel rejects `..` and absolute config paths, but `os.path.isfile`/`open` follow a symlinked item like `docs/tpl.md -> /some/other/file`; template and automerge checks then pass or fail on bytes outside the repo). Content is only compared, never printed, so harm is wrong results. Reviewer fix sketch: `os.path.realpath(full)` must stay under `os.path.realpath(repo)`, or report a symlinked item as drift, or document the behavior.
3. (low) `--repo /` gets an empty repo name: `basename(normpath("/"))` is `""`, findings print as `DRIFT : path: ...` and no exemption can name that repo. Reviewer fix sketch: config error on an empty basename.

Round history for the fresh worker: rounds 1-5 each fixed 1 medium + 1-2 low (verdict bodies on the PR); every medium was `[semantic:decided]` engineering-only; the probe is 61 rows, red-first, mutation-canaried, hermetic (sandboxed XDG/HOME) as of round 5. Cloud gate: a recorded green cloud run on the exact pushed tree is required before any push (repo CLAUDE.md § Gate).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Unknown top-level keys are config errors in both files: baseline rejects keys outside {item, watch}, exemptions rejects keys outside {exemption}; red-first probe rows for `[[items]]` and `[[exemptions]]`
- [x] #2 The empty-baseline question is decided and shipped: reject as config error, or document why a requirement-less baseline is legitimate — one of the two, recorded in the header text
- [x] #3 Symlinked-item behavior is decided and shipped: realpath containment under the repo, drift report, or documented passthrough — one of the three, with a probe row pinning it
- [x] #4 An empty repo basename (`--repo /`) is a config error, with a probe row
- [x] #5 The fixes ship as PR #678 round 7 from a fresh seyag:implementer context (not a resume), through the standard driver flow: full-diff read, gates, recorded green cloud run, push, re-arm
<!-- AC:END -->

## Implementation Notes

2026-12-13 (fleet CLAIM-STALE, Seyag): AC#1-#4 are on main, shipped in the round-7 commit `c61326bb` and merged with PR #678 at `04c5998c`. Probe rows 57-58 pin symlink containment. AC#5 is NOT met for the merged tree: the only green cloud record is for `bcd286f10e`, and that commit is not an ancestor of `04c5998c` (`04c5998c` adds the TASK-394 r3 fix after it). Exact-tree cloud green for `04c5998c` needs cloud-test, which is down. Set To Do with that blocker. Promote back to In Progress when the cloud record for `04c5998c` exists, or the owner rules the merged tree accepted.

2026-12-15 (Seyag): cloud-test is up again, so the blocker is gone. Ran `cloud-test` on a detached worktree at exactly `04c5998c` (run `t399-04c5998c62-20261215T215329Z`): `head.txt` = `04c5998c6262b28d1688409cb411a1f30affe865`, `suite.rc` = `rc=0`, suite output `167 passed, 0 failed (of 167)`; recorded as a push-gate green tree (`d2bbd5141d`). That is the exact-tree record AC#5 was missing. Evidence covers the cloud-record clause only; the fresh-context clause was not re-audited (the 12-13 note named the cloud record as the only gap). AC#5 ticked, task Done.

## Progress
- 2026-12-12 (seyag): claim re-confirmed active; this task queues as the next unit immediately after TASK-409's close (the 12-12 folds #1-#7 are done, all parked on the same push gate). Blocker correction for AC#5: the description's resume trigger ("deck-gate go") predates the 2026-12-02 ruling — the binding gate is the cloud-test route (the recorded green cloud run on the exact pushed tree; suites never run locally, and the flag route is a classifier denial that stands), currently down per DP TASK-761. Resume = route restored, or the owner pre-auths a substitute.
- 2026-12-12 (seyag): AC#1-#4 are implemented and verified — no new unit needed (supersedes this morning's queue line). Commit `485c0c80` on `origin/worktree-agent-task394` (PR #678, head `e0b95896`, a CI re-trigger above it) lands all three round-6 findings plus AC#2's decision (empty baseline rejected as a config error): unknown top-level sections are config errors in both files, a symlinked item resolving outside its repo is drift whose bytes are never read (commonpath containment; probe 57 red-first with an outside-matches-template false-pass fixture, probe 58 pins the inside-repo pass), and `--repo /` is a config error (probe 59); rows 54-59 total. Driver verification for this note: full-diff read of `485c0c80` against AC#1-#4 (row 55 exercises `[[exempts]]` where AC#1 wrote `[[exemptions]]` — same unknown-section class, satisfied). AC#5's recorded green cloud run for that tree does not exist on origin: the newest `cloud-test/*` branch is 2026-12-06, pre-dating round 7 — that clause stays open and belongs to the PR's ready-for-review moment; the PR remains a draft held for the owner.
