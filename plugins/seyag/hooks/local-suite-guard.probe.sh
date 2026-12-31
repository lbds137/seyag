#!/bin/bash
# Fixture check for local-suite-guard.sh: exit-code table over the command
# shapes that matter, in an adopted fixture repo and an unadopted one, plus
# fail-open cases, the block message, and the env knobs.
# Usage: hooks/local-suite-guard.probe.sh   (from anywhere)

set -uo pipefail
# Judge every case under the venue's own stripped environment (the hook reads these nine; the exemption cases set CLAUDE_CODE_REMOTE explicitly).
unset CLAUDE_CODE_REMOTE SYG_LOCAL_SUITE_RUNNERS SYG_LOCAL_SUITE_JOB_WRAPPERS SYG_LOCAL_SUITE_SELECTION_FLAGS SYG_ALLOW_LOCAL_FULL_SUITE SYG_LONG_JOB_CMD SYG_LOCAL_SUITE_MODE SYG_LOCAL_SUITE_MODE_CMD SYG_LOCAL_SUITE_MODE_CMD_TIMEOUT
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

run_env() { # $1 want-rc, $2 command, $3 cwd, $4.. env assignments (VAR=VAL)
  local rc want=$1 cmd=$2 dir=${3:-$rep} shown=$2 msg
  shift 3
  msg=$(jq -nc --arg c "$cmd" --arg d "$dir" '{tool_input: {command: $c}, cwd: $d}' \
    | env "$@" bash "$HOOK" 2>&1 >/dev/null)
  rc=$?
  [ ${#shown} -gt 120 ] && shown="${shown:0:40}...[${#cmd} bytes]...${shown: -30}"
  if [ "$rc" = "$want" ]; then echo "ok   [$rc]: $shown ($*)"; else
    echo "FAIL [$rc want $want]: $shown ($*)${msg:+ — msg: ${msg%%$'\n'*}}"; fail=1
  fi
}

run_msg() { # $1 want-rc, $2 label, $3 cmd, $4 cwd, $5 must-contain (or -), $6 must-not-contain (or -), $7.. env
  local rc want=$1 label=$2 cmd=$3 dir=${4:-$rep} must=$5 mustnot=$6 msg ok=1
  shift 6
  msg=$(jq -nc --arg c "$cmd" --arg d "$dir" '{tool_input: {command: $c}, cwd: $d}' \
    | env "$@" bash "$HOOK" 2>&1 >/dev/null)
  rc=$?
  [ "$rc" = "$want" ] || ok=0
  if [ "$must" != "-" ]; then
    case "$msg" in *"$must"*) ;; *) ok=0 ;; esac
  fi
  if [ "$mustnot" != "-" ]; then
    case "$msg" in *"$mustnot"*) ok=0 ;; esac
  fi
  if [ "$ok" = 1 ]; then echo "ok   [$rc]: $label"; else
    echo "FAIL [$rc want $want]: $label — msg: $msg"; fail=1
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
run 2 'bash -euo pipefail tests/run'       # a clustered -o takes a value too
run 2 'bash -O extglob tests/run'
run 2 'bash -posix tests/run'              # a one-dash long option is no cluster
run 2 'bash -rcfile x tests/run'
run 0 'bash -eo noexec tests/run'
run 2 'long-job run j -- bash -euo pipefail tests/run'
run 2 'bash -o vi tests/run'
run 2 '/bin/bash tests/run'
run 2 'zsh tests/run'
run 2 'sh ./tests/run'
run 2 './tests/run'
run 2 "$rep/tests/run"
run 2 'cd sub && tests/run'
run 2 'cd sub/deep && bash ../../tests/run'
run 2 'OPTARG='"$plain"'; getopts a: o -a '"$rep"'; cd "$OPTARG" && tests/run'   # getopts rewrites OPTARG: the adopted repo is not hidden behind its old value
run 2 'D='"$plain"'; declare -n r=D; r='"$rep"'; cd "$D" && tests/run'   # declare -n rewrites D via r: the adopted repo is not hidden behind its old value
run 0 'cd '"$plain"' && tests/run'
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
# A selection or probe-name word carried through a variable is judged as its
# expanded value (the walker binds assignments and one-item for lists); a word
# it cannot expand is judged as the full suite — fail closed.
run 2 'for s in 1/1; do tests/run --shard $s; done'
run 2 's=1/1; tests/run --shard $s'
run 2 'for s in $(cat shards); do tests/run --shard $s; done'   # unresolvable item: deny
run 2 'tests/run --shard $SYG_T603_UNSET'                       # unset variable: deny
run 0 'for s in 2/8; do tests/run --shard $s; done'             # a bound subset stays allowed
run 0 'for p in some-probe; do tests/run $p; done'              # a bound probe name stays a canary
run 2 'for s in 1/1; do tests/run --shard=$s; done'             # the =value form judges the bound value too
run 0 's=2/8; tests/run --shard=$s'
run 2 'for s in 1/1; do long-job run j -- tests/run --shard $s; done'
                                          # the payload call site expands from the walk state
