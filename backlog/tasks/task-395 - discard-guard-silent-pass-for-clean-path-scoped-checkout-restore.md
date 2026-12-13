---
id: TASK-395
title: 'discard guard: silent pass for clean path-scoped checkout/restore; ask-to-block audit across guards'
status: In Progress
assignee:
  - seyag
created_date: '2026-12-10T00:00:00Z'
updated_date: '2026-12-13T05:48:25Z'
labels:
  - discard-guard
dependencies: []
priority: high
ordinal: 395000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
Filed from Deck 12-10 (priority high: it blocks unattended work).

The discard guard asks the owner even when there is nothing to discard. Example: `git checkout <commit> -- <paths>` on a clean tree, where `git status --porcelain -- <paths>` is empty. Every such ask stalls a session until the owner is back, and confirming it protects nothing.

Fix: for path-scoped checkout and restore, pass silently when every named path is clean against HEAD and the index: no staged, unstaged or untracked change. That includes a pathspec that expands to a directory. Keep the ask whenever any named path is dirty, and for branch-moving forms.

Addendum (Deck 12-10, same day): for the dirty case, consider replacing the owner ask with a block that names the safe route: commit or snapshot the named paths first, then retry. The session can follow that by itself, so the owner never sees a prompt. That is stricter, not looser. Keep the ask only for forms with no mechanical safe route. Then apply the same audit to every guard that asks rather than blocks, and list which ones could switch.

False positive observed 12-10 14:04 (Machloket Server, relayed by Deck): a sanctioned delegation step-0 self-heal was stopped. The guard's step-0 allowance (its doc comment names "the delegation step-0 heal") did not match the delegation skill's shipped step-0 text — `git reset --hard "$REQ"` inside the `&&` chain — so the documented allowance and the recognized shape had drifted apart. Fold in: pin the allowance to the skill's exact shipped shape and probe it.

Second live sample 12-10 15:04 (Machloket Server, relayed by Deck): the same step-0 form prompted again. Code-read (seyag session, 12-10): `step0_heal` is consulted for every `reset --hard` hit before the ask (`lib/discard.py` `judge_git`), so on the live form one of its four conditions returns False — prime suspect is effective-dir resolution: if the shell-state walker cannot track the compound's `cd`/assignment state, `state.unknown` judges the reset in the payload cwd's repo, where no linked-worktree allowance can hold. First unit step: replay the exact Machloket command text (from its session log) through the guard and bisect the failing condition.

Tests, both directions: a clean path passes; a dirty, staged or untracked path still gates; a directory pathspec containing one dirty file gates.

Keep the PR body generic (public repo).

Progress (2026-12-12): Unit 1 (`t395u1`, `10bc5f85`) and follow-up review-lows fold (`tdiscardlows`, `72bef702`) are implemented locally and queued for rebase, full-suite verification, and PR submission.
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [ ] #1 A path-scoped `git checkout <ref> -- <paths>` / `git restore --source ... -- <paths>` passes silently when every named path is clean against HEAD and the index (no staged, unstaged or untracked change)
- [ ] #2 Any dirty, staged or untracked named path still gates, with the gate shape per the decided design (ask, or block naming the safe route)
- [ ] #3 A directory pathspec containing one dirty file still gates
- [ ] #4 Branch-moving forms keep the ask
- [ ] #5 The ask-to-block audit exists: every ask-shaped guard listed with could-switch-to-block or must-stay-ask and the reason
- [ ] #6 Probes pin each behavior, red-first
- [ ] #7 PR body generic (no private names, paths or machine-only tools)
- [ ] #8 the step-0 allowance matches the delegation skill's shipped step-0 block — the `git reset --hard "$REQ"` form inside the `&&` chain — and the probe's positive controls include that exact skill-text command passing silently; the guard's doc comment and the skill text stay in lockstep (one names the other's shape)
<!-- AC:END -->
