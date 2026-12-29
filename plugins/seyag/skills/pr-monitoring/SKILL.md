---
name: pr-monitoring
description: 'Automatic PR CI and review monitoring: arm pr-ci-wait on PR create/push, diagnose silent CI with pr-state, verify SHA-pinned runs and review endpoints when it fires, report CI and review state, hand feedback to seyag:review-response, and merge cleanly. Use when opening, pushing to, diagnosing silent CI on, monitoring, or merging a PR.'
---

# PR Monitoring

This skill consolidates the procedure around four shipped components: the
`pr-monitor-reminder` PostToolUse hook (which prints the canonical arm
template on every push and `gh pr create`), the `pr-ci-wait` gate binary and
`pr-state` diagnostic binary on `PATH`, and `seyag:review-response` (which
classifies and applies reviewer findings).

## When to arm

- **Arm immediately on every `gh pr create` and every `git push` to an open
  PR.** Never wait to be asked whether CI passed or whether a review landed.
- **Opening a PR:** `pr-open` (plugin bin) runs the preflight chain — the
  upstream-submission-guard --check, the session-link and private-term
  scans, and the body ref gate, then a non-blocking parity-matrix check (it
  names the `docs/harness-parity.md` rows the diff impacts that the body does
  not cite; the PR is still created) — creates the PR, and prints the arm line.
- **The pre-PR fold, before the first push of the PR branch** (owner ruling 2026-11-26): check
  the tracking surface and the main checkout's carried-lows file (settings env `SYG_CARRIED_LOWS_FILE`, default `docs/local/next-pr-lows.md`) for low items
  in the same files or area this PR touches and fold the easy ones in,
  under core.md § Fix what you touch's constraints. A carried low folds
  in here or re-carries.
- **Parity rows, before the first push:** where the repo has `docs/harness-parity.md`, run `parity-matrix-lint --diff-base origin/<default> --pr-body FILE` on the draft body and cite each row id it names; a body edited after the push does not re-run CI.
- **The PR body reviewers read is the one on GitHub.** After any change to a local body file, run `gh pr edit <N> --body-file <file>` in the same step.
- **After `gh pr create` you are still on the PR branch.** Bookkeeping meant for the base branch goes there only after `git switch <base> && git pull --ff-only`.
- **Verify the push landed first** (the `-> <branch>` ref-update line, or
  `git status -sb` showing the branch in sync with its upstream) — a watcher
  armed on a push that never landed reports a stale run as fresh.
- **One watcher per PR: stop this PR's previous watcher (`TaskStop` in Claude
  Code, or the harness's background-task manager, e.g. `manage_task` `kill`)
  before arming a new one** (a release PR alongside a feature PR keeps one
  each). The review fetch is not SHA-pinned, so a stale watcher reports
  current state under an older push's label. **If the task id is gone**
  (compaction): `TaskList` cannot enumerate Claude Code monitors, so
  `TaskStop` the `task-id` carried by the next event that fires for a PR
  already reported at this SHA.
- **Arm command.** The `pr-monitor-reminder` hook output is the canonical
  template (`Monitor` when available, or a background shell task with
  completion notification — e.g. a background `Bash` task or `run_command`
  with async wait — otherwise).
  Run `pr-ci-wait` from a checkout that holds the branch and survives the
  unit, keeping the command substitution unresolved — never transcribe or
  hand-extend a SHA:

```bash
cd '<toplevel>' && pr-ci-wait <N> --sha $(git rev-parse 'refs/heads/<branch>')
```

  On success `pr-open` prints this same template, substitution unresolved —
  arm straight from its output.
  Outside the push-triggered template, omit `--sha` so `pr-ci-wait` resolves
  and watches the PR's current head rather than pasting a SHA by hand.
  The cd anchor matches the hook template: pr-ci-wait has no -C, so its gh and git calls resolve against the Monitor's working directory.