run 2 'long-job run j -- for s in 1/1; do tests/run --shard $s; done'
                                          # a loop inside the payload: its name is in no walk state, deny
run 2 'for s in 1/1; do long-job run j -- bash -c "tests/run --shard $s"; done'
                                          # the segment call site (a runner inside a payload word) expands too
run 0 'for s in 2/8; do long-job run j -- bash -c "tests/run --shard $s"; done'
run_env 0 'tests/run $P' "$rep" 'P=probe-a'
                                          # a name resolved from the environment stays a canary
run_env 2 'tests/run --shard $S' "$rep" 'S=1/1'
                                          # its deny twin: an env-resolved 1/1 still reads as the full suite (regression pin)
run 2 "tests/run '\$x'"                   # a single-quoted $x probe name over-blocks: it reads as the full suite
run 2 "P=' '; tests/run \$P"              # bash drops a $ word that expands to IFS whitespace: the bare runner, deny
run 2 "S='1/1 2/8'; tests/run --shard \$S"  # a --shard value that word-splits is not one subset slice: deny
run 2 'tests/run -j $SYG_T603_UNSET probe-a'  # bash drops the unset $N, so probe-a becomes -j's value: deny
run 0 'J=4; tests/run -j $J probe-a'     # a bound -j value is consumed and the probe name stays a canary (regression pin)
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
# Allowed: a noexec shell reads the runner for syntax and runs nothing.
run 0 'bash -n tests/run'
run 0 'bash -n ./tests/run'
run 0 'sh -n tests/run'
run 0 'bash -xn tests/run'
run 0 'bash -nu tests/run'
run 0 'bash -o noexec tests/run'
run 0 'env FOO=1 bash -n tests/run'
run 0 'long-job run j -- bash -n tests/run'
run 0 'long-job run j -- bash -o noexec tests/run'
# ...and the shapes next to it still run the suite.
run 2 'bash --norc tests/run'
run 2 'bash -o errexit tests/run'
run 2 'bash -n tests/run && tests/run'
run 2 'bash -n x.sh; bash tests/run'
run 2 'long-job run j -- bash tests/run'
run 2 'long-job run j -- bash -eu tests/run'
run 2 'tests/run -n'
run 2 'bash tests/run -n'                 # the script's own -n, not the shell's
run 2 'bash --rcfile -n tests/run'        # -n is the value of --rcfile
run 2 'source -n tests/run'               # source has no noexec option
run 2 'bash -norc tests/run'              # one-dash long options, not clusters with n
run 2 'bash -login tests/run'
run 2 'long-job run j -- bash -noprofile tests/run'
run 2 'long-job run j -- bash -n +n tests/run'  # +n turns noexec off again
run 2 'bash -n +n tests/run'
run 2 'bash -n +o noexec tests/run'
run 2 'bash +e tests/run'                 # + words are option words too
run 2 'bash +o errexit tests/run'         # ...and +o takes a value
run 2 'bash +eo pipefail tests/run'
run 0 'bash +n -n tests/run'              # the last setting wins
run 0 'bash +o noexec -o noexec tests/run'
run 0 'bash -n +e tests/run'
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
run 0 'tests/run --host-only' "$rep" 'SYG_LOCAL_SUITE_SELECTION_FLAGS=--quick:--host-only'
                                          # colon-delimited entries select too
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
# Backup mode: SYG_LOCAL_SUITE_MODE, SYG_LOCAL_SUITE_MODE_CMD, SYG_LOCAL_SUITE_MODE_CMD_TIMEOUT.
run_env 0 'tests/run' "$rep" 'SYG_LOCAL_SUITE_MODE=local'
run_env 0 'long-job run j -- tests/run' "$rep" 'SYG_LOCAL_SUITE_MODE=local'
run_env 0 'repjob run j -- tests/run' "$rep" 'SYG_LOCAL_SUITE_JOB_WRAPPERS=repjob' 'SYG_LOCAL_SUITE_MODE=local'

