#!/bin/bash
# Fixture check for local-suite-guard.sh: exit-code table over the command
# shapes that matter, in an adopted fixture repo and an unadopted one, plus
# fail-open cases, the block message, and the env knobs.
# Usage: hooks/local-suite-guard.probe.sh   (from anywhere)

set -uo pipefail
# Judge every case under the venue's own stripped environment (the hook reads these six; the exemption cases set CLAUDE_CODE_REMOTE explicitly).
unset CLAUDE_CODE_REMOTE SYG_LOCAL_SUITE_RUNNERS SYG_LOCAL_SUITE_JOB_WRAPPERS SYG_LOCAL_SUITE_SELECTION_FLAGS SYG_ALLOW_LOCAL_FULL_SUITE SYG_LONG_JOB_CMD
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1
HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/local-suite-guard.sh"
fail=0
[ -f "$HOOK" ] || { echo "FAIL hook missing: $HOOK"; exit 1; }

fx=$(mktemp -d)
trap 'rm -rf "$fx"' EXIT
rep="$fx/repo"; mkdir -p "$rep/.claude/cloud" "$rep/sub/deep" "$rep/scripts"
: > "$rep/.claude/cloud/suite.md"   # the adoption marker
: > "$rep/scripts/suite"            # a custom runner for the knob cases
: > "$rep/scripts/absolute"         # ditto, named by an absolute knob entry
# A nested repo of its own (.git DIRECTORY): an independent boundary, unadopted.
nested="$rep/nested"; mkdir -p "$nested/.git"
# A linked worktree of the adopted repo (.git FILE pointing into .git/worktrees/): still adopted.
wt="$rep/wtree"; mkdir -p "$wt"; printf 'gitdir: %s/.git/worktrees/wtree\n' "$rep" > "$wt/.git"
# A submodule (.git FILE pointing into .git/modules/): its own boundary, unadopted.
sm="$rep/submodule"; mkdir -p "$sm"; printf 'gitdir: %s/.git/modules/sm\n' "$rep" > "$sm/.git"
plain="$fx/plain"; mkdir -p "$plain"

