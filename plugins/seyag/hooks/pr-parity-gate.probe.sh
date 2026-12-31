#!/bin/bash
# Fixture check for pr-parity-gate.sh — run after ANY edit to the hook.
#
# The hook runs parity-matrix-lint on the body file of a `gh pr create` /
# `gh pr edit` before it is sent, and blocks when the lint reports drift.
# Every case runs in a THROWAWAY git repo built here (an `origin` bare remote,
# a docs/harness-parity.md with one row, and a branch commit that changes a
# file the row's Files glob matches), so the probe never depends on the real
# repo's remote-tracking state. The fixture matrix is minimal instead of a
# copy of this repo's: the lint also checks that every Files glob matches a
# live file, which a copy would need the whole tree for.
#
# Usage: plugins/seyag/hooks/pr-parity-gate.probe.sh   (from anywhere)

set -uo pipefail
unset SYG_DISABLE SYG_ENABLE SYG_PROFILE SYG_ROLE_HEADLESS CLAUDE_CODE_ENTRYPOINT
export SYG_CONFIG=0
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/pr-parity-gate.sh"
RUN_SH="$SCRIPT_DIR/run.sh"
LINT="$SCRIPT_DIR/../bin/parity-matrix-lint"
[ -f "$HOOK" ] || { echo "FAIL hook missing: $HOOK"; exit 1; }
[ -x "$LINT" ] || { echo "FAIL lint missing: $LINT"; exit 1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
fail=0

git_q() { git -C "$1" -c user.email=probe@example.invalid -c user.name=probe "${@:2}"; }

# repo <name> <with-matrix 1|0>: origin bare remote + clone with main pushed,
# then a branch `feature` whose commit changes src/a.txt (row T-01's file).
make_repo() {
  local name=$1 matrix=$2 repo="$TMP/$1"
  git init -q --bare "$TMP/$name-origin.git"
  git init -q -b main "$repo"
  mkdir -p "$repo/src" "$repo/docs"
  echo base >"$repo/src/a.txt"
  if [ "$matrix" = 1 ]; then
    cat >"$repo/docs/harness-parity.md" <<'EOF'
# Parity

| Row | Surface | Files | Claude | agy | Shared mechanism | State |
| --- | --- | --- | --- | --- | --- | --- |
| `T-01` | Thing | `src/*.txt` | one | two | `src/a.txt` | `parity` |
EOF
  fi
  git_q "$repo" add -A
  git_q "$repo" commit -q -m "base"
  git_q "$repo" remote add origin "$TMP/$name-origin.git"
  git_q "$repo" push -q origin main
  git_q "$repo" checkout -q -b feature
  echo changed >"$repo/src/a.txt"
  git_q "$repo" commit -q -am "change the file"
  printf 'a body that cites nothing\n' >"$repo/miss.md"
  printf 'a body that cites T-01\n' >"$repo/hit.md"
}

make_repo fx 1
make_repo plain 0
make_repo nohead 1
make_repo detached 1
git_q "$TMP/detached" checkout -q --detach
DETACHED="$TMP/detached"
FX="$TMP/fx"
PLAIN="$TMP/plain"
NOHEAD="$TMP/nohead"
# fx carries origin/HEAD (the default-branch lookup); nohead does not (the
# origin/main fallback).
git -C "$FX" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
OUTSIDE="$TMP/outside"
mkdir -p "$OUTSIDE"

# run <label> <want-rc> <want-stderr-substring|""> <command> [cwd] [hook-path]
# An empty substring means stderr must be empty.
run() {
  local label=$1 want=$2 sub=$3 cmd=$4 cwd=${5:-$FX} hook=${6:-$HOOK} rc err
  err=$(jq -nc --arg c "$cmd" --arg d "$cwd" '{tool_input: {command: $c}, cwd: $d}' \
    | bash "$hook" 2>&1 >/dev/null)
  rc=$?
  if [ "$rc" != "$want" ]; then
    echo "FAIL [$rc want $want]: $label — stderr: ${err%%$'\n'*}"; fail=1
  elif [ -z "$sub" ] && [ -n "$err" ]; then
    echo "FAIL [$rc]: $label — unexpected stderr: ${err%%$'\n'*}"; fail=1
  elif [ -n "$sub" ] && ! grep -qF -- "$sub" <<<"$err"; then
    echo "FAIL [$rc]: $label — stderr lacks [$sub]: ${err%%$'\n'*}"; fail=1
  else
    echo "ok   [$rc]: $label"
  fi
}

BANNER='PR PARITY GATE — parity-matrix-lint failed on this PR (a missing row citation or a matrix error)'
UNRESOLVED='PR PARITY GATE — a --body-file, --base or --head value cannot be resolved (blocked, not skipped)'

run "missing row id, --body-file" 2 "$BANNER" \
  'gh pr create --base main --title t --body-file miss.md'
run "missing row id: banner carries the lint drift line" 2 'T-01' \
  'gh pr create --base main --title t --body-file miss.md'
run "missing row id: banner carries fix line and off switch" 2 'Off switch: SYG_DISABLE=pr-parity' \
  'gh pr create --base main --title t --body-file miss.md'
run "body cites the row id" 0 "" \
  'gh pr create --base main --title t --body-file hit.md'
run "cd <repo> && gh pr create from an outside cwd" 2 "$BANNER" \
  "cd $FX && gh pr create --base main --body-file miss.md" "$OUTSIDE"
run "relative body file, no cd, outside any repo: untouched" 0 "" \
  'gh pr create --base main --body-file miss.md' "$OUTSIDE"
run "--body-file=b.md form" 2 "$BANNER" \
  'gh pr create --base main --body-file=miss.md'
run "-F b.md form" 2 "$BANNER" \
  'gh pr create --base main -F miss.md'
run "--base=main form" 2 "$BANNER" \
  'gh pr create --base=main --body-file miss.md'
run "default base (no --base): origin/HEAD lookup" 2 "$BANNER" \
  'gh pr create --body-file miss.md'
run "default base (no --base, no origin/HEAD): origin/main fallback" 2 "$BANNER" \
  'gh pr create --body-file miss.md' "$NOHEAD"
run "bare base becomes origin/<base>" 2 "$BANNER" \
  'gh pr create -B main --body-file miss.md'
run "absolute body file path, gh pr edit without a positional" 2 "$BANNER" \
  "gh pr edit --body-file $FX/miss.md"
run "env prefix and && chain" 2 "$BANNER" \
  'GH_PROMPT_DISABLED=1 gh pr create --base main --body-file miss.md && echo done'
run "inline --body is not checked (documented gap)" 0 "" \
  'gh pr create --base main --title t --body "x"'
run "no body at all is not checked" 0 "" \
  'gh pr create --base main --title t'
run "gh pr edit with a positional PR number (documented gap)" 0 "" \
  'gh pr edit 123 --body-file miss.md'
run "-R other repo (documented gap)" 0 "" \
  'gh pr create -R other/repo --base main --body-file miss.md'
run "GH_REPO= other repo is skipped like -R" 0 "" \
  'GH_REPO=other/repo gh pr create --base main --body-file miss.md'
run "env GH_REPO= other repo is skipped like -R" 0 "" \
  'env GH_REPO=other/repo gh pr create --base main --body-file miss.md'
run "empty GH_REPO= still targets this repo and blocks" 2 "$BANNER" \
  'GH_REPO= gh pr create --base main --body-file miss.md'
run "--head current branch blocks" 2 "$BANNER" \
  'gh pr create --head feature --base main --body-file miss.md'
run "-H current branch blocks" 2 "$BANNER" \
  'gh pr create -H feature --base main --body-file miss.md'
run "--head=current branch blocks" 2 "$BANNER" \
  'gh pr create --head=feature --base main --body-file miss.md'
run "--head owner:current branch blocks" 2 "$BANNER" \
  'gh pr create --head owner:feature --base main --body-file miss.md'
run "--head current branch with hit body passes" 0 "" \
  'gh pr create --head feature --base main --body-file hit.md'
run "--head another branch: skipped with a note" 0 'pr-parity-gate: skipped (--head names another branch: other-branch)' \
  'gh pr create --head other-branch --base main --body-file miss.md'
run "--head another branch in repo without docs/harness-parity.md stays silent" 0 "" \
  'gh pr create --head other-branch --base main --body-file miss.md' "$PLAIN"
run "--head on a detached HEAD: skipped with a note" 0 'pr-parity-gate: skipped (--head names another branch: feature)' \
  'gh pr create --head feature --base main --body-file miss.md' "$DETACHED"
run "gh pr view mentioning create in prose is untouched" 0 "" \
  'gh pr view 5 --json title && echo create'
run "repo without docs/harness-parity.md" 0 "" \
  'gh pr create --base main --body-file miss.md' "$PLAIN"
run "unreadable body file: skipped with a note" 0 'pr-parity-gate: skipped' \
  'gh pr create --base main --body-file nope.md'

# A --body-file, --base or --head value carried through a variable is judged
# as its expanded value (the walker binds assignments and one-item for lists):
# the bound word judges exactly like its literal form above, and a word the
# walk cannot expand BLOCKS instead of skipping on the raw `$f` path.
run "for-loop body file: blocks like the literal" 2 "$BANNER" \
  'for f in miss.md; do gh pr create --base main -F $f; done'
run "assignment body file: blocks like the literal" 2 "$BANNER" \
  'f=miss.md; gh pr create --base main -F $f'
run "unresolvable body file word: blocks, does not skip" 2 "$UNRESOLVED" \
  'for f in $(printf x); do gh pr create -F $f; done'
run "unresolvable body file word: the block names the raw word" 2 'raw word: $f' \
  'for f in $(printf x); do gh pr create -F $f; done'
run "--body-file=\$f form judges the bound value" 2 "$BANNER" \
  'f=miss.md; gh pr create --base main --body-file=$f'
run "-F\$f glued short form judges the bound value" 2 "$BANNER" \
  'f=miss.md; gh pr create --base main -F$f'
run "bound body file citing the row id passes (regression pin)" 0 "" \
  'f=hit.md; gh pr create --base main -F $f'
run "bound base: a bare base still becomes origin/<base>" 2 "$BANNER" \
  'b=main; gh pr create -B $b --body-file miss.md'
run "bound head naming the current branch blocks" 2 "$BANNER" \
  'h=feature; gh pr create -H $h --body-file miss.md'
run "unresolvable base word: blocks, does not skip" 2 "$UNRESOLVED" \
  'for b in $(printf x); do gh pr create -B $b --body-file miss.md; done'
run "unresolvable head word: blocks, does not skip" 2 "$UNRESOLVED" \
  'for h in $(printf x); do gh pr create -H $h --body-file miss.md; done'
run "-R other repo with an unresolvable body file stays skipped (documented gap)" 0 "" \
  'for f in $(printf x); do gh pr create -R other/repo -F $f; done'
run "unresolvable body file in a repo without docs/harness-parity.md stays silent" 0 "" \
  'for f in $(printf x); do gh pr create -F $f; done' "$PLAIN"

# Body file written by the same command: skipped with a note.
run "body file written by > in the same command: skipped" 0 'body file written in this command' \
  "printf 'x' > miss.md && gh pr create --base main --body-file miss.md"
run "body file written by tee in the same command: skipped" 0 'body file written in this command' \
  "printf 'x' | tee miss.md && gh pr create --base main --body-file miss.md"
run "quoted heredoc with a ## heading written in the same command: skipped" 0 'body file written in this command' \
  "cat > miss.md <<'EOF'
## heading
EOF
gh pr create --base main --body-file miss.md"
run "a write AFTER the PR create still blocks" 2 "$BANNER" \
  "gh pr create --base main --body-file miss.md && printf 'x' > miss.md"
run "a write to another file does not skip" 2 "$BANNER" \
  "printf 'x' > other.md && gh pr create --base main --body-file miss.md"
run "glued short flags -Bmain -Fmiss.md" 2 "$BANNER" \
  'gh pr create -Bmain -Fmiss.md'
run "inside a command substitution" 2 "$BANNER" \
  'echo "$(gh pr create --base main --body-file miss.md)"'
run "trailing -- after the flags" 2 "$BANNER" \
  'gh pr create --base main --body-file miss.md --'
# Known gap: `-dF miss.md` is combined boolean shorthand; the hook reads `F` as
# the glued value of `-d`, so the body file is not seen and the call passes.
run "combined bool shorthand -dF (documented gap)" 0 "" \
  'gh pr create --base main -dF miss.md'

# Lint missing: a copy of the hooks dir with no ../bin/parity-matrix-lint.
NOLINT="$TMP/nolint/hooks"
mkdir -p "$NOLINT"
cp -R "$SCRIPT_DIR/lib" "$NOLINT/lib"
cp "$HOOK" "$NOLINT/pr-parity-gate.sh"
run "lint missing: skipped with a note" 0 'pr-parity-gate: skipped (parity-matrix-lint not found)' \
  'gh pr create --base main --body-file miss.md' "$FX" "$NOLINT/pr-parity-gate.sh"

# Time budget: a lint that sleeps past SYG_PR_PARITY_BUDGET_S is cut off and skipped.
SLOW="$TMP/slow/hooks"
mkdir -p "$SLOW" "$TMP/slow/bin"
cp -R "$SCRIPT_DIR/lib" "$SLOW/lib"
cp "$HOOK" "$SLOW/pr-parity-gate.sh"
printf '#!/bin/bash\nsleep 5\n' >"$TMP/slow/bin/parity-matrix-lint"
chmod +x "$TMP/slow/bin/parity-matrix-lint"
SYG_PR_PARITY_BUDGET_S=1
export SYG_PR_PARITY_BUDGET_S
run "budget spent: skipped with a note" 0 'pr-parity-gate: skipped (' \
  'gh pr create --base main --body-file miss.md' "$FX" "$SLOW/pr-parity-gate.sh"
unset SYG_PR_PARITY_BUDGET_S

# Lint exits 2 (a usage/git error): the base ref does not exist.
run "lint usage error (unknown base): skipped with a note" 0 'pr-parity-gate: skipped (parity-matrix-lint exited 2)' \
  'gh pr create --base no-such-branch --body-file miss.md'

# The lib/json_fields.py port of this module's bare
# json.loads/json.dumps sites in _jq_raw_str, pinned in-process: the
# wrapper's own jq prefilter fails open on an unpaired \ud800 escape (jq 1.8.2
# exits non-zero) before check() is reached, so the fork wrapper cannot
# observe either divergence. The lone-surrogate row: at base the os.access on
# the still-surrogate body-file path raised UnicodeEncodeError out of
# check(); the port normalizes to U+FFFD and the gate reports its
# "body file not readable" skip note instead. The emitter row pins the DEL
# escape a NON-STRING command value now takes through the shared emitter (at
# base the raw DEL byte). Red at base (json_fields.py does not exist there).
ppout=$(python3 -I -B - "$SCRIPT_DIR/lib/checks/pr-parity-gate.py" "$FX" <<'PYEOF' 2>&1
import importlib.util, os, sys
# hooks/lib on sys.path for the module's top-level `import json_fields` (the
# one-loader contract); entry left in place — check() needs it too.
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(sys.argv[1]))))
spec = importlib.util.spec_from_file_location("syg_probe_ppg", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
pl = ('{"tool_name":"Bash","tool_input":{"command":"gh pr create --base main --body-file \'miss\\ud800.md\'"},'
      '"cwd":"%s"}' % sys.argv[2])
try:
    rc, out, err = m.check(pl)
except Exception as e:
    print("FAIL|lone surrogate: check raised %s: %s" % (type(e).__name__, e)); sys.exit(1)
if rc != 0 or "pr-parity-gate: skipped (body file not readable" not in err or "\ufffd" not in err:
    print("FAIL|lone surrogate: rc=%r err=%r" % (rc, err)); sys.exit(1)
got = m._jq_raw_str('{"tool_input":{"command":{"x":"a\\u007fb"}}}', "tool_input", "command")
if got != '{"x":"a\\u007fb"}':
    print("FAIL|DEL escape: %r" % (got,)); sys.exit(1)
print("PASS|surrogate body file skips with U+FFFD; non-string command DEL-escapes")
PYEOF
) && pp_rc=0 || pp_rc=$?
if [ "$pp_rc" = 0 ] && grep -q '^PASS|' <<<"$ppout"; then
  echo "ok   [json_fields port]: lone-surrogate body-file name skips with U+FFFD; non-string command DEL-escapes"