# MODE=cloud enforces guard and NEVER runs SYG_LOCAL_SUITE_MODE_CMD.
cloud_marker="$fx/cloud-mode-marker"
run_msg 2 'MODE=cloud ignores MODE_CMD' 'tests/run' "$rep" 'LOCAL SUITE GUARD' 'Note:' \
  'SYG_LOCAL_SUITE_MODE=cloud' "SYG_LOCAL_SUITE_MODE_CMD=touch '$cloud_marker'; echo local"
if [ ! -e "$cloud_marker" ]; then echo "ok   [no-fork]: MODE=cloud did not run MODE_CMD"; else
  echo "FAIL [no-fork]: MODE=cloud executed MODE_CMD"; fail=1
fi

# MODE=auto, unset, and empty delegate to SYG_LOCAL_SUITE_MODE_CMD.
run_msg 0 'MODE=auto + CMD=local allows direct suite' 'tests/run' "$rep" '-' 'LOCAL SUITE GUARD' \
  'SYG_LOCAL_SUITE_MODE=auto' 'SYG_LOCAL_SUITE_MODE_CMD=echo local'
run_msg 0 'MODE=auto + CMD=local allows wrapper suite' 'long-job run j -- tests/run' "$rep" '-' 'LOCAL SUITE GUARD' \
  'SYG_LOCAL_SUITE_MODE=auto' 'SYG_LOCAL_SUITE_MODE_CMD=echo local'
run_msg 0 'MODE unset + CMD=local allows direct suite' 'tests/run' "$rep" '-' 'LOCAL SUITE GUARD' \
  'SYG_LOCAL_SUITE_MODE_CMD=echo local'
run_msg 0 'MODE empty + CMD=local allows wrapper suite' 'long-job run j -- tests/run' "$rep" '-' 'LOCAL SUITE GUARD' \
  'SYG_LOCAL_SUITE_MODE=' 'SYG_LOCAL_SUITE_MODE_CMD=echo local'
run_msg 0 'MODE=auto + CMD whitespace/CR local allows direct suite' 'tests/run' "$rep" '-' 'LOCAL SUITE GUARD' \
  'SYG_LOCAL_SUITE_MODE=auto' 'SYG_LOCAL_SUITE_MODE_CMD=printf "  local \r\n"'
run_msg 0 'MODE unset + CMD whitespace/CR local allows wrapper suite' 'long-job run j -- tests/run' "$rep" '-' 'LOCAL SUITE GUARD' \
  'SYG_LOCAL_SUITE_MODE_CMD=printf "  local \r\n"'

# CMD returning cloud blocks quietly (no diagnostic Note:).
run_msg 2 'CMD=cloud blocks without Note' 'tests/run' "$rep" 'LOCAL SUITE GUARD' 'Note:' \
  'SYG_LOCAL_SUITE_MODE=auto' 'SYG_LOCAL_SUITE_MODE_CMD=echo cloud'

# held: no route may run a full suite now, so both settings refuse with a message of their own.
run_msg 2 'CMD=held says suites are on hold' 'tests/run' "$rep" 'Full suites are on hold on every route' 'Note:' \
  'SYG_LOCAL_SUITE_MODE=auto' 'SYG_LOCAL_SUITE_MODE_CMD=echo held'
held_marker="$fx/held-mode-marker"
run_msg 2 'MODE=held says suites are on hold' 'tests/run' "$rep" 'Full suites are on hold on every route' '-' \
  'SYG_LOCAL_SUITE_MODE=held' "SYG_LOCAL_SUITE_MODE_CMD=touch '$held_marker'; echo local"
if [ ! -e "$held_marker" ]; then echo "ok   [no-fork]: MODE=held did not run MODE_CMD"; else
  echo "FAIL [no-fork]: MODE=held executed MODE_CMD"; fail=1
fi
# The held message names no other route and no bypass, from either setting.
for held_src in MODE CMD; do
  if [ "$held_src" = MODE ]; then held_env=('SYG_LOCAL_SUITE_MODE=held')
  else held_env=('SYG_LOCAL_SUITE_MODE=auto' 'SYG_LOCAL_SUITE_MODE_CMD=echo held'); fi
  for held_txt in cloud SYG_ALLOW_LOCAL_FULL_SUITE 'backup local mode'; do
    run_msg 2 "held ($held_src) message does not say $held_txt" 'tests/run' "$rep" 'on hold' "$held_txt" "${held_env[@]}"
  done