- **Pass `description: "CI + reviews for PR #<N>"`, `timeout_ms: 1800000`
  (30 min), and `persistent: false`.** The `false` is a deliberate departure
  from the `Monitor` tool's own guidance — do not "correct" it back:
  `TaskList` cannot see a watcher, so its own timeout is the only thing
  bounding it. If it expires, re-arm.
- **A first `Monitor` call that fails with InputValidationError right after
  loading it through ToolSearch: retry the identical call once, because the
  tool's schema may not be live yet on the first call after loading.** A
  second failure is real: fix the input.
- **Wait on `pr-ci-wait`, never on a `sleep` or a hand-written poll loop** —
  both were measured emitting a premature `CI_COMPLETE`.
  This purpose-built watcher is for PR CI only; any other long wait the
  harness does not report back on (a headless worker, a cloud session, a
  job under `$SYG_LONG_JOB_CMD`, a test suite) follows the scheduled-tick
  bullet in `seyag:delegation` § Concurrency and economy, which bans
  hand-written `Monitor` loops.
- **Other harnesses (without `Monitor` / `TaskStop` / `PushNotification`):**
  under agy the `pr-monitor-reminder` output is not shown, so build the
  command from the template above;
  run the same `pr-ci-wait` arm command as a background shell command with
  completion notification (e.g. `run_command` with async wait), stop a
  superseded watcher through the harness's background-task manager (e.g.
  `manage_task` `kill`) instead of `TaskStop`, and omit `PushNotification`
  where the toolset lacks one.

## When CI is silent (run `pr-state` first)

Run `pr-state <N>` first before diagnosing silent CI or querying PR state across
multiple `gh` commands — in one call it prints mergeable state, workflow runs
and check-runs for the head SHA, the review bot's `VERDICT:`, and formal PR
reviews.

`pr-ci-wait` also prints the PR's `mergeable` state once at startup next to its
PR head check. `UNKNOWN` there means GitHub had not computed it yet, also on a
second read: run `pr-state <N>` before reading silence as slow CI. Its zero-job
handling covers `startup_failure`, completed
`failure` with 0 jobs, and runs stuck `queued` for >15m with 0 jobs, whereas a
`CONFLICTING` PR causes GitHub to create 0 workflow runs at all — rebase onto
the base branch and push rather than waiting for runs that never dispatch.

- **A release PR that lands while CI runs** can turn the release-notes check red on every open PR, because their branches predate the new changelog section. Run `gh pr update-branch <N> --rebase` (omit `--rebase` on repos that merge by merge commit), then run the suite again on the new head.
- **MERGEABLE is not the same as rebasable.** A merge commit in the PR's history makes `gh pr merge --rebase` fail with "This branch can't be rebased". Close the PR with the reason, push the linear commit as a new branch and open a successor (or see § Merge mechanics). Rebase the next branch onto the base before its first push.
- **A rerun replays the workflow file from the original trigger.** A workflow fix merged to the base does not reach `gh run rerun` of an older run. Send a fresh `pull_request` event (an empty commit, or a rebase and push), and confirm which version ran from the job's step list, not from its colour.

## When the Monitor (or background watcher) fires

`"Monitor script failed (exit 1)"` can be cosmetic: `pr-ci-wait` exits 1 on
every non-`CI_COMPLETE` sentinel, and a standalone `gh pr checks` exits
non-zero whenever any check is red (including a check intentionally red on a
fixup-bearing branch until autosquash). Read the event output for the
sentinel and final check list.

When the watcher fires, **all four** steps below must run in order — do not
stop after step 1 even if every check is green:

1. **Handle the gate sentinel.** `pr-ci-wait` waits for the anchor CI
   workflow (or the quiet-window run set) to finish with nothing else on that
   SHA in flight and for the review workflow run to exist and complete, hands
   off to `gh pr checks --watch`, prints **one** sentinel, and prints the
   final `gh pr checks <N>` list. Read **which** sentinel printed:

| Sentinel | Meaning | Action |
|---|---|---|
| `CI_COMPLETE` | CI settled with nothing in flight and the review run completed. | Proceed to the steps below. |
| `CI_GATE_TIMEOUT` | `pr-ci-wait` hit its give-up ceiling (25 min default). | Re-arm; do **not** assume CI passed. |
| `CI_GATE_STARTUP_FAILURE` | A workflow died before dispatch (`startup_failure`) or failed with zero jobs; either is invisible in `gh pr checks`. | Run `gh run rerun <run-id>`, then re-arm (not after a workflow fix on the base: a rerun replays the old file); a zero-job failure that repeats points at the workflow file (check the run page). |
| `CI_GATE_REVIEW_MISSING` | CI settled, but no review workflow run appeared within the 5-min grace window. | Re-query the run list; if still absent, the workflow never dispatched (`gh run rerun` has nothing to rerun and re-pushing is not a reliable lever) — check its `on:` filter against the PR event. |
| `CI_GATE_AUTOMERGE_SKIPPED` | CI is green and the review run is green, but the review run's automerge job (`SYG_CI_AUTOMERGE_JOB`) was skipped on an open non-draft PR authored by the authenticated gh user, so it will not merge itself. | Re-trigger with `gh pr close <N> && gh pr reopen <N>` and re-arm; never merge by hand over the gate. Exception: a PR that edits the review workflow can be held on purpose (its review check says so); re-triggering changes nothing, and the hand merge is the owner's call. |
| _(none printed)_ | The watcher's own timeout (e.g. Monitor's 30-min `timeout_ms`) killed the process first. | Re-arm. |

   When CI is complete with no automerge job, the output also carries the
   merge gate's own block (the latest review, after a `🔓 priming the merge
   gate` line), printed BEFORE the `CI_COMPLETE` line: read it there, and the
   first `gh pr merge` then proceeds without blocking. A `⚠️  merge gate
   priming` warning means the ack state is unknown. The default-branch release
   reminder still fires on the real merge, not on priming. A project that ships
   its own copy of the hook is not primed (pr-ci-wait says so).
   `SYG_CI_WAIT_PRIME_REVIEW=0` turns that off.

2. **Confirm CI state and the SHA-pinned workflow run list.** Note the final
   CI state from `gh pr checks <N>`, **and** run the SHA-pinned run-list
   query. **A green `gh pr checks` list is not proof CI ran**: a workflow run
   that dies before dispatch (`startup_failure`) creates zero check-runs, as
   does a run that fails with zero jobs, so it is absent from `gh pr checks`
   while surviving workflows print green:

```bash
gh api "repos/{owner}/{repo}/actions/runs?head_sha=$(gh pr view <N> --json headRefOid -q .headRefOid)" \
  --jq '.workflow_runs[] | "\(.status) \(.conclusion // "-") \(.name)"'
```

   Do not substitute a client-side filter over `gh run list` (`head_sha`
   filters server-side, so the result is exhaustive). **An empty result
   minutes after a push means "not indexed yet"**: re-query before concluding
   anything. Anything not `completed success` (or `skipped`) is a finding;
   **pin on the SHA, never a timestamp window**. Re-derive numbers and
   enumerations in the PR body and commit body against the head REF
   (`git grep <pat> $(git rev-parse 'refs/heads/<branch>')`, `git show
   HEAD:<path>`), never the working tree — and when the shell may sit
   outside the branch's checkout, resolve the ref explicitly (`git rev-parse
   'refs/heads/<branch>'`) instead of bare `HEAD`.

3. **Fetch new reviewer feedback from these endpoint groups** (the same
   set the `pr-monitor-reminder` banner prints; `issues/<N>/comments` alone
   does not cover inline review comments or review summaries):
   - Conversation + inline line-level review comments (where human reviewers
     leave blocking feedback):
     `gh api repos/{owner}/{repo}/issues/<N>/comments` and
     `gh api repos/{owner}/{repo}/pulls/<N>/comments`
   - Review summaries (Approve / Request Changes / Comment):
     `gh api repos/{owner}/{repo}/pulls/<N>/reviews`
   - PR-level state:
     `gh pr view <N>`

   Track the last-reported comment's timestamp so a later push does not
   re-report it (after a session restart, a re-fetch may re-surface
   already-reported comments once — expected, not a dedup bug), and
   **include human reviewers** alongside bots. **Review-bot health**: a green check means the project's review
   workflow (the one `SYG_CI_REVIEW` names) _completed_, not that a review
   body was posted — if no new review-bot comment followed a green run, run
   `gh run rerun <run-id>` before proceeding.

4. **Report in one consolidated message, then invoke `seyag:review-response`.**
   In one concise message, report CI pass/fail **and** any new review
   findings (blocking vs. non-blocking); if there are no new reviews, say so.
   **Read every `###` section of each review body — do not rely on the
   trailing Summary** — and every `claude[bot]` entry when there are several.
   If CI fails or CodeQL flags a new alert, surface it via
   `PushNotification` (where the harness provides one). Applying feedback is `seyag:review-response`'s job:
   **invoke `/review-response` (`seyag:review-response`) first, before
   touching anything**.

