---
id: TASK-395
title: 'discard guard: silent pass for clean path-scoped checkout/restore; ask-to-block audit across guards'
status: Done
assignee:
  - seyag
created_date: '2026-12-10T00:00:00Z'
updated_date: '2026-12-14T08:08:00Z'
labels:
  - discard-guard
dependencies: []
priority: high
ordinal: 395000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Filed from the coordinator 12-10 (priority high: it blocks unattended work).

The discard guard asks the owner even when there is nothing to discard. Example: `git checkout <commit> -- <paths>` on a clean tree, where `git status --porcelain -- <paths>` is empty. Every such ask stalls a session until the owner is back, and confirming it protects nothing.

Fix: for path-scoped checkout and restore, pass silently when every named path is clean against HEAD and the index: no staged, unstaged or untracked change. That includes a pathspec that expands to a directory. Keep the ask whenever any named path is dirty, and for branch-moving forms.

Addendum (the coordinator 12-10, same day): for the dirty case, consider replacing the owner ask with a block that names the safe route: commit or snapshot the named paths first, then retry. The session can follow that by itself, so the owner never sees a prompt. That is stricter, not looser. Keep the ask only for forms with no mechanical safe route. Then apply the same audit to every guard that asks rather than blocks, and list which ones could switch.

False positive observed 12-10 14:04 (Machloket Server, relayed by the coordinator): a sanctioned delegation step-0 self-heal was stopped. The guard's step-0 allowance (its doc comment names "the delegation step-0 heal") did not match the delegation skill's shipped step-0 text — `git reset --hard "$REQ"` inside the `&&` chain — so the documented allowance and the recognized shape had drifted apart. Fold in: pin the allowance to the skill's exact shipped shape and probe it.

Second live sample 12-10 15:04 (Machloket Server, relayed by the coordinator): the same step-0 form prompted again. Code-read (seyag session, 12-10): `step0_heal` is consulted for every `reset --hard` hit before the ask (`lib/discard.py` `judge_git`), so on the live form one of its four conditions returns False — prime suspect is effective-dir resolution: if the shell-state walker cannot track the compound's `cd`/assignment state, `state.unknown` judges the reset in the payload cwd's repo, where no linked-worktree allowance can hold. First unit step: replay the exact Machloket command text (from its session log) through the guard and bisect the failing condition.

Tests, both directions: a clean path passes; a dirty, staged or untracked path still gates; a directory pathspec containing one dirty file gates.

Keep the PR body generic (public repo).

Progress (2026-12-12): Unit 1 (`t395u1`, `10bc5f85`) and follow-up review-lows fold (`tdiscardlows`, `72bef702`) are implemented locally and queued for rebase, full-suite verification, and PR submission.
<!-- SECTION:DESCRIPTION:END -->

Disposition (unit t395u1): AC #1/#3/#6/#8 were already met at base by work that landed after this task was filed (9090b6dd clean-path silent pass; TASK-402 c7c04237 denies; the step-0 allowance commits) — this unit verified them against the shipped code and probes rather than rebuilding. AC #4 is obsolete as written: plain branch-moving checkout passes silently by shipped, reviewed design (it discards nothing; forced/patch forms still ask; probe rows pin it). What remained was the deny message: a dirty-tree step-0 deny (verified live sample: every allowance condition held, the block's reset was unreachable, the deny named no cause) and a dirty path-scoped deny now carry cause/route second lines, pinned by two red-first probe rows; verdicts and the owner-pinned deny sentence are unchanged. The ask-to-block audit records the post-TASK-402 state, the live-stop class (one runtime-verified, four reconstructed to a branch outside SYG_WORKTREE_BRANCH_RE — route: projects set their own pattern), the inline SYG_DISABLE note and the replay caveat. Carried: untracked-only and ignored-only denies keep the plain reason (over-deny parked with the owner); cause lines for other tree-denial causes unpinned.

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 A path-scoped `git checkout <ref> -- <paths>` / `git restore --source ... -- <paths>` passes silently when every named path is clean against HEAD and the index (no staged, unstaged or untracked change)
- [x] #2 Any dirty, staged or untracked named path still gates, with the gate shape per the decided design (ask, or block naming the safe route)
- [x] #3 A directory pathspec containing one dirty file still gates
- [ ] #4 Branch-moving forms keep the ask
- [x] #5 The ask-to-block audit exists: every ask-shaped guard listed with could-switch-to-block or must-stay-ask and the reason
- [x] #6 Probes pin each behavior, red-first
- [x] #7 PR body generic (no private names, paths or machine-only tools)
- [x] #8 the step-0 allowance matches the delegation skill's shipped step-0 block — the `git reset --hard "$REQ"` form inside the `&&` chain — and the probe's positive controls include that exact skill-text command passing silently; the guard's doc comment and the skill text stay in lockstep (one names the other's shape)
<!-- AC:END -->

## Final Summary

Merged in PR #743 (e7d7e36c; claude-review PASS on 1b10155a). AC #4 stays unchecked: obsolete by design per the owner's 12-14 ruling (a plain branch checkout is a silent pass, not an ask; the forced form `checkout -f <branch>` still asks; recorded in docs/ask-to-block-audit.md). AC #7: the #743 body was checked for private names, paths and machine-only tools; none. The #743 PASS review's low (2), deny vs ask for unobservable blind tags, is TASK-434; lows (1), (3)-(5) are carried to the next discard-guard PR.
