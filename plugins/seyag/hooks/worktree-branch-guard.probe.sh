#!/bin/bash
# Fixture check for worktree-branch-guard.sh — run after ANY edit to the hook.
# Builds a hermetic throwaway git repo with one commit and an existing local
# branch `foo` / `existing-branch`, feeds PreToolUse JSON payloads on stdin,
# and pins deny (exit 2 + stderr message), pass (exit 0 + empty stdout), warn
# on invalid SYG_WORKTREE_BRANCH_RE (exit 0 + additionalContext JSON on stdout),
# adds under SYG_WORKTREE_ROOTS roots, the opt-in SYG_WORKTREE_STEER=1 deny,
# and default-pattern parity across safe-worktree-clean, worktree-transfer,
# worktree-branch-guard.sh, and knobs.tsv, and a name only a remote has (git
# creates that local branch from the remote ref, with or without -b/-B).
#
# Usage: hooks/worktree-branch-guard.probe.sh   (from anywhere)

set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
export SYG_CONFIG=0
unset SYG_WORKTREE_BRANCH_RE SYG_WORKTREE_BRANCH_REWRITE SYG_WORKTREE_ROOTS SYG_WORKTREE_STEER

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../../.." && pwd)
HOOK="$SCRIPT_DIR/worktree-branch-guard.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT

REPO="$TMP/repo"
OTHER="$TMP/other"
mkdir -p "$REPO/sub" "$OTHER"

git -C "$REPO" init -q -b main >/dev/null 2>&1 || {
  git -C "$REPO" init -q >/dev/null 2>&1
  git -C "$REPO" symbolic-ref HEAD refs/heads/main >/dev/null 2>&1
}
git -C "$REPO" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
git -C "$REPO" branch existing-branch

fail=0
count=0
LAST_ERR=""
LAST_OUT=""

# run_hook <expected-exit> <label> <payload-json> [branch-re-override]
run_hook() {
  local expected="$1" label="$2" payload="$3" has_re="${4+1}" re_val="${4-}" got first_line out rc
  if [ -n "$has_re" ]; then
    {
      IFS= read -r -d '' LAST_ERR
      IFS= read -r -d '' got
      IFS= read -r -d '' LAST_OUT
    } < <(
      {
        out=$(printf '%s' "$payload" | SYG_WORKTREE_BRANCH_REWRITE=0 SYG_WORKTREE_BRANCH_RE="$re_val" \
          bash "$HOOK" 2>&3)
        rc=$?
        printf '\0%s\0%s\0' "$rc" "$out"
      } 3>&1
    )
  else
    {
      IFS= read -r -d '' LAST_ERR
      IFS= read -r -d '' got
      IFS= read -r -d '' LAST_OUT
    } < <(
      {
        out=$(printf '%s' "$payload" | env -u SYG_WORKTREE_BRANCH_RE SYG_WORKTREE_BRANCH_REWRITE=0 \
          bash "$HOOK" 2>&3)
        rc=$?
        printf '\0%s\0%s\0' "$rc" "$out"
      } 3>&1
    )
  fi
  count=$((count + 1))

  if [ "$got" != "$expected" ]; then
    echo "FAIL [$got≠$expected]: $label (stderr: $LAST_ERR)"
    fail=1
    return
  fi
  if [ "$expected" = 2 ]; then
    if [ -n "$LAST_OUT" ]; then
      echo "FAIL [stdout non-empty on deny]: $label (stdout: $LAST_OUT)"
      fail=1
      return
    fi
    first_line=$(printf '%s\n' "$LAST_ERR" | sed -n '1p')
    case "$first_line" in
      "WORKTREE-BRANCH GUARD — blocked: "?*)
        echo "ok   [2]: $label"
        ;;
      *)
        echo "FAIL [bad first stderr line '$first_line']: $label"
        fail=1
        ;;
    esac
  else
    echo "ok   [$got]: $label"
  fi
}

# check_deny <label> <command> <cwd> <expected-needle1> <expected-needle2> [branch-re-override]
check_deny() {
  local label="$1" cmd="$2" cwd="$3" needle1="$4" needle2="$5" payload
  shift 5
  payload=$(printf '%s\0%s' "$cmd" "$cwd" | jq -Rsc 'split("\u0000") | {tool_name:"Bash",tool_input:{command:.[0]},cwd:.[1]}')
  run_hook 2 "$label" "$payload" "$@"
  count=$((count + 1))
  if grep -qF -- "$needle1" <<<"$LAST_ERR" && grep -qF -- "$needle2" <<<"$LAST_ERR"; then
    echo "ok   [msg]: $label ($needle1; $needle2)"
  else
    echo "FAIL [msg]: $label missing '$needle1' or '$needle2' in stderr: $LAST_ERR"
    fail=1
  fi
}

# check_pass <label> <command> <cwd> [branch-re-override]
check_pass() {
  local label="$1" cmd="$2" cwd="$3" payload
  shift 3
  payload=$(printf '%s\0%s' "$cmd" "$cwd" | jq -Rsc 'split("\u0000") | {tool_name:"Bash",tool_input:{command:.[0]},cwd:.[1]}')
  run_hook 0 "$label" "$payload" "$@"
  if [ -n "$LAST_OUT" ]; then
    echo "FAIL [stdout non-empty on pass]: $label (stdout: $LAST_OUT)"
    fail=1
  fi
}

# --- 1. Deny cases ------------------------------------------------------------
check_deny "explicit -b bad under .claude/worktrees/ denies" \
  "git worktree add -b bad .claude/worktrees/x HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "Fix: name the branch worktree-agent-x: git worktree add -b worktree-agent-x $REPO/.claude/worktrees/x <base>"

check_deny "attached -bbad denies" \
  "git worktree add -bbad .claude/worktrees/x HEAD" "$REPO" \
  "branch bad for $REPO/.claude/worktrees/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"

check_deny "uppercase -B bad denies" \
  "git worktree add -B bad .claude/worktrees/x HEAD" "$REPO" \
  "branch bad for $REPO/.claude/worktrees/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"

check_deny "clustered -qb bad denies" \
  "git worktree add -qb bad .claude/worktrees/x HEAD" "$REPO" \
  "branch bad for $REPO/.claude/worktrees/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"

