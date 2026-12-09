---
id: TASK-380
title: >-
  Step B inventory: measure core.md mechanical rules with no guard, then hook
  the ones that recur
status: Done
assignee: []
created_date: '2026-12-08T20:55:00Z'
labels:
  - hooks
dependencies: []
priority: medium
ordinal: 380000
---

## Description

<!-- SECTION:DESCRIPTION:BEGIN -->
core.md rules with a mechanical trigger and no blocking guard (2026-12-08 sweep of `plugins/seyag/hooks/*.sh` and the user settings ask/deny lists):

1. a `sed` replacement containing a literal `&&` (§ Presence-then-test);
2. `git push --force` / `--force-with-lease` outside `fixup-push` (§ Safety);
3. ask-first `git reset` / `restore` / `clean` / path checkout (the global ask-first list; also an unasked `reset --soft` in a stale-based worktree that silently reverted an index);
4. `git add -A` / `commit -a` in repos other sessions also write (§ Safety; needs a configurable shared-repo list);
5. `PIPESTATUS[0]` read after a multi-stage pipe (§ Lossy steps).

`git stash pop` is already a settings ask rule.

The sweep is not yet positive-controlled: guards written as regexes, `bin/` wrappers and project settings were not searched. Do that first. Then count each trigger shape in a 7-day replay corpus, with the build threshold fixed BEFORE counting (status-claim-cite's 0/4,988 is the precedent for not building).
<!-- SECTION:DESCRIPTION:END -->

## Acceptance Criteria
<!-- AC:BEGIN -->
- [x] #1 Each candidate has a positive-controlled guard search and a 7-day replay count against a threshold recorded before counting
- [x] #2 Each candidate over the threshold ships as its own PR: hook, components.tsv toggle, probe, sampled replay FP rate in the body, and a core.md cut of only the prose it enforces (net negative bytes)
- [x] #3 Each candidate under the threshold is recorded as ruled out with its count
<!-- AC:END -->

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Threshold, fixed 2026-12-08 18:02 EST before any count: corpus = every main-lane and subagent Bash command in local session JSONLs modified in the last 7 days. Data-loss shapes (#2 force push outside fixup-push, #3 reset/restore/clean/path checkout, #4 add -A/commit -a in a shared repo) build at >= 1 unexcused hit, since one miss costs hours of work. Correctness shapes (#1 sed `&&`, #5 PIPESTATUS[0] after a multi-stage pipe) build at >= 3 hits. A hit is excused when it is the sanctioned form (delegation step-0 `reset --hard` on a `worktree-agent-*` tree, fixup-push itself, a scratch/fixture repo under a temp dir, a probe's own fixture).

Guard search 2026-12-08 (hooks/*.sh, hooks/lib, bin/, user + project settings ask/deny; positive controls: the force pattern hit bin/fixup-push, the clean pattern hit lib/live_checkout.py, the commit -a pattern hit claim-shape-guard): #1 none; #2 none (fixup-push is a wrapper, no guard); #3 partial, live-checkout-guard covers reset/restore/clean in live plugin checkouts only, user settings deny `git checkout -- *`; #4 none (claim-shape-guard reads commit -a for content, does not block); #5 none.

Counts 2026-12-08, corpus 47,958 Bash commands from 1,245 JSONLs (mtime < 7 d), each regex hit read by hand:
- #1 sed `&&`: 0 real (10 parser hits: 9 spill into a later command, 1 correctly escaped `\&\&`). RULED OUT (< 3). Re-measure on an incident.
- #2 force push outside fixup-push: 6 unexcused across three repos (this one 1, a `--force` to a worktree-agent branch; two others 2 and 3), none with a project rule allowing it. One project's ~45 are excused: its own git-workflow skill sanctions `--force-with-lease` on feature branches (project rules win). BUILD (>= 1). Design: per-project allow (a project file or knob naming sanctioned branch patterns), fixup-push passes.
- #3 reset/restore/clean/path checkout: destructive forms 5 (`reset --hard` on a main checkout 1; `restore --worktree` discarding files 4, 2 of them in a live plugin checkout via `git -C`), plus 6 `reset --soft` moves; `restore --staged` (unstage only) not counted. Whether each was asked first is not in the command text. BUILD (>= 1), scoped to the destructive forms.
- #4 add -A / commit -a in shared-write repos: 0 (5 hits, all mktemp fixtures; the filter sees 2,037 add/commit commands in those repos). RULED OUT (< 1).
- #5 PIPESTATUS[0]: 356 reads, 1 real misuse (an intervening `echo` reset it). RULED OUT (< 3).
- NEW #6 (seen while sampling #2, not in the original five): `cmd | <filter>; echo …$?` with pipefail off (the tool shell's default; probed: `false | tail -1; echo $?` prints 0) reads the filter's status: 309 hits across 8 repos. Some intend the filter's rc (`grep -c`). Over the correctness threshold on raw count; needs a sampled intent/FP rate before a guard, and overlaps lossy-pipe-guard (which already blocks filters on commit/push output).

Correction 2026-12-08: the guard search missed the user settings `autoMode.soft_deny` entry `Bash(git push --force*)`, a classifier hint rather than a matcher. The 6 unexcused #2 hits got past it: seyag 1 (`cd … && cloud-test record … && git push --force origin <sha>:refs/heads/…`), one repo 3 (one starts with `git push --force origin <branch>`, plus 2 `--force-with-lease`), another 2 (`--force-with-lease origin <branch>`). No `-f` or `+refspec` shapes; the probe pins them anyway. The BUILD verdict stands.

Build decisions 2026-12-08 (AC#2): both guards return PreToolUse `permissionDecision: "ask"`, a real prompt to the owner, because the rule is ask-first. Per the hooks, permission-modes and headless docs: auto mode sends a hook ask to the prompt, not the classifier; headless `-p` denies it; foreground subagent prompts reach the main session; an exit 2 elsewhere outranks ask; behaviour under bypassPermissions is undocumented (a headless probe of it was classifier-denied), so it is a named bound. #3 has no core.md prose to cut (the reset/restore/clean ask-first list is in the user-global file), so its PR records AC#2's net-negative-bytes clause as not applicable. #6 FP sample 2026-12-08 (7-day corpus, commands without pipefail or PIPESTATUS, regex `| <grep|head|tail|sed|awk|sort|wc|tee|cut|uniq|jq> …; echo/var=/[ $?`): 392 hits; seeded sample of 25 read by hand: 21 misreads (the label names the upstream command, e.g. `npm run build | tail -3; echo build-exit=$?`, `git push … | tail -3; echo push=$?`), 4 not (2 `grep -c`/`grep -v grep` whose rc was the point, 2 parser hits on a pipe inside `<(… | sort)`). BUILD as a third AC#2 PR after #2 and #3: ask or block `cmd | filter; …$?` with pipefail off, pointing to `set -o pipefail` or `${PIPESTATUS[0]}`. It must skip pipes inside process substitution, and a final `grep -c`/`grep -q` stage. Check the overlap with lossy-pipe-guard first: it should already have blocked the `git push | tail` shapes.

Design traps: a reset guard must pass the delegation step-0 `git reset --hard`; a force-push guard must pass `fixup-push`; decide what an ask-type hook does in a headless worker.

Closed 2026-12-08: #2 shipped as force-push-guard in #663 (79112b79; core.md 22631 → 22600 bytes; replay 63/64202 asks, no FP in the sample). #3 shipped as discard-guard in #664 (d39997f4, release 0.3.314; replay 54/64829 asks, 41 real discards, 13 replayed step-0 heals of deleted worktrees; net-negative-bytes clause not applicable, recorded in the PR body). #664 also carried TASK-386 (lease-only allow mode). #6 was split out to TASK-387 and deferred by owner direction (no new Anthropic units before the 2026-12-13 reset). Review lows from #664 round 3 ride the carried-lows file.
<!-- SECTION:NOTES:END -->
