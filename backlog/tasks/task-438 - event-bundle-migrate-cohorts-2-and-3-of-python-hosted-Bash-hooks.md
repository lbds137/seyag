---
id: TASK-438
title: 'event bundle: migrate cohorts 2 and 3 of python-hosted Bash hooks'
status: Done
assignee:
  - seyag
created_date: '2026-12-14T16:15:20Z'
updated_date: '2026-12-18T18:37:00Z'
labels:
  - hooks
  - performance
dependencies:
  - TASK-344
priority: high
ordinal: 438000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Follow-up to TASK-344 (owner ruling 2026-12-03: hook overhead is high priority, fleet-wide). PR #685 built the event bundle and moved cohort 1 (5 hooks); Bash calls dropped 16% hook CPU in one same-window bench pair. The rest of the python-hosting Bash hooks still fork a fresh interpreter per call. #685's body lists them:

- Cohort 2 (single invocation): quoted-cmdsub-guard, recursive-rm-guard, broad-walk-guard, session-url-gate, local-suite-guard, worktree-branch-guard, push-tree-guard, temporal-marker-guard, backlog-priority-guard, pr-merge-review-check, ask-pretext-guard, handback-live-task-gate.
- Cohort 3 (multi-invocation + reminders): grep-escaped-dollar-guard, python-heredoc-edit-guard, upstream-submission-guard, lossy-pipe-guard, long-job-chain-guard, live-checkout-guard, env-print-guard, pr-body-ref-gate, pr-monitor-reminder, ask-pretext-reminder.
- Stays a fork: private-term-guard (its probe pins the bash-side prefilter).