else
  echo "FAIL [json_fields port]: $ppout"
  fail=1
fi

# Toggle through run.sh: positive control first (the same command blocks).
payload=$(jq -nc --arg c 'gh pr create --base main --body-file miss.md' --arg d "$FX" \
  '{tool_input: {command: $c}, cwd: $d, hook_event_name: "PreToolUse", tool_name: "Bash"}')
printf '%s' "$payload" | CLAUDE_PLUGIN_ROOT="$SCRIPT_DIR/.." bash "$RUN_SH" pr-parity-gate >/dev/null 2>"$TMP/run.err"
rc=$?
if [ "$rc" = 2 ] && grep -qF "$BANNER" "$TMP/run.err"; then
  echo "ok   [$rc]: via run.sh the gate blocks"
else
  echo "FAIL [$rc want 2]: via run.sh the gate blocks — $(head -c 200 "$TMP/run.err")"; fail=1
fi
printf '%s' "$payload" | SYG_DISABLE=pr-parity CLAUDE_PLUGIN_ROOT="$SCRIPT_DIR/.." bash "$RUN_SH" pr-parity-gate >"$TMP/run.out" 2>"$TMP/run.err"
rc=$?
if [ "$rc" = 0 ] && [ ! -s "$TMP/run.err" ] && [ ! -s "$TMP/run.out" ]; then
  echo "ok   [$rc]: SYG_DISABLE=pr-parity via run.sh is not run"
else
  echo "FAIL [$rc want 0]: SYG_DISABLE=pr-parity via run.sh — $(head -c 200 "$TMP/run.err")"; fail=1
fi

[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