## Infrastructure-shaped failures

**A red check with zero steps never ran — that is infrastructure, not your
diff**, and is rerun-eligible: rerun, re-arm, and only then read the result.
`gh pr checks` renders it like a real failure, so inspect the job step counts
whenever a job fails without an obvious cause:

```bash
gh api "repos/{owner}/{repo}/actions/runs/<run-id>/jobs?per_page=100" \
  --jq '.jobs[] | "\(.conclusion // "-") steps=\(.steps | length) \(.name)"'
```

**A PR BLOCKED on required checks that are green at its head SHA may be seeing dispatched runs.** Check runs from a `workflow_dispatch` run were absent from the commit's `statusCheckRollup` on every dispatched commit checked, while push and `pull_request` runs at the same SHAs were present. So they do not satisfy required checks, even though the REST check-runs list shows them as successful. This bites a post-merge run that is dispatched because a `GITHUB_TOKEN` merge starts no push run. Compare the rollup's `checkSuite.workflowRun.event` values with the REST list. The fix is a `pull_request` (or push) run of the required jobs for PRs into the protected branch, never a hand-made trigger push per release.

## Merge mechanics

- **The head branch must be checked out NOWHERE before merging.**
  `--delete-branch` fails locally when the head branch is checked out in any
  worktree: git refuses to delete a checked-out branch, `gh` reports the
  local failure, and the remote merge still succeeds, leaving the local
  branch behind silently. Check the easy-to-forget checkouts before running
  `gh pr merge`: any **worker worktree** and the **main checkout** still
  sitting on the branch after a local review.
- **A ready PR merges itself.** Where the review workflow has an `automerge` job, opening a PR as ready, or marking it ready, is the merge decision: the job merges it minutes later. To hold a PR (a freeze, a wording check, an order between PRs), open it with `gh pr create --draft`. Before any manual merge, run `grep -l 'automerge:' .github/workflows/*.yml`; a match means the workflow merges, and `gh pr merge --auto` there would skip the gate. The exceptions are a PR that changes the review workflow itself, and a review that failed for reasons outside the PR once checks are green and a fresh-context review has passed. The watcher's line `automerge: no check (SYG_CI_AUTOMERGE_JOB unset)` only means that the watcher doesn't know the job's name, not that the repo has no such job.
- **Merge gate is green-only.** Every check must be green before
  `gh pr merge`, release PRs included; infrastructure-shaped failures get
  `gh run rerun <run-id> --failed` and a re-armed watcher, never a merge
  through red. A check that cannot be rerun (some default-setup scans) needs
  a fresh event: amend the single unmerged commit or push a content-free
  trigger commit, then re-arm.
- **Chain same-turn verification with `&&`.** When a merge follows a
  verification run in the same turn (a re-fetched check list, a review
  re-read), chain them with `&&` so a failed check halts before the
  destructive step.