check_deny "git -C <repo> worktree add -b bad from another cwd denies" \
  "git -C $REPO worktree add -b bad .claude/worktrees/x HEAD" "$OTHER" \
  "branch bad for $REPO/.claude/worktrees/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"

check_deny "cd <repo> && git worktree add -b bad from another cwd denies" \
  "cd $REPO && git worktree add -b bad .claude/worktrees/x HEAD" "$OTHER" \
  "branch bad for $REPO/.claude/worktrees/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"

check_deny "two bad adds in one command lists both" \
  "git worktree add -b bad1 .claude/worktrees/one HEAD && git worktree add -b bad2 .claude/worktrees/two HEAD" "$REPO" \
  "branch bad1 for $REPO/.claude/worktrees/one" \
  "branch bad2 for $REPO/.claude/worktrees/two"

check_deny "implied branch with no existing local branch foo denies with implied prefix" \
  "git worktree add .claude/worktrees/foo" "$REPO" \
  "without -b, git names the new branch after the directory (foo); name the branch worktree-agent-foo: git worktree add -b worktree-agent-foo $REPO/.claude/worktrees/foo <base>" \
  "does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)"

check_deny "custom knob ^feat- with -b worktree-agent-x derives compliant feat-x retry" \
  "git worktree add -b worktree-agent-x .claude/worktrees/x HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^feat-)" \
  "Fix: name the branch feat-x: git worktree add -b feat-x $REPO/.claude/worktrees/x <base>" \
  '^feat-'

check_deny "tracked variable B=bad in -b \"\$B\" expands and denies naming bad" \
  "B=bad; git worktree add -b \"\$B\" .claude/worktrees/x HEAD" "$REPO" \
  "branch bad for $REPO/.claude/worktrees/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"

check_deny "custom alternation knob ^(wt-|cmp-) derives compliant wt-x retry" \
  "git worktree add -b bad .claude/worktrees/x HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^(wt-|cmp-))" \
  "Fix: name the branch wt-x: git worktree add -b wt-x $REPO/.claude/worktrees/x <base>" \
  '^(wt-|cmp-)'

check_deny "non-prefix regex ^[a-z]+-[0-9]+\$ falls back to matching pattern message" \
  "git worktree add -b bad .claude/worktrees/x HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^[a-z]+-[0-9]+\$)" \
  "Fix: use a branch name matching ^[a-z]+-[0-9]+\$" \
  '^[a-z]+-[0-9]+$'

check_deny "non-prefix regex ^[a-z]+-[0-9]+\$ on implied branch includes -b hint" \
  "git worktree add .claude/worktrees/x" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^[a-z]+-[0-9]+\$)" \
  "Fix: without -b, git names the new branch after the directory (x); use a branch name matching ^[a-z]+-[0-9]+\$ (git worktree add -b <branch> $REPO/.claude/worktrees/x <base>)" \
  '^[a-z]+-[0-9]+$'

check_deny "custom knob ^feat-.* drops quantified wildcard and derives feat-x" \
  "git worktree add -b bad .claude/worktrees/x HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^feat-.*)" \
  "Fix: name the branch feat-x: git worktree add -b feat-x $REPO/.claude/worktrees/x <base>" \
  '^feat-.*'

check_deny "ref sanitization strips trailing .lock from basename" \
  "git worktree add -b bad .claude/worktrees/foo.lock HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "Fix: name the branch worktree-agent-foo: git worktree add -b worktree-agent-foo $REPO/.claude/worktrees/foo.lock <base>"

check_deny "ref sanitization strips chained .lock.lock from basename" \
  "git worktree add -b bad .claude/worktrees/foo.lock.lock HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "Fix: name the branch worktree-agent-foo: git worktree add -b worktree-agent-foo $REPO/.claude/worktrees/foo.lock.lock <base>"

check_deny "ref sanitization collapses .. in basename" \
  "git worktree add -b bad .claude/worktrees/a..b HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "Fix: name the branch worktree-agent-a-b: git worktree add -b worktree-agent-a-b $REPO/.claude/worktrees/a..b <base>"

check_deny "ref sanitization falls back to branch when basename sanitizes empty (...)" \
  "git worktree add -b bad .claude/worktrees/... HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "Fix: name the branch worktree-agent-branch: git worktree add -b worktree-agent-branch $REPO/.claude/worktrees/... <base>"

check_deny "--orphan without -b denies implied branch" \
  "git worktree add --orphan .claude/worktrees/orph-full" "$REPO" \
  "branch orph-full for $REPO/.claude/worktrees/orph-full does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "without -b, git names the new branch after the directory (orph-full); name the branch worktree-agent-orph-full"

check_deny "unique prefix --orph without -b denies implied branch" \
  "git worktree add --orph .claude/worktrees/orph-pfx" "$REPO" \
  "branch orph-pfx for $REPO/.claude/worktrees/orph-pfx does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "without -b, git names the new branch after the directory (orph-pfx); name the branch worktree-agent-orph-pfx"

check_deny "unique prefix --reas consumes reason arg and still denies implied branch" \
  "git worktree add --lock --reas \"why\" .claude/worktrees/reas1" "$REPO" \
  "branch reas1 for $REPO/.claude/worktrees/reas1 does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "without -b, git names the new branch after the directory (reas1); name the branch worktree-agent-reas1"

check_deny "--detach followed by --no-detach cancels detach and denies implied branch" \
  "git worktree add --detach --no-detach .claude/worktrees/nodet" "$REPO" \
  "branch nodet for $REPO/.claude/worktrees/nodet does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "without -b, git names the new branch after the directory (nodet); name the branch worktree-agent-nodet"

# An odd quote anywhere does not switch the guard off: the walk handles the
# comment and the open quote, so the bad add is judged wherever it sits.
check_deny "apostrophe in a comment before a bad add denies" \
  $'# it\'s\ngit worktree add -b bad .claude/worktrees/x HEAD' "$REPO" \
  "branch bad for $REPO/.claude/worktrees/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"

check_deny "bad add before a later open quote denies" \
  $'git worktree add -b bad .claude/worktrees/x HEAD\necho \'oops' "$REPO" \
  "branch bad for $REPO/.claude/worktrees/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"

# --- 2. Pass cases ------------------------------------------------------------
check_pass "matching -b worktree-agent-x passes" \
  "git worktree add -b worktree-agent-x .claude/worktrees/x HEAD" "$REPO"

