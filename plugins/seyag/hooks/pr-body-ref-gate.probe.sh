#!/bin/bash
# Fixture check for pr-body-ref-gate.sh — run after ANY edit to the hook.
#
# The hook blocks a `gh pr create`/`gh pr edit` or a command family registered
# via SYG_PR_BODY_EXTRA_COMMANDS whose --body (or --body-file content) claims
# a tracker reference that does not resolve on origin/main, or carries an
# uncited/unhedged claim-shaped line; and supports `--check <body-file>`
# preflight. Every case runs it inside a THROWAWAY git repo built here rather
# than the real repo — CI checkouts can be shallow and may not carry an
# `origin/main` ref at all, which would silently turn every blocking case into
# a fail-open pass if the probe depended on the real repo's remote-tracking
# state. The fixture filenames mirror the tracker/ shape
# (`tracker/tasks/task-<N> - ….md`, `tracker/archive/tasks/…`,
# `tracker/docs/doc-<N> - ….md`, plus `tasks/task-<N>.md` in the no-space
# fixture) so the hook's `/<id>([^0-9]|$)` boundary matching is exercised
# against realistic paths.
#
# Usage: plugins/seyag/hooks/pr-body-ref-gate.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/pr-body-ref-gate.sh"
# shellcheck source=tests/cpu-time.sh
. "$SCRIPT_DIR/../../../tests/cpu-time.sh"

TMPDIR_PROBE=$(mktemp -d)
cleanup() { rm -rf "$TMPDIR_PROBE"; }
trap cleanup EXIT

fail=0
OUT=""
RC=0

# Build a fresh fixture repo with a committed tracker/ tree, and register it
# as `origin/main` via update-ref — no actual remote required.
make_repo() {
  local repo="$TMPDIR_PROBE/$1"
  mkdir -p "$repo/tracker/tasks" "$repo/tracker/archive/tasks" "$repo/tracker/docs"
  git -C "$repo" init -q
  git -C "$repo" config user.email probe@example.invalid
  git -C "$repo" config user.name probe
  echo "task" >"$repo/tracker/tasks/task-100 - Real Task.md"
  echo "archived" >"$repo/tracker/archive/tasks/task-112 - Archived Task.md"
  echo "doc" >"$repo/tracker/docs/doc-11 - Theme Doc.md"
  git -C "$repo" add -A
  git -C "$repo" commit -qm init
  git -C "$repo" update-ref refs/remotes/origin/main HEAD
  printf '%s' "$repo"
}

# Fixture repo whose origin/main tracker listing runs far past the 64 KB
# pipe buffer, with the referenced id sorting near the TOP of it — the shape
# that makes the resolver's pipeline race observable. `git ls-tree -r
# --name-only` sorts by path bytes and ` ` (0x20) precedes `0` (0x30), so
# `task-100 ` sorts ahead of every generated `task-1000 `+ filler and the real
# task-100 lands on row 2 of the listing. 800 filler files x a 150-char name
# gives a ~144 KB listing; the measurement behind that number is in the case
# comment below.
make_repo_large() {
  local repo="$TMPDIR_PROBE/$1"
  mkdir -p "$repo/tracker/tasks" "$repo/tracker/archive/tasks" "$repo/tracker/docs"
  git -C "$repo" init -q
  git -C "$repo" config user.email probe@example.invalid
  git -C "$repo" config user.name probe
  echo "task" >"$repo/tracker/tasks/task-100 - Real Task.md"
  echo "archived" >"$repo/tracker/archive/tasks/task-112 - Archived Task.md"
  echo "doc" >"$repo/tracker/docs/doc-11 - Theme Doc.md"
  local pad
  pad=$(printf 'a%.0s' {1..150})
  local i=0
  while [ "$i" -lt 800 ]; do
    echo "filler" >"$repo/tracker/tasks/task-$((1000 + i)) - $pad.md"
    # The doc listing is a SEPARATE pipeline in the resolver with the same
    # shape, so it gets the same treatment: filler ids start at 2000 so that
    # `doc-11 ` still sorts to the top (`1` < `2`; note `doc-1000 ` would have
    # sorted AHEAD of it, which is why the doc fillers do not start at 1000).
    echo "filler" >"$repo/tracker/docs/doc-$((2000 + i)) - $pad.md"
    i=$((i + 1))
  done
  git -C "$repo" add -A
  git -C "$repo" commit -qm init
  git -C "$repo" update-ref refs/remotes/origin/main HEAD
  printf '%s' "$repo"
}

# Fixture repo with origin/main but no tracker/ dir at all (empty-listing
# fail-open case).
make_repo_no_tracker() {
  local repo="$TMPDIR_PROBE/$1"
  mkdir -p "$repo"
  git -C "$repo" init -q
  git -C "$repo" config user.email probe@example.invalid
  git -C "$repo" config user.name probe
  echo "x" >"$repo/README.md"
  git -C "$repo" add -A
  git -C "$repo" commit -qm init
  git -C "$repo" update-ref refs/remotes/origin/main HEAD
  printf '%s' "$repo"
}