- **Re-derive diffstats against the MERGE-BASE.** When the target branch
  moved under a long-lived feature branch, re-derive diffstats and counts
  against `$(git merge-base <target> HEAD)`, not the target's current `HEAD`.
- **`This branch can't be rebased` on a green, reviewed PR.** GitHub gives
  this one error for two causes: a commit range too large for its rebase
  (seen at about 200 commits), and a merge commit in the head's history. Only
  the first has a fallback: fast-forward the base to the head.
  - Try the rebase merge first and let it fail with that error, so the review
    gate has run. Where a workflow does the merging, its failed merge step is
    that attempt.
  - Check that `<sha>` is the commit that passed: `gh pr checks <N>` shows
    every check green apart from the merge job that failed, and the review's
    verdict names that commit. A hand-run `gh pr merge --rebase` can fail with
    this error before any gate is read, so its failure proves nothing about
    them.
  - Then run the block below. It pushes the exact commit CI and the review
    passed on, never with force, and stops when the head moved, holds a merge
    commit, the base moved past it, the base has a pull-request rule and the
    owner has not approved, or its rules cannot be read. The merge-commit count
    is needed: a head that merged the base in still has the base as an
    ancestor, so the ancestor check alone lets it through.
  - `STOP: merge commit`: cut a linear branch from the current base and open a
    new PR. `STOP: base moved`: rebase the head, then CI and the review run
    again.
  - `STOP: PR rule`: the base takes changes only through a pull request, so
    this push is a ruleset bypass and works only for an account that may
    bypass. Ask the owner. On a yes for this one push, add
    `export SYG_ALLOW_DIRECT_PUSH=1` on the line after
    `unset SYG_ALLOW_DIRECT_PUSH`, which is there so a value inherited from the
    shell never counts as the yes; the seyag pre-push hook reads the same
    variable. Never set it on your own word.
  - The rules are read from the repository `origin` pushes to; an origin behind
    an SSH host alias stops as `rules unreadable`, and one with several push
    URLs, or a push URL that cannot be read, stops on its own line: ask the
    owner.
  - A push the server, a hook or a permission check refuses is final: ask the
    owner, and never add force or bypass a rule. Classic branch protection is
    not in the rules list the block reads, so when the push prints
    `Bypassed rule violations` without the owner's yes, stop and tell the
    owner. After the push, `gh pr view <N> --json state` must read `MERGED`;
    GitHub marks the PR merged once its head is on the base.

  ```bash
  PR=<N>; BASE=<base branch>; SHA=<full sha that CI and the review passed on>
  (
  unset SYG_ALLOW_DIRECT_PUSH
  git fetch -q origin "+refs/heads/$BASE:refs/remotes/origin/$BASE" "+refs/pull/$PR/head:refs/remotes/origin/pr-$PR" || { echo 'STOP: fetch failed'; exit 1; }
  [ "$(git rev-parse "refs/remotes/origin/pr-$PR")" = "$SHA" ] || { echo "STOP: head moved: PR $PR is no longer at $SHA"; exit 1; }
  merges=$(git rev-list --merges --count "refs/remotes/origin/$BASE..$SHA") && [ "$merges" = 0 ] || { echo 'STOP: merge commit in the head (or the count failed)'; exit 1; }
  git merge-base --is-ancestor "refs/remotes/origin/$BASE" "$SHA" || { echo "STOP: base moved: $BASE is not an ancestor of the head"; exit 1; }
  urls=$(git remote get-url --push --all origin) || { echo 'STOP: origin push URL unreadable'; exit 1; }
  case "$urls" in *$'\n'*) echo 'STOP: origin has several push URLs'; exit 1 ;; esac
  url=$(printf '%s\n' "$urls" | sed -E 's#//[^@/]*@#//#')
  # the seyag pre-push hook parses origin with github_repo() in hooks/lib/prepush_direct.py (github.com only)
  host=$(printf '%s\n' "$url" | sed -E 's#^[A-Za-z+]+://##; s#^[^@/]*@##; s#[:/].*##')
  [ -n "$host" ] || { echo 'STOP: origin names no host'; exit 1; }
  rules=$(GH_REPO="$url" gh api --hostname "$host" --paginate "repos/{owner}/{repo}/rules/branches/$BASE?per_page=100" --jq '.[].type') || { echo "STOP: rules unreadable for $BASE"; exit 1; }
  case "$rules" in *pull_request*) [ "${SYG_ALLOW_DIRECT_PUSH:-}" = 1 ] || { echo "STOP: PR rule on $BASE: this push needs the owner's yes"; exit 1; } ;; esac
  git push origin "$SHA:refs/heads/$BASE"
  )
  ```

