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

In Claude Code, every single-hop dispatch passes `subagent_type: "seyag:implementer"`, `isolation: "worktree"`, and `model` explicitly (the agent's own default is the most expensive tier). On harnesses without built-in worktree isolation (or when crossing lanes), hand-make the unit worktree on a `worktree-agent-<unit>` branch under `<repo>/.claude/worktrees/<unit>` (matching the Step 0 self-heal and cleanup layout below) and dispatch via the harness's subagent tool or a configured first-party worker CLI, passing the target model explicitly where supported:

- **Worker tier (`model: "sonnet"`)** is the default for units whose spec describes the edit precisely: renames, sweeps, fixture updates, applying a settled pattern.
- **Strongest tier (`model: "opus"`)** for semantic or risky units: design judgment inside the diff, concurrency, security, data migrations, large-context semantic edits.
- **On a routed gateway the tier names lie.** Aliases resolve through `ANTHROPIC_DEFAULT_<ALIAS>_MODEL`, so any alias, `opus` included, can reach a smaller or different model. Run `for v in $(env | cut -s -d= -f1 | grep '^ANTHROPIC_DEFAULT_.*_MODEL$'); do printf '%s=%s\n' "$v" "$(printenv "$v")"; done` (the loop prints each alias's model ID via keyed reads; no guard bypass involved) once per session (no output: the aliases mean what they say) and pass the alias that reaches the tier you mean.
- **A project may configure a first-party worker command** — a headless CLI dispatch on another route — for lanes whose subagent tool cannot spawn the right tier. It takes the unit's spec or review prompt, works in the unit's worktree, and the driver flow (full-diff read, review per core rules, transfer, gates) is unchanged; review rounds re-dispatch fresh unless the worker CLI supports `--resume <id>` (use it when available).
- **Nested** (one `general-purpose` strongest-tier orchestrator in the worktree that hands the edits to a worker-tier agent with NO isolation flag, editing the orchestrator's tree) only for large multi-step units. Single hop is the default: it is cheaper, and the driver's read is the gate either way.

Name roles, not model versions, in project docs: a new tier slots in without rewriting. Inline default split: the strongest tier handles judgment and big-picture orchestration, the mid/orchestrator tier drives routine orchestration and work where cheap fails, and cheap workers + verification gates handle bounded tasks; machine-local role splits and weekly budget targets come from `SYG_POSTURE_CMD` when SessionStart names one.

`isolation: "worktree"` cuts the worktree from the DRIVER's own repo. When the unit targets another repo, create the worktree yourself (`git -C <repo> worktree add -b worktree-agent-<unit> <repo>/.claude/worktrees/<unit> <base sha>`, and add `.claude/worktrees/` to that repo's `.git/info/exclude`), then dispatch WITHOUT the isolation flag, naming the worktree's absolute path as the only place to work.

## The spec template

Every dispatch carries these sections by name; a missing one is a gap the worker fills by guessing. Put the spec INLINE in the subagent/worker prompt, or name it by the MAIN checkout's ABSOLUTE path (a gitignored file there is fine: the worker reads it by path, not from its tree); keep a record copy in the project's gitignored dispatch folder. Gitignored and excluded files never enter an agent worktree, so a spec named by a relative path inside the repo is invisible to the worker. `<PROJECT: …>` marks what the adopting project fills once; `<…>` marks per-unit values.

```markdown
# Unit: <one-line task>

<When the worker's route cannot run Bash (an edits-only headless worker or reviewer), say so
here, first, and move every command to the driver: Step 0 and any red-first red run on the
base before dispatch (the driver writes the failing case too — the Task section's red-first
floor assumes a worker that can run commands), their results pasted here, and the worker skips
both; every Verification gates command (canaries included) is marked "driver runs after the
report", along with the project's own test/lint/typecheck commands the implementer contract
falls back to; the Report's gate tails and git state are the driver's; and the report or
verdict goes in the worker's final message, never a file (a gated write loses it).>

## Task
<The design decisions already made. The worker executes; it never designs.>
<When the unit's floor is red-first: add the new failing case first, run it against the
unfixed code (through the project's check gate, where checks are gated), only then edit.
A name only the fix adds fails before any assertion runs (raises, or does not compile). That
error is not the behavior's red, so reach the behavior through names that exist before the
fix where it can. Where the new name is itself the fix, its absence is the red: confirm the
error names that missing name and nothing else. When a probe row's expected text is itself
changing in the unit (so the updated assertion reddens at base), list that row under the spec's
Verification gates as exempt from the at-base red run, or sequence its edit after the at-base red
run so a letter-following worker does not stop mid-unit. The
`probe-red-check [--expect TEXT] <probe> [base]` (or `--both [--expect TEXT] [--base REF] <probe>...`) plugin bin runs the probe against a
temp worktree at the base and classifies red / not-red /
died-before-assertion (`--expect TEXT` checks that a FAIL line (`FAIL:`, `FAIL  `, or `FAIL [`, column 0) names the stated reason; `--both` checks red at base and green here in one run). After the fix is green, the `mutation-canary` plugin bin re-breaks it on purpose (a literal old/new swap or a patch, restored byte-identical) and reports caught / survived (a vacuous canary) / inconclusive.>

## Premise ledger
> A premise about a value's form or state at a pipeline stage cites the producer line that establishes it AT that stage, never a similar-looking site elsewhere — the form at the stage is exactly what the spec's next step consumes.
- <each runtime premise the spec asserts> — <the read or probe that established it>
- <each absence claim: "no X", "nothing calls Y"> — `<the sweep: every pattern run>`; positive control: `<a known-present instance it matched>`
- Already built? `<grep for the fix's own name>` → <result>
- Already covered? `<grep/search for an existing task, PR or branch>` → <result>

## Files in scope
<path:line cites, each marked "verify before editing, cites drift">
Enumerated by: `<exact grep>`; positive control: `<known-present instance it matched>`.
Cannot see: <structural copies the pattern misses, and the second sweep that covers them>.

## Ceilings
<Every enforced cap the change approaches, with current value and headroom,
or a pre-authorized split: <PROJECT: file/function length caps, always-loaded
line or byte budgets, API field limits>.>

## Landmines
<Known traps: formatters that rewrite the file, gated baselines, hooks,
fixture shapes. <PROJECT: standing landmines>. Edit files with the Edit tool,
never an interpreter rewrite script.>
<Scratch: `<absolute path from scratch-dir <unit>>`, minted by the driver; the worker writes scratch only there. The driver removes it with `rm -r <that literal path>` when the unit closes (recursive-rm-guard allows it).>
<Background waits: any loop waiting on a log line has a timeout and a liveness check on the watched PID each poll; the worker stops every background task it started before handing back (handback-live-task-gate enforces the last part).>

## Authorized routine decisions
<2-3 calls the worker may make solo. Anything material not listed is a stop.>

## Stop conditions
<Task-specific stops, on top of the implementer contract's defaults.>

## Verification gates
## Purpose: <one sentence: what this unit exists to make true>
- Purpose canary: <the mutation that falsifies the Purpose line; run FIRST, report the failure count>
- Acceptance criteria: <one per bullet, each naming its proof: the exact command and the
  rows or output that show it passed (`<probe>` → rows "<X>", "<Y>" print `ok:`). Exit 0 or
  "no FAIL" alone is no proof: a row that never ran prints nothing. The driver re-runs each
  command and checks the named rows instead of trusting the report>
- <PROJECT: whole-package test/lint/typecheck commands copied from package.json,
  Makefile or CI, not file-scoped lists>, each run once by the driver before
  dispatch: a missing script's empty output looks like a pass; run
  sequentially with long timeouts. The same holds for every other command the
  spec quotes and every input it says must fail: the driver runs each against
  the base before dispatch and records what it did there (a check that needs
  the change must at least reach its assertion; a must-fail input must fail
  for the stated reason, not on a missing script or fixture)
- <Gates that run over a few minutes: marked "driver runs after the report".
  The harness can background a long foreground call (seen at 180 s), which
  ends a worker's turn mid-gate>
- Claim canaries: <for every behavior the PR will claim, the mutation that
  falsifies it, cut strictly inside the fixture, never on the boundary tested.
  When a canary mutation can hang or spin, wrap the runner with the recipe in
  `### Hang canaries` below>

~~~brief-fields
schema: 1
allowed_paths:
- <every file the diff may touch, repo-relative>
proof_commands:
- <each acceptance criterion's command>
red_rows:
- <the exact full line each new row prints when it passes, copied verbatim with its spacing>
~~~

## Step 0
<PROJECT: install + build a bare worktree needs>, then the base check below
with base `<sha> <subject>` — a full SHA the driver read with `git rev-parse`
this turn, never a branch name (a branch moves under the worker) — and `WT`
— the unit worktree's absolute path whenever the dispatcher knows it
(hand-made tree, nested orchestrator's tree); empty for an isolation tree. Its
`git reset --hard` is pre-authorized by the driver under exactly its four
conditions; it is the one exception to the ask-first rule.

## Report
Deviations; verbatim gate tails; each acceptance criterion's named rows, quoted; one line per Premise ledger row (verified
with its command, falsified with what is true, or unreachable here);
claim/canary pairs with red tails; purpose-canary failure count; git state as
pasted `git status --short` / `git log -1` output; transfer notes (gates the
worktree could not reach, gitignored artifacts to leave behind).
```

A claim with no canary is unverified: give it one or scope the sentence down (core rules § Hedges and fixtures are priors). A purpose canary whose failure count is low against the code paths the purpose spans is a coverage gap to close before proceeding.

### Hang canaries

Whenever a canary mutation can hang or spin (for example, removing a timeout, loop exit, or retry cap), wrap the runner with this portable process-group kill recipe:

```bash
bash -c 'set -m; "$@" </dev/null & p=$!; (sleep 60; kill -KILL -- -$p) </dev/null >/dev/null 2>&1 & w=$!; wait $p; rc=$?; kill -- -$w 2>/dev/null; wait $w 2>/dev/null; exit $rc' _ <runner cmd...>
```

Replace `60` with a budget longer than a clean run and shorter than the harness foreground timeout.

Tested in `tests/delegation-hang-canary.probe.sh`: a hang exits `137` (`SIGKILL` to the runner's whole process group `-$p`, leaving no survivors in that group, including TERM-ignoring busy-looping children); a normal pass exits `0` and a normal fail exits `1` immediately without waiting for the timer (`kill -- -$w 2>/dev/null; wait $w 2>/dev/null` stops and reaps the timer's own process group, and `</dev/null >/dev/null 2>&1` keeps the timer from holding stdio pipes open); under bash 5.2 `set -m`, stderr may include shell job-status lines (`[1]- Done ...`).

- **Do not use `timeout -s KILL` or `timeout -k`.** GNU `timeout -k` misses busy-looping children when the parent exits on `TERM` (observed on GNU coreutils 9.11: the busy child kept spinning and held capture pipes open), and uutils `timeout -s KILL` does not signal the process group.
- **Normal-exit child caveat:** only the hang timer kills `-$p`, so children left behind by a passing or failing runner survive; callers that need post-wait cleanup can add `kill -KILL -- -$p 2>/dev/null` after `wait $p`.
- **Detached-child caveat:** children that detach into their own process group (for example, via `setsid`) escape `-$p`; prevent detachment in the fixture or clean them up separately.

### Brief fields

The template's `~~~brief-fields` block carries the brief's checkable facts in a fixed form, so a runner can verify a worker's result with no model in the loop. `brief-fields SPEC` (plugin bin) validates it and names every problem (exit 1); `brief-fields --json SPEC` prints the parsed fields as one JSON object for the runner.
- `allowed_paths` are literal repo-relative files (no globs, no `..` or `.` segment, and no `.git` segment in any case or in a form an NTFS or HFS+ filesystem resolves to `.git`); `proof_commands` are the acceptance criteria's commands, which a runner may check against its own allowlist (`--allowlist FILE`, the runner's file, not the plugin's). `allowed_paths` lists the same files as the spec's `## Files in scope` (scope-drift reads that section; nothing yet cross-checks the two). Under `--allowlist`, commands with shell control characters are rejected; a command that needs them belongs in a script the brief names. An entry admits any arguments after it (`make test` also admits `make test -f other.mk`), so allowlist entries should be scripts that ignore or validate their arguments. An item left as a template placeholder (`<...>`) in any list is rejected.
- A red row is the exact full line a passing row prints, copied verbatim including spacing (probes print pass lines in different forms, and their FAIL text often differs, so a label is not enough); the runner matches it whole-line: green when present with the fix, red when absent with the fix reverted; a line may appear once per brief.
- Enforcement is opt-in: no hook requires the block, and a brief without it still dispatches.

## Worktree contract

**The base is stale by default.** With `worktree.baseRef: "head"` Claude Code cuts the worktree from the MAIN checkout's HEAD at spawn time, not from the branch you intend: park the main checkout on the target branch at the spec's SHA BEFORE the Agent call, because a branch hop between two dispatches silently moves the next worktree's base (when the project's main checkout is live (`live-checkout-guard` active), never park it; hand-make the unit worktree from the default branch's remote ref (`origin/<default>`) after `git fetch` and dispatch without the isolation flag). Other settings cut from the default branch or a stale HEAD. A worker that stops on a bare mismatch wastes the dispatch: Claude Code auto-removes a worktree whose worker changed nothing, so it cannot be resumed into it, and a mid-run `SendMessage` loses the race to the check. So step 0 authorizes a self-heal. Put this block in the spec verbatim with `<sha>` filled always and `WT` filled with the unit worktree's absolute path whenever the dispatcher knows it — a hand-made tree, or a nested orchestrator's own tree — left empty only for a harness-cut `isolation: "worktree"` tree, where a linked-worktree check replaces the exact-tree guard and the base self-heal still runs (a local-only commit is a valid base; the object store is shared):

```bash
REQ=<sha>   # <subject>
WT='<repo>/.claude/worktrees/<unit>'   # the unit worktree's absolute path whenever the dispatcher knows it; empty for a harness-cut isolation tree
if [ -n "$WT" ]; then
  case "$WT" in /*) ;; *) echo "STOP: WT must be an absolute path (got: $WT)"; exit 1 ;; esac
  WT_REAL=$(cd "$WT" 2>/dev/null && pwd -P) || WT_REAL=
  { [ -n "$WT_REAL" ] && [ "$(pwd -P)" = "$WT_REAL" ]; } || { echo "STOP: not in the unit worktree ($WT) - a missing or mismatched worktree is STOP-and-report, never git worktree add"; exit 1; }
else
  gd=$(cd "$(git rev-parse --git-dir 2>/dev/null)" 2>/dev/null && pwd -P) || gd=
  gcd=$(cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P) || gcd=
  [ -n "$gd" ] && [ -n "$gcd" ] && [ "$gd" != "$gcd" ] || { echo 'STOP: not in a linked worktree - isolation was lost; stop and report'; exit 1; }
fi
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

It runs only in the unit's own worktree, and a worker never creates the worktree — in a hand-made dispatch that is the driver's job, in an isolation dispatch the harness cuts the tree. A filled `WT` stops a sibling tree, a missing tree, a relative path — any tree other than `WT` itself. An empty `WT` (isolation dispatch) stops any cwd that is not a linked worktree; it checks linkedness, not identity, so a lost-isolation resume stops when the driver's tree is the main checkout, while a driver running inside a linked worktree relies on the right-after-dispatch `git worktree list` check below for identity. The base self-heal runs in both modes. It resets only when the SHA exists, the tree is clean, the branch is the agent's own `worktree-agent-*`, and no commits sit past the SHA; otherwise it stops. tests/delegation-step0.probe.sh runs the block in a scratch repo: it healed a stale base and stopped on each failing condition (wrong sibling tree, missing unit tree, commits past the SHA, dirty tree, wrong branch, unreachable SHA, driver's tree, a non-repo cwd with a filled WT (a proper STOP), a non-repo cwd with an empty WT (the linked-worktree STOP, no git noise), and a failing `git log` or `git status` during heal). This is the ONE sanctioned `git reset --hard`, and an adopting project must record that exception in its own rules next to its ask-first list.

- **Right after dispatch**, run `git worktree list`: a new tree must be listed. Only the main tree listed means the worker shares your tree; freeze your own checkout/pull/rebase/merge until it reports.
- **A subagent resume (`SendMessage` in Claude Code, or an equivalent harness subagent resume) can silently drop isolation.** Before resuming, confirm the worker's tree still exists (a no-edit worker's tree is gone: dispatch fresh). As soon as the resume returns, re-run `git worktree list` and `git branch --show-current`, and treat the diff as suspect until both look right.
- **A bare worktree has no dependencies or build output.** Step 0 runs the project's install and build first, or the first gate fails for reasons unrelated to the diff.
- **A hand-made worktree may need pre-provisioning before the worker's first gate.** The machine's conventions cover per-worktree allow-list settings and dependency symlinks (e.g. `node_modules`); the driver provisions at dispatch, and step 0 reports what was missing.
- **Git state comes only from a command the worker just ran**, never from loaded context: the session-start snapshot is hours stale and workers have reported it as current.

## When the worker reports

Read the FULL diff yourself, in the worktree, never through a verifier subagent: the judging context must be the one carrying the spec's intent. Then:

- **Verify, don't relay.** Re-run `git -C <worktree> log -1`, `status --porcelain` and `diff --stat` for every git claim in the report, and `git -C <worktree> diff --stat -- <file>` for every "added tests to X". Re-run any gate whose tail is missing or truncated, and each acceptance criterion's command, checking that its named rows print. A worker's "this canary cannot redden" is also a claim: build the discriminating fixture. Then run every step the spec marked "driver runs after the report" yourself, before commit; the worker listed those as pending.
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

Tested: it stops on a non-agent branch and otherwise removes the tree and deletes its branch. The fallback's branch gate is the same gate as the tool's: `SYG_WORKTREE_BRANCH_RE` (default `^worktree-agent-`) — the block's literal `worktree-agent-*` case is that default spelled out. That `--force` removal is sanctioned here, resting on both the byte-identical check and the no-commits check, and post-session under § Stale worktrees and branches. Then rebuild every edited package's build output (stale output lets gates pass on source they never compiled), run the main-tree gates one at a time, commit, push, and open the PR per the project's git workflow.

Remove the tree right after the FINAL transfer, while the transfer pair is still its gate; a tree kept through later review rounds goes through `safe-worktree-clean` after the merge.

## Stale worktrees and branches

Claude Code never removes an agent worktree, its lock or its `worktree-agent-*` branch after the owning session ends.

Post-session cleanup is one command: `safe-worktree-clean --repo <repo>` (dry run), then `--apply` to remove the trees it judged SAFE. HOLD trees whose reasons are all approvable show `approvable with --apply-hold` plus a `hold plan:` id (`sweep plan:` with several `--repo` / `--repos-file` repos); removing them is the owner's call (unless the owner configured SYG_WORKTREE_ELIGIBLE_REASONS: then `safe-worktree-clean --apply-eligible` removes, with backup, the HOLD trees whose every reason is in that set, and refuses the rest itself): show the owner the dry run, which prints the ready-to-run command (`apply on the owner's yes for plan <id>: …`, or a `scoped dry run first` line when the plan holds commit-carrying trees), and on their yes for that id run the printed line verbatim (`--apply-hold <id>`), which backs each up (`backups:` line) and refuses if anything changed. A plan containing a commit-carrying tree (`unmerged`, `detached-unreferenced`, `worktree-refs`, `bisect-refs`, `rewritten-refs`) refuses unless that tree is named with `--only` — for those, dry-run with `--only <tree>` and apply with the same `--only`. The tool's own header defines its gates; the manual steps below are the conservative fallback.

- **After the session ends**, a dead lock pid gates removal: run `git -C <wt> status --porcelain` (edits never transferred) and `git -C <wt> log --oneline HEAD --not --remotes` (unpushed commits), stderr attached (a `2>/dev/null` check has reported 0 falsely); anything listed is the owner's call. Then `git worktree unlock <wt> && git worktree remove --force <wt> && git worktree prune`.
- **In-session, the only removal gate is the transfer pair** (byte-identical patch, no worker commits — the `worktree-transfer` bin's fixed-order checks mechanize exactly this pair). The lock's pid is the session's own pid, shared by every tree it cut, so a liveness check on it reports alive for all of them and gates nothing (after a `/clear`, background agents keep running: check `git worktree list` and `ListAgents` (or the harness's subagent manager, e.g. `manage_subagents`) before calling a tree stale, and continue its work per § Failure and redo).
- **Orphan branches outnumber trees, and `git branch -d` refusing is no signal**: a rebase-merge rewrites SHAs, so an equivalent commit is never an ancestor and `-d` refuses nearly everything. After `git fetch`, the gate is `git cherry origin/<base> <branch>`: no `+` lines means every commit has an equivalent on the base, delete with `-D`. When `+` lines remain, the branch is contained in `origin/<base>` when no path the branch changed from its merge-base with `origin/<base>` differs between `origin/<base>` and the branch tip (net tip content: a commit the branch itself reverted is not kept): from the repo root, `mb=$(git merge-base origin/<base> <branch>) || echo 'HOLD: no merge base'; [ -z "$mb" ] || git diff --no-renames --ignore-submodules=none --name-only "$mb" <branch> | grep -Fxf - <(git diff --no-renames --ignore-submodules=none --name-only origin/<base> <branch>)` printing nothing means contained (delete with `-D`), and anything printed is the owner's call. Squash/rebase-merged work passes until the base changes a file it touched, then HOLD (the owner's call), and a commit subject alone never passes; a squash-merged base matches no patch-id, so every commit prints `+` and the content check is the whole gate.

## Failure and redo

- **A flagged stop is a good outcome.** When the worker stopped WITH edits in its tree, resolve it and resume the SAME worker with `SendMessage` (or `send_message` / the worker CLI's `--resume` handle when supported — context intact, cache-riding). Spawn fresh only when its grounding is suspect (stale base, confused state), its agent id was lost to a compaction, or it stopped with no edits (next bullet); after a `/clear`, spawn fresh WITHOUT the isolation flag, pointed at the surviving worktree by absolute path.
- **Never resume a worker after a no-edit stop.** When the harness auto-removes an unchanged worktree, a peer-messenger resume (`SendMessage` or equivalent) runs in the DRIVER's tree; dispatch fresh.
- **A headless worker can deadlock in a max_tokens thinking loop**: turns end `stop_reason: max_tokens` on empty thinking with no tool_use while the job still shows running. When its transcript (the newest jsonl under `~/.claude/projects/<slug-of-the-worker's-cwd>/` — a hand-made worktree has its own slug, and the main project's newest file is usually the driver's own session) stops growing or shows consecutive empty max_tokens turns, stop it through the runner that launched it (its own stop or kill command), verify the tree, and re-dispatch on the strongest tier (the alias that reaches it; see the routed-gateway check in § Roles). When edits exist in the tree, the flagged-stop bullet above governs; any scheduled watch the driver sets on a running worker should re-check transcript growth.
- **A worker-tier unit that ships a semantic defect** moves that unit class to the strongest tier, and the project records the defect where its tier evidence lives. Move it back only when the analysis blames spec or scope rather than the tier.
- **A main-tree gate that catches what the worktree gates missed** goes into every future spec's gate list.
- **Command-text guards cannot see through wrapper scripts.** A `bash script.sh` call inside a worktree cwd leaves the command clean while the child commits; verify the staged diff yourself after any wrapper run.
- **Review-round cap ~6 per PR.** Past it, stop iterating in this context: hand the open findings plus the round history to a fresh implementer, or bring the owner the round ledger when the scope looks wrong rather than the execution.
- If a reviewer or the worker catches you mis-reporting the unit, say so first (core rules § Reviews are collaborators).

## Concurrency and economy

- **One local gate-running unit at a time.** Heavy gates never run in parallel on a resource-limited machine; the slot is per machine, shared by every driver and worker on it (tier 3 included) and arbitrated by the memory gate and long-job runner below when the machine has them.
- **Gate every new unit on the machine's configured usage gate** (e.g. `claude-usage --ok 90` on Claude lanes; exit 0 = go).
- **Gate every launch on memory too, when the machine has a gate**: run `$SYG_MEM_GATE_CMD` before a worker, a test suite or a fan-out; exit 0 = go. Size a launch's own parallelism with `resource-profile --jobs N`. Run anything over ~10 min through `$SYG_LONG_JOB_CMD NAME -- CMD` when set: a background shell can be killed by a low-memory reaper. SessionStart names both commands when set, unless the `driver-lines` component is off.
- **Waiting on a job the harness does not report back on is a scheduled tick, never a blocking waiter.** That means a job started through `$SYG_LONG_JOB_CMD`, a headless worker command, a cloud session, or a suite in a background shell; a subagent-tool worker (Claude Code `Agent`, agy `invoke_subagent`, or equivalent) re-invokes the driver when it finishes and needs no tick (at most one long fallback tick in case it hangs). Schedule a one-shot wake (a cron-style tick or harness `schedule` timer) whose prompt runs the job's non-blocking status check once and follows its output: the check the job runner documents, or, with no runner, the job's recorded exit-status file or PID. Still running → schedule the next tick (timed to the expected remaining time, about 10 minutes when that is unknown) and let the current one lapse; ended → delete any leftover tick and act on the result. Any tick you replace is deleted in the same turn. Never wait with a background `until`/`while` loop, a blocking wait in a background shell, or a hand-written `Monitor` / background-task poll loop: a low-memory reaper can kill the first two, and a `Monitor` (or background shell task) ends at its timeout (30 minutes in the PR-CI template). Where the session has no scheduler, end the turn with the job's name and expected end in the handoff instead of waiting. A pull request's CI is the one exception: its watcher is a purpose-built command that exits on its own sentinel and is re-armed when its `Monitor` or background task expires (see the `pr-monitoring` skill).
- **Before estimating whether the next units fit the week**, run `usage-sweep --since <session start> --points` for this project's meter points so far, instead of eyeballing from the live percentage. Cloud units bill the same plan but leave no local session logs, so a local sweep undercounts once cloud units run.
- **How many cloud units may run is a project rule with two numbers**: how many while a local gate-running unit runs, and how many while none does. The project writes it where its drivers read their rules; the owner's value wins; when none is recorded, the default is one in both cases. Read it before launching one.
- **The dispatching turn states the expected wall time** (roughly 20–45 min for an initial unit, 5–20 min for a review round) so the owner has a not-stuck-yet horizon.
- **Cheapest model that can do the unit**, per § Roles; pass `model` on every subagent call where supported.
- **A scripted `claude -p` that needs no MCP tools passes `--strict-mcp-config`**; without it every MCP server starts.
- **While a worker runs**, prepare the next unit's grounding (core rules § Momentum); never touch the worker's files.

## Parallel work: three tiers

A driver with more ready units than one worker slot can widen in three ways, and the unit's shape picks the tier.

| Tier | Fits | Machine cost | Can reach | Driver cost |
|---|---|---|---|---|
| **1. Local workers** (worktree on this machine) | Any unit, design-heavy ones included | Memory and the one gate slot | Secrets, live services, local-only tools | One driver reads every diff |
| **2. Cloud units** (a VM cloning the pushed repo) | A spec-precise unit with mechanical gates | None locally (no gate slot), bills the same weekly quota | Only the repo and what the setup script installs, no secrets or live services | Launch, ledger and diff read per unit |
| **3. Parallel local drivers** (several sessions, each with its own workers) | A queue spanning disjoint areas of the repo | Shares the one gate slot per machine | Everything tier 1 can | One driver context per area, each paying its own reads and reviews |

- **Route by shape, not label.** A spec-precise sweep goes to a cloud unit even inside a design-heavy theme; a unit that needs owner rulings mid-build, a deploy or smoke sitting, live-service logs, or a migration applied to a shared environment stays local.
- **Tier 3 keeps the review gate.** Each driver still reads its own workers' full diffs, satisfies the review gate (core rules § Subagents by default) and waits for CI; several drivers multiply driver spend, so open one only when the queue really spans disjoint areas.
- **Tier 3 contract:**
  - Each driver works in its own clone, never in a worktree of a checkout another session runs or installs from.
  - Owned paths are disjoint and written down in one authoritative place; a shared file (a changelog-like list, an index) is edited only in the driver's own rows, and the later PR rebases.
  - One driver owns releases (version bump, release notes); the others never touch them and report each merge to it.
  - Each driver uses its own name prefix for worktrees, branches, jobs and specs, and cleans only its own prefix.
  - A need inside another driver's area goes to that driver as a message, never as an edit, unless that driver is parked: no session running for it (checked live, as the session listing shows) and its handoff names no return before the need would be met. The area split prevents live collisions; it does not reserve work. While the sibling is parked, the running driver takes the items in the sibling's area that it is blocked on and that wait only on the parked driver (not on the owner or an outside dependency). It records the swap in the authoritative ownership record and in the sibling's handoff (or in its own handoff, when the sibling's file can't take it). Before the area goes back, it finishes the units it opened there under its own prefix, or hands them off in the sibling's handoff; it never leaves one open in silence. When the sibling resumes, the area returns to it.

## Cloud units

A unit's worker and gates can run in a Claude Code cloud VM that clones the GitHub repo.

- The base must be **pushed**; the delivery is a **pushed branch** whose name the spec gives (so the project's pre-push naming hooks pass), and the driver opens the PR. The driver's review is `git fetch`, then `git diff origin/<base>...origin/<branch>`.
- **A cloud gate pass is not CI**: the VM's package versions can differ from the CI image, so CI still gates the merge.
- `claude --cloud "<prompt>"` refuses a non-TTY caller. Write a launcher script (`cd <repo> && exec claude --cloud "$(cat <spec file>)"`) and run it under `timeout 150 script -qfec 'sh <launcher>' /dev/null` (it prints `Created cloud session` and exits within seconds); record the session id in the ledger below. Never pipe into `claude --cloud`: with stdin piped it runs locally and ignores the flag (observed). The Agent tool's `isolation: "remote"` is not a cloud path: through Claude Code 2.1.319 it ran in a local worktree (observed) although its schema describes a remote launch; re-check placement after an upgrade before relying on it.
- **Ledger**: record each session id the moment it prints, where it survives `/clear`: one line per unit (date, unit, branch, session id) in `cloud-sessions.md` in the project's dispatch folder (Adopting step 3).
- **Environment**: `claude --cloud` lands in the account's default cloud environment. Installs belong in that environment's setup script, which runs as root before the session, must finish within a few minutes, and is cached as a snapshot for about a week or until edited (reported behaviour; re-check the platform docs if a run disagrees); pin a checksum on every toolchain download it makes.
- **Cloud step 0 is a project file**: running processes are not cached, so every session runs a per-session cloud step 0 that the project keeps in a named file and the spec pastes verbatim. It opens with a placement check that stops on the local machine (first action: print `uname -n`, the CPU count, memory and the working directory; stop when `uname -n` and `<PROJECT: local machine name>`, each cut at its first dot, match case-insensitively, and stop as well while no name is recorded), then: export environment variables on each call rather than editing shell profiles (the VM's classifier can revert profile edits; observed); start services daemonized with their data directories outside the repo; set a locale for the gates; fetch the base and any refs the gates read; name the branch to satisfy the project's pre-push naming hooks; use placeholders for config-only environment values.
- Secrets, `.env` values, live services and production data stay local.
- **The cloud VM never loads the seyag rules.** Every cloud spec pastes core rules § Safety verbatim under a `## Seyag safety rules` heading, together with the global ask-first list it extends (`~/.claude/CLAUDE.md` § Safety Rules), which the VM cannot read; re-copied at each launch so it can't drift from the rule files.
- **The VM orchestrator is its session's main loop**: the spec tells it to hand every edit over the project's inline-edit size to its own worker, as a local driver would.
- **The cloud unit's classifier blocks history rewrites and `.claude/hooks/` edits** (observed in accept-edits; other modes untested). In a repo where a person or session controls the merge moment, a cloud review round therefore lands as a `--fixup` commit the cloud unit pushes; fixups stack across rounds and stay on the branch until the last one, because after a force-push the cloud checkout is behind rewritten history and the resync it needs is the class the classifier blocks. After the last round the driver runs `git fetch && git switch <branch> && GIT_SEQUENCE_EDITOR=true git rebase --autosquash origin/<base>` (tested on git 2.50: non-interactive, folds the fixups; `--autosquash` without `-i` needs git ≥ 2.44) and `git push --force-with-lease`, ask-first per core rules § Safety unless the project pre-authorizes it for agent branches. **In an automerge repo (review-response rule 3), the cloud unit pushes plain, properly-messaged commits instead** — no round is knowably final there, so stacked fixups merge unfolded on the first PASS, and plain commits need no force-push at all, which the classifier blocks anyway; the rounds' commits read as ordinary history. A cloud unit starts in accept-edits unless a launch flag or the repo's `defaultMode` says otherwise (observed on launches without the flag; the flag path is untested).
- The result is read with `get_run_log` (the RemoteTrigger MCP tool), which truncates each entry near 400 characters: the spec tells the unit to write its report to a file and print it in chunks of at most 350 characters.
- Cloud review rounds resume the same session with `SendMessage`. A session running in another permission mode can hold the message without starting a turn: if the run log shows no new turn, launch a fresh cloud unit on the pushed branch with the round's findings.
- Relay the session link to the owner in chat only, never in a commit, PR or doc.
- Closing a cloud unit: `/exit` is unavailable there; archive it from the app. The phone UI can keep showing it as connected afterward (owner-observed 2026-09-25, not reproduced by us).

## Adopting it in a project

1. Fill the PROJECT slots once, in the project's own rules or a project skill: the whole-package gate commands (copied from its manifest or CI), its ceilings, its standing landmines, and the local-only list (secrets, DB, live services); if the project uses cloud units, also its cloud step-0 file (with the local machine name the placement check compares against) and its two-number cloud-unit cap.
2. Record the step-0 self-heal as the one sanctioned `git reset --hard` in the project's rules.
3. Name the gitignored folder where specs and the cloud-session ledger (`cloud-sessions.md`) live, and ignore `.claude/worktrees/` (`.gitignore` or `.git/info/exclude`) so the transfer's clean-tree check passes.
4. Set `"worktree": {"baseRef": "head"}` in the project's tracked `.claude/settings.json` and park the main checkout on the unit's branch before each Agent call; the step-0 self-heal stays the backstop (when the project's main checkout is live (`live-checkout-guard` active), never park it; hand-make the unit worktree from the default branch's remote ref (`origin/<default>`) after `git fetch` and dispatch without the isolation flag). Claude Code reads that settings file from the MAIN checkout at its HEAD, not from the driver's branch: the setting must be committed at the main checkout's HEAD, or the driver must work from the main checkout. Otherwise the agent tree is cut from the main checkout's HEAD and only the step-0 self-heal saves the dispatch.
5. Optional: the inline-edit size gate is the seyag hook `dispatch-posture-gate` (OFF by default). Opt in by setting `SYG_DISPATCH_SRC_RE` in the project's `.claude/settings.json` `env` to an extended regex over the project-relative path of the files it should guard (e.g. `^(src|lib)/.*\.(ts|js)$`); it then hard-blocks an inline edit over 5 lines in one call; at five or fewer, touched lines accrue per file since the last commit and a burst past five hard-blocks, with a once-per-commit reminder on the first in-bounds edit — exempting subagents and `.claude/worktrees/`. The premise-ledger gate is `dispatch-spec-ledger-gate` (component `dispatch-spec`, on in the `full` profile): it scopes to `.claude/dispatch/` spec paths by default, `SYG_DISPATCH_SPEC_RE` re-scopes it, `SYG_DISPATCH_SPEC_INLINE=1` opts in `isolation: "worktree"` inline prompts (a spec carried inline in a prompt without `isolation: "worktree"`, e.g. a first-party worker CLI dispatch, is never checked — false-negative by design), and `SYG_DISABLE=dispatch-spec` opts a project out.