done
# held refuses only full suites: a named canary and a partial shard stay allowed.
run_env 0 'tests/run probe-a' "$rep" 'SYG_LOCAL_SUITE_MODE=held'
run_env 0 'tests/run --shard 1/4' "$rep" 'SYG_LOCAL_SUITE_MODE=held'

# Unrecognized CMD output fails closed with diagnostic note (no substring matching).
unrec_cmd_note="Note: SYG_LOCAL_SUITE_MODE_CMD returned an unrecognized mode (expected 'local', 'cloud' or 'held'); enforcing cloud mode."
run_msg 2 'CMD="not local" blocks with note' 'tests/run' "$rep" "$unrec_cmd_note" '-' \
  'SYG_LOCAL_SUITE_MODE_CMD=echo not local'
run_msg 2 'CMD="held on" is not held' 'tests/run' "$rep" "$unrec_cmd_note" '-' \
  'SYG_LOCAL_SUITE_MODE_CMD=echo held on'
run_msg 2 'CMD multiline "local\\nextra" blocks with note' 'tests/run' "$rep" "$unrec_cmd_note" '-' \
  'SYG_LOCAL_SUITE_MODE_CMD=printf "local\nextra\n"'
run_msg 2 'CMD empty stdout blocks with note' 'tests/run' "$rep" "$unrec_cmd_note" '-' \
  'SYG_LOCAL_SUITE_MODE_CMD=:'
run_msg 2 'CMD whitespace-only stdout blocks with note' 'tests/run' "$rep" "$unrec_cmd_note" '-' \
  'SYG_LOCAL_SUITE_MODE_CMD=printf "  \r\n  "'

# CMD non-zero exit fails closed with exit-code note.
run_msg 2 'CMD exit 1 blocks with failed note' 'tests/run' "$rep" \
  'Note: SYG_LOCAL_SUITE_MODE_CMD failed (exit 1); enforcing cloud mode.' '-' \
  'SYG_LOCAL_SUITE_MODE_CMD=exit 1'

# CMD timeout fails closed with timeout note and completes promptly.
run_msg 2 'CMD timeout=1 blocks with timeout note' 'tests/run' "$rep" \
  'Note: SYG_LOCAL_SUITE_MODE_CMD timed out after 1s; enforcing cloud mode.' '-' \
  'SYG_LOCAL_SUITE_MODE_CMD=sleep 5' 'SYG_LOCAL_SUITE_MODE_CMD_TIMEOUT=1'

# Unrecognized SYG_LOCAL_SUITE_MODE fails closed with sanitized note and skips MODE_CMD.
bogus_marker="$fx/bogus-mode-marker"
run_msg 2 'MODE=bogus blocks with note' 'tests/run' "$rep" \
  "Note: SYG_LOCAL_SUITE_MODE 'bogus' is unrecognized (expected cloud, local, held, or auto); enforcing cloud mode." '-' \
  'SYG_LOCAL_SUITE_MODE=bogus' "SYG_LOCAL_SUITE_MODE_CMD=touch '$bogus_marker'; echo local"
if [ ! -e "$bogus_marker" ]; then echo "ok   [no-fork]: MODE=bogus did not run MODE_CMD"; else
  echo "FAIL [no-fork]: MODE=bogus executed MODE_CMD"; fail=1
fi
long_mode="aaaaabbbbbcccccdddddeeeeefffffggggghhhhhXXXXX"
ctrl_mode=$'bad\x1bmode\nline'
run_msg 2 'MODE >40 chars truncated in note' 'tests/run' "$rep" \
  "Note: SYG_LOCAL_SUITE_MODE 'aaaaabbbbbcccccdddddeeeeefffffggggghhhhh' is unrecognized" 'XXXXX' \
  "SYG_LOCAL_SUITE_MODE=$long_mode"
run_msg 2 'MODE control chars stripped in note' 'tests/run' "$rep" \
  "Note: SYG_LOCAL_SUITE_MODE 'badmodeline' is unrecognized" '-' \
  "SYG_LOCAL_SUITE_MODE=$ctrl_mode"