- **After an automerge lands, close out by hand.** Each step follows the one
  before it (`pr-closeout <N> [--apply]` mechanizes this block — dry run by
  default; HOLD stays the owner's call. It fetches `origin` via `branch-sweep`
  before judging branch/worktree state, warning on stderr if fetch fails;
  scans PR title, body, and commit messages against local working-tree
  `backlog/tasks` — run `git pull` first to see post-merge state — and prints an
  `offer:` line + exits `1` for any mentioned task whose acceptance criteria
  are all checked while still open, since `pr-closeout` never mutates tracked
  backlog files):
  - Read the merge:
    `gh pr view <N> --json state,mergeCommit,closingIssuesReferences`.
    `state` must be `MERGED` before anything else.
  - Each linked issue in `closingIssuesReferences`: take its `url`, read
    `gh issue view <url> --json state -q .state`, and only when it prints
    `OPEN` run
    `gh issue close <url> --comment "Fixed by <mergeCommit.oid> (#<N>)."`.
    Pass the full URL, not a bare number: a link can point at another repo,
    and a bare number would hit this repo's issue. GitHub may already have
    closed it on merge. A `gh issue view <url>` that fails (for example, a
    repo the token cannot read) is reported, never treated as closed.
  - Local head branch: a rebase or squash merge leaves `git branch -d`
    reporting "not fully merged". Run `branch-sweep --only <branch>` (dry
    run; it fetches by default, so no separate `git fetch origin` before it).
    ELIGIBLE: delete that one branch with
    `branch-sweep --only <branch> --apply`.
    - SKIP because the branch is checked out in a worktree: when that is the
      unit's own finished worktree, run `safe-worktree-clean --only <path>`
      (dry run; `branch-sweep`'s fetch refreshed the base unless its `fetch:`
      line says failed or skipped, in which case run `git fetch origin` first
      — a stale base only makes the verdict more conservative). Only when its
      line says SAFE, run `safe-worktree-clean --only <path> --apply` (it
      removes the tree and deletes its branch). A HOLD line, or any other
      SKIP: leave it and report it. A HOLD on the unit's own tree is reported,
      and `--apply-hold <id>` only runs on the owner's yes for the printed
      `hold plan:` id, by running verbatim the line the dry run prints
      (`apply on the owner's yes for plan <id>: …`, or `scoped dry run first`
      when needed) (it refuses while a commit-carrying tree in the plan
      is not named with `--only` — dry-run and apply with the same
      `--only` for those), unless the owner configured SYG_WORKTREE_ELIGIBLE_REASONS: then `safe-worktree-clean --apply-eligible` removes, with backup, the HOLD trees whose every reason is in that set, and refuses the rest itself.
    - DIFFERS after a rebase or squash merge onto a base that moved is
      expected (branch-sweep matches identical trees only); it does not mean
      unmerged work. Leave it and report it.
    - `ABSENT`: nothing to delete.

    Never `branch-sweep --apply` or `safe-worktree-clean --apply` without
    `--only` for one PR's close-out: unscoped, each acts on every eligible
    branch or SAFE tree in the repo.

## Why the gate is shaped this way

See `rationale.md` for why `pr-ci-wait` pins `--sha` and waits on both CI settlement and the review workflow run.