# Run the hook from inside $1's cwd with a Bash command $2. Every call gets
# its OWN claim-scan ack path under $TMPDIR_PROBE (a fresh sequence number
# per call) so this probe never reads or writes the real
# ${XDG_STATE_HOME:-$HOME/.local/state}/seyag/pr-body-claim-ack file — the
# same "leak guard" intent as pr-merge-review-check.probe.sh's own ack-file
# isolation.
CLAIM_ACK_SEQ=0
run_hook() {
  local repo="$1"
  local cmd="$2"
  CLAIM_ACK_SEQ=$((CLAIM_ACK_SEQ + 1))
  local ack_file="$TMPDIR_PROBE/claim-ack-seq-$CLAIM_ACK_SEQ"
  OUT=$(jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$repo" && SYG_PR_BODY_ACK_FILE="$ack_file" timeout 60 bash "$HOOK") 2>&1)
  RC=$?
}

# Like run_hook, but sets SYG_PR_BODY_EXTRA_COMMANDS="$1" for that invocation.
run_hook_extra() { # $1=extra_cmds $2=repo $3=cmd
  local extra="$1"
  local repo="$2"
  local cmd="$3"
  CLAIM_ACK_SEQ=$((CLAIM_ACK_SEQ + 1))
  local ack_file="$TMPDIR_PROBE/claim-ack-seq-$CLAIM_ACK_SEQ"
  OUT=$(jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$repo" && SYG_PR_BODY_EXTRA_COMMANDS="$extra" SYG_PR_BODY_ACK_FILE="$ack_file" bash "$HOOK") 2>&1)
  RC=$?
}

# Like run_hook, but reuses a caller-provided claim-ack path so a retry case
# can prove the SAME body is acked across two calls (run_hook's per-call
# sequence number would otherwise give each call a fresh, never-acked file).
run_hook_fixed_ack() { # $1=ack_file $2=repo $3=cmd
  local ack_file="$1"
  local repo="$2"
  local cmd="$3"
  OUT=$(jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$repo" && SYG_PR_BODY_ACK_FILE="$ack_file" bash "$HOOK") 2>&1)
  RC=$?
}

# Like run_hook, but prepends $1 onto PATH for just the hook invocation — used
# to shim out a binary (e.g. sha256sum) for exactly one call without touching
# the real PATH for jq, which runs OUTSIDE the subshell in this pipeline.
CLAIM_ACK_SEQ_PATH=0
run_hook_with_path() { # $1=path_prefix $2=repo $3=cmd
  local path_prefix="$1"
  local repo="$2"
  local cmd="$3"
  CLAIM_ACK_SEQ_PATH=$((CLAIM_ACK_SEQ_PATH + 1))
  local ack_file="$TMPDIR_PROBE/claim-ack-path-seq-$CLAIM_ACK_SEQ_PATH"
  OUT=$(jq -n --arg c "$cmd" '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$repo" && PATH="$path_prefix:$PATH" SYG_PR_BODY_ACK_FILE="$ack_file" bash "$HOOK") 2>&1)
  RC=$?
}

# Like run_hook, but reads the COMMAND from a file instead of passing it as an
# argument. An inline --body makes the command as large as the body, and Linux
# caps a single argv entry at 128 KB (MAX_ARG_STRLEN) whatever total ARG_MAX
# allows — below the command-detection pipeline's own SIGPIPE knee, so a
# past-the-buffer command cannot be passed to jq as an argument at all.
# `--rawfile` reads it from disk, removing that ceiling.
CLAIM_ACK_SEQ_CMDFILE=0
run_hook_cmd_file() { # $1=repo $2=file holding the command text
  local repo="$1"
  local cmd_file="$2"
  CLAIM_ACK_SEQ_CMDFILE=$((CLAIM_ACK_SEQ_CMDFILE + 1))
  local ack_file="$TMPDIR_PROBE/claim-ack-cmdfile-seq-$CLAIM_ACK_SEQ_CMDFILE"
  OUT=$(jq -n --rawfile c "$cmd_file" '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$repo" && SYG_PR_BODY_ACK_FILE="$ack_file" bash "$HOOK") 2>&1)
  RC=$?
}

# Run the hook in CLI mode (e.g. `--check <file>`) from inside $1's cwd.
CLAIM_ACK_SEQ_CHECK=0
LAST_CHECK_ACK_FILE=""
run_check() { # $1=repo, remaining args passed to $HOOK
  local repo="$1"
  shift
  CLAIM_ACK_SEQ_CHECK=$((CLAIM_ACK_SEQ_CHECK + 1))
  LAST_CHECK_ACK_FILE="$TMPDIR_PROBE/claim-ack-check-seq-$CLAIM_ACK_SEQ_CHECK"
  OUT=$( (cd "$repo" && SYG_PR_BODY_ACK_FILE="$LAST_CHECK_ACK_FILE" bash "$HOOK" "$@") 2>&1 )
  RC=$?
}

assert_pass() { # $1 = label
  if [ "$RC" != 0 ]; then
    echo "FAIL [exit=$RC want=0]: $1"
    [ -n "$OUT" ] && printf '     got: %s\n' "$OUT"
    fail=1
  else
    echo "ok: $1"
  fi
}

assert_blocks() { # $1 = label, $2 = substring the message must carry
  if [ "$RC" != 2 ] || [[ "$OUT" != *"$2"* ]]; then
    echo "FAIL [exit=$RC want=2 | substr($2)=$([[ "$OUT" == *"$2"* ]] && echo yes || echo no)]: $1"
    [ -n "$OUT" ] && printf '     got: %s\n' "$OUT"
    fail=1
  else
    echo "ok: $1"
  fi
}

REPO=$(make_repo main)

# ---- Case 1: resolving TASK ref → pass --------------------------------------
run_hook "$REPO" 'gh pr create --base develop --title "feat: x" --body "Filed as TASK-100 for the follow-up."'
assert_pass "resolving TASK-100 passes"

# ---- Case 2: unresolved TASK ref → block ------------------------------------
run_hook "$REPO" 'gh pr create --base develop --title "feat: x" --body "Filed as TASK-99999 for the follow-up."'
assert_blocks "unresolved TASK-99999 blocks" "task-99999"
if [[ "$OUT" == *"Preflight: pr-body-check"* ]] && [[ "$OUT" != *"pr-body-ref-gate.sh"* ]]; then
  echo "ok: reference banner names the preflight by name and prints no hook path"
else
  echo "FAIL: reference banner does not name 'Preflight: pr-body-check' without the hook path"
  printf '     got: %s\n' "$OUT"
  fail=1
fi

# ---- Case 3: non-PR command → pass -------------------------------------------
run_hook "$REPO" 'git status --porcelain'
assert_pass "non-PR command passes"

# ---- Case 3b: a non-PR payload never reaches the module's _grep forks --------
# The wrapper's raw pre-filters stayed bash-side after the TASK-438 port, and
# bundle mode (event_bundle._run_member -> module.check) never runs them — so
# the module's check() carries the same two substring tests ahead of its first
# _grep. A wrapper-level call cannot reach _grep for this payload (the bash
# pre-filters exit first), so the module runs here through lib/cli_runner.py —
# the same check() surface the bundle calls, with no bash side ahead of it. A
# counting `grep` shim on PATH (the probe's existing PATH-PREPEND technique;
# the shim tallies each exec to a file and then execs the real grep) fails
# this row if a non-PR Bash payload reaches the module's `_grep` forks. The
# control run first: a PR-write payload MUST show forks, so a silently broken
# shim cannot make the row pass vacuously.
SHIM_BIN="$TMPDIR_PROBE/grep-shim-bin"
mkdir -p "$SHIM_BIN"
REAL_GREP=$(command -v grep)
{
  echo '#!/bin/bash'
  printf 'n=$(cat %q 2>/dev/null || echo 0)\n' "$TMPDIR_PROBE/grep-fork-count"
  printf 'echo $(( n + 1 )) >%q\n' "$TMPDIR_PROBE/grep-fork-count"
  printf 'exec %q "$@"\n' "$REAL_GREP"
} >"$SHIM_BIN/grep"
chmod +x "$SHIM_BIN/grep"
MODULE_RUNNER="$SCRIPT_DIR/lib/cli_runner.py"
echo 0 >"$TMPDIR_PROBE/grep-fork-count"
jq -n --arg c 'gh pr create --body "Filed as TASK-100."' \
  '{tool_name:"Bash",tool_input:{command:$c}}' \
  | PATH="$SHIM_BIN:$PATH" python3 -I -B "$MODULE_RUNNER" checks/pr-body-ref-gate \
  >/dev/null 2>&1
GREP_FORKS=$(cat "$TMPDIR_PROBE/grep-fork-count")
CASE3B_OK=1
if [ "$GREP_FORKS" -lt 1 ]; then
  echo "FAIL [control grep forks=$GREP_FORKS want>=1]: the grep shim did not count the module's forks"
  fail=1
  CASE3B_OK=0
fi
echo 0 >"$TMPDIR_PROBE/grep-fork-count"
jq -n --arg c 'git status --porcelain' \
  '{tool_name:"Bash",tool_input:{command:$c}}' \
  | PATH="$SHIM_BIN:$PATH" python3 -I -B "$MODULE_RUNNER" checks/pr-body-ref-gate \
  >/dev/null 2>&1
GREP_FORKS=$(cat "$TMPDIR_PROBE/grep-fork-count")
if [ "$GREP_FORKS" != "0" ]; then
  echo "FAIL [grep forks=$GREP_FORKS want=0]: non-PR payload reached the module's _grep"
  fail=1
  CASE3B_OK=0
fi
if [ "$CASE3B_OK" = 1 ]; then
  echo "ok: non-PR payload never reaches the module's _grep"
fi

# ---- Case 4: --body-file with unresolved ref → block ------------------------
BODY_FILE="$TMPDIR_PROBE/body-unresolved.txt"
echo "Closes TASK-99999" >"$BODY_FILE"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE"
assert_blocks "--body-file unresolved ref blocks" "task-99999"

# ---- Case 5: --body-file with resolving ref → pass --------------------------
# Rule 2 also flags a bare `Closes TASK-N` line, so this fixture carries an
# `## Acceptance` heading — the closing-reference narrowing's exemption —
# to keep testing what it was written for: rule 1's resolve-path, not
# rule 2's claim scan (that gets its own cases (d)/(e) below).
BODY_FILE2="$TMPDIR_PROBE/body-resolved.txt"
printf 'Closes TASK-100\n\n## Acceptance\n- done\n' >"$BODY_FILE2"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE2"
assert_pass "--body-file resolving ref passes"

# ---- Case 5b: quoted and variable --body-file paths (E8) --------------------
# The path word may be bare, "double-quoted" or 'single-quoted'. Bare and
# double-quoted words expand $NAME / ${NAME} from the hook's own environment;
# a single-quoted word is literal. Each body file carries a claim rule 1 blocks.
E8_BODY_DIR="$TMPDIR_PROBE/e8"
mkdir -p "$E8_BODY_DIR"
export E8_BODY_DIR
echo "Closes TASK-99999" >"$E8_BODY_DIR/e8-dq.txt"
cp "$E8_BODY_DIR/e8-dq.txt" "$E8_BODY_DIR/e8-braced.txt"
cp "$E8_BODY_DIR/e8-dq.txt" "$E8_BODY_DIR/e8-bare.txt"
cp "$E8_BODY_DIR/e8-dq.txt" "$E8_BODY_DIR/e8-single.txt"
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-dq.txt"'
assert_blocks "double-quoted \$VAR --body-file path is read (blocks)" "task-99999"
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --base develop --body-file "${E8_BODY_DIR}/e8-braced.txt"'
assert_blocks "double-quoted \${VAR} --body-file path is read (blocks)" "task-99999"
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --base develop --body-file $E8_BODY_DIR/e8-bare.txt'
assert_blocks "bare \$VAR --body-file path is read (blocks)" "task-99999"
run_hook "$REPO" "gh pr create --base develop --body-file '$E8_BODY_DIR/e8-single.txt'"
assert_blocks "single-quoted literal --body-file path is read (blocks)" "task-99999"
# Single quotes do not expand: the literal `$` leaves the path unresolved, so
# the gate blocks (fail-closed) naming the raw word.
# shellcheck disable=SC2016
run_hook "$REPO" "gh pr create --base develop --body-file '\$E8_BODY_DIR/e8-dq.txt'"
assert_blocks "single-quoted \$VAR --body-file path is literal (unresolved, blocks)" "'\$E8_BODY_DIR/e8-dq.txt'"
# Unresolved rows. Each names a path a WRONG implementation (one that expands an
# unset or empty variable to nothing, or evaluates the substitution) would read:
# a blocking file sits there, relative to the hook's cwd ($E8REPO). Correct
# behavior blocks fail-closed on the unresolved path without reading the file.
E8REPO=$(make_repo e8repo)
mkdir -p "$E8REPO/e8"
echo "Closes TASK-99999" >"$E8REPO/e8-unset.txt"
cp "$E8REPO/e8-unset.txt" "$E8REPO/e8-empty.txt"
cp "$E8REPO/e8-unset.txt" "$E8REPO/e8/e8-sub.txt"
unset E8_UNSET
# shellcheck disable=SC2016
run_hook "$E8REPO" 'gh pr create --base develop --body-file "${E8_UNSET}e8-unset.txt"'
assert_blocks "unset \${VAR} prefix blocks fail-closed, does not read the empty-expansion path" '"${E8_UNSET}e8-unset.txt"'
export E8_EMPTY=""
# shellcheck disable=SC2016
run_hook "$E8REPO" 'gh pr create --base develop --body-file "${E8_EMPTY}e8-empty.txt"'
assert_blocks "empty-but-set \${VAR} prefix blocks fail-closed, does not read the empty-expansion path" '"${E8_EMPTY}e8-empty.txt"'
unset E8_EMPTY
# shellcheck disable=SC2016
run_hook "$E8REPO" 'gh pr create --base develop --body-file "$(printf e8)/e8-sub.txt"'
assert_blocks "\$(...) path blocks fail-closed, does not evaluate the substitution" '"$(printf e8)/e8-sub.txt"'
unset E8_SAME_CMD_F
# shellcheck disable=SC2016
run_hook "$E8REPO" 'E8_SAME_CMD_F=e8-unset.txt; gh pr create --base develop --body-file "$E8_SAME_CMD_F"'
assert_blocks "same-command VAR=val; gh pr create --body-file \"\$VAR\" reads the file it names (blocks on its dirty id)" "task-99999"
echo "All good." >"$E8_BODY_DIR/e8-clean.txt"
export E8_CLEAN_F="$E8_BODY_DIR/e8-clean.txt"
# shellcheck disable=SC2016
run_hook "$E8REPO" 'declare -n r=E8_CLEAN_F; r=e8-unset.txt; gh pr create --base develop --body-file "$E8_CLEAN_F"'
assert_blocks "declare -n invalidates env var --body-file path (blocks fail-closed)" '"$E8_CLEAN_F"'
unset E8_CLEAN_F
unset E8_FVAR
# shellcheck disable=SC2016
run_hook "$E8REPO" 'gh pr create --base develop -F "$E8_FVAR/e8-f.txt"'
assert_blocks "unset \$VAR on -F blocks fail-closed naming the raw word" '"$E8_FVAR/e8-f.txt"'
unset E8_SAME_CMD_F
# shellcheck disable=SC2016
run_hook "$E8REPO" 'gh pr create --base develop --body-file "$E8_SAME_CMD_F" --body "all good"'
assert_blocks "unresolvable --body-file with inline --body blocks fail-closed naming the raw word" '"$E8_SAME_CMD_F"'

# Item 6 fix-coverage rows: other spellings of a variable path. Each FAILS on
# the base code (base reads no quoted or ${NAME} word); they pin the new read.
echo "Closes TASK-99999" >"$E8_BODY_DIR/e8-bare2.txt"
cp "$E8_BODY_DIR/e8-bare2.txt" "$E8_BODY_DIR/e8-eq.txt"
cp "$E8_BODY_DIR/e8-bare2.txt" "$E8_BODY_DIR/e8-F.txt"
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --base develop --body-file ${E8_BODY_DIR}/e8-bare2.txt'
assert_blocks "bare \${VAR} --body-file path is read (blocks)" "task-99999"
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --base develop --body-file="$E8_BODY_DIR/e8-eq.txt"'
assert_blocks "--body-file=\"\$VAR/x\" path is read (blocks)" "task-99999"
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --base develop -F "$E8_BODY_DIR/e8-F.txt"'
assert_blocks "gh pr create -F \"\$VAR/x\" path is read (blocks)" "task-99999"

# Item 5: the shell expands a leading ~/ only after whitespace, never after =.
TILDE_HOME="$TMPDIR_PROBE/tilde-home"
mkdir -p "$TILDE_HOME"
echo "Closes TASK-99999" >"$TILDE_HOME/x"
OLD_HOME=$HOME
HOME="$TILDE_HOME"
run_hook "$REPO" 'gh pr create --base develop --body-file ~/x'
HOME="$OLD_HOME"
assert_blocks "--body-file ~/x (spaced) expands ~ to HOME and blocks" "task-99999"
HOME="$TILDE_HOME"
run_hook "$REPO" 'gh pr create --base develop --body-file=~/x'
HOME="$OLD_HOME"
assert_pass "--body-file=~/x (after =) is literal and degrades (passes)"

# Regression guards for the wrapper and ~ rows above: both are GREEN on the base
# code too (base reads the absolute path bare and the =~/x word as a literal).
# Item 2: a quoted wrapper's closing quote ends the word, it is not a path piece.
WRAP_CMD="bash -c \"gh pr create --base develop --body-file $E8_BODY_DIR/e8-dq.txt\" ; echo \"done\""
run_hook "$REPO" "$WRAP_CMD"
assert_blocks "wrapper bash -c \"...\" ; echo: body-file word stops at the closing quote (blocks)" "task-99999"

# Round 2 (item 1): shell metacharacters end a bare piece. Each body file
# blocks; the metacharacter after the closing quote must not join the path.
echo "Closes TASK-99999" >"$E8_BODY_DIR/e8-paren.txt"
cp "$E8_BODY_DIR/e8-paren.txt" "$E8_BODY_DIR/e8-pipe.txt"
cp "$E8_BODY_DIR/e8-paren.txt" "$E8_BODY_DIR/e8-semi.txt"
# shellcheck disable=SC2016
run_hook "$REPO" '(gh pr create --base develop --body-file "$E8_BODY_DIR/e8-paren.txt")'
assert_blocks "(gh pr create --body-file \"x.md\") : the closing paren is not in the path (blocks)" "task-99999"
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-pipe.txt"|cat'
assert_blocks "--body-file \"\$F\"|cat : the pipe is not in the path (blocks)" "task-99999"
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-semi.txt";echo'
assert_blocks "--body-file \"x.md\";echo : the semicolon is not in the path (blocks)" "task-99999"

# Round 2 (item 2): a directory is not a body file. It degrades, and the inline
# --body still runs. Rule 2 on the inline claim is the discriminator: rule 1
# would catch "Closes TASK-99999" from the command text on base too.
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR" --body "This fixes all 4 call sites."'
assert_blocks "--body-file <directory> degrades; the inline --body still scans (blocks)" "all 4 call sites"
run_hook "$REPO" 'gh pr create --base develop --body-file . --body "This fixes all 4 call sites."'
assert_blocks "bare . --body-file degrades; the inline --body still scans (blocks)" "all 4 call sites"

# Round 2 (item 3): gh's last --body-file wins. The first file is clean.
echo "Adds a thing." >"$E8_BODY_DIR/e8-clean.txt"
run_hook "$REPO" "gh pr create --base develop --body-file $E8_BODY_DIR/e8-clean.txt --body-file $E8_BODY_DIR/e8-paren.txt"
assert_blocks "two --body-file flags: the last one is read (blocks)" "task-99999"

# Cross-spelling: a --body-file flag's word is the body file even when an
# earlier -F names another file. clean = e8-clean.txt, dirty = e8-paren.txt
# (carries task-99999).
run_hook "$REPO" "gh pr create --base develop -F $E8_BODY_DIR/e8-clean.txt --body-file $E8_BODY_DIR/e8-paren.txt"
assert_blocks "-F then --body-file: the --body-file is read over an earlier -F (blocks)" "task-99999"
# An earlier command's -F is not a body flag: the PR's own -F (clean) is read.
run_hook "$REPO" "git commit -F $E8_BODY_DIR/e8-paren.txt && gh pr create --base develop -F $E8_BODY_DIR/e8-clean.txt"
assert_pass "git commit -F <dirty> && gh pr create -F <clean> passes (earlier -F is not a body flag)"
# Review round 1. A heredoc body is not command text: a -F line inside it is
# not a body flag, and the stdin body (`--body-file -`) is still scanned. The
# dirty line is rule-2 vocabulary only (no tracker id), so only the heredoc
# body read can block it.
run_hook "$REPO" $'gh pr create --base develop --body-file - <<\'EOF\'\nuse gh pr create -F notes.md\nThis fixes all 4 call sites.\nEOF'
assert_blocks "heredoc --body-file - with a -F line in the body: the dirty heredoc line blocks" "all 4 call sites"
# Quoted text is not flag syntax: a -F inside a quoted --title is not a body
# flag (the -F search anchors to the gh pr command), so the real flag's dirty
# file is the one read.
run_hook "$REPO" "gh pr create --base develop -F $E8_BODY_DIR/e8-paren.txt --title \"fix -F handling\""
assert_blocks "-F <dirty> --title \"fix -F handling\": the quoted -F is not a flag (blocks)" "task-99999"

# Flag-last: `--body-file` and `-F` are one flag (gh pr create --help:
# "-F, --body-file file"), so gh reads the LAST one in command order, across
# both spellings. clean = e8-clean.txt, dirty = e8-paren.txt.
run_hook "$REPO" 'gh pr create --base develop -F "$E8_BODY_DIR/e8-clean.txt" -F "$E8_BODY_DIR/e8-paren.txt"'
assert_blocks "two -F flags: the last (dirty) is read (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop -F "$E8_BODY_DIR/e8-paren.txt" -F "$E8_BODY_DIR/e8-clean.txt"'
assert_pass "two -F flags, dirty first: the last (clean) is read (passes)"
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-clean.txt" -F "$E8_BODY_DIR/e8-paren.txt"'
assert_blocks "--body-file then -F: the last (dirty) is read (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-paren.txt" -F "$E8_BODY_DIR/e8-clean.txt"'
assert_pass "--body-file then -F: the last (clean) is read (passes)"
run_hook "$REPO" 'gh pr edit 5 -F "$E8_BODY_DIR/e8-clean.txt" -F "$E8_BODY_DIR/e8-paren.txt"'
assert_blocks "gh pr edit 5 -F clean -F dirty: the last (dirty) is read (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-paren.txt"\'$'\n''--title t'
assert_blocks "--body-file <dirty>\\ + newline + --title t: the joined word is read (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop --body-file\'$'\n''"$E8_BODY_DIR/e8-paren.txt"'
assert_blocks "--body-file\\ + newline + <dirty>: the joined flag and word are read (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-paren.txt" --title "see --body-file $E8_BODY_DIR/e8-clean.txt"'
assert_blocks "--body-file <dirty> --title \"see --body-file x\": the quoted --body-file is not a flag (blocks)" "task-99999"
# Quote and heredoc vectors (review r2 items 2-5): the flag search reads a
# masked view of the command, so quoted text and heredoc bodies hold no flags.
run_hook "$REPO" 'gh pr create --base develop -F "$E8_BODY_DIR/e8-paren.txt" --title "a \" -F $E8_BODY_DIR/e8-clean.txt \" b"'
assert_blocks "an escaped \\\" does not end the quoted --title: its -F is not a flag (blocks)" "task-99999"
run_hook "$REPO" 'bash -c "gh pr create --base develop --title \"x\" -F $E8_BODY_DIR/e8-paren.txt"'
assert_blocks "bash -c \"... --title \\\"x\\\" -F <dirty>\": the wrapped -F is read (blocks)" "task-99999"
run_hook "$REPO" 'bash -c "gh pr create --base develop -F $E8_BODY_DIR/e8-clean.txt -F $E8_BODY_DIR/e8-paren.txt"'
assert_blocks "bash -c \"gh pr create -F clean -F dirty\": the wrapped last -F is read (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop -F "$E8_BODY_DIR/e8-paren.txt" --body "Summary'$'\n''Pass --body-file $E8_BODY_DIR/e8-clean.txt to it"'
assert_blocks "a multi-line quoted --body does not yield its prose --body-file (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop -F "$E8_BODY_DIR/e8-paren.txt" --title "how gh pr create -F $E8_BODY_DIR/e8-clean.txt works"'
assert_blocks "a gh inside a quoted --title does not un-mask its -F (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop -F "$E8_BODY_DIR/e8-paren.txt" --title "see `echo -F $E8_BODY_DIR/e8-clean.txt`"'
assert_blocks "a backtick substitution inside a quoted --title is data: its -F is not a flag (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-paren.txt"; cat <<A <<B >/dev/null'$'\n''x'$'\n''A'$'\n''--body-file $E8_BODY_DIR/e8-clean.txt'$'\n''B'
assert_blocks "cat <<A <<B: the second body's --body-file is not a flag (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-paren.txt"; cat <<\EOF >/dev/null'$'\n''--body-file $E8_BODY_DIR/e8-clean.txt'$'\n''EOF'
assert_blocks "cat <<\\EOF: the body's --body-file is not a flag (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-paren.txt"; cat <<'\''END-X'\'' >/dev/null'$'\n''--body-file $E8_BODY_DIR/e8-clean.txt'$'\n''END-X'
assert_blocks "cat <<'END-X': the body's --body-file is not a flag (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_BODY_DIR/e8-paren.txt"; cat <<'\''EOF'\'' >/dev/null'$'\n''--body-file $E8_BODY_DIR/e8-clean.txt \'$'\n''EOF'
assert_blocks "a heredoc body line ending in \\ does not join its terminator: the body's --body-file is not a flag (blocks)" "task-99999"
# Follow-up 1: required-flag pre-check reads a masked view so a quoted ; in
# --title does not end the simple command before -F or -b, and skips values of
# value-taking flags when scanning simple_commands argv for -b/-F.
run_hook "$REPO" "gh pr create --base develop --title \"a;b\" -F $E8_BODY_DIR/e8-paren.txt"
assert_blocks "--title \"a;b\" before -F <dirty>: the quoted ; does not end the pre-check span (blocks)" "task-99999"
run_hook "$REPO" 'gh pr create --base develop --title "a;b" -b "Closes TASK-99999"'
assert_blocks '--title "a;b" before -b "<dirty>": the quoted ; does not end the pre-check span (blocks)' "task-99999"
# The leading `git checkout -b br &&` puts a whitespace-preceded -b in the raw
# command, so the cheap case pre-filter admits it and argv_has_short_flag runs.
run_hook "$REPO" 'git checkout -b br && gh pr create --title "-Fix: closes TASK-99999" --fill'
assert_pass 'gh pr create --title "-Fix: closes TASK-99999" --fill: -F prefix in --title value is not a short body flag (passes)'
run_hook "$REPO" 'git checkout -b br && gh pr edit 5 -t "-b closes TASK-99999"'
assert_pass 'gh pr edit 5 -t "-b closes TASK-99999": -b prefix in -t value is not a short body flag (passes)'
# Pins: a value-taking flag as the LAST word has no value to skip and no body flag follows (passes); the attached --title=-F… long form is a `--` word, not a short body flag (passes).
run_hook "$REPO" 'git checkout -b br && gh pr create --fill -t'
assert_pass 'gh pr create --fill -t: value-taking flag as the last word, no body flag (passes)'
# Regression pin, not a mutation guard: the quoted attached --title= value is a `--` word, not a short body flag.
run_hook "$REPO" 'git checkout -b br && gh pr create --title="-Fix: closes TASK-99999" --fill'
assert_pass 'gh pr create --title="-Fix: closes TASK-99999" --fill: attached long form is not a short body flag (passes)'
run_hook "$REPO" 'gh pr create --title t -b "Closes TASK-99999"'
assert_blocks 'gh pr create --title t -b "Closes TASK-99999": real -b after --title value still blocks' "task-99999"
run_hook "$REPO" "gh pr create -t x -F $E8_BODY_DIR/e8-paren.txt"
assert_blocks "gh pr create -t x -F <dirty>: real -F after -t value still blocks" "task-99999"
# Follow-up 2: bounded no-python3 fallback for a plain bare --body-file / -F word.
PY_SHIM_DIR="$TMPDIR_PROBE/py-shim"
mkdir -p "$PY_SHIM_DIR"
printf '#!/bin/bash\nexit 1\n' >"$PY_SHIM_DIR/python3"
chmod +x "$PY_SHIM_DIR/python3"
run_hook_with_path "$PY_SHIM_DIR" "$REPO" "gh pr create --title x --body-file $E8_BODY_DIR/e8-paren.txt"
assert_blocks "no-python3 fallback: plain --body-file <dirty> is read (blocks)" "task-99999"
run_hook_with_path "$PY_SHIM_DIR" "$REPO" "gh pr create --title \"see --body-file $E8_BODY_DIR/e8-paren.txt\" --body-file $E8_BODY_DIR/e8-clean.txt"
assert_pass "no-python3 fallback: quoted decoy is out of domain, fails open without reading decoy (passes)"
run_hook_with_path "$PY_SHIM_DIR" "$REPO" "gh pr create --title x --body-file $E8_BODY_DIR/e8-paren.txt -F $E8_BODY_DIR/e8-clean.txt"
assert_pass "no-python3 fallback: --body-file <dirty> then -F <clean> reads the last (passes)"
run_hook_with_path "$PY_SHIM_DIR" "$REPO" "gh pr create --title x -F $E8_BODY_DIR/e8-clean.txt --body-file $E8_BODY_DIR/e8-paren.txt"
assert_blocks "no-python3 fallback: -F <clean> then --body-file <dirty> reads the last (blocks)" "task-99999"
run_hook_with_path "$PY_SHIM_DIR" "$REPO" "gh pr create --title x --body-file $E8_BODY_DIR/e8-clean.txt -F $E8_BODY_DIR/e8-paren.txt"
assert_blocks "no-python3 fallback: --body-file <clean> then -F <dirty> reads the last (blocks)" "task-99999"
run_hook_with_path "$PY_SHIM_DIR" "$REPO" "gh pr create --title \$(echo x) --body-file $E8_BODY_DIR/e8-paren.txt"
assert_pass "no-python3 fallback: \$(...) in command is out of domain, fails open without reading body file (passes)"
run_hook_with_path "$PY_SHIM_DIR" "$REPO" "gh pr create --title a\\ b --body-file $E8_BODY_DIR/e8-paren.txt"
assert_pass "no-python3 fallback: backslash in command is out of domain, fails open without reading body file (passes)"
run_hook_with_path "$PY_SHIM_DIR" "$REPO" "gh pr create --title \`echo x\` --body-file $E8_BODY_DIR/e8-paren.txt"
assert_pass "no-python3 fallback: backtick in command is out of domain, fails open without reading body file (passes)"
run_hook_with_path "$PY_SHIM_DIR" "$REPO" "git commit -F $E8_BODY_DIR/e8-paren.txt && gh pr create --title x -F $E8_BODY_DIR/e8-clean.txt"
assert_pass "no-python3 fallback: git commit -F <dirty> && gh pr create -F <clean> ignores earlier non-gh -F (passes)"
# Follow-up 3: backslash-newline and escapes inside a body-file word.
mkdir -p "$REPO/dir"
cp "$E8_BODY_DIR/e8-paren.txt" "$REPO/dir/x.md"
run_hook "$REPO" 'gh pr create --base develop --body-file "dir/\'$'\n''x.md"'
assert_blocks '--body-file "dir/\ + newline + x.md": double-quoted line continuation is removed (blocks)' "task-99999"
cp "$E8_BODY_DIR/e8-paren.txt" "$REPO/dir/a\\b"
run_hook "$REPO" 'gh pr create --base develop --body-file "dir/a\\'$'\n''b"'
assert_pass '--body-file "dir/a\\ + newline + b": escaped backslash before newline is not a line continuation (passes)'
run_hook "$REPO" 'gh pr create --base develop --body-file "dir/a\\b"'
assert_blocks '--body-file "dir/a\\b": double-quoted \\ de-escapes to \ and reads dir/a\b (blocks)' "task-99999"
cp "$E8_BODY_DIR/e8-paren.txt" "$REPO/dir/lit"
run_hook "$REPO" 'gh pr create --base develop --body-file "dir/\lit"'
assert_pass '--body-file "dir/\lit": non-special double-quoted \l stays literal (passes)'
run_hook "$REPO" 'gh pr create --base develop --body-file dir/\lit'
assert_blocks '--body-file dir/\lit: bare \l de-escapes to l and reads dir/lit (blocks)' "task-99999"
# Single pass: an escaped `$` stays literal. run_hook inherits the environment,
# so E8_VAR names the dirty file for these rows only. The first row is the
# positive control (the expansion works); the next three would block if a
# de-escape ran before, or twice around, the expansion.
export E8_VAR="$REPO/dir/lit"
run_hook "$REPO" 'gh pr create --base develop --body-file "$E8_VAR"'
assert_blocks '--body-file "$E8_VAR": the variable expands to the dirty file (blocks)' "task-99999"
run_hook "$REPO" 'gh pr create --base develop --body-file "\$E8_VAR"'
assert_blocks '--body-file "\$E8_VAR": escaped $ stays literal, unresolved (blocks)' '"\$E8_VAR"'
run_hook "$REPO" 'gh pr create --base develop --body-file \$E8_VAR'
assert_blocks '--body-file \$E8_VAR: bare escaped $ stays literal, unresolved (blocks)' '\$E8_VAR'
run_hook "$REPO" 'gh pr create --base develop --body-file "\\$E8_VAR"'
assert_pass '--body-file "\\$E8_VAR": \\ de-escapes to \ then the variable expands to \<path>, which does not exist (passes)'
unset E8_VAR
unset E8_BODY_DIR

# ---- Case 5c: a --body-file variable set in the same command (T487) ---------
# A $NAME in a body-file word reads the command's own assignment first; only a
# name the command never sets falls back to the hook environment. The files sit
# at RELATIVE paths in the fixture repo (the hook's cwd), so a passing row
# proves the command's value was read, not an environment value.
T487REPO=$(make_repo t487repo)
mkdir -p "$T487REPO/t487"
echo "Closes TASK-99999" >"$T487REPO/t487/dirty.txt"
echo "Adds a thing." >"$T487REPO/t487/clean.txt"
unset T487_F
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/clean.txt; gh pr create --base develop --body-file "$T487_F"'
assert_pass "same-command T487_F=<clean>; --body-file \"\$T487_F\" reads the file and passes"
run_hook "$T487REPO" 'T487_F=t487/clean.txt && gh pr create --base develop --body-file "$T487_F"'
assert_pass "same-command T487_F=<clean> && --body-file \"\$T487_F\" passes"
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/clean.txt; gh pr create --base develop --body-file "${T487_F}"'
assert_pass "same-command T487_F=<clean>; --body-file \"\${T487_F}\" passes"
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/clean.txt; gh pr create --base develop --body-file $T487_F'
assert_pass "same-command T487_F=<clean>; bare --body-file \$T487_F passes"
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/clean.txt; gh pr create --base develop -F "$T487_F"'
assert_pass "same-command T487_F=<clean>; -F \"\$T487_F\" passes"
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/clean.txt; gh pr create --base develop --body-file="$T487_F"'
assert_pass "same-command T487_F=<clean>; --body-file=\"\$T487_F\" passes"
# shellcheck disable=SC2016
run_hook "$T487REPO" 'D=t487; gh pr create --base develop --body-file "$D/clean.txt"'
assert_pass "same-command D=<dir>; --body-file \"\$D/clean.txt\" passes"
# shellcheck disable=SC2016
run_hook "$T487REPO" 'D=t487; T487_F=$D/clean.txt; gh pr create --base develop --body-file "$T487_F"'
assert_pass "same-command D=<dir>; T487_F=\$D/clean.txt; --body-file \"\$T487_F\" passes"
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/dirty.txt; gh pr create --base develop --body-file "$T487_F"'
assert_blocks "same-command T487_F=<dirty>; --body-file \"\$T487_F\" blocks naming task-99999" "task-99999"
# Environment versus command: the command's own value wins over the hook env.
export T487_F=t487/dirty.txt
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/clean.txt; gh pr create --base develop --body-file "$T487_F"'
assert_pass "env T487_F=<dirty>, command T487_F=<clean>: the command's value is read (passes)"
unset T487_F
export T487_F=t487/clean.txt
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/dirty.txt; gh pr create --base develop --body-file "$T487_F"'
assert_blocks "env T487_F=<clean>, command T487_F=<dirty>: the command's value is read (blocks task-99999)" "task-99999"
unset T487_F
# Shapes that stay unresolvable: each blocks naming the raw word.
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=$(printf x); gh pr create --base develop --body-file "$T487_F"'
assert_blocks "T487_F=\$(...) (substitution value) blocks naming the raw word" '"$T487_F"'
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/clean.txt gh pr create --base develop --body-file "$T487_F"'
assert_blocks "prefix assignment T487_F=<clean> gh ... \"\$T487_F\" (not in the command state) blocks naming the raw word" '"$T487_F"'
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/clean.txt; if true; then T487_F=t487/dirty.txt; fi; gh pr create --base develop --body-file "$T487_F"'
assert_blocks "T487_F set on two if-branches (states disagree) blocks naming the raw word" '"$T487_F"'
# shellcheck disable=SC2016
run_hook "$T487REPO" 'read T487_F; gh pr create --base develop --body-file "$T487_F"'
assert_blocks "read T487_F (value unknown) blocks naming the raw word" '"$T487_F"'
# A one-item for list binds its variable (the walk reads the item), so the
# gate judges the file like the literal-assignment rows above; an item it
# cannot resolve leaves the word raw, which still blocks.
# shellcheck disable=SC2016
run_hook "$T487REPO" 'for T487_F in t487/clean.txt; do gh pr edit 5 --body-file "$T487_F"; done'
assert_pass "for-loop variable reads its one-item list like the literal assignment (passes)"
# shellcheck disable=SC2016
run_hook "$T487REPO" 'for T487_F in $(printf x); do gh pr edit 5 --body-file "$T487_F"; done'
assert_blocks "unresolvable for-loop item blocks naming the raw word" '"$T487_F"'
# shellcheck disable=SC2016
run_hook "$T487REPO" "T487_F=t487/clean.txt; gh pr create --base develop --body-file '\$T487_F'"
assert_blocks "single-quoted '\$T487_F' stays literal (unresolved, blocks naming the raw word)" "'\$T487_F'"
# A must-exist rule: a path the command names but the hook cannot read blocks.
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/missing.txt; gh pr create --base develop --body-file "$T487_F"'
assert_blocks "T487_F=<missing file> blocks naming the raw word" '"$T487_F"'
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/later.txt; cat >"$T487_F" <<EOF'$'\n''Adds a thing.'$'\n''EOF'$'\n''gh pr create --base develop --body-file "$T487_F"'
assert_pass "T487_F=<missing> written by a heredoc the hook can read in the same command passes"
# shellcheck disable=SC2016
run_hook "$T487REPO" 'T487_F=t487/later.txt; printf "Adds a thing." >"$T487_F"; gh pr create --base develop --body-file "$T487_F"'
assert_blocks "T487_F=<missing> written with a text the hook cannot read blocks naming the raw word" '"$T487_F"'
unset T487REPO

# ---- Case 6: resolving doc ref → pass ----------------------------------------
run_hook "$REPO" 'gh pr create --body "Tracked in doc-11."'
assert_pass "resolving doc-11 passes"

# ---- Case 7: unresolved doc ref → block --------------------------------------
run_hook "$REPO" 'gh pr create --body "Tracked in doc-99999."'
assert_blocks "unresolved doc-99999 blocks" "doc-99999"

# ---- Case 8: git broken → fail open ------------------------------------------
SHIM_DIR="$TMPDIR_PROBE/shim"
mkdir -p "$SHIM_DIR"
cat >"$SHIM_DIR/git" <<'EOF'
#!/bin/bash
exit 1
EOF
chmod +x "$SHIM_DIR/git"
OUT=$(jq -n --arg c 'gh pr create --base develop --title "feat: x" --body "Filed as TASK-99999 for the follow-up."' '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$REPO" && PATH="$SHIM_DIR:$PATH" SYG_PR_BODY_ACK_FILE="$TMPDIR_PROBE/claim-ack-brokengit" bash "$HOOK") 2>&1)
RC=$?
assert_pass "broken git fails open"

# ---- Case 9: no refs at all → pass -------------------------------------------
run_hook "$REPO" 'gh pr create --base develop --title "feat: x" --body "Adds a thing. No refs here."'
assert_pass "no refs passes"

# ---- Case 10: archived task resolves → pass ----------------------------------
# Carries a backticked path cite so rule 2's claim scan does not flag the
# bare `Closes TASK-112` line this case is not testing.
run_hook "$REPO" 'gh pr create --body "Closes TASK-112 (see `tracker/archive/tasks/task-112 - Archived Task.md`)."'
assert_pass "archived TASK-112 resolves"

# ---- Case 11: SYG_PR_BODY_EXTRA_COMMANDS variant → block --------------------
run_hook_extra "myops pr-edit" "$REPO" 'myops pr-edit 123 --body "Closes TASK-99999"'
assert_blocks "myops pr-edit unresolved ref blocks" "task-99999"

# ---- Case 12: bare gh pr edit → block ----------------------------------------
run_hook "$REPO" 'gh pr edit 123 --body "Closes TASK-99999"'
assert_blocks "gh pr edit unresolved ref blocks" "task-99999"

# ---- Case 13: prefix collision (task-10 vs task-100) → block ----------------
run_hook "$REPO" 'gh pr create --body "Closes TASK-10."'
assert_blocks "TASK-10 prefix collision blocks (fixture has only task-100)" "task-10"

# ---- Case 14: --body-file pointing at missing path → pass (fail open) -------
run_hook "$REPO" "gh pr create --base develop --body-file $TMPDIR_PROBE/does-not-exist.txt"
assert_pass "--body-file missing path fails open"

# ---- Case 15: bare mention, no claim verb → pass -----------------------------
run_hook "$REPO" 'gh pr create --body "See TASK-99999 for background."'
assert_pass "bare mention with no claim verb passes"

# ---- Case 16: empty tracker/ listing → fail open -----------------------------
REPO_NOTRACKER=$(make_repo_no_tracker notracker)
run_hook "$REPO_NOTRACKER" 'gh pr create --base develop --title "feat: x" --body "Filed as TASK-99999 for the follow-up."'
assert_pass "empty tracker/ listing fails open"

# ---- Case 17: mixed refs, one resolves one doesn't → block ------------------
run_hook "$REPO" 'gh pr create --body "Closes TASK-100 and filed as TASK-99999."'
assert_blocks "mixed refs block on the unresolved one" "task-99999"

# ---- Case 18: case-insensitivity → block -------------------------------------
run_hook "$REPO" 'gh pr create --body "closes task-99999"'
assert_blocks "lowercase claim+id blocks" "task-99999"

# ---- Case 19: per-kind fail-open — empty tasks/, populated docs/ -------------
# The empty-listing skip must be PER KIND: with no task files on the ref but a
# populated docs/ listing, an unresolvable task id is skipped (fail-open) while
# the unresolved doc id is still checked against its own listing and blocks.
# An all-or-nothing fail-open would pass this command through entirely.
REPO_DOCSONLY="$TMPDIR_PROBE/docsonly"
mkdir -p "$REPO_DOCSONLY/tracker/docs"
git -C "$REPO_DOCSONLY" init -q
git -C "$REPO_DOCSONLY" config user.email probe@example.invalid
git -C "$REPO_DOCSONLY" config user.name probe
echo "doc" >"$REPO_DOCSONLY/tracker/docs/doc-11 - Theme Doc.md"
git -C "$REPO_DOCSONLY" add -A
git -C "$REPO_DOCSONLY" commit -qm init
git -C "$REPO_DOCSONLY" update-ref refs/remotes/origin/main HEAD
run_hook "$REPO_DOCSONLY" 'gh pr create --body "Closes TASK-99999 and tracked in doc-99999."'
assert_blocks "empty tasks listing skips task id but doc id still blocks" "doc-99999"

# ---- Case 20: prose "--body-file" inside an inline --body → still scans -----
# The --body-file extraction runs over the WHOLE command, so prose naming the
# flag yields a junk path (`for`). An unreadable path must DEGRADE to scanning
# the command text, not abandon the claim scan — this case passed silently
# before that fix.
run_hook "$REPO" 'gh pr create --body "You can pass --body-file for large bodies. Closes TASK-99999."'
assert_blocks "prose --body-file mention still scans inline body" "task-99999"

# ---- Case 21: verb lookbehind — `discloses` is not `closes` -----------------
run_hook "$REPO" 'gh pr create --body "This discloses TASK-99999 to reviewers."'
assert_pass "discloses does not match the closes verb"

# ---- Case 22: id lookbehind — SUBTASK-99999 is not TASK-99999 ---------------
run_hook "$REPO" 'gh pr create --body "Closes SUBTASK-99999 upstream."'
assert_pass "SUBTASK-99999 does not match the TASK id"

# ---- Case 23: id lookbehind must not break wrapper chars -------------------
# The lookbehind sits after the `[\x60*_(\[]*` wrapper class, so a backticked
# id still matches. Uses the UNRESOLVED id so a silently-non-matching pattern
# would show up as a pass rather than hiding behind a resolving id.
run_hook "$REPO" 'gh pr create --body "Closes `TASK-99999`."'
assert_blocks "backticked id still matches through the lookbehind" "task-99999"

# ---- Case 24: >4 chained ids — the fifth is still extracted ----------------
# The `{0,3}` intervening-token window caps one span at ~4 ids; the chain tail
# is what carries the run past it. Only the FIFTH id is unresolved, so a
# missing tail fails open and this case passes instead of blocking.
run_hook "$REPO" 'gh pr create --body "Closes TASK-100, TASK-100, TASK-100, TASK-100, and TASK-99999."'
assert_blocks "fifth chained id is still checked" "task-99999"

# ---- Case 25: colon after the verb (GitHub `Closes: TASK-N` convention) -----
run_hook "$REPO" 'gh pr create --body "Closes: TASK-99999"'
assert_blocks "colon-suffixed claim verb still matches" "task-99999"

# ---- Case 26: id resolution boundary — filename with no space (`task-123.md`)
# A repo storing `tasks/task-123.md` (no `<id> - Title.md` space) must still
# resolve `closes TASK-123`, while `closes TASK-12` against the same listing
# must still block at the digit boundary. Carries a backticked path cite so
# rule 2's claim scan does not flag the closing reference this case is not
# testing.
REPO_NOSPACE="$TMPDIR_PROBE/nospace"
mkdir -p "$REPO_NOSPACE/tasks"
git -C "$REPO_NOSPACE" init -q
git -C "$REPO_NOSPACE" config user.email probe@example.invalid
git -C "$REPO_NOSPACE" config user.name probe
echo "task" >"$REPO_NOSPACE/tasks/task-123.md"
git -C "$REPO_NOSPACE" add -A
git -C "$REPO_NOSPACE" commit -qm init
git -C "$REPO_NOSPACE" update-ref refs/remotes/origin/main HEAD
CLAIM_ACK_SEQ=$((CLAIM_ACK_SEQ + 1))
# shellcheck disable=SC2016
OUT=$(jq -n --arg c 'gh pr create --body "closes TASK-123 (see `tasks/task-123.md`)."' '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$REPO_NOSPACE" && SYG_PR_BODY_TASK_PATHS="tasks" SYG_PR_BODY_ACK_FILE="$TMPDIR_PROBE/claim-ack-seq-$CLAIM_ACK_SEQ" bash "$HOOK") 2>&1)
RC=$?
assert_pass "no-space task-123.md filename resolves closes TASK-123"
CLAIM_ACK_SEQ=$((CLAIM_ACK_SEQ + 1))
# shellcheck disable=SC2016
OUT=$(jq -n --arg c 'gh pr create --body "closes TASK-12 (see `tasks/task-12.md`)."' '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$REPO_NOSPACE" && SYG_PR_BODY_TASK_PATHS="tasks" SYG_PR_BODY_ACK_FILE="$TMPDIR_PROBE/claim-ack-seq-$CLAIM_ACK_SEQ" bash "$HOOK") 2>&1)
RC=$?
assert_blocks "TASK-12 prefix against task-123.md still blocks at digit boundary" "task-12"

# ============================================================================
# Rule 2 (claim-shape scan) cases (a)-(h)
# ============================================================================

# ---- Case a: uncited count claim blocks, then an identical retry passes ----
ACK_A="$TMPDIR_PROBE/claim-ack-case-a"
BODY_FILE_A="$TMPDIR_PROBE/body-claim-count.txt"
echo "This fixes all 4 call sites." >"$BODY_FILE_A"
run_hook_fixed_ack "$ACK_A" "$REPO" "gh pr create --base develop --body-file $BODY_FILE_A"
assert_blocks "uncited count line blocks (rule 2)" "all 4 call sites"
if [[ "$OUT" == *"A retry proceeds"* ]]; then
  echo "ok: uncited count line blocks (rule 2) message contains 'A retry proceeds'"
else
  echo "FAIL: uncited count line blocks (rule 2) message does not contain 'A retry proceeds'"
  fail=1
fi
if [[ "$OUT" == *"A cite without"* ]]; then
  echo "ok: claim banner names the backticked-cite rule ('A cite without')"
else
  echo "FAIL: claim banner does not name the backticked-cite rule ('A cite without')"
  fail=1
fi
if [[ "$OUT" == *"Preflight: pr-body-check"* ]]; then
  echo "ok: claim banner names the preflight by name (Preflight: pr-body-check)"
else
  echo "FAIL: claim banner does not name the preflight by name (Preflight: pr-body-check)"
  fail=1
fi
if [[ "$OUT" == *"pr-body-ref-gate.sh"* ]]; then
  echo "FAIL: claim banner prints the hook's own path (pr-body-ref-gate.sh)"
  printf '     got: %s\n' "$OUT"
  fail=1
else
  echo "ok: claim banner does not print the hook's own path"
fi
run_hook_fixed_ack "$ACK_A" "$REPO" "gh pr create --base develop --body-file $BODY_FILE_A"
assert_pass "identical retry with the same ack file passes"

# ---- Case b: the same count claim, cited with a backticked grep → pass -----
BODY_FILE_B="$TMPDIR_PROBE/body-claim-count-cited.txt"
echo 'This fixes all 4 call sites (see `grep -rn fooBar src/`).' >"$BODY_FILE_B"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_B"
assert_pass "count line cited with a backticked grep passes on first try"

# ---- Case c: a hedged claim line passes ------------------------------------
BODY_FILE_C="$TMPDIR_PROBE/body-claim-hedged.txt"
echo "This updates every caller — not verified." >"$BODY_FILE_C"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_C"
assert_pass "hedged claim line passes"

# ---- Case d: closing reference to a RESOLVING task, no Acceptance heading --
# Rule 1 passes (TASK-100 resolves); rule 2 fires on the bare closing claim.
BODY_FILE_D="$TMPDIR_PROBE/body-claim-closes-no-accept.txt"
echo "Closes TASK-100." >"$BODY_FILE_D"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_D"
assert_blocks "closing reference with no Acceptance heading blocks (rule 2)" "Closes TASK-100."

# ---- Case e: same body plus an Acceptance heading → pass -------------------
BODY_FILE_E="$TMPDIR_PROBE/body-claim-closes-with-accept.txt"
printf 'Closes TASK-100.\n\n## Acceptance\n- done\n' >"$BODY_FILE_E"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_E"
assert_pass "closing reference exempted by an Acceptance heading"

# ---- Case f: gh api PATCH form with an uncited claim blocks ----------------
BODY_FILE_F="$TMPDIR_PROBE/body-claim-patch.txt"
echo "This is guaranteed to work." >"$BODY_FILE_F"
run_hook "$REPO" "gh api -X PATCH repos/o/r/pulls/12 -F body=@$BODY_FILE_F"
assert_blocks "gh api PATCH form with an uncited claim blocks" "guaranteed"

# ---- Case g: a claim inside a fenced code block is skipped -----------------
BODY_FILE_G="$TMPDIR_PROBE/body-claim-fenced.txt"
printf '```\nThis is guaranteed to always work.\n```\n' >"$BODY_FILE_G"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_G"
assert_pass "claim inside a fenced code block is skipped"

# ---- Case h: an unwritable claim-ack file fails open -----------------------
# `chmod 500` does not make a directory unwritable for root (root ignores
# directory write permission bits), so this case has no meaningful assertion
# to run under a root runner — skip it there rather than asserting a
# guarantee the fixture can't actually produce.
if [ "$(id -u)" -eq 0 ]; then
  echo "skip: unwritable-ack case needs a non-root runner"
else
  NO_WRITE_DIR="$TMPDIR_PROBE/no-write-dir"
  mkdir -p "$NO_WRITE_DIR"
  chmod 500 "$NO_WRITE_DIR"
  BODY_FILE_H="$TMPDIR_PROBE/body-claim-unwritable.txt"
  echo "This is guaranteed to work." >"$BODY_FILE_H"
  OUT=$(jq -n --arg c "gh pr create --base develop --body-file $BODY_FILE_H" '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$REPO" && SYG_PR_BODY_ACK_FILE="$NO_WRITE_DIR/ack" bash "$HOOK") 2>&1)
  RC=$?
  assert_pass "unwritable claim-ack file fails open"
  if [[ "$OUT" != *"failing open"* ]]; then
    echo "FAIL: expected a fail-open message on stderr"
    printf '     got: %s\n' "$OUT"
    fail=1
  else
    echo "ok: fail-open message present on stderr"
  fi
  chmod 700 "$NO_WRITE_DIR" 2>/dev/null || true
fi

# ---- Case i: colon-suffixed closing reference, no Acceptance heading ------
BODY_FILE_I2="$TMPDIR_PROBE/body-claim-colon-closes-no-accept.txt"
echo "Closes: TASK-100." >"$BODY_FILE_I2"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_I2"
assert_blocks "colon-suffixed closing reference with no Acceptance heading blocks (rule 2)" "Closes: TASK-100."

# ---- Case j: colon-suffixed closing reference, with Acceptance heading ----
BODY_FILE_J="$TMPDIR_PROBE/body-claim-colon-closes-with-accept.txt"
printf 'Closes: TASK-100.\n\n## Acceptance\n- done\n' >"$BODY_FILE_J"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_J"
assert_pass "colon-suffixed closing reference exempted by an Acceptance heading"

# ---- Case k: gh api PATCH form's lowercase -f body=@path is a LITERAL -----
# `-f`/`--raw-field` sends a literal string, so the body scanned is the text
# `@<path>`, which carries no claim; the file itself is never read. The
# fixture file still holds a claim so this case genuinely proves the file is
# not read (a false pass here would hide behind an empty fixture).
BODY_FILE_K="$TMPDIR_PROBE/body-claim-patch-lowercase-f.txt"
echo "This is guaranteed to work." >"$BODY_FILE_K"
run_hook "$REPO" "gh api -X PATCH repos/o/r/pulls/12 -f body=@$BODY_FILE_K"
assert_pass "gh api PATCH form's lowercase -f body=@path is a literal string, not a file ref"

# ---- Case k2: gh api PATCH form's -f body=<text> is an inline raw field ---
# An inline raw-field string still reaches rule 2.
run_hook "$REPO" 'gh api -X PATCH repos/o/r/pulls/12 -f body="all 4 call sites"'
assert_blocks "gh api PATCH form's -f body=<text> reaches rule 2" "all 4 call sites"

# ---- Case l: a nested blockquote line is skipped ---------------------------
BODY_FILE_L="$TMPDIR_PROBE/body-claim-nested-quote.txt"
echo ">> all 4 call sites" >"$BODY_FILE_L"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_L"
assert_pass "nested blockquote line is skipped"

# ---- Case m: an Acceptance heading inside a fenced block does not count ----
# The heading lives inside a fence, so has_acceptance must stay 0 — the bare
# closing reference after the fence is then unexempted and blocks.
BODY_FILE_M="$TMPDIR_PROBE/body-claim-fenced-acceptance.txt"
printf '```\n## Acceptance\n```\nCloses TASK-100\n' >"$BODY_FILE_M"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_M"
assert_blocks "fenced Acceptance heading does not exempt the closing reference" "Closes TASK-100"

# ---- Case n: `gh pr edit --body-file` pins rule-2 coverage for that family -
# The `gh api` family is already covered above (case f); this pins `gh pr
# edit --body-file`.
BODY_FILE_N="$TMPDIR_PROBE/body-claim-pr-edit-file.txt"
echo "This fixes all 4 call sites." >"$BODY_FILE_N"
run_hook "$REPO" "gh pr edit 12 --body-file $BODY_FILE_N"
assert_blocks "gh pr edit --body-file uncited claim blocks (rule 2)" "all 4 call sites"

# ---- Case o: `myops pr-edit --body-file` pins rule-2 coverage --------------
BODY_FILE_O="$TMPDIR_PROBE/body-claim-ops-pr-edit-file.txt"
echo "This fixes all 4 call sites." >"$BODY_FILE_O"
run_hook_extra "myops pr-edit" "$REPO" "myops pr-edit 12 --body-file $BODY_FILE_O"
assert_blocks "myops pr-edit --body-file uncited claim blocks (rule 2)" "all 4 call sites"

# ---- Case p: an INDENTED Acceptance heading still exempts a closing ref ----
# Mirrors the main loop's own leading-whitespace-tolerant heading skip.
BODY_FILE_P="$TMPDIR_PROBE/body-claim-indented-acceptance.txt"
printf 'Closes TASK-100.\n\n  ## Acceptance\n- done\n' >"$BODY_FILE_P"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_P"
assert_pass "indented Acceptance heading still exempts the closing reference"

# ============================================================================
# Rule 2 correction cases (i)-(iii): rule 2 scans ONLY the parsed PR body
# text (extract_pr_body), never the raw command string; and a heading line
# is a section label, not a claim.
# ============================================================================

# ---- Case i: a claim word in --title does not reach rule 2 (correction 1) --
BODY_FILE_I="$TMPDIR_PROBE/body-claim-title-only.txt"
echo "This is a clean description." >"$BODY_FILE_I"
run_hook "$REPO" "gh pr create --base develop --title \"fix: never retry on 4xx\" --body-file $BODY_FILE_I"
assert_pass "title-only claim word (never) does not reach rule 2"

# ---- Case ii: a bare 'verified' HEADING is not a claim (correction 2) ------
BODY_FILE_II="$TMPDIR_PROBE/body-claim-heading-only.txt"
printf 'Some intro line.\n\n## Verified, and how\n\nThis is normal text.\n' >"$BODY_FILE_II"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_II"
assert_pass "verified-only heading line is not a claim (rule 2)"

# ---- Case iii: an inline --body (no --body-file) still reaches rule 2 -----
ACK_III="$TMPDIR_PROBE/claim-ack-case-iii"
run_hook_fixed_ack "$ACK_III" "$REPO" 'gh pr create --base develop --body "all 4 call sites"'
assert_blocks "inline --body claim reaches rule 2" "all 4 call sites"
run_hook_fixed_ack "$ACK_III" "$REPO" 'gh pr create --base develop --body "all 4 call sites"'
assert_pass "identical inline-body retry with the same ack file passes"

# ---- Case q: gh api PATCH form's uppercase -F body="text" is inline text --
# `-F`/`--field` sends a literal string unless the value starts with `@`; a
# quoted, non-`@` value reaches rule 2 the same as `-f`.
run_hook "$REPO" 'gh api -X PATCH repos/o/r/pulls/12 -F body="all 4 call sites"'
assert_blocks "-F body= literal on the PATCH form reaches rule 2" "all 4 call sites"

# ---- Case r: a lowercase '## acceptance' heading still exempts a closing ref
BODY_FILE_R="$TMPDIR_PROBE/body-claim-lowercase-acceptance.txt"
printf 'Closes TASK-100.\n\n## acceptance\n- done\n' >"$BODY_FILE_R"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_R"
assert_pass "lowercase acceptance heading exempts the closing reference"

# ---- Case s: a backticked yarn command counts as a cite --------------------
# The command itself carries no `/` or `:`, so only the widened command
# alternative — not the path alternative — exempts this line.
BODY_FILE_S="$TMPDIR_PROBE/body-claim-yarn-cite.txt"
printf 'All 4 call sites updated; `yarn test` passes.\n' >"$BODY_FILE_S"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_S"
assert_pass "backticked yarn command counts as a cite"

# ---- Case t: -XPATCH concatenated form reaches rule 2 ----------------------
run_hook "$REPO" 'gh api -XPATCH repos/o/r/pulls/12 -F body="all 4 call sites"'
assert_blocks "-XPATCH concatenated form reaches rule 2" "all 4 call sites"

# ---- Case u: --field body= spelling reaches rule 2 --------------------------
run_hook "$REPO" 'gh api -X PATCH repos/o/r/pulls/12 --field body="all 4 call sites"'
assert_blocks "--field body= on the PATCH form reaches rule 2" "all 4 call sites"

# ---- Case v: a claim inside an INDENTED fenced block is skipped ------------
# Mirrors case g, but the fence markers themselves are indented under a list
# item — the fence toggle must key off the line with leading whitespace
# stripped, not the raw line, or the fence never closes and the claim inside
# it is scanned.
BODY_FILE_V="$TMPDIR_PROBE/body-claim-indented-fence.txt"
printf '  ```\n  all 4 call sites\n  ```\n' >"$BODY_FILE_V"
run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_V"
assert_pass "claim inside an indented fenced block is skipped"

# ---- Case w: claim scan fails open when sha256sum yields an EMPTY hash ----
# Without a hash there is no ack key, so the scan fails open rather than
# sharing one key across every body for the rest of the day.
# The shim below is an executable that exits non-zero, so `command -v` still
# FINDS it and the missing-binary branch is not the one exercised here — what
# runs is the empty-hash guard two lines below it. run_hook_with_path PREPENDS
# the shim dir onto the existing PATH, and a prepended dir cannot hide a binary
# from `command -v`, so the missing-binary branch is out of reach of THIS
# technique — reaching it would take replacing PATH outright with a directory
# that omits sha256sum. Both branches take the same `return 0`, so this case is
# the coverage for that behaviour either way.
SHA_SHIM_DIR="$TMPDIR_PROBE/sha-shim"
mkdir -p "$SHA_SHIM_DIR"
printf '#!/bin/bash\nexit 127\n' >"$SHA_SHIM_DIR/sha256sum"
chmod +x "$SHA_SHIM_DIR/sha256sum"
run_hook_with_path "$SHA_SHIM_DIR" "$REPO" 'gh pr create --base develop --body "all 4 call sites"'
assert_pass "claim scan fails open when sha256sum yields an empty hash"

# ---- Case x: CONTROL for cases y and z below -------------------------------
# The three cases here are one group: same endpoint, same `-f`, same inline
# value, same claim text. Only this one blocks; y and z each vary exactly ONE
# property from it and document a fail-open miss. Case f is NOT usable as that
# control — it passes the body by FILE reference (`-F body=@path`), so it
# differs from y and z in two properties at once, and a control that varies two
# properties cannot attribute a pass to the gap under test.
# Case k2 above is this exact shape already — same flag, same quoting, same
# PATCH form, differing only in body text. This case exists so the three-case
# group shares ONE claim string, which is what makes the single varied property
# visible at a glance.
run_hook "$REPO" 'gh api -X PATCH repos/o/r/pulls/12 -f body="This is guaranteed to work."'
assert_blocks "inline -f body= on the PATCH form blocks (control for the two gap cases below)" "guaranteed"

# ---- Case y: a whole-token-quoted field argument is a fail-open MISS -------
# Varies ONE property from case x: where the quote sits (`-f "body=…"` rather
# than `-f body="…"`). Documents a KNOWN GAP, not a desired behaviour — the
# required-flag check matches `body=` only where it directly follows the flag's
# whitespace, so a leading quote makes the hook exit before either rule runs.
# Behind that sits a second layer — extract_pr_body's inline-value patterns
# anchor the same way — so closing only the flag check leaves this case passing.
run_hook "$REPO" 'gh api -X PATCH repos/o/r/pulls/12 -f "body=This is guaranteed to work."'
assert_pass "whole-token-quoted -f \"body=…\" is a documented fail-open miss"

# ---- Case z: a shell-variable PR number is a fail-open MISS ----------------
# Varies ONE property from case x: the PR number, literal `12` becoming `$N`.
# Also a KNOWN GAP rather than a desired behaviour — IS_PATCH_PR_API anchors on
# `pulls/[0-9]+` against the unexpanded command text, so `pulls/$N` is never
# recognized as the PATCH family. Single-quoted here so `$N` stays literal in
# the command string the hook receives.
run_hook "$REPO" 'gh api -X PATCH repos/o/r/pulls/$N -f body="This is guaranteed to work."'
assert_pass "shell-variable PR number is a documented fail-open miss"

# ---- Case aa: early-sorting id on a listing past the pipe buffer -----------
# The resolver feeds the whole tracker listing into grep through a pipe. With
# `grep -q` the consumer exits on the first match while `printf` still has
# bytes to write, `printf` dies of SIGPIPE, and `set -o pipefail` turns a
# MATCH into a failed pipeline — so a resolvable id is reported MISSING. This
# case is the regression pin for the drained form.
#
# The fixture size was MEASURED against the `-q` resolver rather than guessed,
# 20 runs per size: 27 KB listing -> 0/20 blocked; 90 KB (about the real
# repo's own listing) -> 1/20, which is the roughly-1-percent rate that made
# this so hard to reproduce in the field; 112 KB -> 20/20; 144 KB -> 20/20 on
# two independent trials. make_repo_large builds the 144 KB size, past the
# knee with margin, so restoring `-q` reddens this case on the FIRST run
# instead of probabilistically. The ten runs below cost well under a second.
#
# The body says "Filed as" rather than "Closes" for a reason unrelated to this
# gate: "Closes TASK-100 …" is itself an uncited claim-shaped line, so it is
# blocked by the claim-shape rule before the reference resolver ever runs, and
# could never pass regardless of the pipeline fix. Case 1 uses the same shape.
REPO_LARGE=$(make_repo_large large)
large_rc=0
large_out=""
for _ in $(seq 1 10); do
  run_hook "$REPO_LARGE" 'gh pr create --base develop --title "feat: x" --body "Filed as TASK-100 for the follow-up."'
  if [ "$RC" != 0 ]; then
    large_rc="$RC"
    large_out="$OUT"
    break
  fi
done
RC="$large_rc"
OUT="$large_out"
assert_pass "early-sorting TASK-100 resolves on a past-the-pipe-buffer listing (10 runs)"

# ---- Case bb: the drain must not turn a genuine miss into a pass -----------
# Same large fixture, an id that is genuinely absent from the listing.
# Draining changes only WHICH process reports the pipeline's status, never
# whether the id matched; this assertion is what pins that, so it needs no
# canary of its own.
run_hook "$REPO_LARGE" 'gh pr create --base develop --title "feat: x" --body "Filed as TASK-99999 for the follow-up."'
assert_blocks "unresolved id on a past-the-pipe-buffer listing still blocks" "task-99999"

# ---- Case cc: the doc resolver is the same pipeline, so it gets the same pin
# The doc branch runs its own copy of the resolver pipeline over DOC_LIST and
# is vulnerable to exactly the same SIGPIPE race. Without this case the doc
# fix would be covered only by symmetry with the task fix — restoring `-q` on
# the doc line alone would redden nothing — so the same large fixture carries
# a past-the-buffer doc listing with doc-11 sorting to the top of it.
doc_rc=0
doc_out=""
for _ in $(seq 1 10); do
  run_hook "$REPO_LARGE" 'gh pr create --base develop --title "feat: x" --body "Filed as doc-11 for the follow-up."'
  if [ "$RC" != 0 ]; then
    doc_rc="$RC"
    doc_out="$OUT"
    break
  fi
done
RC="$doc_rc"
OUT="$doc_out"
assert_pass "early-sorting doc-11 resolves on a past-the-pipe-buffer doc listing (10 runs)"

# ---- Case dd: an Acceptance heading on a body past the pipe buffer ---------
# The acceptance-heading detector feeds the WHOLE unfenced body into grep. The
# heading is line 1 here, so with `-q` the consumer exits immediately while
# printf still has ~160 KB to write; printf dies of SIGPIPE, pipefail reports
# the match as a failure, has_acceptance stays 0, and the `Closes TASK-100.`
# line loses the exemption an Acceptance heading is supposed to grant — the
# gate blocks a body that should pass. The drained form is what makes this
# pass. This pipeline has its own knee, measured separately from case aa's:
# 112 KB -> 0/20 runs raced, 128 KB -> 20/20. The fixture is ~160 KB, past it.
# The filler is a few very wide lines rather than many narrow ones on purpose:
# the race needs BYTES past the pipe buffer, while the claim scan's cost is per
# LINE, so wide-and-few keeps this case an order of magnitude cheaper.
BODY_FILE_DD="$TMPDIR_PROBE/body-dd.md"
{
  echo '## Acceptance'
  echo 'Closes TASK-100.'
  dd_pad=$(printf 'x %.0s' {1..4000})
  dd_i=0
  while [ "$dd_i" -lt 20 ]; do
    echo "$dd_pad"
    dd_i=$((dd_i + 1))
  done
} >"$BODY_FILE_DD"
dd_rc=0
dd_out=""
for _ in $(seq 1 5); do
  run_hook "$REPO" "gh pr create --base develop --body-file $BODY_FILE_DD"
  if [ "$RC" != 0 ]; then
    dd_rc="$RC"
    dd_out="$OUT"
    break
  fi
done
RC="$dd_rc"
OUT="$dd_out"
assert_pass "Acceptance heading exempts the closing reference on a past-the-pipe-buffer body (5 runs)"

# ---- Case ee: command-family detection on a command past the pipe buffer ---
# The `gh … pr create|edit` detector greps the whole DECODED COMMAND, and an
# inline --body makes that command as large as the body. `gh pr create` sits
# at byte 0, so with `-q` grep exits at once, printf dies of SIGPIPE, and the
# negated pipeline reads as "not a PR command" — the gate exits 0 and fails
# OPEN on a body carrying an unresolvable id. Drained, it blocks every run.
#
# This pipeline's knee was measured separately from case aa's and sits higher:
# 112 KB -> 0/20 runs raced, 120 KB -> 1/20, 128 KB -> 20/20 on two trials.
# The fixture is ~144 KB, past that with margin, so restoring `-q` reddens
# this case on the FIRST run. The command reaches the hook from a FILE rather
# than an argument: one argv entry is capped at 128 KB, which is BELOW this
# pipeline's knee, so an argument-passed command could never be deterministic.
CMD_FILE_EE="$TMPDIR_PROBE/cmd-ee.txt"
{
  printf '%s' 'gh pr create --base develop --title "feat: x" --body "Filed as TASK-99999 for the follow-up.'
  ee_pad=$(printf 'x %.0s' {1..4000})
  ee_i=0
  while [ "$ee_i" -lt 18 ]; do
    printf '\n%s' "$ee_pad"
    ee_i=$((ee_i + 1))
  done
  printf '%s' '"'
} >"$CMD_FILE_EE"
ee_rc=0
ee_out=""
for _ in $(seq 1 5); do
  run_hook_cmd_file "$REPO" "$CMD_FILE_EE"
  if [ "$RC" = 0 ]; then
    ee_rc="$RC"
    ee_out="$OUT"
    break
  fi
  ee_rc="$RC"
  ee_out="$OUT"
done
RC="$ee_rc"
OUT="$ee_out"
assert_blocks "unresolved id still detected on a past-the-pipe-buffer command (5 runs)" "task-99999"

# ---- Case ff: heredoc --body reaches rule 2 --------------------------------
# `extract_pr_body`'s inline ladder runs grep with `-z` (and `head -zn1 |
# tr -d '\0'`) so `[^"]*` spans newlines across the dominant
# `--body "$(cat <<'EOF' … EOF)"` heredoc shape.
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --body "$(cat <<'\''EOF'\''
This fixes all 4 call sites.
EOF
)"'
assert_blocks "heredoc --body claim reaches rule 2" "all 4 call sites"

# ---- Case gg: multi-line quoted --body reaches rule 2 ----------------------
run_hook "$REPO" 'gh pr create --body "Adds a thing.
All 4 call sites updated."'
assert_blocks "multi-line quoted --body claim reaches rule 2" "All 4 call sites"

# ---- Case hh: ack append trims stale (non-today) date lines ----------------
ACK_TRIM="$TMPDIR_PROBE/claim-ack-trim"
STALE_KEY="1999-12-31:0000000000000000000000000000000000000000000000000000000000000000"
printf '%s\n' "$STALE_KEY" >"$ACK_TRIM"
run_hook_fixed_ack "$ACK_TRIM" "$REPO" 'gh pr create --base develop --body "This fixes all 4 call sites."'
assert_blocks "claim block with pre-populated stale ack file blocks (rule 2)" "all 4 call sites"
TODAY_UTC=$(date -u +%F)
if grep -qE "^${TODAY_UTC}:" "$ACK_TRIM" 2>/dev/null && ! grep -qF "$STALE_KEY" "$ACK_TRIM" 2>/dev/null; then
  echo "ok: today's ack key written and stale date line trimmed"
else
  echo "FAIL: expected today's key written and stale line removed in $ACK_TRIM (got: $(tr '\n' ' ' <"$ACK_TRIM" 2>/dev/null))"
  fail=1
fi

# ---- Case ii: symlinked ack file fails closed without writing through link -
ACK_SYM_TARGET="$TMPDIR_PROBE/claim-ack-sym-target"
ACK_SYM_LINK="$TMPDIR_PROBE/claim-ack-sym-link"
printf 'untouched\n' >"$ACK_SYM_TARGET"
ln -s "$ACK_SYM_TARGET" "$ACK_SYM_LINK"
run_hook_fixed_ack "$ACK_SYM_LINK" "$REPO" 'gh pr create --base develop --body "This fixes all 4 call sites."'
assert_blocks "symlinked ack file fails closed with symlink warning" "symlink"
if [ "$(cat "$ACK_SYM_TARGET")" = "untouched" ]; then
  echo "ok: symlink target was not written through"
else
  echo "FAIL: symlink target was modified: $(cat "$ACK_SYM_TARGET")"
  fail=1
fi

# ---- Case jj: heredoc --body with inner '"' does not truncate before claim -
# The plain `-z` `[^"]*` inline capture stops at the first literal `"` inside
# the heredoc (`"retry"` on line 1), dropping every later line before rule 2
# sees it. The TAG-aware heredoc pass captures through the closing EOF line,
# and a quote-bearing heredoc with no claim line still passes cleanly.
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --body "$(cat <<'\''EOF'\''
Hedges the "retry" path.
All 4 call sites updated.
EOF
)"'
assert_blocks "heredoc --body with inner double quote still reaches rule 2 on later line" "All 4 call sites"
# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --body "$(cat <<'\''EOF'\''
Hedges the "retry" path.
EOF
)"'
assert_pass "heredoc --body with inner double quote and no claim passes"

# ---- Case kk: SYG_PR_BODY_CLAIM_SCAN=0 skips rule 2, keeps rule 1 ----------
CLAIM_ACK_SEQ=$((CLAIM_ACK_SEQ + 1))
OUT=$(jq -n --arg c 'gh pr create --base develop --body "This fixes all 4 call sites."' '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$REPO" && SYG_PR_BODY_CLAIM_SCAN=0 SYG_PR_BODY_ACK_FILE="$TMPDIR_PROBE/claim-ack-seq-$CLAIM_ACK_SEQ" bash "$HOOK") 2>&1)
RC=$?
assert_pass "SYG_PR_BODY_CLAIM_SCAN=0 skips rule 2 on a count-claim body"
CLAIM_ACK_SEQ=$((CLAIM_ACK_SEQ + 1))
OUT=$(jq -n --arg c 'gh pr create --base develop --body "Filed as TASK-99999 for the follow-up."' '{tool_name:"Bash",tool_input:{command:$c}}' | (cd "$REPO" && SYG_PR_BODY_CLAIM_SCAN=0 SYG_PR_BODY_ACK_FILE="$TMPDIR_PROBE/claim-ack-seq-$CLAIM_ACK_SEQ" bash "$HOOK") 2>&1)
RC=$?
assert_blocks "SYG_PR_BODY_CLAIM_SCAN=0 still blocks an unresolved tracker ref (rule 1)" "task-99999"

# ---- Case ll: numeric claim shapes in PR body (EXTRA only) + hedges ---------
run_hook "$REPO" 'gh pr create --base develop --body "Suite time drops from 135 s to 54 s."'
assert_blocks "uncited duration numeric claim (135 s to 54 s) blocks (rule 2)" "135 s to 54 s"

run_hook "$REPO" 'gh pr create --base develop --body "Cold run takes 135.5 s."'
assert_blocks "uncited decimal duration numeric claim (135.5 s) blocks (rule 2)" "135.5 s"

run_hook "$REPO" 'gh pr create --base develop --body "Cuts the payload by 40%."'
assert_blocks "uncited percentage numeric claim (40%) blocks (rule 2)" "40%"

run_hook "$REPO" 'gh pr create --base develop --body "3x faster on the real set."'
assert_blocks "uncited ratio numeric claim (3x) blocks (rule 2)" "3x faster"

run_hook "$REPO" 'gh pr create --base develop --body "3× faster on the real set."'
assert_blocks "uncited unicode ratio numeric claim (3×) blocks (rule 2)" "3× faster"

run_hook "$REPO" 'gh pr create --base develop --body "Scans 380 transcripts."'
assert_blocks "uncited counted-noun numeric claim (380 transcripts) blocks (rule 2)" "380 transcripts"

run_hook "$REPO" 'gh pr create --base develop --body "Trims 12 KiB across 8 probes in 250 ms."'
assert_blocks "uncited byte-size/probe/ms numeric claim blocks (rule 2)" "12 KiB"

run_hook "$REPO" 'gh pr create --base develop --body "Adds the cache layer.\n\nCo-Authored-By: Qwen 4 35B-A3B <noreply@example.com>"'
assert_pass "model size in an attribution footer (35B-A3B) is not a counted-bytes claim"

run_hook "$REPO" 'gh pr create --base develop --body "Runs on Gemma 4 12B (local)."'
assert_pass "model size in prose (Gemma 4 12B) is not a counted-bytes claim"

run_hook "$REPO" 'gh pr create --base develop --body "Each record grows by 512 b."'
assert_blocks "uncited bare-b byte count (512 b) blocks (rule 2)" "512 b"

run_hook "$REPO" 'gh pr create --base develop --body "Each record grows by 3 bytes."'
assert_blocks "uncited spelled-out byte count (3 bytes) blocks (rule 2)" "3 bytes"

run_hook "$REPO" 'gh pr create --base develop --body "Covers 8 probes on the new runner."'
assert_blocks "uncited probe-count numeric claim (8 probes) blocks (rule 2)" "8 probes"

run_hook "$REPO" 'gh pr create --base develop --body "Cold start takes 250 ms."'
assert_blocks "uncited ms duration numeric claim (250 ms) blocks (rule 2)" "250 ms"

run_hook "$REPO" 'gh pr create --base develop --body "Suite time drops from 135 s to 54 s (see the #371 commit body)."'
assert_blocks "prose-source pointer on a numeric claim is not a checkable cite (blocks)" "135 s to 54 s"

run_hook "$REPO" 'gh pr create --base develop --body "We underestimated the queue by 40%."'
assert_blocks "nested word underestimated does not exempt a numeric claim (40%)" "40%"

# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --base develop --body "Suite time drops from 135 s to 54 s (`bash tests/run-probes.sh -j 4`)."'
assert_pass "numeric claim with a backticked command cite passes"

# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --base develop --body "Scans 380 transcripts (`plugins/seyag/hooks/pr-body-ref-gate.sh:1055`)."'
assert_pass "numeric claim with a file:line cite passes"

run_hook "$REPO" 'gh pr create --base develop --body "Suite time drops from 135 s to 54 s — not verified."'
assert_pass "numeric claim with a not verified hedge passes"

run_hook "$REPO" 'gh pr create --base develop --body "Suite time drops from 135 s to 54 s — not re-measured."'
assert_pass "numeric claim with a not re-measured hedge passes"

run_hook "$REPO" 'gh pr create --base develop --body "Cuts the payload by 40% (estimated)."'
assert_pass "numeric claim with an estimated hedge passes"

run_hook "$REPO" 'gh pr create --base develop --body "Release 0.3.205."'
assert_pass "version string (0.3.205) is not flagged as a numeric claim"

run_hook "$REPO" 'gh pr create --base develop --body "Follows #371."'
assert_pass "issue/PR ref (#371) is not flagged as a numeric claim"

run_hook "$REPO" 'gh pr create --base develop --body "Merged 2026-11-24 at 13:50Z."'
assert_pass "date (2026-11-24) and clock time (13:50Z) are not flagged as numeric claims"

run_hook "$REPO" 'gh pr create --base develop --body "Covers TASK-56 with 5bit tokens in a 3x2 grid and item 42."'
assert_pass "task id (TASK-56), 5bit, 3x2, and bare number (42) stay unmatched by the trailing guard"

run_hook "$REPO" 'gh pr create --base develop --body "Rename 3x_grid to grid."'
assert_pass "underscore after a ratio token (3x_grid) is not flagged as a numeric claim"

# ============================================================================
# --check <body-file> preflight cases
# ============================================================================

# ---- Case check-1: clean file → exit 0 -------------------------------------
CHECK_CLEAN="$TMPDIR_PROBE/check-clean.md"
echo "Adds a thing. No refs or claims here." >"$CHECK_CLEAN"
run_check "$REPO" --check "$CHECK_CLEAN"
assert_pass "--check on a clean file exits 0"

# ---- Case check-2: unresolved-ref file → exit 2 with task-99999 ------------
CHECK_UNRESOLVED="$TMPDIR_PROBE/check-unresolved.md"
echo "Filed as TASK-99999 for the follow-up." >"$CHECK_UNRESOLVED"
run_check "$REPO" --check "$CHECK_UNRESOLVED"
assert_blocks "--check on an unresolved-ref file exits 2" "task-99999"

# ---- Case check-3: uncited-claim file → exit 2, ack path NOT created -------
CHECK_CLAIM="$TMPDIR_PROBE/check-claim.md"
echo "This fixes all 4 call sites." >"$CHECK_CLAIM"
run_check "$REPO" --check "$CHECK_CLAIM"
assert_blocks "--check on an uncited-claim file exits 2" "all 4 call sites"
if [[ "$OUT" == *"A retry proceeds"* ]]; then
  echo "FAIL: --check output contains 'A retry proceeds'"
  fail=1
elif [[ "$OUT" != *"--check never acks a body"* ]]; then
  echo "FAIL: --check output does not contain '--check never acks a body'"
  fail=1
else
  echo "ok: --check output is correct"
fi
if [ -e "$LAST_CHECK_ACK_FILE" ]; then
  echo "FAIL: --check must not create or write the ack file ($LAST_CHECK_ACK_FILE)"
  fail=1
else
  echo "ok: --check did not create the ack file"
fi

# ---- Case check-4: missing file → exit 1 -----------------------------------
run_check "$REPO" --check "$TMPDIR_PROBE/no-such-check-file.md"
if [ "$RC" != 1 ]; then
  echo "FAIL [exit=$RC want=1]: --check on a missing file exits 1"
  [ -n "$OUT" ] && printf '     got: %s\n' "$OUT"
  fail=1
else
  echo "ok: --check on a missing file exits 1"
fi

# ---- Case check-4b: usage error (no file argument) → exit 1 ----------------
run_check "$REPO" --check
if [ "$RC" != 1 ]; then
  echo "FAIL [exit=$RC want=1]: --check with no file argument exits 1"
  [ -n "$OUT" ] && printf '     got: %s\n' "$OUT"
  fail=1
else
  echo "ok: --check with no file argument exits 1"
fi

# ---- Case check-5: resolving ref + ## Acceptance heading → exit 0 ----------
CHECK_ACCEPT="$TMPDIR_PROBE/check-accept.md"
printf 'Closes TASK-100.\n\n## Acceptance\n- done\n' >"$CHECK_ACCEPT"
run_check "$REPO" --check "$CHECK_ACCEPT"
assert_pass "--check with resolving ref and Acceptance heading exits 0"

# ============================================================================
# Audit D10 cases: closing verb family, short flags, stdin/substitution, gh api
# ============================================================================

# ---- Section 1: closing keyword family (rule 1 + rule 2) -------------------
for closing_verb in Closes Closed Close Fixes Fixed Fix Resolves Resolved Resolve; do
  run_hook "$REPO" "gh pr create --body \"$closing_verb TASK-99\""
  assert_blocks "$closing_verb TASK-99 blocks with unresolved tracker reference" "unresolved tracker reference"
done

run_hook "$REPO" 'gh pr create --body "Fixes TASK-100 (see `tracker/tasks/task-100 - Real Task.md`)."'
assert_pass "Fixes TASK-100 (resolves) passes rule 1"

run_hook "$REPO" 'gh pr create --body "Prefixes TASK-99 in the output."'
assert_pass "Prefixes TASK-99 does not match rule 1"

run_hook "$REPO" 'gh pr create --body "Leaves an unfixed TASK-99 note."'
assert_pass "unfixed TASK-99 does not match rule 1"

run_hook "$REPO" 'gh pr create --body "fix the flaky near TASK-5"'
assert_pass "fix the flaky near TASK-5 passes rule 1"

run_hook "$REPO" 'gh pr create --body "resolve conflicts, see TASK-5"'
assert_pass "resolve conflicts, see TASK-5 passes rule 1"

run_hook "$REPO" 'gh pr create --body "we fix a bug in TASK-5 code"'
assert_pass "we fix a bug in TASK-5 code passes rule 1"

run_hook "$REPO" 'gh pr create --body "closes the item TASK-99"'
assert_blocks "closes the item TASK-99 blocks under rule 1" "unresolved tracker reference"

run_hook "$REPO" 'gh pr create --body "Fixes TASK-100"'
assert_blocks "Fixes TASK-100 on its own line with no Acceptance heading blocks (rule 2)" "Fixes TASK-100"

run_hook "$REPO" $'gh pr create --body "Fixes TASK-100\n\n## Acceptance\n- done"'
assert_pass "Fixes TASK-100 on its own line is exempt under an Acceptance heading"

run_hook "$REPO" 'gh pr create --body "pre-fix TASK-5 (see `src/x.md`)."'
assert_pass "pre-fix TASK-5 passes rule 1"

# A PR that adds the task file itself still resolves against the base ref
# (origin/main), so `fix: TASK-12` reads as unresolved there — the existing
# behaviour for `closes`.
run_hook "$REPO" 'gh pr create --body "fix: TASK-12 crash"'
assert_blocks "fix: TASK-12 crash blocks on unresolved id" "task-12"

# ---- Section 2: short flags -b and -F on gh pr create|edit -----------------
CLAIM_FILE_D10="$TMPDIR_PROBE/d10-claim.md"
echo "This fixes all 4 call sites." >"$CLAIM_FILE_D10"
CLEAN_FILE_D10="$TMPDIR_PROBE/d10-clean.md"
echo "Adds a thing. No refs or claims here." >"$CLEAN_FILE_D10"
UNRES_FILE_D10="$TMPDIR_PROBE/d10-unresolved.md"
echo "Fixes TASK-99" >"$UNRES_FILE_D10"

run_hook "$REPO" 'gh pr create -b "This fixes all 4 call sites."'
assert_blocks 'gh pr create -b "<claim>" blocks' "all 4 call sites"

run_hook "$REPO" 'gh pr create -b"This fixes all 4 call sites."'
assert_blocks 'gh pr create -b"<claim>" blocks' "all 4 call sites"

run_hook "$REPO" "gh pr create -b 'This fixes all 4 call sites.'"
assert_blocks "gh pr create -b '<claim>' blocks" "all 4 call sites"

run_hook "$REPO" "gh pr edit 7 -F $CLAIM_FILE_D10"
assert_blocks "gh pr edit 7 -F <claim file> blocks" "all 4 call sites"

run_hook "$REPO" "gh pr edit 7 -F$CLAIM_FILE_D10"
assert_blocks "gh pr edit 7 -F<claim file> blocks" "all 4 call sites"

# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create -b "$(cat <<'\''E'\''
Hedges the "retry" path.
This fixes all 4 call sites.
E
)"'
assert_blocks 'gh pr create -b "$(cat <<'\''E'\'' heredoc form blocks' "all 4 call sites"

run_hook "$REPO" "git commit -F $CLAIM_FILE_D10 && gh pr create --fill"
assert_pass "git commit -F <claim file> && gh pr create --fill passes"

run_hook "$REPO" 'gh pr view 7 -b x'
assert_pass "gh pr view 7 -b x passes"

run_hook "$REPO" 'gh pr create -b "Fixes TASK-99"'
assert_blocks 'gh pr create -b "Fixes TASK-99" blocks under rule 1' "unresolved tracker reference"

run_hook "$REPO" $'gh pr create \\\n--title t \\\n-b "This fixes all 4 call sites."'
assert_blocks 'line-continued gh pr create -b "<claim>" blocks' "all 4 call sites"

run_hook "$REPO" $'gh pr create \\\n--title t \\\n-F '"$CLAIM_FILE_D10"
assert_blocks 'line-continued gh pr create -F <claim file> blocks' "all 4 call sites"

run_hook "$REPO" $'cat > x.txt <<\'E\'\ngh pr create -b "This fixes all 4 call sites."\nE'
assert_pass 'prose in a heredoc mentioning gh pr create -b "<claim>" passes (the masked pre-check reads heredoc text as data)'

run_hook "$REPO" $'bash <<\'EOF\'\ngh pr create -t x -b "Closes TASK-99999"\nEOF'
assert_blocks "bash <<'EOF' running gh pr create -b blocks" "task-99999"

run_hook "$REPO" $'cat <<EOF | bash\ngh pr create -t x -b "Closes TASK-99999"\nEOF'
assert_blocks "cat <<EOF | bash running gh pr create -b blocks" "task-99999"

run_hook "$REPO" $'bash <<\'E\'\nsudo gh pr create -b "Closes TASK-99999"\nE'
assert_blocks "bash <<'E' running sudo gh pr create -b blocks" "task-99999"

run_hook "$REPO" $'cat <<EOF | bash\ncommand gh pr create -b "Closes TASK-99999"\nEOF'
assert_blocks "cat <<EOF | bash running command gh pr create -b blocks" "task-99999"

run_hook "$REPO" $'bash <<\'E\'\nGH_X=1 gh pr create -b "Closes TASK-99999"\nE'
assert_blocks "bash <<'E' running GH_X=1 gh pr create -b blocks" "task-99999"

# Discriminating rows: the masked view and the raw grep cannot see a flag inside
# this heredoc, so only argv_has_short_flag lets the pre-check through.
run_hook "$REPO" $'bash <<\'E\'\ngh pr create --title t -b "Closes TASK-99999"\nE'
assert_blocks "bash <<'E' running gh pr create --title t -b blocks (argv scan decides)" "task-99999"

run_hook "$REPO" $'bash <<\'E\'\ngh pr create -t t -b "Closes TASK-99999"\nE'
assert_blocks "bash <<'E' running gh pr create -t t -b blocks (argv scan decides)" "task-99999"

run_hook "$REPO" 'ssh host "gh pr create --title t -b '\''Closes TASK-99999'\''"'
assert_pass 'ssh host "gh pr create --title t -b '\''<claim>'\''" passes as a documented miss'

run_hook "$REPO" 'su -c '\''gh pr create -b "Closes TASK-99999"'\'' someuser'
assert_blocks 'su -c '\''gh pr create -b "<claim>"'\'' someuser blocks' "task-99999"

run_hook "$REPO" 'sg dev -c '\''gh pr create -b "Closes TASK-99999"'\'''
assert_blocks 'sg dev -c '\''gh pr create -b "<claim>"'\'' blocks' "task-99999"

run_hook "$REPO" 'runuser -u alice -c '\''gh pr create -b "Closes TASK-99999"'\'''
assert_blocks 'runuser -u alice -c '\''gh pr create -b "<claim>"'\'' blocks' "task-99999"

run_hook "$REPO" 'script -q -c '\''gh pr create -b "This fixes all 4 call sites."'\'' /dev/null'
assert_blocks 'script -q -c '\''gh pr create -b "<claim>"'\'' /dev/null blocks (rule 2)' "all 4 call sites"

run_hook "$REPO" 'gh pr create --title x '\''-b'\'' "Closes TASK-99999"'
assert_blocks "quoted '-b' blocks on unresolved ref (rule 1)" "task-99999"

run_hook "$REPO" 'gh pr create --title x "-b" "This fixes all 4 call sites."'
assert_blocks 'quoted "-b" blocks on uncited claim (rule 2)' "all 4 call sites"

run_hook "$REPO" "gh pr create --title x '-F' $CLAIM_FILE_D10"
assert_blocks "quoted '-F' reads the file and blocks (rule 2)" "all 4 call sites"

run_hook "$REPO" 'gh pr create --title x "-F" "$TASK544_UNSET_VAR"'
assert_blocks 'quoted "-F" with unset var blocks as unresolvable' "not resolvable"

run_hook "$REPO" 'gh pr create --title x \-b "This fixes all 4 call sites."'
assert_blocks 'escaped \-b blocks on uncited claim (rule 2)' "all 4 call sites"

run_hook "$REPO" 'git checkout -b feat && gh pr create --title x '\''-b'\'' "This fixes all 4 call sites."'
assert_blocks 'git checkout -b && quoted '\''-b'\'' blocks on uncited claim (rule 2)' "all 4 call sites"

run_hook "$REPO" $'gh pr create --title x \'-F\' - <<\'EOF\'\nThis fixes all 4 call sites.\nEOF'
assert_blocks 'quoted '\''-F'\'' - <<'\''EOF'\'' blocks on uncited claim (rule 2)' "all 4 call sites"

run_hook "$REPO" 'gh pr create --title '\''-b'\'' --fill'
assert_pass "quoted '-b' as --title value with --fill passes"

run_hook "$REPO" $'gh\tpr create --title x -b "Closes TASK-99999"'
assert_blocks 'gh<TAB>pr create blocks (rule 1)' "task-99999"

run_hook "$REPO" $'gh pr\tcreate --title x -b "Closes TASK-99999"'
assert_blocks 'gh pr<TAB>create blocks (rule 1)' "task-99999"

run_hook "$REPO" $'gh\tpr\tcreate --title x -b "This fixes all 4 call sites."'
assert_blocks 'gh<TAB>pr<TAB>create blocks (rule 2)' "all 4 call sites"

run_hook "$REPO" $'gh pr\tedit 7 -b "Closes TASK-99999"'
assert_blocks 'gh pr<TAB>edit blocks (rule 1)' "task-99999"

run_hook "$REPO" $'gh\tapi -X PATCH repos/o/r/pulls/1 -f body="Closes TASK-99999"'
assert_blocks 'gh<TAB>api PATCH blocks (rule 1)' "task-99999"

run_hook "$REPO" $'gh pr create --body-file\t- <<\'E\'\nThis fixes all 4 call sites.\nE'
assert_blocks 'gh pr create --body-file<TAB>- heredoc blocks (rule 2)' "all 4 call sites"

run_hook "$REPO" $'gh pr \\\ncreate --title x -b "Closes TASK-99999"'
assert_blocks 'gh pr \\<NL>create continuation blocks (rule 1)' "task-99999"

HOME="$TILDE_HOME"
run_hook "$REPO" "gh pr create --title x '-F' ~/x"
HOME="$OLD_HOME"
assert_blocks "quoted '-F' ~/x expands ~ to HOME and blocks" "task-99999"

run_hook "$REPO" 'X=/tmp; gh pr create --title x '\''-F'\'' '\''$X/f'\'''
assert_blocks 'quoted '\''-F'\'' '\''$X/f'\'' keeps single quotes and blocks as unresolvable' "not resolvable"

run_hook "$REPO" 'gh pr create --title "a | b" -b "This fixes all 4 call sites."'
assert_pass 'gh pr create --title "a | b" -b "<claim>" passes as a documented miss'

run_hook "$REPO" 'gh pr create -b=guaranteed'
assert_blocks "gh pr create -b=guaranteed blocks" "guaranteed"

run_hook "$REPO" 'gh pr create -b guaranteed'
assert_blocks "gh pr create -b guaranteed blocks" "guaranteed"

run_hook "$REPO" 'gh pr edit 7 -b "This fixes all 4 call sites."'
assert_blocks 'gh pr edit 7 -b "<claim>" blocks' "all 4 call sites"

# ---- Section 3: bodies read from stdin or a substitution -------------------
run_hook "$REPO" $'gh pr create --body-file - <<\'E\'\nThis fixes all 4 call sites.\nE'
assert_blocks "gh pr create --body-file - <<'E' blocks" "all 4 call sites"

run_hook "$REPO" $'cat > x.txt <<\'Q\'\nAdds a thing. No refs or claims here.\nQ\ngh pr create --body-file - <<\'E\'\nThis fixes all 4 call sites.\nE'
assert_blocks "earlier clean heredoc before gh pr create --body-file - <<'E' with claim blocks" "all 4 call sites"

run_hook "$REPO" $'cat > x.txt <<\'Q\'\nThis fixes all 4 call sites.\nQ\ngh pr create --body-file - < '"$CLEAN_FILE_D10"
assert_pass "claim in earlier heredoc with gh pr create --body-file - < <clean file> on later line passes"

run_hook "$REPO" $'cat > x.txt <<\'Q\'\nThis fixes all 4 call sites.\nQ\ngh pr create --body-file - <<\'E\'\nAdds a thing. No refs or claims here.\nE'
assert_pass "claim in earlier heredoc and clean text in gh's own heredoc passes"

run_hook "$REPO" $'cat <<\'E\' | gh pr create --body-file -\nThis fixes all 4 call sites.\nE'
assert_blocks "cat <<'E' | gh pr create --body-file - blocks" "all 4 call sites"

run_hook "$REPO" "cat $CLAIM_FILE_D10 | gh pr create --body-file -"
assert_blocks "cat <claim file> | gh pr create --body-file - blocks" "all 4 call sites"

run_hook "$REPO" "cat $CLAIM_FILE_D10 | wc -l; echo hi | gh pr create --body-file -"
assert_pass "cat <claim file> | wc -l; echo hi | gh pr create --body-file - passes"

run_hook "$REPO" "gh pr create --body-file - < $CLAIM_FILE_D10"
assert_blocks "gh pr create --body-file - < <claim file> blocks" "all 4 call sites"

run_hook "$REPO" "gh pr create -F - < $CLAIM_FILE_D10"
assert_blocks "gh pr create -F - < <claim file> blocks" "all 4 call sites"

run_hook "$REPO" "gh pr create --body \"\$(cat $CLAIM_FILE_D10)\""
assert_blocks 'gh pr create --body "$(cat <claim file>)" blocks' "all 4 call sites"

run_hook "$REPO" "gh pr create --body \"\$(< $CLAIM_FILE_D10)\""
assert_blocks 'gh pr create --body "$(< <claim file>)" blocks' "all 4 call sites"

run_hook "$REPO" $'gh pr create --body-file - <<\'E\'\nAdds a thing. No refs or claims here.\nE'
assert_pass "gh pr create --body-file - <<'E' with clean body passes"

run_hook "$REPO" $'cat <<\'E\' | gh pr create --body-file -\nAdds a thing. No refs or claims here.\nE'
assert_pass "cat <<'E' | gh pr create --body-file - with clean body passes"

run_hook "$REPO" "cat $CLEAN_FILE_D10 | gh pr create --body-file -"
assert_pass "cat <clean file> | gh pr create --body-file - passes"

run_hook "$REPO" "gh pr create --body-file - < $CLEAN_FILE_D10"
assert_pass "gh pr create --body-file - < <clean file> passes"

run_hook "$REPO" "gh pr create -F - < $CLEAN_FILE_D10"
assert_pass "gh pr create -F - < <clean file> passes"

run_hook "$REPO" "gh pr create --body \"\$(cat $CLEAN_FILE_D10)\""
assert_pass 'gh pr create --body "$(cat <clean file>)" passes'

run_hook "$REPO" "gh pr create --body \"\$(< $CLEAN_FILE_D10)\""
assert_pass 'gh pr create --body "$(< <clean file>)" passes'

# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --body "$(cat "$F")"'
assert_pass '--body "$(cat "$F")" passes as a documented miss'

run_hook "$REPO" "gh pr create --body \"\$(cat $UNRES_FILE_D10)\""
assert_blocks 'file holding Fixes TASK-99 read through $(cat f) blocks under rule 1' "unresolved tracker reference"

run_hook "$REPO" $'git commit -F - <<\'A\'\nchore: clean commit message\nA\ngh pr create --body-file - <<\'E\'\nThis fixes all 4 call sites.\nE'
assert_blocks "git commit -F - <<'A' before gh pr create --body-file - <<'E' blocks on claim in body" "all 4 call sites"

run_hook "$REPO" $'git commit -F - <<\'A\'\nThis fixes all 4 call sites.\nA\ngh pr create --body-file - <<\'E\'\nAdds a thing. No refs or claims here.\nE'
assert_pass "git commit -F - <<'A' with claim in msg before clean gh pr create --body-file - <<'E' passes"

run_hook "$REPO" "git commit -F - < $CLAIM_FILE_D10 && gh pr create --body-file - < $CLEAN_FILE_D10"
assert_pass "git commit -F - < <claim file> && gh pr create --body-file - < <clean file> passes"

run_hook "$REPO" "cat $CLAIM_FILE_D10 | gh issue create -F - ; gh pr create --fill"
assert_pass "cat <claim file> | gh issue create -F - ; gh pr create --fill passes"

run_hook "$REPO" "cat $CLAIM_FILE_D10 | gh issue create -F - ; echo hi | gh pr create --body-file -"
assert_pass "cat <claim file> | gh issue create -F - ; echo hi | gh pr create --body-file - passes"

# shellcheck disable=SC2016
run_hook "$REPO" 'gh pr create --body "$(cat <<'\''E'\''
Hedges the "retry" path.
This fixes all 4 call sites. \
E
)"'
assert_blocks 'heredoc --body whose last line ends in a backslash blocks' "all 4 call sites"

run_hook "$REPO" $'gh pr create --body-file - <<\'E\'\nHedges the "retry" path.\nThis fixes all 4 call sites. \\\nE'
assert_blocks "gh pr create --body-file - <<'E' whose last line ends in a backslash blocks" "all 4 call sites"

run_hook "$REPO" $'gh pr create --body-file - <<-E\n\tThis fixes all 4 call sites.\n\tE'
assert_blocks "tab-indented <<-E stdin heredoc body holding a claim blocks" "all 4 call sites"

run_hook "$REPO" $'gh pr create --title t \\\n--body-file - <<\'E\'\nThis fixes all 4 call sites.\nE'
assert_blocks "line-continued gh pr create --body-file - <<'E' blocks" "all 4 call sites"

run_hook "$REPO" $'gh pr create --title t \\\n--body-file - < '"$CLAIM_FILE_D10"
assert_blocks "line-continued gh pr create --body-file - < <claim file> blocks" "all 4 call sites"

run_hook "$REPO" $'cat '"$CLAIM_FILE_D10"$' | gh pr create --title t \\\n--body-file -'
assert_blocks "cat <claim file> | line-continued gh pr create --body-file - blocks" "all 4 call sites"

run_hook "$REPO" "gh api -X PATCH repos/o/r/pulls/12 --raw-field body=\"\$(cat $CLAIM_FILE_D10)\""
assert_blocks 'gh api -X PATCH --raw-field body="$(cat <claim file>)" blocks' "all 4 call sites"

# ---- Section 4: gh api create form and --raw-field -------------------------
run_hook "$REPO" 'gh api repos/o/r/pulls -f body="This fixes all 4 call sites."'
assert_blocks 'gh api repos/o/r/pulls -f body="<claim>" blocks' "all 4 call sites"

run_hook "$REPO" 'gh api -X POST repos/o/r/pulls -f body="This fixes all 4 call sites."'
assert_blocks 'gh api -X POST repos/o/r/pulls -f body="<claim>" blocks' "all 4 call sites"

run_hook "$REPO" 'gh api -X PATCH repos/o/r/pulls/12 --raw-field body="This fixes all 4 call sites."'
assert_blocks 'gh api -X PATCH repos/o/r/pulls/12 --raw-field body="<claim>" blocks' "all 4 call sites"

run_hook "$REPO" 'gh api repos/o/r/pulls/7/comments -f body="This fixes all 4 call sites."'
assert_pass 'gh api repos/o/r/pulls/7/comments -f body="<claim>" passes'

run_hook "$REPO" 'gh api repos/o/r/issues/7/comments -f body="This fixes all 4 call sites."'
assert_pass 'gh api repos/o/r/issues/7/comments -f body="<claim>" passes'

run_hook "$REPO" 'gh api -X GET repos/o/r/pulls -f body=x'
assert_pass 'gh api -X GET repos/o/r/pulls -f body=x passes'

run_hook "$REPO" 'gh api --method=GET repos/o/r/pulls -f body=x'
assert_pass 'gh api --method=GET repos/o/r/pulls -f body=x passes'

run_hook "$REPO" 'gh api repos/o/r/pulls --jq . ; gh issue create --body "This fixes all 4 call sites."'
assert_pass 'gh api repos/o/r/pulls --jq . ; gh issue create --body "<claim>" passes'

run_hook "$REPO" 'gh api repos/o/r/pulls --jq . && gh api repos/o/r/issues/1/comments -f body="This fixes all 4 call sites."'
assert_pass 'gh api repos/o/r/pulls --jq . && gh api repos/o/r/issues/1/comments -f body="<claim>" passes'

# ---- CPU bound: 16 KB gh pr create -b command finishes under 20 s of CPU ---
# Guards against a catastrophic regex backtracking regression on a large
# command string, not micro-timing.
PAD_16K=$(printf 'word %.0s' {1..3300})
syg_cpu_run run_hook "$REPO" "gh pr create --title \"feat: x\" -b \"$PAD_16K This fixes all 4 call sites.\""
CPU_16K=$SYG_CPU_MS
CPU_16K_LIMIT_MS=20000
assert_blocks "16 KB gh pr create -b command blocks" "all 4 call sites"
if [ "$CPU_16K" -ge 0 ] && [ "$CPU_16K" -lt "$CPU_16K_LIMIT_MS" ]; then
  echo "ok: 16 KB gh pr create -b command finishes under ${CPU_16K_LIMIT_MS} ms CPU (${CPU_16K} ms)"
else
  echo "FAIL [cpu=${CPU_16K}ms want=<${CPU_16K_LIMIT_MS}ms]: 16 KB gh pr create -b command finishes under ${CPU_16K_LIMIT_MS} ms CPU"
  fail=1
fi

# ---- Fail-closed on internal python error (TASK-626) -----------------------
PRBFC="$TMPDIR_PROBE/prbfc"
mkdir -p "$PRBFC/hooks/lib/checks" "$PRBFC/lib" "$PRBFC/proj" "$PRBFC/home" "$PRBFC/cfg"
cp "$SCRIPT_DIR/run.sh" "$SCRIPT_DIR/events.json" "$SCRIPT_DIR/pr-body-ref-gate.sh" "$PRBFC/hooks/"
cp "$SCRIPT_DIR/components.tsv" "$PRBFC/hooks/" 2>/dev/null || : >"$PRBFC/hooks/components.tsv"
for f in "$SCRIPT_DIR"/lib/*; do [ -f "$f" ] && cp "$f" "$PRBFC/hooks/lib/"; done
for f in "$SCRIPT_DIR"/lib/checks/*.py; do [ -f "$f" ] && cp "$f" "$PRBFC/hooks/lib/checks/"; done
for f in "$SCRIPT_DIR"/../lib/*.py; do [ -f "$f" ] && cp "$f" "$PRBFC/lib/"; done
cat >>"$PRBFC/hooks/lib/shell_state.py" <<'PYEOF'

def walk(*_a, **_kw):
    raise RuntimeError("injected")
PYEOF
PRB_HDR="run.sh: fail-closed hook 'pr-body-ref-gate' failed (exit 1); blocked"
PRB_CLEAN="$PRBFC/clean-body.md"
printf 'clean body\n' >"$PRB_CLEAN"
prb_fc_case() { # prb_fc_case <want-rc> <label> <bundle> <fc-env> [needles...]
  local want="$1" label="$2" bund="$3" fc_env="$4" err rc s good=1
  shift 4
  local -a extra=(SYG_EVENT_BUNDLE="$bund" SYG_CONFIG=0 HOME="$PRBFC/home" XDG_CONFIG_HOME="$PRBFC/cfg" CLAUDE_PROJECT_DIR="$PRBFC/proj" F="$PRB_CLEAN")
  [ "$fc_env" != "UNSET" ] && extra+=(SYG_FAIL_CLOSED_HOOKS="$fc_env")
  err=$(jq -nc --arg c 'F=b.md; gh pr create --body-file "$F"' --arg d "$REPO" \
    '{tool_name:"Bash",cwd:$d,tool_input:{command:$c}}' \
    | env -u SYG_FAIL_CLOSED_HOOKS -u SYG_HOOK_FAIL_CLOSED "${extra[@]}" \
      bash "$PRBFC/hooks/run.sh" --event PreToolUse --only pr-body-ref-gate 2>&1 >/dev/null)
  rc=$?
  [ "$rc" -eq "$want" ] || good=0
  for s in "$@"; do
    [[ "$err" == *"$s"* ]] || good=0
  done
  if [ "$good" -eq 1 ]; then
    echo "ok: $label"
  else
    echo "FAIL [rc=$rc want=$want]: $label: $(head -c 300 <<<"$err")"
    fail=1
  fi
}
prb_fc_case 2 "fail-closed: _command_view walk error blocks (bundle)" 1 UNSET "$PRB_HDR" "RuntimeError: injected"
prb_fc_case 2 "fail-closed: _command_view walk error blocks (fork)" 0 UNSET "$PRB_HDR" "RuntimeError: injected"
prb_fc_case 0 "fail-closed: SYG_FAIL_CLOSED_HOOKS=none allows _command_view walk error" 1 none

exit $fail