# Hot-path zero-fork check: MODE_CMD must NOT run for non-suite, canary, or unadopted repo.
hp_marker="$fx/hotpath-marker"
run_env 0 'git status' "$rep" "SYG_LOCAL_SUITE_MODE_CMD=touch '$hp_marker'; echo local"
run_env 0 'tests/run probe-a' "$rep" "SYG_LOCAL_SUITE_MODE_CMD=touch '$hp_marker'; echo local"
run_env 0 'tests/run' "$plain" "SYG_LOCAL_SUITE_MODE_CMD=touch '$hp_marker'; echo local"
if [ ! -e "$hp_marker" ]; then echo "ok   [no-fork]: MODE_CMD not run on non-suite, canary, or unadopted repo"; else
  echo "FAIL [no-fork]: MODE_CMD forked on hot path"; fail=1
fi

# $CWD passed as $1 and effective cwd to SYG_LOCAL_SUITE_MODE_CMD.
sub_real=$(cd "$rep/sub" && pwd -P)
run_msg 0 'MODE_CMD receives CWD as $1 and effective cwd' 'bash ../tests/run' "$rep/sub" '-' 'LOCAL SUITE GUARD' \
  "SYG_LOCAL_SUITE_MODE_CMD=[ \"\$1\" = \"$rep/sub\" ] && [ \"\$(pwd -P)\" = \"$sub_real\" ] && echo local"

# Component toggle: the guard owns the `local-suite` component in
# components.tsv, so SYG_DISABLE=local-suite skips it — judged through run.sh
# (the direct calls above bypass the component gate by design).
RUN_SH="$(dirname "$HOOK")/run.sh"
mkdir -p "$fx/cache" "$fx/home"
dis=$(jq -nc --arg c 'tests/run' --arg d "$rep" '{tool_input: {command: $c}, cwd: $d}' \
  | env -u SYG_PROFILE -u SYG_ENABLE SYG_CONFIG=0 XDG_CACHE_HOME="$fx/cache" SYG_DISABLE=local-suite bash "$RUN_SH" local-suite-guard 2>&1 >/dev/null); rc=$?
[ "$rc" = 0 ] && echo "ok   [0]: SYG_DISABLE=local-suite via run.sh" \
  || { echo "FAIL [$rc want 0]: SYG_DISABLE=local-suite via run.sh${dis:+ — msg: ${dis%%$'\n'*}}"; fail=1; }
dis=$(jq -nc --arg c 'tests/run' --arg d "$rep" '{tool_input: {command: $c}, cwd: $d}' \
  | env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE SYG_CONFIG=0 XDG_CACHE_HOME="$fx/cache" bash "$RUN_SH" local-suite-guard 2>&1 >/dev/null); rc=$?
[ "$rc" = 2 ] && echo "ok   [2]: enabled guard via run.sh blocks" \
  || { echo "FAIL [$rc want 2]: run.sh without SYG_DISABLE should block${dis:+ — msg: ${dis%%$'\n'*}}"; fail=1; }

# End-to-end run.sh + config.toml / .claude/seyag.toml tests (isolated XDG_CONFIG_HOME & CLAUDE_PROJECT_DIR).
run_cfg() { # $1 want-rc, $2 label, $3 xdg-dir, $4 project-dir, $5 must-contain (or -)
  local rc want=$1 label=$2 xdg=$3 proj=$4 must=$5 out ok=1
  out=$(jq -nc --arg c 'tests/run' --arg d "$rep" '{tool_input: {command: $c}, cwd: $d}' \
    | env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_CONFIG \
      -u SYG_LOCAL_SUITE_MODE -u SYG_LOCAL_SUITE_MODE_CMD -u SYG_LOCAL_SUITE_MODE_CMD_TIMEOUT \
      HOME="$fx/home" XDG_CACHE_HOME="$fx/cache" XDG_CONFIG_HOME="$xdg" CLAUDE_PROJECT_DIR="$proj" \
      bash "$RUN_SH" local-suite-guard 2>&1 >/dev/null)
  rc=$?
  [ "$rc" = "$want" ] || ok=0
  if [ "$must" != "-" ]; then
    case "$out" in *"$must"*) ;; *) ok=0 ;; esac
  fi
  if [ "$ok" = 1 ]; then echo "ok   [$rc]: $label"; else
    echo "FAIL [$rc want $want]: $label — out: $out"; fail=1
  fi
}

cfg_empty_u="$fx/cfg-empty-u"; mkdir -p "$cfg_empty_u"
cfg_empty_p="$fx/cfg-empty-p"; mkdir -p "$cfg_empty_p"