check_pass "custom knob ^feat- with -b feat-x passes" \
  "git worktree add -b feat-x .claude/worktrees/x HEAD" "$REPO" \
  '^feat-'

check_pass "commitish given without -b passes (existing-branch)" \
  "git worktree add .claude/worktrees/y existing-branch" "$REPO"

git -C "$REPO" branch foo
check_pass "implied branch where local branch foo already exists passes" \
  "git worktree add .claude/worktrees/foo" "$REPO"

check_pass "git -C <repo> implied branch where local branch foo already exists passes" \
  "git -C $REPO worktree add .claude/worktrees/foo" "$OTHER"

GIT_COMMON_DIR="$OTHER"
GIT_INDEX_FILE="$OTHER/idx"
GIT_CEILING_DIRECTORIES="$REPO"
export GIT_COMMON_DIR GIT_INDEX_FILE GIT_CEILING_DIRECTORIES
check_pass "GIT_COMMON_DIR/GIT_CEILING_DIRECTORIES/GIT_INDEX_FILE do not break local_branch_exists for git -C <repo>/sub" \
  "git -C $REPO/sub worktree add ../.claude/worktrees/foo" "$OTHER"
GIT_CEILING_DIRECTORIES="$TMP"
check_pass "GIT_COMMON_DIR/GIT_CEILING_DIRECTORIES/GIT_INDEX_FILE do not break local_branch_exists for git -C <repo>" \
  "git -C $REPO worktree add .claude/worktrees/foo" "$OTHER"
unset GIT_COMMON_DIR GIT_INDEX_FILE GIT_CEILING_DIRECTORIES

GIT_CONFIG_COUNT=1
GIT_CONFIG_KEY_0=core.bare
GIT_CONFIG_VALUE_0=bogus
export GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
check_pass "leaked GIT_CONFIG_* env vars do not break local_branch_exists" \
  "git -C $REPO worktree add .claude/worktrees/foo" "$OTHER"
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0

check_pass "--detach passes" \
  "git worktree add --detach .claude/worktrees/d" "$REPO"

check_pass "unique prefix --det passes" \
  "git worktree add --det .claude/worktrees/d" "$REPO"

check_pass "-d passes" \
  "git worktree add -d .claude/worktrees/d" "$REPO"

check_pass "clustered -fd passes" \
  "git worktree add -fd .claude/worktrees/d" "$REPO"

check_pass "path outside .claude/worktrees/ with bad -b passes" \
  "git worktree add -b bad $TMP/outside-wt HEAD" "$REPO"

check_pass "git worktree list passes" \
  "git worktree list" "$REPO"

check_pass "git worktree add -h passes" \
  "git worktree add -h -b bad .claude/worktrees/x" "$REPO"

check_pass "git worktree add --he (unique prefix of --help) passes" \
  "git worktree add --he -b bad .claude/worktrees/x" "$REPO"

check_pass "path with unexpanded \$VAR passes" \
  "git worktree add -b bad .claude/worktrees/\$UNSET_X HEAD" "$REPO"

check_pass "tracked variable B=worktree-agent-x in -b \"\$B\" expands and passes" \
  "B=worktree-agent-x; git worktree add -b \"\$B\" .claude/worktrees/x HEAD" "$REPO"

check_pass "command substitution in -b \"\$(echo worktree-agent-x)\" is unresolvable and passes" \
  "git worktree add -b \"\$(echo worktree-agent-x)\" .claude/worktrees/x HEAD" "$REPO"

check_pass "for-loop variable in -b \$b is unresolvable and passes" \
  "for b in a c; do git worktree add -b \$b .claude/worktrees/\$b HEAD; done" "$REPO"

run_hook 0 "non-Bash tool passes" \
  "$(printf '%s' "$REPO" | jq -Rsc '{tool_name:"Read",tool_input:{file_path:"git worktree add -b bad .claude/worktrees/x"},cwd:.}')"
if [ -n "$LAST_OUT" ]; then
  echo "FAIL [non-Bash stdout non-empty]: $LAST_OUT"
  fail=1
fi

run_hook 0 "malformed JSON fails open" "{not valid json"
if [ -n "$LAST_OUT" ]; then
  echo "FAIL [malformed JSON stdout non-empty]: $LAST_OUT"
  fail=1
fi

check_pass "empty command passes" "" "$REPO"