The #685 PR estimated about 0.8–1.0 s CPU saved per Bash call once all cohorts move (unverified extrapolation from cohort 1).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Each cohort-2 hook has a `lib/checks/<hook>.py` module and `runner: python` in events.json, with a fork-vs-bundle equivalence row (rc, stdout, stderr) in `tests/event-bundle.probe.sh` or the hook's own probe
- [x] #2 Same for cohort 3; hooks that run more than one python invocation per call are folded into one module or recorded as staying forks with the reason
- [x] #3 Before/after numbers from `bash tests/hook-overhead-bench.sh --runs 5`, same window, recorded in the PR body and here
- [x] #4 The #685 carried lows that touch event_bundle.py (next-pr-lows.md #685 rows) are folded or dispositioned in the first PR
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Review leftovers that belong to this task (read against the code 2026-12-17, still open then):
- L163.4 checks libs: Extract the shared surrogate normalizer and dumps emitter, port DEL-escape plus normalization to the sibling checks, and record the restore-cost bench note in TASK-438 PR 2. SHIPPED in PR 2 (#779, "Also on this branch (dispatch 1)": lib/json_fields.py landed; DEL-escape + normalization ported to the sibling checks; restore-cost note in the #779 body). TASK-438 PR 3 (event bundle cohort 2) finished the consolidation: the import dance is gone, every check module imports json_fields plainly via the one loader. [hooks/lib/checks/discard-guard.py:25-67 (_jq_dumps/_normalize_surrogates/_s) is duplicated in cwd-drift-guard.py:26-64, and bare json.loads/json.dumps remain at force-push-guard.py:24,90, cache-rm-redirect.py:21,31 ...]
- L142.1 event bundle: Measure the serial-member delay during TASK-438's AC#3 bench. MEASURED 2026-12-17 in PR 3's verification (one-off member timing of `_run_member`; per-tool totals from the hooks bench run): members run serially; per-Bash-call added cost = the sum of member times — 14.7 ms when every member exits at its prefilter, 100.4 ms on a commit-armed payload; the slowest single member (session-url-gate) is 26.5 ms. Single run, timing script not tracked. [entry item (6): members run serially so a slow member delays the rest — measurement assigned to TASK-438 AC#3]
- L166.3 hook timeout comments: Update the three comments to the 'set only when a timeout binary runs the hook' semantics during the TASK-438 migration. SHIPPED in PR 2 (#779): private_terms.py, private-term-guard.sh and session-url-gate.sh comments reworded there (verified at bd1dbcd8 before PR 3 was specced).
- #781 carried lows fold (PR 4, batch 2): member-state entry resets (session-url-gate arm/deadline/notes + temporal-marker-guard commit_diff.reset_top), judge temp unlink-early (all six judge helpers, SIGKILL window), worktree-branch ere cache (repeated branch-regex verdicts memoized per check() call, never module-level), ask-pretext edge tabs (stripped before partition, the bash IFS read's behavior), plus both test gaps (stateful-reset row + fd-3 row extension to all six helpers) — all in tests/event-bundle.probe.sh with red-floor + canary evidence.
- AC#1 COMPLETE with PR 4 (batch 2 quoted-cmdsub-guard, pr-merge-review-check, local-suite-guard, backlog-priority-guard join PR 3's 13): every cohort-2 hook now has a lib/checks/<hook>.py module and runner:python in events.json, with fork-vs-bundle equivalence and block-verdict rows in tests/event-bundle.probe.sh.
- AC#3 PR 4 bench (2026-12-18, same window back-to-back, 5 runs, main f536df25 → #785 tree; full table in the #785 body): Bash CPU user+sys 3.92 s → 3.26 s (−17%), wall ~flat 0.310 → 0.316 s; Edit CPU 2.00 → 1.67 s; Read/SendMessage ~flat; floor 0.17 → 0.19 s. Serial members over the Bash-matcher list (n=15): all-allow `git status --short` payload sum 0.190 s cold / max 0.083 s (session-url-gate cold import); commit-armed payload sum 0.163 s / max 0.026 s (cwd-drift gave a real block verdict in the worktree fixture).
- AC#2 in progress — PR 5 (#786, merged 2026-12-18 as main 942470d2) migrated the first cohort-3 five: grep-escaped-dollar-guard, python-heredoc-edit-guard, long-job-chain-guard, live-checkout-guard and ask-pretext-reminder are bundle members now (`lib/checks/` modules; fork wrappers shrunk to discovery-only callers). run.sh gained the single-hook `runner:python` dispatch branch plus the `SYG_PY_RUNNER` knob (SYG-01 row updated, parity-matrix-lint 15 rows green). The #785 review lows folded on this branch: cheap exits before discovery, explicit allow triple, SystemExit catch + nonzero-allow, fd-3 holder `!= 3` guard; #785 low 3 was FALSIFIED against the code — `_run_member` catches Exception → (0,"","") fail-open, so the allow-triple gap the low claimed never triggered (review round 3 concurred). Review round 3 PASS on 8a5eea6310 (nothing critical/high/medium; 6 new lows → carried to part B, see next-pr-lows.md #786 rows). Gate: cloud run t438p5d on the exact pushed tree, 172 passed / 0 failed, suite.rc=0. Remaining for part B: upstream-submission-guard, lossy-pipe-guard, env-print-guard, pr-body-ref-gate, pr-monitor-reminder + the AC#3 bench + version bump (part B completes the batch; r3 lows and the #786 carried lows fold there).

AC#2 COMPLETE with PR 6 (#787, rebase-merged as main ffb1f5a7): the part-B five moved — upstream-submission-guard, lossy-pipe-guard, env-print-guard and pr-body-ref-gate are bundle check modules, pr-monitor-reminder standalone; hooks.json — the manifest Claude Code itself reads — carries no runner key at all (hook-wiring strips and pins that; closes #786 carried low 1). The env-print read matcher became a deterministic token scanner (t438s1; CodeQL clean in rounds 3-4 — the PR-introduced alert had no dismissible API object pre-merge, restructuring was the only green path). Review round 1 on the pushed tree 9a7a0cc4: VERDICT BLOCK, five findings (one medium: bundle mode paid the 3-4 grep forks per Bash call that the bash pre-filters skipped) — all five decided-applied in 57f08fe5 (pr-body cheap exits ported into check(), lossy-pipe pre-filter ported case-insensitively per the wrapper's shopt -s nocasematch, lossy-pipe python3 presence guard, --check relays verdict codes without exec, env-print batch driver single entry via a non-main __name__); review round 2 on 57f08fe5: VERDICT PASS, zero findings; automerge fired. Cloud gates on the exact pushed trees, recorded pre-push: t438p6b green and t438s1-9a7a0cc488 172 passed / 0 failed. All six #786 round-3 lows and #786 carried low 2 (judge SystemExit binds) folded in #787.

AC#3 PR 6 bench (2026-12-18, same window, 5 runs, main 655f374b → part-B tree; full table in the #787 body): no per-call regression resolvable — Bash CPU user+sys 2.39 → 2.28 s (wall median +51 ms, within run-to-run noise at this sample size), Edit 1.95 → 1.77 s, Read 0.51 → 0.50, SendMessage 0.64 → 0.64, no-hook floor 0.17 → 0.19 s. Batch close-out: PR 4 measured −17% Bash CPU (3.92 → 3.26 s) at cohort-2 completion; part B moved the remaining five with the floor unchanged — the #685 extrapolation (0.8-1.0 s saved per Bash call) is recorded as an estimate, not a met claim.
<!-- SECTION:NOTES:END -->