# 1) user config.toml syg_local_suite_mode = "local" allows
cfg_u_local="$fx/cfg-u-local"; mkdir -p "$cfg_u_local/seyag"
printf 'syg_local_suite_mode = "local"\n' > "$cfg_u_local/seyag/config.toml"
run_cfg 0 'user config.toml syg_local_suite_mode="local" allows' "$cfg_u_local" "$cfg_empty_p" '-'

# 2) project .claude/seyag.toml syg_local_suite_mode = "local" allows
cfg_p_local="$fx/cfg-p-local"; mkdir -p "$cfg_p_local/.claude"
printf 'syg_local_suite_mode = "local"\n' > "$cfg_p_local/.claude/seyag.toml"
run_cfg 0 'project .claude/seyag.toml syg_local_suite_mode="local" allows' "$cfg_empty_u" "$cfg_p_local" '-'

# 3) user config.toml syg_local_suite_mode_cmd = "echo local" allows
cfg_u_cmd="$fx/cfg-u-cmd"; mkdir -p "$cfg_u_cmd/seyag"
printf 'syg_local_suite_mode_cmd = "echo local"\n' > "$cfg_u_cmd/seyag/config.toml"
run_cfg 0 'user config.toml syg_local_suite_mode_cmd="echo local" allows' "$cfg_u_cmd" "$cfg_empty_p" '-'

# 4) project .claude/seyag.toml syg_local_suite_mode_cmd is REFUSED by config-env.sh and blocks
cfg_p_cmd="$fx/cfg-p-cmd"; mkdir -p "$cfg_p_cmd/.claude"
proj_cmd_marker="$fx/proj-cmd-marker"
printf 'syg_local_suite_mode_cmd = "touch %s; echo local"\n' "$proj_cmd_marker" > "$cfg_p_cmd/.claude/seyag.toml"
run_cfg 2 'project .claude/seyag.toml syg_local_suite_mode_cmd refused and blocks' \
  "$cfg_empty_u" "$cfg_p_cmd" 'cannot be set from project scope (command-execution knob)'
if [ ! -e "$proj_cmd_marker" ]; then echo "ok   [refused]: project syg_local_suite_mode_cmd did not execute"; else
  echo "FAIL [refused]: project syg_local_suite_mode_cmd executed"; fail=1
fi

# 5) project syg_local_suite_mode = "cloud" overrides user syg_local_suite_mode = "local"
cfg_p_cloud="$fx/cfg-p-cloud"; mkdir -p "$cfg_p_cloud/.claude"
printf 'syg_local_suite_mode = "cloud"\n' > "$cfg_p_cloud/.claude/seyag.toml"
run_cfg 2 'project syg_local_suite_mode="cloud" overrides user "local"' \
  "$cfg_u_local" "$cfg_p_cloud" 'LOCAL SUITE GUARD'
# 6) missing timeout binary on PATH fails closed to cloud with a note (does not run unbounded)
no_to_bin="$fx/no-timeout-bin"; mkdir -p "$no_to_bin"
for _t in bash jq python3 grep cat sed tr dirname; do
  _p=$(command -v "$_t") && ln -sf "$_p" "$no_to_bin/$_t"
done
no_to_marker="$fx/no-to-marker"
no_to_err=$(jq -nc --arg c 'tests/run' --arg d "$rep" '{tool_input: {command: $c}, cwd: $d}' \
  | env -u SYG_LOCAL_SUITE_MODE SYG_LOCAL_SUITE_MODE_CMD="touch $no_to_marker; echo local" PATH="$no_to_bin" \
    bash "$HOOK" 2>&1 >/dev/null)
no_to_rc=$?
if [ "$no_to_rc" = 2 ] && [ ! -e "$no_to_marker" ] && case "$no_to_err" in *"no timeout binary on PATH"*) true ;; *) false ;; esac; then
  echo "ok   [2]: missing timeout binary fails closed with note and skips mode cmd"
else
  echo "FAIL [no-timeout rc=$no_to_rc]: $no_to_err"; fail=1
fi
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
case "$msg" in
  *SYG_LOCAL_SUITE_MODE*SYG_LOCAL_SUITE_MODE_CMD*) echo "ok   [msg]: config-time backup-mode knobs named" ;;
  *) echo "FAIL [msg]: missing config-time backup-mode knobs in block message"; fail=1 ;;
esac
exit $fail
