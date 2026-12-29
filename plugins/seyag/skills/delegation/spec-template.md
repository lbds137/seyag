# Delegation reference: spec template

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
died-before-assertion (`--expect TEXT` checks that a FAIL line (`FAIL` plus a colon or a space, column 0) names the stated reason; `--both` checks red at base and green here in one run). After the fix is green, the `mutation-canary` plugin bin re-breaks it on purpose (a literal old/new swap or a patch, restored byte-identical) and reports caught / survived (a vacuous canary) / inconclusive.>

## Premise ledger
> A premise about a value's form or state at a pipeline stage cites the producer line that establishes it AT that stage, never a similar-looking site elsewhere — the form at the stage is exactly what the spec's next step consumes.
- <each runtime premise the spec asserts> — <the read or probe that established it>
- <each absence claim: "no X", "nothing calls Y"> — `<the sweep: every pattern run>`; positive control: `<a known-present instance it matched>`
- Already built? `<grep for the fix's own name>` → <result>
- Already covered? `<grep/search for an existing task, PR or branch>` → <result>
- Existing home? `<search by what the code does, in three wordings, and read the repo's homes file if it has one>` → <result>
- Open tasks on these files? `<tracker search for the files in scope>` → <result>

## Files in scope
<one bullet per path: - `path/to/file` (path:line cites and notes in the parentheses, each marked "verify before editing, cites drift"). scope-drift reads the leading path list of each bullet; a path mentioned in its prose is not in scope.>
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
Watch for `\uXXXX` escapes in written content: they can decode in transport, so build non-ASCII escapes via character codes (e.g. `String.fromCodePoint(0x…)` or `\u{…}`) and verify the written code points (see `harness-facts.md`).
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
- <PROJECT: the lint checks for the kinds of change this unit makes, from the project's
  table (kind of change -> single-file check). A repo-wide lint reads files no feature test
  covers, so without this line the first full run is what finds it. The worker runs each
  one; the full suite stays the driver's. When the unit adds files, run `git add -N <new paths>`
  first: probes and lints that list tracked files do not see an untracked one>
- <Gates that run over a few minutes: marked "driver runs after the report".
  The harness can background a long foreground call (seen at 180 s), which
  ends a worker's turn mid-gate>
- Claim canaries: <for every behavior the PR will claim, the mutation that
  falsifies it, cut strictly inside the fixture, never on the boundary tested.
  When a canary mutation can hang or spin, wrap the runner with the recipe in
  `### Hang canaries` below>
- Manual red-first proofs (without `probe-red-check`): export the tree to a scratch folder (`git archive HEAD | tar -x -C <scratch>`), overwrite each file the fix changed with its pre-fix version (`git show <base>:<path> > <scratch>/<path>` — or copy an uncommitted new test into the `HEAD` archive), and run the probe there; never `git stash` the working tree.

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
<PROJECT: install + build a bare worktree needs>, then the base check in SKILL.md § Worktree contract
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