run() { # $1 want-rc, $2 command, $3 cwd (default the adopted repo), $4 env
  local rc want=$1 shown=$2 dir=${3:-$rep} envs=${4:-} msg
  # cwd rides in the JSON: the guard resolves the runner's root from it.
  msg=$(jq -nc --arg c "$2" --arg d "$dir" '{tool_input: {command: $c}, cwd: $d}' \
    | env ${envs:+"$envs"} bash "$HOOK" 2>&1 >/dev/null)
  rc=$?
  [ ${#shown} -gt 120 ] && shown="${shown:0:40}...[${#2} bytes]...${shown: -30}"
  if [ "$rc" = "$want" ]; then echo "ok   [$rc]: $shown"; else
    echo "FAIL [$rc want $want]: $shown${msg:+ — msg: ${msg%%$'\n'*}}"; fail=1
  fi
}

# Blocked: the full suite in the adopted repo.
run 2 'tests/run'
run 2 'tests/run -j4'
run 2 'tests/run -j 4'
run 2 'tests/run --jobs 4'
run 2 'tests/run --quiet'
run 2 'tests/run --durations-out /tmp/d'
run 2 'FOO=1 tests/run'
run 2 'env FOO=1 tests/run'
run 2 'timeout 60 tests/run'
run 2 'nice -n 5 tests/run'
run 2 'bash tests/run'
run 2 'bash -eu tests/run'
run 2 'bash -o vi tests/run'
run 2 '/bin/bash tests/run'
run 2 'zsh tests/run'
run 2 'sh ./tests/run'
run 2 './tests/run'
run 2 "$rep/tests/run"
run 2 'cd sub && tests/run'
run 2 'cd sub/deep && bash ../../tests/run'
run 2 'tests/run >/tmp/out 2>&1'
run 2 'tests/run 2>/dev/null'
run 2 'tests/run-probes.sh'
run 2 $'repjob run j -- tests/run\necho done' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
run 2 'repjob run j -- tests/run' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
run 2 'repjob run j -- bash -c "cd /srv && tests/run"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
run 0 'repjob run j -- bash -c "tests/run probe-a"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # a bash -c string the lexer cannot open: its named canary stays allowed
run 2 'repjob run j -- bash -c "tests/run --shard 1/1"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # ditto, a full run through the string blocks
run 2 'repjob run j -- bash -c "tests/run-probes.sh -j 4 > suite.log 2>&1"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # a string full run behind redirections still blocks
run 2 'repjob run j -- bash -c "tests/run-probes.sh -j 4; echo rc=$?"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # ditto: a glued trailing `;` cuts the segment
run 2 'repjob run j -- bash -c "tests/run-probes.sh | tee log"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # ditto, piped
run 2 'repjob run j -- bash -c "tests/run probe-a && tests/run"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # a canary segment plus a full segment: the full one blocks
run 0 'repjob run j -- bash -c "tests/run probe-a && notify"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # every segment canary or runner-free: stays local
run 2 'repjob run j -- bash -c "tests/run -j 4 && echo done"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # a full run followed by a bare && cuts cleanly: blocks
run 2 'repjob run j -- bash -c "tests/run || true"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # ditto with ||
run 2 'repjob run j -- bash -c "tests/run |& tee log"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # ditto with |&
run 0 'repjob run j -- bash -c "tests/run probe-a || true"' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # a canary segment followed by || true stays local
run 2 "repjob run j -- env -C $rep tests/run" "$plain" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # the payload's own chdir prefix moves where its runner resolves
run 0 'repjob run j -- env -C /definitely/not/here tests/run' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # ...out of the adoption: allowed
run 2 'long-job run j -- tests/run -j4'
run 2 'myjob run j -- tests/run' "$rep" 'SYG_LONG_JOB_CMD=myjob --something'
                                          # SYG_LONG_JOB_CMD's first word is a wrapper alias
run 2 'jobrun run j -- tests/run' "$rep" 'SYG_LONG_JOB_CMD=/usr/local/bin/jobrun run'
                                          # ditto, an absolute alias: basename judged
run 0 'otherjob run j -- tests/run' "$rep" 'SYG_LONG_JOB_CMD=myjob --something'
                                          # a name the alias does not cover stays unjudged
run 2 'repjob run j -- '"$rep"'/tests/run' "$plain" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # a payload's marker lookup from a cwd outside the adopted repo
run 2 'echo x | xargs tests/run'          # stdin names are not lexed: full run
run 2 "bash -c 'tests/run'"
run 2 'echo $(tests/run)'                 # a substitution leftover
run 2 'echo `tests/run`'                  # a backtick leftover
run 2 'source tests/run'
run 2 '. ./tests/run'
run 2 'sudo tests/run'
run 2 "env -C $rep tests/run" "$plain"   # the chdir names the adopted repo: judged there, not here
run 0 'env -C /definitely/not/here tests/run'
                                          # the chdir names an unadopted dir: allowed
run 2 "sudo -D $rep tests/run" "$plain"   # sudo -D ditto
run 2 'tests/run --jobs=4'
run 2 'pushd sub && tests/run' "$rep/sub"
# The adoption walk stops at a .git DIRECTORY (an independent nested repo is
# its own boundary), continues past a .git FILE pointing into .git/worktrees/
# (a linked worktree of an adopted repo stays adopted), and stops at one
# pointing into .git/modules/ (a submodule is its own boundary).
run 0 'tests/run' "$nested"
run 2 'tests/run' "$wt"
run 0 'tests/run' "$sm"
# A --shard naming one shard of one (N == 1) is the whole suite; leading
# zeros drop on the runner side, so 1/01 is 1/1 and blocks too.
run 2 'tests/run --shard 1/1'
run 2 'tests/run --shard=1/1'
run 2 'tests/run --shard 1/01'
# Any N > 1 is a real subset slice — 4/4 is the last quarter, not the suite.
run 0 'tests/run --shard 4/4'
run 0 'tests/run --shard 2/2'
run 0 'tests/run --shard 1/8'
run 0 'tests/run --shard 2/8'
run 0 'tests/run --shard=2/8'
# Allowed: the local single-probe canary (names, globs, subset selections).
run 0 'tests/run probe-a'
run 0 'tests/run probe-a.probe.sh'
run 0 "tests/run 'probe-*'"
run 0 'tests/run -j4 probe-a'
run 0 'PROBE_ENV=list tests/run probe-a'
run 0 'cd sub && tests/run probe-a'
run 0 'bash tests/run probe-a'
run 0 'tests/run --class fast'
run 0 'tests/run --for-diff'
run 0 'tests/run --shard 2/4'
run 0 'tests/run --dry-run'
run 0 'tests/run --help'
run 0 'tests/run --shard=2/4'
run 0 'tests/run --json probe-a'          # an unknown flag no longer swallows the probe name
run 0 'tests/run-probes.sh hooks/x.probe.sh'
                                          # positional names are for knob-named runners of other repos; seyag's own runner rejects them
run 0 'python3 pytests/runner.py'         # a runner-like word that is not a runner
run 0 'tests/run_helpers'                 # ditto: no path boundary
run 0 'repjob run j -- tests/run probe-a' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # a named probe through a wrapper
run 0 'long-job run j -- bash tests/run-probes.sh hooks/x.probe.sh'
                                          # ditto, behind a file-form shell
run 0 'repjob run j -- /tmp/other/repo/tests/run' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
                                          # the payload's runner lives in a non-adopted repo
# Allowed: elsewhere, informational, or not a suite run at all.
run 2 'command tests/run'                 # command runs its argument unless -v/-V
run 2 'command -p tests/run'
                                          # command's -p path option is skipped: the runner is judged
run 0 'command -p -v tests/run'
                                          # ...and -p -v still reports
run 2 'builtin tests/run'                 # ditto through builtin
run 0 'command -V tests/run'              # informational reporting form
run 0 'tests/run' "$plain"
run 0 'tests/run -j4' "$plain"
run 0 'cd /tmp && tests/run'   # the cd leaves the adopted repo
run 0 '/tmp/other/repo/tests/run'   # the runner's root is not adopted
run 0 'suite-check --label x'
run 0 'suite-check record run-x'
run 0 'echo tests/run is the runner'
run 0 "grep -rn 'tests/run' docs/"
run 0 'cat .claude/cloud/suite.md | head'
run 0 'command -v tests/run'
run 0 'which tests/run'
run 0 'repjob run j -- tests/run'   # not a wrapper until the env names it
run 0 'long-job wait j'
# Knob: SYG_LOCAL_SUITE_RUNNERS extends the defaults (both runners judged).
run 2 'scripts/suite' "$rep" 'SYG_LOCAL_SUITE_RUNNERS=scripts/suite'
run 2 'tests/run' "$rep" 'SYG_LOCAL_SUITE_RUNNERS=scripts/suite'
run 0 'scripts/suite fast' "$rep" 'SYG_LOCAL_SUITE_RUNNERS=scripts/suite'
run 2 "$rep/scripts/absolute" "$rep" "SYG_LOCAL_SUITE_RUNNERS=$rep/scripts/absolute"
                                          # an absolute knob entry judges too
run 0 "$rep/scripts/absolute fast" "$rep" "SYG_LOCAL_SUITE_RUNNERS=$rep/scripts/absolute"
run 2 'scripts/suite' "$rep" 'SYG_LOCAL_SUITE_RUNNERS=scripts/suite, scripts/absolute'
                                          # whitespace after the comma: the python side splits it too
run 2 'scripts/absolute' "$rep" 'SYG_LOCAL_SUITE_RUNNERS=scripts/suite, scripts/absolute'
                                          # the second entry, whose leading space used to hide it
# Prefilter with the knob set: the knob cases above show each token judged, and
# a command mentioning none of the tokens (default or knob) exits 0.
run 0 'ls tests/fixtures' "$rep" 'SYG_LOCAL_SUITE_RUNNERS=scripts/suite'
# Knob separators for SYG_LOCAL_SUITE_JOB_WRAPPERS: space, colon, comma.
run 2 'wcolon run j -- tests/run' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=wcomma wcolon'
run 2 'wcomma run j -- tests/run' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=wcolon:wcomma'
run 2 'wspace run j -- tests/run' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=wcolon,wcomma,wspace'
run 0 'wcolon run j -- tests/run probe-a' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=wcomma:wcolon'
                                          # a named probe through a comma-listed wrapper
# Knob: SYG_LOCAL_SUITE_SELECTION_FLAGS extends the selector set (a repo pins
# its own runner's subset vocabulary).
run 2 'tests/run --host-only'             # default, knob unset: an unknown flag leaves the run full
run 0 'tests/run --host-only' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only'
                                          # the knob names the flag: a subset run
run 0 'tests/run --host-only probe-a' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only'
                                          # a knob selector next to a probe name
run 0 'tests/run --host-only=probe-a' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only'
                                          # a =value command form matches by flag name
run 0 'tests/run --host-only' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only=x'
                                          # a =value knob entry matches by flag name too
run 0 'tests/run --host-only' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--quick --host-only,x'
                                          # comma- and whitespace-delimited entries both select (dropping either delimiter reddens this)
run 0 'tests/run --only' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only,x --only'
                                          # a built-in selector still works with the knob set
run 0 'tests/run --only' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only'
                                          # a built-in selector still applies with a NONEMPTY knob (a knob that replaces the built-ins reddens this)
run 0 'tests/run --quick' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only --quick'
                                          # a space-separated second entry selects too (a comma-only split would miss it)
run 2 'tests/run --host-only' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS='
                                          # set-but-empty is the default (no disable path)
run 0 'tests/run --only' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS='
                                          # a built-in selector survives the knob set-but-empty
run 0 'long-job run j -- tests/run --host-only' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only'
                                          # the knob applies in a job-runner payload too
run 2 'long-job run j -- tests/run --host-only'
                                          # ...and without the knob the payload blocks
run 2 'tests/run --shard 1/1' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only'
                                          # the one-shard-of-one exception is orthogonal to the knob
run 2 'tests/run' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only'
                                          # the knob alone does not make a bare run a subset
run 0 'tests/run' "$plain" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--host-only'
                                          # adoption gates first: the same bare run stays allowed unadopted
# Cloud-session exemption (CLAUDE_CODE_REMOTE=true, Claude Code's cloud-session
# environment variable): it precedes every judgment.
run 0 'tests/run' "$rep" 'CLAUDE_CODE_REMOTE=true'
run 0 'long-job run j -- tests/run' "$rep" 'CLAUDE_CODE_REMOTE=true'
# A heredoc body fed to a shell (the cloud suite launch's own shape) is
# judged — blocked locally, and exempt on a cloud session (positive and
# negative control for the exemption).
run 2 $'bash <<\'EOF\'\ntests/run\nEOF'
run 0 $'bash <<\'EOF\'\ntests/run\nEOF' "$rep" 'CLAUDE_CODE_REMOTE=true'
# Bypass.
run 0 'SYG_ALLOW_LOCAL_FULL_SUITE=1 tests/run'
run 0 'SYG_ALLOW_LOCAL_FULL_SUITE=1 repjob run j -- tests/run' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
run 0 'repjob run j --env SYG_ALLOW_LOCAL_FULL_SUITE -- tests/run' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob'
# Component toggle: the guard owns the `local-suite` component in
# components.tsv, so SYG_DISABLE=local-suite skips it — judged through run.sh
# (the direct calls above bypass the component gate by design).
RUN_SH="$(dirname "$HOOK")/run.sh"
dis=$(jq -nc --arg c 'tests/run' --arg d "$rep" '{tool_input: {command: $c}, cwd: $d}' \
  | env -u SYG_PROFILE -u SYG_ENABLE SYG_DISABLE=local-suite bash "$RUN_SH" local-suite-guard 2>&1 >/dev/null); rc=$?
[ "$rc" = 0 ] && echo "ok   [0]: SYG_DISABLE=local-suite via run.sh" \
  || { echo "FAIL [$rc want 0]: SYG_DISABLE=local-suite via run.sh${dis:+ — msg: ${dis%%$'\n'*}}"; fail=1; }
dis=$(jq -nc --arg c 'tests/run' --arg d "$rep" '{tool_input: {command: $c}, cwd: $d}' \
  | env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE bash "$RUN_SH" local-suite-guard 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && echo "ok   [2]: enabled guard via run.sh blocks" \
  || { echo "FAIL [$rc want 2]: run.sh without SYG_DISABLE should block${dis:+ — msg: ${dis%%$'\n'*}}"; fail=1; }
# Fail-open: an empty command, garbage JSON, a relative cwd, an absolute but missing cwd.
run 0 ''
printf 'x{{ not json' | bash "$HOOK" >/dev/null 2>&1; [ "$?" = 0 ] \
  && echo "ok   [0]: garbage JSON" || { echo "FAIL [rc]: garbage JSON"; fail=1; }
run 0 'tests/run' 'rel/path'
run 0 'tests/run' "$fx/nowhere"
# The block message names the guard and the cloud path (first blocked case).
msg=$(jq -nc --arg c 'tests/run' --arg d "$rep" '{tool_input: {command: $c}, cwd: $d}' \
  | bash "$HOOK" 2>&1 >/dev/null)
case "$msg" in
  LOCAL\ SUITE\ GUARD*cloud\ entry\ point*) echo "ok   [msg]: guard name + generic cloud-entry-point pointer" ;;
  *) echo "FAIL [msg]: unexpected block message: ${msg%%$'\n'*}"; fail=1 ;;
esac
case "$msg" in
  *"tests/run <probe-name>"*)
    echo "FAIL [msg]: stale single-probe hint (this repo's runner takes no positional names)"; fail=1 ;;
  *"probe file directly"*) echo "ok   [msg]: generic single-probe hint" ;;
  *) echo "FAIL [msg]: no single-probe hint"; fail=1 ;;
esac
case "$msg" in
  *--class*) echo "FAIL [msg]: stale --class mention (this repo's runner selects with --shard)"; fail=1 ;;
  *"--shard-style"*) echo "FAIL [msg]: stale --shard-style canary hint (shards are suite slices, not canaries)"; fail=1 ;;
  *"suite slice"*) echo "ok   [msg]: shard-is-a-slice note, no --class" ;;
  *) echo "FAIL [msg]: no shard-is-a-slice note"; fail=1 ;;
esac
exit $fail
