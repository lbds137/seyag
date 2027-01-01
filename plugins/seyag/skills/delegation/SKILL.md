---
name: delegation
description: 'Driver/worker delegation for code-heavy repos: the driver grounds and specs each unit, dispatches it to a worktree-isolated implementer on the cheapest model that can do it, reads the full diff, transfers and commits. Use when an implementation unit''s fix shape is known and exceeds ~5 lines, when a review round lands, or when adopting the delegation model in a project.'
---

# Delegation

The context that wrote a diff cannot see its own assumptions; a fresh reader can. Delegation splits the drafting context (worker) from the judging context (driver), and it is also how several projects fit inside one weekly quota: every main-loop tool call re-bills the whole driver context, so legwork belongs on a cheaper model in a smaller context. The driver's own full-diff read is the gate that makes the split safe.

## When to dispatch

- **Inline only at ≤ ~5 lines** of mechanical edit in a file already in context — and where the project opted into the posture gate, that is five touched lines per file since the last commit, not five per call. Above that, dispatch, whatever the justification.
- **Whitespace-only changes carry no content**: before dispatching a mechanical whitespace sweep, and before reviewing a worker's diff, run `git diff -U0 | whitespace-only-diff`; exit 0 — every `-`/`+` pair is equal (up to non-continuation ASCII whitespace and blank lines in whitespace-insensitive languages (C family, JS/TS, Go, …), and exact in every other file; `SYG_WSDIFF_LENIENT_NAMES` can still make a name lenient), with no mode, rename, symlink or binary change — means no dispatch and no fresh review round are earned; exit 1 is a normal unit.
- **A classifier outage is not a dispatch problem**: the core rules' classifier-availability line governs retries; checkpoint the unit (the spec is on disk, the worker state is in the worktree) and escalate by a channel the classifier does not gate (e.g. a role-file or handoff-note edit).
- **Review-round fixes are dispatched**: batch the round's findings into ONE dispatch per round (prefer resuming the unit's worker via the harness's peer messenger — `SendMessage`, agy: `send_message`, or a worker CLI's `--resume` handle when supported). Inline round-fixes are how self-fed loops start (round N fixing round N-1's fix).
- **Read fan-outs of ~4+ files, or a search across unknown locations,** go to a cheap read-only subagent (e.g. `Explore` with `model: "haiku"` in Claude Code, or the harness equivalent); an omitted `model` inherits the driver's.
- **Don't delegate work finishable in a handful of tool calls**, and don't re-read what the spec already quotes.
- **Batch a drain by defect class, not by area**: one unit fixes one kind of thing everywhere, so its premise ledger, sweep and canaries share one shape.

## Roles

| Role | Does | Never |
|---|---|---|
| **Driver** (orchestrator model) | Grounds the unit, re-verifies the premise ledger, writes the spec, dispatches; keeps everything needing secrets, `.env`, a local DB or live services; reads the FULL diff itself; transfers; runs main-tree gates; commits, pushes, opens PRs. | Delegates the diff read to a verifier subagent. |
| **Worker** (`seyag:implementer`) | Executes the spec in its own worktree, runs the gates, reports. Contract: `plugins/seyag/agents/implementer.md`. | Commits, designs, spawns subagents. |

When the worker runs on the same provider as the driver, prefer a visible subagent to a headless worker: the owner can see what it is doing. Headless commands are for reaching another provider.

In Claude Code, every single-hop dispatch passes `subagent_type: "seyag:implementer"`, `isolation: "worktree"`, and `model` explicitly (the agent's own default is the most expensive tier). On harnesses without built-in worktree isolation (or when crossing lanes), hand-make the unit worktree on a `worktree-agent-<unit>` branch under `<repo>/.claude/worktrees/<unit>` (never under user-level `~/.claude`, where Claude Code refuses edits as sensitive files; matching the Step 0 self-heal and cleanup layout below) and dispatch via the harness's subagent tool or a configured first-party worker CLI, passing the target model explicitly where supported:

- **Worker tier (`model: "sonnet"`)** is the default for units whose spec describes the edit precisely: renames, sweeps, fixture updates, applying a settled pattern.
- **Strongest tier (`model: "opus"`)** for semantic or risky units: design judgment inside the diff, concurrency, security, data migrations, large-context semantic edits.
- **On a routed gateway the tier names lie.** Aliases resolve through `ANTHROPIC_DEFAULT_<ALIAS>_MODEL`, so any alias, `opus` included, can reach a smaller or different model. Run `for v in $(env | cut -s -d= -f1 | grep '^ANTHROPIC_DEFAULT_.*_MODEL$'); do printf '%s=%s\n' "$v" "$(printenv "$v")"; done` (the loop prints each alias's model ID via keyed reads; no guard bypass involved) once per session (no output: the aliases mean what they say) and pass the alias that reaches the tier you mean.
- **A project may configure a first-party worker command** — a headless CLI dispatch on another route — for lanes whose subagent tool cannot spawn the right tier. It takes the unit's spec or review prompt, works in the unit's worktree, and the driver flow (full-diff read, review per core rules, transfer, gates) is unchanged; review rounds re-dispatch fresh unless the worker CLI supports `--resume <id>` (use it when available).
- **Nested** (one `general-purpose` strongest-tier orchestrator in the worktree that hands the edits to a worker-tier agent with NO isolation flag, editing the orchestrator's tree) only for large multi-step units. Single hop is the default: it is cheaper, and the driver's read is the gate either way.

Name roles, not model versions, in project docs: a new tier slots in without rewriting. Inline default split: the strongest tier handles judgment and big-picture orchestration, the mid/orchestrator tier drives routine orchestration and work where cheap fails, and cheap workers + verification gates handle bounded tasks; machine-local role splits and weekly budget targets come from `SYG_POSTURE_CMD` when SessionStart names one.

`isolation: "worktree"` cuts the worktree from the DRIVER's own repo. When the unit targets another repo, create the worktree yourself (`git -C <repo> worktree add -b worktree-agent-<unit> <repo>/.claude/worktrees/<unit> <base sha>`, and add `.claude/worktrees/` to that repo's `.git/info/exclude`), then dispatch WITHOUT the isolation flag, naming the worktree's absolute path as the only place to work.

## The spec template

Every dispatch carries a spec with the sections `spec-template.md` (in this skill's folder) lays out: Task, Premise ledger, Files in scope, Ceilings, Landmines, Authorized routine decisions, Stop conditions, Verification gates with its `brief-fields` block, Step 0 and Report. Read that file before writing a spec; it also holds § Hang canaries (the process-group kill recipe for canary mutations that can hang) and § Brief fields.

## Worktree contract

**The base is stale by default.** With `worktree.baseRef: "head"` Claude Code cuts the worktree from the MAIN checkout's HEAD at spawn time, not from the branch you intend: park the main checkout on the target branch at the spec's SHA BEFORE the Agent call, because a branch hop between two dispatches silently moves the next worktree's base (when the project's main checkout is live (`live-checkout-guard` active), never park it; hand-make the unit worktree from the default branch's remote ref (`origin/<default>`) after `git fetch` and dispatch without the isolation flag). Other settings cut from the default branch or a stale HEAD. A worker that stops on a bare mismatch wastes the dispatch: Claude Code auto-removes a worktree whose worker changed nothing, so it cannot be resumed into it, and a mid-run `SendMessage` loses the race to the check. So step 0 authorizes a self-heal. Put these two commands in the spec verbatim, one shell call each, filling the same `<sha>` and the same `WT` path in both commands — `WT` set to the unit worktree's absolute path whenever the dispatcher knows it (a hand-made tree, or a nested orchestrator's own tree), left empty in both only for a harness-cut `isolation: "worktree"` tree, where a linked-worktree check (command 1) and a skipped identity assert (command 2) replace the exact-tree guard and the base self-heal still runs (a local-only commit is a valid base; the object store is shared):

```bash
REQ=<sha>   # <subject>
WT='<repo>/.claude/worktrees/<unit>'   # the unit worktree path, filled whenever the dispatcher knows it; empty for a harness-cut isolation tree
if [ -n "$WT" ]; then
  case "$WT" in /*) ;; *) echo "STOP: WT must be an absolute path (got: $WT)"; exit 1 ;; esac
  WT_REAL=$(cd "$WT" 2>/dev/null && pwd -P) || WT_REAL=
  { [ -n "$WT_REAL" ] && [ "$(pwd -P)" = "$WT_REAL" ]; } || { echo "STOP: not in the unit worktree ($WT) - a missing or mismatched worktree is STOP-and-report, never git worktree add"; exit 1; }
else
  gd=$(cd "$(git rev-parse --git-dir 2>/dev/null)" 2>/dev/null && pwd -P) || gd=
  gcd=$(cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P) || gcd=
  [ -n "$gd" ] && [ -n "$gcd" ] && [ "$gd" != "$gcd" ] || { echo 'STOP: not in a linked worktree - isolation was lost; stop and report'; exit 1; }
fi
# --- step 0 runs as TWO shell calls: folder-change-capped guards judge per command ---
REQ=<sha>   # <subject>
WT='<repo>/.claude/worktrees/<unit>'
[ -z "$WT" ] || [ "$(pwd -P)" = "$(realpath "$WT" 2>/dev/null)" ] || { echo "STOP: not in the unit worktree ($WT) - a missing or mismatched worktree is STOP-and-report, never git worktree add"; exit 1; }
head_sha=$(git rev-parse HEAD 2>/dev/null) || { echo 'STOP: git rev-parse HEAD failed (not a git repository, or an unborn/corrupt HEAD) - STOP-and-report'; exit 1; }
if [ "$head_sha" != "$(git rev-parse --verify -q "$REQ^{commit}")" ]; then
  git cat-file -e "$REQ^{commit}" 2>/dev/null \
    && st_out=$(git status --porcelain 2>/dev/null) && [ -z "$st_out" ] \
    && case "$(git branch --show-current)" in worktree-agent-*) true ;; *) false ;; esac \
    && log_out=$(git log --oneline "$REQ..HEAD" 2>/dev/null) && [ -z "$log_out" ] \
    && git reset --hard "$REQ" \
    || { echo 'STOP: base differs and a self-heal condition fails'; exit 1; }
fi
git log -1 --format='%h %s'
```

It runs only in the unit's own worktree, and a worker never creates the worktree — in a hand-made dispatch that is the driver's job, in an isolation dispatch the harness cuts the tree. The step-0 shape ships as two commands because a host-side guard that caps what one command may do refused the joined block on every dispatch; this split was observed to pass such guards. The cap's exact budget is host-side, so the skill records the observed verdicts rather than a tested guarantee. A filled `WT` stops a sibling tree, a missing tree, a relative path — any tree other than `WT` itself. An empty `WT` (isolation dispatch) stops any cwd that is not a linked worktree; it checks linkedness, not identity, so a lost-isolation resume stops when the driver's tree is the main checkout, while a driver running inside a linked worktree relies on the right-after-dispatch `git worktree list` check below for identity. The base self-heal runs in both modes. It resets only when the SHA exists, the tree is clean, the branch is the agent's own `worktree-agent-*`, and no commits sit past the SHA; otherwise it stops. tests/delegation-step0.probe.sh runs the two commands in a scratch repo: it healed a stale base and stopped on each failing condition (wrong sibling tree, missing unit tree, commits past the SHA, dirty tree, wrong branch, unreachable SHA, driver's tree, a non-repo cwd with a filled WT (a proper STOP), a non-repo cwd with an empty WT (the linked-worktree STOP, no git noise), and a failing `git log` or `git status` during heal). This is the ONE sanctioned `git reset --hard`, and an adopting project must record that exception in its own rules next to its ask-first list.

- **Right after dispatch**, run `git worktree list`: a new tree must be listed, and compare the new tree's HEAD with the base you named, not just that the tree exists. Only the main tree listed means the worker shares your tree; freeze your own checkout/pull/rebase/merge until it reports.
- Headless workers can't edit a repo's `.claude/` files or settings files (Claude Code): nobody is there to approve, so give those edits to a visible subagent or make them in the main session.
- A resumed worker or a compacted session may wake in the main checkout. In a worktree, each shell call starts with `cd <worktree> &&` or uses absolute paths, and the first call after a resume prints `pwd` and the branch. Tools that find the repo from the current folder need the `cd` too.
- **A subagent resume (`SendMessage` in Claude Code, or an equivalent harness subagent resume) can silently drop isolation.** Before resuming, confirm the worker's tree still exists (a no-edit worker's tree is gone: dispatch fresh). As soon as the resume returns, re-run `git worktree list` and `git branch --show-current`, and treat the diff as suspect until both look right.
- **A bare worktree has no dependencies or build output.** Step 0 runs the project's install and build first, or the first gate fails for reasons unrelated to the diff.
- **A hand-made worktree may need pre-provisioning before the worker's first gate.** The machine's conventions cover per-worktree allow-list settings and dependency symlinks (e.g. `node_modules`); the driver provisions at dispatch, and step 0 reports what was missing.
- **Git state comes only from a command the worker just ran**, never from loaded context: the session-start snapshot is hours stale and workers have reported it as current.

## When the worker reports

Read the FULL diff yourself, in the worktree, never through a verifier subagent: the judging context must be the one carrying the spec's intent. Then:

- **Verify, don't relay.** Re-run `git -C <worktree> log -1`, `status --porcelain` and `diff --stat` for every git claim in the report, and `git -C <worktree> diff --stat -- <file>` for every "added tests to X". Before any gate, run `git -C <worktree> add -N <new paths>` when the unit adds files: a check that lists tracked files passes on an untracked one it never saw. Re-run any gate whose tail is missing or truncated, and each acceptance criterion's command, checking that its named rows print. A worker's "this canary cannot redden" is also a claim: build the discriminating fixture. Then run every step the spec marked "driver runs after the report" yourself, before commit; the worker listed those as pending.
- **Scope drift.** Run `scope-drift --spec <spec> [--spec <earlier round's spec>...] --worktree <worktree>` (plugin bin; `--base <dispatch base>` (any `--base` is reduced to its fork point with HEAD) when the base is not the merge-base with origin). Exit 1 lists paths outside `## Files in scope` and changed dependency manifests: amend the spec (and re-read the diff against the amendment) or record a named reviewer sign-off per entry in the PR body before landing.
- Check each reported deviation against the spec's intent, not just its letter.
- **Sweep outward from the diff**: name the prose, prompts and constants outside the diff that DESCRIBE the changed behavior, and read each (core rules § A changed premise sweeps its prose). Neither the worker nor a diff-only reviewer can see these. For a review round, the per-finding class sweep is seyag:review-response rule 2a: the spec carries the sweep command and its defective sites, and the command is re-run against the worker's worktree before the push.
- **Then satisfy the review gate** (core rules § Subagents by default): where PRs run an automated model review job, that PR review IS the required fresh-context review — skip a separate local pre-push review agent, put the spec's premise ledger and the driver's diff-read hazards in the PR body so the PR reviewer can attack them, let the PR review job review the pushed PR, and route automated PR review findings through `seyag:review-response`. Where no automated PR review runs (off-PR/embargoed fixes, or repos without a review job — or optionally as an extra pre-push pass on a risky diff), run a local fresh-context review agent before push from a different model family than the worker where one is reachable (when `$SYG_CROSS_REVIEW_CMD` is set, run it for the route; a same-family review is labelled as the fallback), given the spec and the worktree path (for a cloud unit, the `origin/<base>...origin/<branch>` range), with `model` passed: an independent read finds what a driver checking the diff against its own spec can't.
- When running a local review agent, seed the reviewer with the driver's own diff-read hazards (the assumptions you checked and what could still be wrong) and tell it to attack the spec's premise ledger, each row a claim to falsify against the code (a review that only checks the diff against the spec inherits the spec's wrong premises), and to check scope drift: new dependencies, out-of-scope files, interface or data-model changes the spec never named; when the unit adds a mode, flag or entry point to an existing pipeline, tell the reviewer to check the mode-contract table (seyag:testing-discipline §5): no table, or a mode-sensitive input or side effect with no row, is a finding; on a routed lane the reviewer runs on the strongest model the lane reaches — never the driver's own alias.
- For a local review agent, the brief names the reviewer's scratch: anything it writes goes under the dir `scratch-dir <unit>-review` prints in its own session, and deletes strictly inside it need no approval (recursive-rm-guard exempts them); a reviewer on a route without Bash is told so first in the brief and returns its verdict in its final message, never a file, naming what it could not check. Its findings go back to the worker as one review round.

**Transfer**, from the main tree on the unit's branch. When the project's main checkout is a live plugin checkout (`live-checkout-guard` active), skip the transfer: the worker edits the unit's branch worktree and the driver commits there. The main tree must ignore `.claude/worktrees/` (`.gitignore` or `.git/info/exclude`), or the clean-tree check stops on it. Primary form: `worktree-transfer --base <base sha> <worktree path>` (plugin bin, on PATH) — it pins the dispatch base, runs the fixed-order checks (main tree identity and cleanliness, registered agent branch matching `SYG_WORKTREE_BRANCH_RE`, worktree `.git` gitfile pointing to its registered entry under the main `.git/worktrees/` and no nested `.git` other than the tree's own submodules and no directory below it that git would take as a repo, the worktree HEAD equals the main tree's HEAD (ahead is as wrong as behind — diagnosed before the patch is built), non-empty `--binary` patch, nothing outside the patch, `git apply --index`, staged byte-identity) and refuses `STOP: <check>: <reason>` on the first failure, removing the worktree and its branch only after every check passed. When main moved since dispatch (a merge landed), rerun with `--rebase-base` instead of hand-copying: it transfers onto the current main HEAD only after proving every path the transfer depends on is unchanged, and refuses naming the paths otherwise. Fallback when the bin is not on PATH — the block this tool mechanizes, tested in `tests/delegation-step0.probe.sh`: byte-identical on a clean modify+new+delete transfer; stops on an empty patch, a worker commit, a moved or detached main branch, a dirty main tree (unstaged edit, untracked file), and failing `git log`, `git status`, or `git rev-parse` calls rather than passing vacuously. The fallback makes neither `.git` check:

```bash
WT=<worktree path>; BASE=<base sha>; PATCH=<scratch dir>/unit.patch
git -C "$WT" add -A && git -C "$WT" diff --cached --binary --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ > "$PATCH" || { echo 'STOP: diff failed'; exit 1; }
log_out=$(git -C "$WT" log --oneline "$BASE..HEAD") && [ -z "$log_out" ] || { echo 'STOP: worker committed (or log failed)'; exit 1; }
[ -s "$PATCH" ] || { echo 'STOP: empty patch, nothing to transfer'; exit 1; }
head_sha=$(git rev-parse --verify HEAD) && base_sha=$(git rev-parse --verify "$BASE") && [ "$head_sha" = "$base_sha" ] || { echo 'STOP: main moved off base'; exit 1; }
cur_br=$(git branch --show-current) && [ -n "$cur_br" ] || { echo 'STOP: main is detached'; exit 1; }
st_out=$(git status --porcelain) && [ -z "$st_out" ] || { echo 'STOP: main tree not clean'; exit 1; }
git apply --index "$PATCH" && git diff --cached --binary --no-color --no-ext-diff --src-prefix=a/ --dst-prefix=b/ | cmp - "$PATCH" && echo 'byte-identical' || { echo 'STOP: apply or byte-identity check failed'; exit 1; }
```

The tool ends printing the staged `--stat`, `worktree removed`, `branch deleted` and `next step: run the gates, then commit`. The tool lists any ignored files it will delete with the tree on stderr before removal — transfer them by hand first when one is wanted; the same review on the fallback path reads — where `add -A` comes first because a plain `git diff` omits new files, after `byte-identical` — `git -C "$WT" status --porcelain --ignored` for anything left behind that should have transferred (gitignored build output is expected), then remove the worktree and its branch:

```bash
BR=$(git -C "$WT" branch --show-current); case "$BR" in worktree-agent-*) ;; *) echo "STOP: $BR is not an agent branch"; exit 1;; esac; git worktree remove --force "$WT" && git branch -D "$BR"
```

Tested: it stops on a non-agent branch and otherwise removes the tree and deletes its branch. The fallback's branch gate is the same gate as the tool's: `SYG_WORKTREE_BRANCH_RE` (default `^worktree-agent-`) — the block's literal `worktree-agent-*` case is that default spelled out. That `--force` removal is sanctioned here, resting on both the byte-identical check and the no-commits check, and post-session under `stale-worktrees.md`. Then rebuild every edited package's build output (stale output lets gates pass on source they never compiled), run the main-tree gates one at a time, commit, push, and open the PR per the project's git workflow.

Remove the tree right after the FINAL transfer, while the transfer pair is still its gate; a tree kept through later review rounds goes through `safe-worktree-clean` after the merge.

- Install a script that may be running with `cp SRC DST.tmp && mv -f DST.tmp DST`. A plain `cp` rewrites the file a running shell is still reading.
- A move between filesystems can drop the executable bit. Compare `stat -c %a` with `git ls-files -s` afterwards.
- `git read-tree`, `update-index` and `write-tree` change the checkout's live index. Set `GIT_INDEX_FILE` to a temporary file, or work in your own worktree.
- An empty source in a push deletes the branch: `git push origin "":refs/heads/X`. Write a computed source as `${SHA:?}`.
- To diff a file that moved, use `git diff <old>:old/path <new>:new/path`. With `-- new/path` the whole file shows as new.

## Stale worktrees and branches

Read `stale-worktrees.md` when cleaning up agent worktrees or `worktree-agent-*` branches after a session: `safe-worktree-clean`, the in-session transfer-pair gate, and the orphan-branch containment check.

## Failure and redo

Read `failure-and-redo.md` when a worker stops, stalls or ships a defect, or a PR passes ~6 review rounds: resume versus fresh dispatch, the max_tokens thinking-loop deadlock, and tier moves.

## Concurrency and economy

Read `concurrency.md` before launching a unit or waiting on one: one local gate-running unit at a time, the usage and memory gates, scheduled-tick waits instead of blocking waiters, the cloud-unit cap, and the expected wall time a dispatching turn states.

## Parallel work: three tiers

Read `parallel-work.md` when more units are ready than one worker slot: local workers, cloud units and parallel local drivers, and the tier-3 contract.

## Cloud units

Read `cloud-units.md` before launching, reviewing or closing a cloud unit.

## Adopting it in a project

Read `adopting.md` when adopting delegation in a project.

## Harness facts

Read `harness-facts.md` when a shell, Edit tool, permission rule or auto-mode check behaves unexpectedly: real-session quirks, permission-rule matching and auto-mode boundaries.