# --- 3. Warn case (invalid regex) ---------------------------------------------
WARN_PAYLOAD=$(printf '%s' "$REPO" | jq -Rsc '{tool_name:"Bash",tool_input:{command:"git worktree add -b bad .claude/worktrees/x HEAD"},cwd:.}')
run_hook 0 "invalid regex knob '(' exits 0 with additionalContext JSON" "$WARN_PAYLOAD" '('
WANT_CTX="worktree-branch-guard: SYG_WORKTREE_BRANCH_RE is not a valid extended regex ((); safe-worktree-clean will HOLD every tree as branch-name until it is fixed"
GOT_CTX=$(jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$LAST_OUT" 2>/dev/null || echo "")
GOT_EV=$(jq -r '.hookSpecificOutput.hookEventName // empty' <<<"$LAST_OUT" 2>/dev/null || echo "")
count=$((count + 1))
if [ "$GOT_EV" = "PreToolUse" ] && [ "$GOT_CTX" = "$WANT_CTX" ] && [ -z "$LAST_ERR" ]; then
  echo "ok   [warn]: invalid regex emits exact additionalContext JSON and empty stderr"
else
  echo "FAIL [warn]: ev='$GOT_EV' ctx='$GOT_CTX' (want '$WANT_CTX') err='$LAST_ERR'"
  fail=1
fi

# --- 4. Drift check: default ^worktree-agent- matches across all 4 surfaces ---
count=$((count + 1))
KNOB_DEF=$(awk -F'\t' '$1=="SYG_WORKTREE_BRANCH_RE"{print $4}' "$REPO_ROOT/plugins/seyag/config/knobs.tsv")
if [ "$KNOB_DEF" = "^worktree-agent-" ] \
  && grep -qF "BRANCH_RE='^worktree-agent-'" "$REPO_ROOT/plugins/seyag/bin/safe-worktree-clean" \
  && grep -qF "BRANCH_RE='^worktree-agent-'" "$REPO_ROOT/plugins/seyag/bin/worktree-transfer" \
  && grep -qF 'RE = "^worktree-agent-"' "$SCRIPT_DIR/lib/checks/worktree-branch-guard.py"; then
  echo "ok   [drift]: default ^worktree-agent- matches across knobs.tsv, safe-worktree-clean, worktree-transfer, and the worktree-branch-guard check module"
else
  echo "FAIL [drift]: default pattern mismatch (knobs.tsv='$KNOB_DEF')"
  fail=1
fi

# --- 5. Direct parse_worktree_add unit checks ---------------------------------
if py_out=$(python3 -I -B - "$SCRIPT_DIR/lib" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
from worktree_add import parse_worktree_add

cases = [
    ("--orph sets orphan", ["add", "--orph", "wt"], lambda r: r is not None and r["orphan"] is True and r["path"] == "wt"),
    ("--orph --no-orphan clears orphan", ["add", "--orph", "--no-orphan", "wt"], lambda r: r is not None and r["orphan"] is False and r["path"] == "wt"),
    ("--det sets detach", ["add", "--det", "wt"], lambda r: r is not None and r["detach"] is True and r["path"] == "wt"),
    ("--det --no-det clears detach", ["add", "--det", "--no-det", "wt"], lambda r: r is not None and r["detach"] is False and r["path"] == "wt"),
    ("--reas consumes reason arg", ["add", "--reas", "why", "wt"], lambda r: r is not None and r["path"] == "wt"),
    ("--reas=why does not consume next arg", ["add", "--reas=why", "wt"], lambda r: r is not None and r["path"] == "wt"),
    ("ambiguous --re does not consume wt", ["add", "--re", "wt"], lambda r: r is not None and r["path"] == "wt"),
    ("--he returns None", ["add", "--he", "wt"], lambda r: r is None),
    ("-- --help treats --help as path", ["add", "--", "--help"], lambda r: r is not None and r["path"] == "--help"),
    ("-- -h treats -h as path", ["add", "--", "-h"], lambda r: r is not None and r["path"] == "-h"),
    ("--reason --help treats --help as reason arg", ["add", "--reason", "--help", "wt"], lambda r: r is not None and r["path"] == "wt"),
]

bad = 0
for label, argv, pred in cases:
    got = parse_worktree_add(argv)
    if pred(got):
        print(f"ok   [parse]: {label}")
    else:
        print(f"FAIL [parse]: {label} (got {got!r})")
        bad = 1
sys.exit(bad)
PY
); then
  printf '%s\n' "$py_out"
else
  printf '%s\n' "$py_out"
  fail=1
fi
count=$((count + 11))

# --- 6. SYG_WORKTREE_ROOTS: adds under a configured agent root are judged -----
# The roots come from `bin/safe-worktree-clean --print-roots`; each shape below must deny with
# the knob set and pass with it unset (the guard then judges only .claude/worktrees/).
ROOTS_REL=".worktrees"
ROOTS_SIB="../{repo}-wt"
ROOTS_GLOB="$TMP/*-glob"
ROOTS_ALL="$ROOTS_REL:$ROOTS_SIB:$ROOTS_GLOB"

export SYG_WORKTREE_ROOTS="$ROOTS_REL"
check_deny "roots set: bad -b under a repo-relative .worktrees root denies" \
  "git worktree add -b bad .worktrees/x HEAD" "$REPO" \
  "branch bad for $REPO/.worktrees/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "under .claude/worktrees/ or SYG_WORKTREE_ROOTS"
check_pass "roots set: good -b under a repo-relative .worktrees root passes" \
  "git worktree add -b worktree-agent-x .worktrees/x HEAD" "$REPO"
export SYG_WORKTREE_ROOTS="$ROOTS_SIB"
check_deny "roots set: bad -b under a {repo} sibling root denies" \
  "git worktree add -b bad ../repo-wt/x HEAD" "$REPO" \
  "branch bad for $TMP/repo-wt/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"
check_pass "roots set: the {repo} sibling root itself is not strictly beneath it" \
  "git worktree add -b bad ../repo-wt HEAD" "$REPO"
check_pass "roots set: prefix boundary, ../repo-wt-2/x is not under ../repo-wt" \
  "git worktree add -b bad ../repo-wt-2/x HEAD" "$REPO"
export SYG_WORKTREE_ROOTS="$ROOTS_GLOB"
check_deny "roots set: bad -b under an absolute glob root denies" \
  "git worktree add -b bad $TMP/one-glob/x HEAD" "$REPO" \
  "branch bad for $TMP/one-glob/x does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"
check_pass "roots set: prefix boundary, a name that only starts like the glob match is not a root" \
  "git worktree add -b bad $TMP/one-glob-2/x HEAD" "$REPO"
export SYG_WORKTREE_ROOTS="$ROOTS_ALL"
check_pass "roots set: bad -b outside every configured root passes" \
  "git worktree add -b bad $OTHER/x HEAD" "$REPO"
check_deny "roots set: implied branch under a root denies" \
  "git worktree add .worktrees/y" "$REPO" \
  "without -b, git names the new branch after the directory (y)" \
  "name the branch worktree-agent-y"

# Unwrappable roots call: a plugin copy with no bin/ makes the call fail, so no extra roots.
FAKE="$TMP/fakeplugin"
mkdir -p "$FAKE/hooks/lib/checks"
cp "$HOOK" "$FAKE/hooks/worktree-branch-guard.sh"
cp "$SCRIPT_DIR"/lib/*.py "$FAKE/hooks/lib/"
# The judgment lives in lib/checks/worktree-branch-guard.py now; the wrapper
# only execs lib/cli_runner.py, so the copy needs the checks dir too.
cp "$SCRIPT_DIR"/lib/checks/*.py "$FAKE/hooks/lib/checks/"
HOOK_REAL="$HOOK"
HOOK="$FAKE/hooks/worktree-branch-guard.sh"
export SYG_WORKTREE_ROOTS="$ROOTS_REL"
check_pass "roots set: unwrappable roots call (bin missing) fails open and passes" \
  "git worktree add -b bad .worktrees/x HEAD" "$REPO"
check_deny "roots set: .claude/worktrees still judged when the roots call fails" \
  "git worktree add -b bad .claude/worktrees/x HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"
HOOK="$HOOK_REAL"

unset SYG_WORKTREE_ROOTS
check_pass "roots unset: bad -b under a repo-relative root passes" \
  "git worktree add -b bad .worktrees/x HEAD" "$REPO"
check_pass "roots unset: bad -b under a {repo} sibling root passes" \
  "git worktree add -b bad ../repo-wt/x HEAD" "$REPO"
check_pass "roots unset: bad -b under an absolute glob root passes" \
  "git worktree add -b bad $TMP/one-glob/x HEAD" "$REPO"
export SYG_WORKTREE_ROOTS=""
check_pass "roots empty: bad -b under a repo-relative root passes" \
  "git worktree add -b bad .worktrees/x HEAD" "$REPO"
unset SYG_WORKTREE_ROOTS

# --- 7. SYG_WORKTREE_STEER=1: new trees go under <main>/.claude/worktrees/ -----
# Deny rows need a main checkout that is NOT under the hook's tempfile.gettempdir(), so the
# hook runs with TMPDIR at a scratch dir apart from the fixture repo.
HOOK_TMP="$TMP/hooktmp"
mkdir -p "$HOOK_TMP"
REPO_P=$(cd "$REPO" && pwd -P)
export TMPDIR="$HOOK_TMP"

export SYG_WORKTREE_STEER=1
check_deny "steer=1: add outside .claude/worktrees denies" \
  "git worktree add -b worktree-agent-s $OTHER/s HEAD" "$REPO" \
  "is outside $REPO_P/.claude/worktrees/ (SYG_WORKTREE_STEER=1)" \
  "Fix: git -C $REPO_P worktree add -b worktree-agent-s $REPO_P/.claude/worktrees/s HEAD"
check_deny "steer=1: bad -b outside .claude/worktrees prints the corrected branch" \
  "git worktree add -b bad $OTHER/t HEAD" "$REPO" \
  "Fix: git -C $REPO_P worktree add -b worktree-agent-t $REPO_P/.claude/worktrees/t HEAD" \
  "SYG_WORKTREE_STEER=1"
check_deny "steer=1: detached add outside denies, no commit-ish prints the <base> literal" \
  "git worktree add --detach $OTHER/u" "$REPO" \
  "Fix: git -C $REPO_P worktree add -b worktree-agent-u $REPO_P/.claude/worktrees/u <base>" \
  "is outside $REPO_P/.claude/worktrees/"
check_deny "steer=1: commit-ish add outside denies" \
  "git worktree add $OTHER/v existing-branch" "$REPO" \
  "Fix: git -C $REPO_P worktree add -b worktree-agent-v $REPO_P/.claude/worktrees/v existing-branch" \
  "is outside $REPO_P/.claude/worktrees/"
check_deny "steer=1: implied add outside denies" \
  "git worktree add $OTHER/w" "$REPO" \
  "Fix: git -C $REPO_P worktree add -b worktree-agent-w $REPO_P/.claude/worktrees/w <base>" \
  "is outside $REPO_P/.claude/worktrees/"
check_deny "steer=1: -C <repo> add outside denies from another cwd" \
  "git -C $REPO worktree add -b worktree-agent-x $OTHER/x HEAD" "$OTHER" \
  "Fix: git -C $REPO_P worktree add -b worktree-agent-x $REPO_P/.claude/worktrees/x HEAD" \
  "is outside $REPO_P/.claude/worktrees/"
check_pass "steer=1: add inside .claude/worktrees allows" \
  "git worktree add -b worktree-agent-s .claude/worktrees/s HEAD" "$REPO"
check_pass "steer=1: add inside .claude/worktrees allows (absolute target)" \
  "git worktree add --detach $REPO/.claude/worktrees/s2 HEAD" "$REPO"
check_pass "steer=1: unresolvable target stays allowed" \
  "git worktree add -b worktree-agent-s \$UNSET_X/s HEAD" "$REPO"
check_pass "steer=1: cwd that is not a git repo stays allowed" \
  "git worktree add -b worktree-agent-s $OTHER/s HEAD" "$OTHER"
check_deny "steer=1: a bad branch under .claude/worktrees still gets only the branch deny" \
  "git worktree add -b bad .claude/worktrees/x HEAD" "$REPO" \
  "does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)" \
  "name the branch worktree-agent-x"
if grep -qF "SYG_WORKTREE_STEER=1" <<<"$LAST_ERR"; then
  echo "FAIL [steer-extra]: steer message printed for a target inside .claude/worktrees (stderr: $LAST_ERR)"
  fail=1
fi
export SYG_WORKTREE_ROOTS="$ROOTS_REL"
check_deny "steer=1: add under a configured root is still steered into .claude/worktrees" \
  "git worktree add -b worktree-agent-r .worktrees/r HEAD" "$REPO" \
  "is outside $REPO_P/.claude/worktrees/ (SYG_WORKTREE_STEER=1)" \
  "Fix: git -C $REPO_P worktree add -b worktree-agent-r $REPO_P/.claude/worktrees/r HEAD"
check_deny "steer=1 and roots set: a bad branch under a root gets both denies" \
  "git worktree add -b bad .worktrees/z HEAD" "$REPO" \
  "branch bad for $REPO/.worktrees/z does not match SYG_WORKTREE_BRANCH_RE" \
  "Fix: git -C $REPO_P worktree add -b worktree-agent-z $REPO_P/.claude/worktrees/z HEAD"
unset SYG_WORKTREE_ROOTS

export TMPDIR="$TMP"
check_pass "steer=1: a main checkout under tempfile.gettempdir() (TMPDIR) is exempt" \
  "git worktree add -b worktree-agent-s $OTHER/s HEAD" "$REPO"
export TMPDIR="$HOOK_TMP"

unset SYG_WORKTREE_STEER
check_pass "steer unset: add outside .claude/worktrees allows" \
  "git worktree add -b worktree-agent-s $OTHER/s HEAD" "$REPO"
export SYG_WORKTREE_STEER=0
check_pass "steer=0: add outside .claude/worktrees allows" \
  "git worktree add -b worktree-agent-s $OTHER/s HEAD" "$REPO"
export SYG_WORKTREE_STEER=true
check_pass "steer=true (any value but 1): add outside .claude/worktrees allows" \
  "git worktree add -b worktree-agent-s $OTHER/s HEAD" "$REPO"
unset SYG_WORKTREE_STEER TMPDIR

# --- 8. A name only a remote has: git creates that branch, -b or not ----------
# Refs are written straight into the fixture (no fetch): all at HEAD.
# Configure real remotes so ref lookup matches git's own layout (#942(1)).
git -C "$REPO" config remote.origin.url https://example.invalid/origin.git
git -C "$REPO" config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
git -C "$REPO" config remote.second.url https://example.invalid/second.git
git -C "$REPO" config remote.second.fetch '+refs/heads/*:refs/remotes/second/*'
for ref in refs/remotes/origin/rfeat refs/remotes/origin/a/rdeep refs/remotes/origin/rboth \
  refs/remotes/second/rboth refs/remotes/origin/worktree-agent-r refs/remotes/origin/rlocal \
  refs/remotes/origin/rtag refs/remotes/origin/rshort; do
  git -C "$REPO" update-ref "$ref" HEAD
done
git -C "$REPO" branch rlocal HEAD
git -C "$REPO" branch origin/rshort HEAD
git -C "$REPO" tag rtag HEAD

check_deny "remote-only name without -b denies" \
  "git worktree add .claude/worktrees/r1 rfeat" "$REPO" \
  "branch rfeat for " "only a remote has rfeat"
fix_cmd=$(sed -n 's/^Fix: .*remote ref: //p' <<<"$LAST_ERR")
count=$((count + 1))
if (cd "$REPO" && bash -c "$fix_cmd") >/dev/null 2>&1 \
  && [ "$(git -C "$REPO/.claude/worktrees/r1" branch --show-current)" = "worktree-agent-r1" ]; then
  echo "ok   [fix]: the printed Fix line creates the compliant branch"
else
  echo "FAIL [fix]: the printed Fix line does not create worktree-agent-r1 (fix: $fix_cmd)"
  fail=1
fi
check_deny "remote-only name denies although -b is compliant" \
  "git worktree add -b worktree-agent-r2 .claude/worktrees/r2 rfeat" "$REPO" \
  "branch rfeat for " "only a remote has rfeat"
check_deny "remote-only name with -B denies" \
  "git worktree add -B worktree-agent-r8 .claude/worktrees/r8 rfeat" "$REPO" \
  "branch rfeat for " "only a remote has rfeat"
check_deny "remote-only name with a slash denies" \
  "git worktree add .claude/worktrees/r9 a/rdeep" "$REPO" \
  "branch a/rdeep for " "origin/a/rdeep"
check_deny "name two remotes have denies with a placeholder start point" \
  "git worktree add .claude/worktrees/r10 rboth" "$REPO" \
  "several remotes have rboth" "<remote>/rboth"
check_deny "remote-only name with local branch named origin/<name> prints origin/<name>, not remotes/origin/<name> (#942(4))" \
  "git worktree add .claude/worktrees/r15 rshort" "$REPO" \
  "origin/rshort" "only a remote has rshort"
count=$((count + 1))
if grep -qF "remotes/origin/rshort" <<<"$LAST_ERR"; then
  echo "FAIL [rshort]: printed remotes/origin/rshort instead of origin/rshort: $LAST_ERR"
  fail=1
else
  echo "ok   [rshort]: no remotes/ prefix when local branch origin/rshort exists"
fi
check_deny "tracked variable as the remote-only name denies" \
  'B=rfeat; git worktree add .claude/worktrees/r3 "$B"' "$REPO" \
  "branch rfeat for " "only a remote has rfeat"
check_deny "non-prefix regex on a remote-only name keeps the start point" \
  "git worktree add .claude/worktrees/r7 rfeat" "$REPO" \
  "use a branch name matching " " origin/rfeat)" '^[a-z]+-[0-9]+$'
export TMPDIR="$HOOK_TMP"
export SYG_WORKTREE_STEER=1
check_deny "steer=1: remote-only name outside steers to the remote ref" \
  "git worktree add $OTHER/r4 rfeat" "$REPO" \
  "is outside " " origin/rfeat"
unset SYG_WORKTREE_STEER TMPDIR
check_pass "remote-only name that matches the pattern passes" \
  "git worktree add .claude/worktrees/worktree-agent-r worktree-agent-r" "$REPO"
check_pass "remote-only name that matches passes although -b is not compliant" \
  "git worktree add -b bad .claude/worktrees/worktree-agent-r worktree-agent-r" "$REPO"
check_pass "name with a local branch as well passes" \
  "git worktree add .claude/worktrees/rlocal rlocal" "$REPO"
check_pass "name that is a tag as well passes" \
  "git worktree add .claude/worktrees/rtag rtag" "$REPO"
check_pass "origin/<name> with a compliant -b passes" \
  "git worktree add -b worktree-agent-r5 .claude/worktrees/r5 origin/rfeat" "$REPO"
check_pass "origin/<name> without -b passes" \
  "git worktree add .claude/worktrees/r11 origin/rfeat" "$REPO"
check_pass "--detach with a remote-only name passes" \
  "git worktree add --detach .claude/worktrees/r12 rfeat" "$REPO"
check_pass "name nothing has passes" \
  "git worktree add .claude/worktrees/r14 rnone" "$REPO"
check_pass "fetch then add from origin/<name> not fetched yet passes" \
  "git fetch origin && git worktree add -b worktree-agent-r6 .claude/worktrees/r6 origin/rnew" "$REPO"
check_pass "unresolvable variable as the name passes" \
  'git worktree add .claude/worktrees/r13 "$UNSET_R"' "$REPO"

# The same argv judged at a real position, then a
# cap-depth leftover span repeating it after a cd. The argv-only dedup skipped
# the span occurrence; keyed on the stored (argv, cwd, unknown, env) key it is
# judged in OTHER, where local branch foo does not exist, and denies. In REPO,
# where foo exists, the real position passes.
check_deny "issue-69 shape: real-position implied add passes (foo exists), cap-depth span repeats it in OTHER" \
  "git worktree add .claude/worktrees/foo; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(cd ../other; git worktree add .claude/worktrees/foo)\\\\\\\"\\\"\""' "$REPO" \
  "without -b, git names the new branch after the directory (foo)" \
  "does not match SYG_WORKTREE_BRANCH_RE (^worktree-agent-)"
check_pass "issue-69 dedup pin: same argv in the same dir is still deduped" \
  "git worktree add .claude/worktrees/foo; "'bash -c "bash -c \"bash -c \\\"echo \\\\\\\"\\\\\\\$(git worktree add .claude/worktrees/foo)\\\\\\\"\\\"\""' "$REPO"

# --- 9. Branch rewrite (SYG_WORKTREE_BRANCH_REWRITE, default 1) ---------------
# check_rw <label> <cmd> <cwd> <want_cmd> <want_ctx_needle> [ENV=V...]
check_rw() {
  local label="$1" cmd="$2" cwd="$3" want_cmd="$4" want_ctx="$5" payload out err rc
  shift 5
  payload=$(printf '%s\0%s' "$cmd" "$cwd" | jq -Rsc 'split("\u0000") | {tool_name:"Bash",tool_input:{command:.[0],description:"d",timeout:5},cwd:.[1]}')
  {
    IFS= read -r -d '' err
    IFS= read -r -d '' rc
    IFS= read -r -d '' out
  } < <(
    {
      o=$(printf '%s' "$payload" | env -u SYG_WORKTREE_BRANCH_RE -u SYG_WORKTREE_BRANCH_REWRITE -u SYG_WORKTREE_STEER "$@" bash "$HOOK" 2>&3)
      r=$?
      printf '\0%s\0%s\0' "$r" "$o"
    } 3>&1
  )
  count=$((count + 1))
  if [ "$rc" = 2 ] && [ -n "$err" ] \
    && jq -e --arg w "$want_cmd" --arg c "$want_ctx" \
      '.hookSpecificOutput.hookEventName=="PreToolUse" and .hookSpecificOutput.updatedInput.command==$w and .hookSpecificOutput.updatedInput.description=="d" and .hookSpecificOutput.updatedInput.timeout==5 and ((.hookSpecificOutput.additionalContext // "") | contains($c))' <<<"$out" >/dev/null 2>&1; then
    echo "ok   [rw]: $label"
  else
    echo "FAIL [rw]: $label (rc=$rc out=$out err=$err)"
    fail=1
  fi
}

# check_no_rw <label> <cmd> <cwd> [ENV=V...]
check_no_rw() {
  local label="$1" cmd="$2" cwd="$3" payload out err rc
  shift 3
  payload=$(printf '%s\0%s' "$cmd" "$cwd" | jq -Rsc 'split("\u0000") | {tool_name:"Bash",tool_input:{command:.[0]},cwd:.[1]}')
  {
    IFS= read -r -d '' err
    IFS= read -r -d '' rc
    IFS= read -r -d '' out
  } < <(
    {
      o=$(printf '%s' "$payload" | env -u SYG_WORKTREE_BRANCH_RE -u SYG_WORKTREE_BRANCH_REWRITE -u SYG_WORKTREE_STEER "$@" bash "$HOOK" 2>&3)
      r=$?
      printf '\0%s\0%s\0' "$r" "$o"
    } 3>&1
  )
  count=$((count + 1))
  if [ "$rc" = 2 ] && [ -z "$out" ] && [ -n "$err" ]; then
    echo "ok   [no-rw]: $label"
  else
    echo "FAIL [no-rw]: $label (rc=$rc out=$out err=$err)"
    fail=1
  fi
}

check_rw "default rewrites explicit -b bad" \
  "git worktree add -b bad .claude/worktrees/x HEAD" "$REPO" \
  "git worktree add -b worktree-agent-bad .claude/worktrees/x HEAD" \
  "rewrote to worktree-agent-bad"
check_rw "worktree-foo trims duplicate worktree- prefix" \
  "git worktree add -q -b worktree-foo .claude/worktrees/foo origin/main" "$REPO" \
  "git worktree add -q -b worktree-agent-foo .claude/worktrees/foo origin/main" \
  "rewrote to worktree-agent-foo"
check_rw "attached -bbad rewrites" \
  "git worktree add -bbad .claude/worktrees/x HEAD" "$REPO" \
  "git worktree add -bworktree-agent-bad .claude/worktrees/x HEAD" \
  "rewrote to worktree-agent-bad"
check_rw "uppercase -B bad rewrites" \
  "git worktree add -B bad .claude/worktrees/x HEAD" "$REPO" \
  "git worktree add -B worktree-agent-bad .claude/worktrees/x HEAD" \
  "rewrote to worktree-agent-bad"
check_rw "clustered -qb bad rewrites" \
  "git worktree add -qb bad .claude/worktrees/x HEAD" "$REPO" \
  "git worktree add -qb worktree-agent-bad .claude/worktrees/x HEAD" \
  "rewrote to worktree-agent-bad"
check_rw "implied branch inserts -b after add" \
  "git worktree add .claude/worktrees/imp" "$REPO" \
  "git worktree add -b worktree-agent-imp .claude/worktrees/imp" \
  "rewrote to worktree-agent-imp"
check_rw "implied --orphan inserts -b after add" \
  "git worktree add --orphan .claude/worktrees/imp-orph" "$REPO" \
  "git worktree add -b worktree-agent-imp-orph --orphan .claude/worktrees/imp-orph" \
  "rewrote to worktree-agent-imp-orph"
check_rw "implied -- path inserts -b after add" \
  "git worktree add -- .claude/worktrees/imp-dd" "$REPO" \
  "git worktree add -b worktree-agent-imp-dd -- .claude/worktrees/imp-dd" \
  "rewrote to worktree-agent-imp-dd"
check_rw "custom knob ^feat- rewrites worktree-agent-x" \
  "git worktree add -b worktree-agent-x .claude/worktrees/x HEAD" "$REPO" \
  "git worktree add -b feat-worktree-agent-x .claude/worktrees/x HEAD" \
  "rewrote to feat-worktree-agent-x" \
  'SYG_WORKTREE_BRANCH_RE=^feat-'
check_rw "cd into repo then add rewrites" \
  "cd $REPO && git worktree add -b bad .claude/worktrees/x HEAD" "$OTHER" \
  "cd $REPO && git worktree add -b worktree-agent-bad .claude/worktrees/x HEAD" \
  "rewrote to worktree-agent-bad"
check_rw "git -C repo add rewrites" \
  "git -C $REPO worktree add -b bad .claude/worktrees/x HEAD" "$OTHER" \
  "git -C $REPO worktree add -b worktree-agent-bad .claude/worktrees/x HEAD" \
  "rewrote to worktree-agent-bad"
check_rw "chained cd to multi-segment worktree path does not false-block when branch matches basename" \
  "git worktree add -b same .claude/worktrees/same HEAD && cd .claude/worktrees/same && git status" "$REPO" \
  "git worktree add -b worktree-agent-same .claude/worktrees/same HEAD && cd .claude/worktrees/same && git status" \
  "rewrote to worktree-agent-same"
check_rw "top-level pipeline stage rewrites" \
  "git worktree add -b worktree-pipe .claude/worktrees/pipe HEAD 2>&1 | tail -2" "$REPO" \
  "git worktree add -b worktree-agent-pipe .claude/worktrees/pipe HEAD 2>&1 | tail -2" \
  "rewrote to worktree-agent-pipe"

# Refusals: stay plain rc-2 block with empty stdout.
check_no_rw "knob 0 disables rewrite" \
  "git worktree add -b bad .claude/worktrees/x HEAD" "$REPO" SYG_WORKTREE_BRANCH_REWRITE=0
check_no_rw "chain reference after blocks" \
  "git worktree add -b bad .claude/worktrees/x HEAD && git push -u origin bad" "$REPO"
check_no_rw "chain reference before (var) blocks" \
  'B=bad; git worktree add -b bad .claude/worktrees/x HEAD && git push origin "$B"' "$REPO"
check_no_rw "dynamic -b variable blocks" \
  'B=bad; git worktree add -b "$B" .claude/worktrees/x HEAD' "$REPO"
check_no_rw "two adds in one command block" \
  "git worktree add -b bad1 .claude/worktrees/one HEAD && git worktree add -b bad2 .claude/worktrees/two HEAD" "$REPO"
check_no_rw "subshell add blocks" \
  "(git worktree add -b bad .claude/worktrees/x HEAD)" "$REPO"
check_no_rw "wrapper bash -c add blocks" \
  'bash -c "git worktree add -b bad .claude/worktrees/x HEAD"' "$REPO"
check_no_rw "remote-only name blocks" \
  "git worktree add .claude/worktrees/r1 rfeat" "$REPO"
check_no_rw "non-prefix regex blocks" \
  "git worktree add -b bad .claude/worktrees/x HEAD" "$REPO" 'SYG_WORKTREE_BRANCH_RE=^[a-z]+-[0-9]+$'
check_no_rw "open quote blocks" \
  $'git worktree add -b bad .claude/worktrees/x HEAD\necho \'oops' "$REPO"
TMPDIR="$HOOK_TMP" check_no_rw "steer=1 blocks" \
  "git worktree add -b bad $OTHER/s HEAD" "$REPO" SYG_WORKTREE_STEER=1

# Existing local target branch refuses rewrite (especially critical for -B).
git -C "$REPO" branch worktree-agent-clash HEAD
check_no_rw "-B with existing target branch refuses rewrite" \
  "git worktree add -B clash .claude/worktrees/clash HEAD" "$REPO"
check_no_rw "-b with existing target branch refuses rewrite" \
  "git worktree add -b clash .claude/worktrees/clash HEAD" "$REPO"
check_no_rw "implied with existing target branch refuses rewrite" \
  "git worktree add .claude/worktrees/clash" "$REPO"

# NUL / lone surrogate via cli_runner keeps plain block.
for esc in 'x\u0000' 'x\ud800' 'x","description":"\ud800'; do
  rw_esc=$(printf '{"tool_name":"Bash","tool_input":{"command":"git worktree add -b bad .claude/worktrees/%s HEAD"},"cwd":"%s"}' "$esc" "$REPO" \
    | python3 -I -B "$SCRIPT_DIR/lib/cli_runner.py" checks/worktree-branch-guard 2>/dev/null; echo "rc=$?")
  count=$((count + 1))
  if [ "$rw_esc" = rc=2 ]; then
    echo "ok   [no-rw]: input $esc blocks with empty stdout"
  else
    echo "FAIL [no-rw]: input $esc got $rw_esc"
    fail=1
  fi
done

# End-to-end through run.sh event mode + real git worktree execution.
RW_E2E_PL=$(printf '%s\0%s' "git worktree add -q -b worktree-e2e .claude/worktrees/e2e HEAD && cd .claude/worktrees/e2e && git branch --show-current" "$REPO" \
  | jq -Rsc 'split("\u0000") | {tool_name:"Bash",tool_input:{command:.[0]},cwd:.[1]}')
RW_E2E_OUT=$(printf '%s' "$RW_E2E_PL" | env -u SYG_WORKTREE_BRANCH_RE -u SYG_WORKTREE_BRANCH_REWRITE -u SYG_WORKTREE_STEER \
  HOME="$TMP" XDG_CONFIG_HOME="$TMP/xdg" SYG_CONFIG=0 CLAUDE_PROJECT_DIR="$REPO" \
  bash "$SCRIPT_DIR/run.sh" --event PreToolUse --only worktree-branch-guard 2>"$TMP/rw-e2e.err")
RW_E2E_RC=$?
RW_E2E_CMD=$(jq -r '.hookSpecificOutput.updatedInput.command // ""' <<<"$RW_E2E_OUT" 2>/dev/null || echo "")
RW_E2E_CTX=$(jq -r '.hookSpecificOutput.additionalContext // ""' <<<"$RW_E2E_OUT" 2>/dev/null || echo "")
RW_E2E_BR=$(cd "$REPO" && bash -c "$RW_E2E_CMD" 2>/dev/null | tail -n 1 || echo "")
count=$((count + 1))
if [ "$RW_E2E_RC" = 0 ] && [ "$RW_E2E_BR" = "worktree-agent-e2e" ] && grep -qF "worktree-agent-e2e" <<<"$RW_E2E_CTX"; then
  echo "ok   [e2e]: run.sh rewrite executes and creates branch worktree-agent-e2e"
else
  echo "FAIL [e2e]: rc=$RW_E2E_RC br=$RW_E2E_BR ctx=$RW_E2E_CTX out=$RW_E2E_OUT err=$(cat "$TMP/rw-e2e.err")"
  fail=1
fi

echo "---"
echo "$count cases"
[ "$fail" = 0 ] && echo "ALL PASS" || { echo "FAILURES"; exit 1; }
