#!/bin/bash
# Fixture check for the direct-push guard in plugins/seyag/git-hooks/pre-push
# (lib/prepush_direct.py; TASK-292): real `git push` runs to local bare
# remotes with the seyag hooks dir as core.hooksPath (through a scratch
# GIT_CONFIG_GLOBAL, never the real one), a fake `gh` first on PATH that logs
# every call, and SYG_DIRECT_PUSH_URL_OVERRIDE giving the hook a github URL for
# the lookup (git hands the hook the insteadOf-rewritten bare path otherwise).
#
# Purpose canary: with SYG_DIRECT_PUSH=0 every shape below pushes fine; with
# the guard on, the protected-branch ones are refused.
#
# Usage: tests/prepush-direct.probe.sh (from anywhere)

set -uo pipefail
export SYG_CONFIG=0   # the host's config.toml must not leak into the fixtures
export SYG_PRE_PUSH_PR_STATE=0   # the PR-state check (TASK-84) calls gh too; its rows count this file's gh calls
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOKS="$REPO/plugins/seyag/git-hooks"
export PYTHONDONTWRITEBYTECODE=1

TMP=$(mktemp -d) || { echo "FAIL: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" GIT_CEILING_DIRECTORIES="$TMP" GIT_CONFIG_SYSTEM=/dev/null
export XDG_CACHE_HOME="$TMP/cache" XDG_CONFIG_HOME="$TMP/xdgcfg"
mkdir -p "$HOME" "$TMP/bin"
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_EDITOR
unset SYG_ALLOW_DIRECT_PUSH SYG_DIRECT_PUSH SYG_DIRECT_PUSH_SKIP SYG_DIRECT_PUSH_EXEMPT_PATHS SYG_DIRECT_PUSH_CACHE_TTL GH_HOST
printf '[user]\n\tname = probe\n\temail = probe@example.invalid\n' >"$TMP/gbase"
cp "$TMP/gbase" "$TMP/ghook"
printf '[core]\n\thooksPath = %s\n' "$HOOKS" >>"$TMP/ghook"
export GIT_CONFIG_GLOBAL="$TMP/gbase"

export GHLOG="$TMP/gh.log"
cat >"$TMP/bin/gh" <<'SHIM'
#!/bin/bash
echo "$*" >>"$GHLOG"
case "${FAKE_GH_MODE:-none}" in
  pr) echo '[{"type":"deletion","ruleset_source":"o/r","ruleset_source_type":"Repository","ruleset_id":42},{"type":"pull_request","ruleset_source":"o/r","ruleset_source_type":"Repository","ruleset_id":42}]' ;;
  none) echo '[]' ;;
  page2)
    # page 1 holds the deletion rule; the pull_request rule is on page 2, reached by --paginate
    paged=0; for a in "$@"; do [ "$a" = --paginate ] && paged=1; done
    if [ "$paged" = 1 ]; then
      echo '[{"type":"deletion","ruleset_source":"o/r","ruleset_source_type":"Repository","ruleset_id":42},{"type":"pull_request","ruleset_source":"o/r","ruleset_source_type":"Repository","ruleset_id":42}]'
    else
      echo '[{"type":"deletion","ruleset_source":"o/r","ruleset_source_type":"Repository","ruleset_id":42}]'
    fi ;;
  host)
    # the pr array only for github.com: the --hostname value, else GH_HOST, else github.com
    h="${GH_HOST:-github.com}"; prev=""
    for a in "$@"; do [ "$prev" = --hostname ] && h="$a"; prev="$a"; done
    if [ "$h" = github.com ]; then
      echo '[{"type":"deletion","ruleset_source":"o/r","ruleset_source_type":"Repository","ruleset_id":42},{"type":"pull_request","ruleset_source":"o/r","ruleset_source_type":"Repository","ruleset_id":42}]'
    else
      echo '[]'
    fi ;;
  *) echo "gh: boom" >&2; exit 1 ;;
esac
SHIM
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
GHURL=https://github.com/o/r.git

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

n=0
fresh() { # -> $R: repo with a pushed base commit (a.txt) on main, remote $R.git; FAKE_GH_MODE reset
  n=$((n + 1)); R="$TMP/r$n"
  git init -q --bare "$R.git" && git init -q -b main "$R" \
    && git -C "$R" remote add origin "$R.git" \
    && echo base >"$R/a.txt" && git -C "$R" add a.txt && git -C "$R" commit -q -m base \
    && git -C "$R" push -q origin main || { echo "FAIL: fixture $R"; exit 1; }
  : >"$GHLOG"; export XDG_CACHE_HOME="$TMP/cache$n"
  FAKE_GH_MODE=none
}
commit() { # commit FILE [CONTENT]: add/modify one file in $R, one commit
  mkdir -p "$R/$(dirname "$1")"; printf '%s\n' "${2:-$RANDOM$RANDOM}" >"$R/$1"
  git -C "$R" add -- "$1" && git -C "$R" commit -q -m "edit $1" || { echo "FAIL: commit $1"; exit 1; }
}
push() { # push ARGS...: runs git push in $R with the hook on; sets RC and ERR; env passes through
  ERR=$(cd "$R" && GIT_CONFIG_GLOBAL="$TMP/ghook" FAKE_GH_MODE="$FAKE_GH_MODE" \
    SYG_DIRECT_PUSH_URL_OVERRIDE="${URLO-$GHURL}" git push "$@" 2>&1 >/dev/null)
  RC=$?
}
calls() { [ -f "$GHLOG" ] && wc -l <"$GHLOG" | tr -d ' ' || echo 0; }
expect_block() { # expect_block LABEL [needle...]
  local label=$1; shift
  if [ "$RC" -eq 0 ]; then bad "$label: push went through"; return; fi
  local s; for s in "$@"; do
    case "$ERR" in *"$s"*) ;; *) bad "$label: stderr lacks '$s': $ERR"; return ;; esac
  done
  ok "$label"
}
expect_pass() { # expect_pass LABEL GHCALLS
  if [ "$RC" -ne 0 ]; then bad "$1: push refused: $ERR"; return; fi
  [ "$(calls)" = "$2" ] || { bad "$1: gh called $(calls) times, wanted $2"; return; }
  ok "$1"
}

# --- purpose canary: guard off, every shape passes ---------------------------
fresh; FAKE_GH_MODE="pr"; commit code.txt
SYG_DIRECT_PUSH=0 push origin main
expect_pass "canary: SYG_DIRECT_PUSH=0 lets a code push to a protected main through" 0

# --- blocked shapes ----------------------------------------------------------
fresh; FAKE_GH_MODE="pr"; commit code.txt
push origin main
expect_block "protected main: names branch, ruleset, bypass" "main" "pull request" "42" "SYG_ALLOW_DIRECT_PUSH=1" "owner"

fresh; FAKE_GH_MODE="pr"; commit code.txt
push origin HEAD:main
expect_block "HEAD:main" "pull request"

fresh; FAKE_GH_MODE="pr"; commit code.txt
push origin HEAD:refs/heads/main
expect_block "HEAD:refs/heads/main" "pull request"

fresh; FAKE_GH_MODE="pr"; commit code.txt
printf '#!/bin/bash\ngit push origin "$1"\n' >"$TMP/wrap.sh"
ERR=$(cd "$R" && GIT_CONFIG_GLOBAL="$TMP/ghook" FAKE_GH_MODE="pr" SYG_DIRECT_PUSH_URL_OVERRIDE=$GHURL bash "$TMP/wrap.sh" main 2>&1 >/dev/null); RC=$?
expect_block "wrapper script that pushes" "pull request"

fresh; FAKE_GH_MODE="pr"; commit code.txt
ERR=$(cd "$R" && GIT_CONFIG_GLOBAL="$TMP/ghook" FAKE_GH_MODE="pr" SYG_DIRECT_PUSH_URL_OVERRIDE=$GHURL bash -c 'B=main; git push origin "HEAD:$B"' 2>&1 >/dev/null); RC=$?
expect_block "variable refspec" "pull request"

fresh; FAKE_GH_MODE="pr"; commit backlog/tasks/t1.md; commit code.txt
push origin main
expect_block "mixed backlog + code range" "pull request"

fresh; FAKE_GH_MODE="pr"; commit code.txt; git -C "$R" rm -q code.txt && git -C "$R" commit -q -m undo
push origin main
expect_block "revert-hiding: code added then removed in a later commit" "pull request"

fresh; FAKE_GH_MODE="pr"; BASE=$(git -C "$R" rev-parse HEAD)
commit code.txt; git -C "$R" rm -q code.txt && git -C "$R" commit -q -m undo
commit backlog/tasks/g.md
mkdir -p "$R/.git/info" && echo "$(git -C "$R" rev-parse HEAD) $BASE" >"$R/.git/info/grafts"
push origin main
expect_block "a graft that hides the code commits of a backlog tip" "pull request"

fresh; FAKE_GH_MODE="pr"
git -C "$R" checkout -q -b side; commit backlog/tasks/s.md; git -C "$R" checkout -q main; commit backlog/tasks/m.md
git -C "$R" merge -q --no-ff side -m merge >/dev/null
push origin main
expect_block "a merge commit in an otherwise backlog-only range" "pull request"

fresh; FAKE_GH_MODE="pr"; commit .github/change-class.toml 'version = 1
[ledger]
paths = ["**"]
store_lint = ["true"]
bypass_rules = ["pull_request"]'; commit code.txt
push origin main
expect_block "a policy edit inside the same push does not exempt it" "pull request"

fresh; FAKE_GH_MODE=err; commit code.txt
push origin main
expect_block "gh error on the default branch fails closed" "main" "SYG_ALLOW_DIRECT_PUSH=1"
case "$ERR" in *"could not"*|*"unreadable"*|*"cannot read"*) ok "gh error message names the cause" ;; *) bad "gh error message names no cause: $ERR" ;; esac

fresh; FAKE_GH_MODE=err; commit code.txt
SYG_DIRECT_PUSH_GH="$TMP/no-such-gh" push origin main
expect_block "no gh binary on the default branch fails closed" "SYG_ALLOW_DIRECT_PUSH=1"

fresh; FAKE_GH_MODE="pr"; commit code.txt
SYG_ALLOW_DIRECT_PUSH=1 push origin main
push -f origin HEAD~1:main
expect_block "force-push rewind (empty range of added commits) is not exempt" "pull request"

fresh; FAKE_GH_MODE="pr"; commit code.txt
SYG_ALLOW_DIRECT_PUSH=1 push origin main
git -C "$R" checkout -q -b alt HEAD~1; commit backlog/tasks/swap.md
push -f origin alt:main
expect_block "force-push rewrite with a backlog-only commit on top is not exempt" "pull request"

fresh; FAKE_GH_MODE="pr"
commit .github/change-class.toml 'version = 1
[ledger]
paths = ["**"]
store_lint = ["true"]
bypass_rules = ["pull_request"]'
P=$(git -C "$R" rev-parse HEAD); commit code.txt
git -C "$R" update-ref refs/remotes/origin/main "$P"
push origin main
expect_block "a moved remote-tracking ref does not supply the policy (the advertised tip does)" "pull request"

fresh; FAKE_GH_MODE="pr"; commit code.txt
URLO=https://GitHub.com/o/r.git push origin main
expect_block "mixed-case github host is still judged" "pull request"

fresh; FAKE_GH_MODE="pr"; commit code.txt
push "$R.git" main
expect_block "push to an explicit URL instead of a named remote is judged" "pull request"

fresh; FAKE_GH_MODE="pr"; commit backlog/tasks/t1.md
push "$R.git" main
expect_pass "explicit URL, backlog-only range exempt (policy read at the advertised tip)" 0

# no python3 on PATH: the bash fallback blocks main/master only
mkdir -p "$TMP/nopy"
ln -s "$(command -v git)" "$TMP/nopy/git"; ln -s "$(command -v bash)" "$TMP/nopy/bash"
ln -s "$(command -v grep)" "$TMP/nopy/grep"; ln -s "$(command -v sed)" "$TMP/nopy/sed"
ln -s "$(command -v cat)" "$TMP/nopy/cat"; ln -s "$(command -v mktemp)" "$TMP/nopy/mktemp"
ln -s "$(command -v dirname)" "$TMP/nopy/dirname"
ln -s "$(command -v tr)" "$TMP/nopy/tr"; ln -s "$(command -v env)" "$TMP/nopy/env"
ln -s "$(command -v uname)" "$TMP/nopy/uname"; ln -s "$(command -v head)" "$TMP/nopy/head"
fresh; FAKE_GH_MODE="pr"; commit code.txt
TMPDIR="$TMP" PATH="$TMP/nopy" push origin main
expect_block "no python3: a push to main is refused by the bash fallback" "python3 not found"
fresh; FAKE_GH_MODE="pr"; commit code.txt
TMPDIR="$TMP" PATH="$TMP/nopy" push origin HEAD:feat/np
expect_pass "no python3: a push to another branch passes" 0

fresh; FAKE_GH_MODE="page2"; commit code.txt
push origin main
expect_block "a pull-request rule past the first page blocks" "pull request"

fresh; FAKE_GH_MODE="host"; commit code.txt
export GH_HOST=ghe.example.invalid
push origin main
unset GH_HOST
expect_block "GH_HOST does not move the rules lookup off github.com" "pull request"

# --- passes ------------------------------------------------------------------
fresh; FAKE_GH_MODE="pr"; commit code.txt
SYG_ALLOW_DIRECT_PUSH=1 push origin main
expect_pass "bypass env (owner's word)" 0

fresh; FAKE_GH_MODE="pr"; commit backlog/tasks/t1.md; commit backlog/tasks/t2.md
push origin main
expect_pass "backlog-only range exempt, no network" 0

fresh; FAKE_GH_MODE="pr"
push origin main
expect_pass "empty range (nothing new) exempt" 0

fresh; FAKE_GH_MODE=none; commit code.txt
push origin main
expect_pass "unprotected branch" 1

fresh; FAKE_GH_MODE="pr"; commit code.txt
push origin HEAD:cloud-test/x
expect_pass "cloud-test/* scratch branch, no lookup" 0

fresh; FAKE_GH_MODE="pr"; commit code.txt
SYG_DIRECT_PUSH_SKIP='feat/*' push origin HEAD:feat/y
expect_pass "custom skip glob" 0

fresh; FAKE_GH_MODE=none; commit code.txt; push origin HEAD:feat/z; : >"$GHLOG"; FAKE_GH_MODE="pr"
push origin --delete feat/z
expect_pass "branch delete" 0

fresh; FAKE_GH_MODE="pr"; git -C "$R" tag v1
push origin v1
expect_pass "tag push" 0

fresh; FAKE_GH_MODE="pr"; commit code.txt
URLO="" push origin main
expect_pass "non-github remote url" 0

fresh; FAKE_GH_MODE=err; commit code.txt
push origin HEAD:feat/q
if [ "$RC" -eq 0 ]; then
  case "$ERR" in *"feat/q"*) ok "gh error on a feature branch passes with a note" ;; *) bad "no note on feature-branch lookup error: $ERR" ;; esac
else bad "gh error on a feature branch refused: $ERR"; fi

# --- cache -------------------------------------------------------------------
fresh; FAKE_GH_MODE="pr"; commit code.txt
push origin main; push origin main
[ "$(calls)" = 1 ] && ok "cache: second push makes no gh call" || bad "cache: gh called $(calls) times"

fresh; FAKE_GH_MODE=err; commit code.txt
push origin main; FAKE_GH_MODE=none; push origin main
if [ "$RC" -eq 0 ] && [ "$(calls)" = 2 ]; then ok "cache: an error is not cached"; else bad "cache: error cached? rc=$RC calls=$(calls)"; fi

fresh; FAKE_GH_MODE="pr"; commit code.txt
push origin main; SYG_DIRECT_PUSH_CACHE_TTL=0 push origin main
[ "$(calls)" = 2 ] && ok "cache: expired entry refetches" || bad "cache: ttl 0 made $(calls) calls"

fresh; FAKE_GH_MODE="pr"; commit code.txt
push origin main; FAKE_GH_MODE=err; SYG_DIRECT_PUSH_CACHE_TTL=0 push origin main
expect_block "cache: lookup error falls back to the expired entry" "pull request" "42"

# --- ledger policy at the tracking ref --------------------------------------
fresh; FAKE_GH_MODE="pr"
commit .github/change-class.toml 'version = 1
[ledger]
paths = ["ledger/**"]
store_lint = ["true"]
bypass_rules = ["pull_request"]'
SYG_ALLOW_DIRECT_PUSH=1 push origin main
commit ledger/a.md
push origin main
expect_pass "policy table: a declared ledger path is exempt" 0
commit backlog/tasks/t1.md
push origin main
expect_block "policy table governs: backlog/** is not declared" "pull request"

fresh; FAKE_GH_MODE="pr"
commit .github/change-class.toml 'version = 1
[ledger]
paths = ["ledger/**"]
store_lint = ["true"]'
SYG_ALLOW_DIRECT_PUSH=1 push origin main
commit ledger/a.md
push origin main
expect_block "policy table without bypass_rules pull_request: not exempt" "pull request"

# --- new branch: a moved remote-tracking ref supplies no policy -------------
fresh; FAKE_GH_MODE="pr"
commit .github/change-class.toml 'version = 1
[ledger]
paths = ["**"]
store_lint = ["true"]
bypass_rules = ["pull_request"]'
P=$(git -C "$R" rev-parse HEAD); commit code.txt
git -C "$R" update-ref refs/remotes/origin/feat/x "$P"
push origin HEAD:feat/x
expect_block "new branch: a moved tracking ref does not supply a permissive policy" "pull request"

# a moved tracking ref must not shrink a new branch's range either: the earlier code commit
# is hidden, only a backlog-only tip is left
fresh; FAKE_GH_MODE="pr"; commit code.txt; commit backlog/tasks/tip.md
git -C "$R" update-ref refs/remotes/origin/feat/h HEAD~1
push origin HEAD:feat/h
expect_block "new branch: a moved tracking ref cannot hide earlier commits from the range" "pull request"

# --- a remote URL naming github that does not parse (ssh host alias) ---------
fresh; FAKE_GH_MODE="pr"; commit code.txt
URLO=git@github.com-work:o/r.git push origin main
expect_pass "ssh host alias: the push is not checked" 0
case "$ERR" in *"not checked"*) ok "ssh host alias: a note says so" ;; *) bad "ssh host alias: no note: $ERR" ;; esac

# --- config files cannot set the bypass or switch the guard off -------------
fresh; FAKE_GH_MODE="pr"; commit code.txt
mkdir -p "$TMP/xdgcfg/seyag"; printf 'syg_allow_direct_push = "1"\n' >"$TMP/xdgcfg/seyag/config.toml"
SYG_CONFIG=1 push origin main
expect_block "user config.toml cannot set SYG_ALLOW_DIRECT_PUSH" "pull request"
# positive control: the same user config.toml IS read (a host setting there turns the guard off)
fresh; FAKE_GH_MODE="pr"; commit code.txt
printf 'syg_direct_push = "0"\n' >"$TMP/xdgcfg/seyag/config.toml"
SYG_CONFIG=1 push origin main
expect_pass "control: user config.toml syg_direct_push = 0 is read and turns the guard off" 0
: >"$TMP/xdgcfg/seyag/config.toml"

fresh; FAKE_GH_MODE="pr"; commit code.txt
mkdir -p "$R/.claude"; printf 'syg_direct_push = "0"\n' >"$R/.claude/seyag.toml"
SYG_CONFIG=1 push origin main
expect_block "project seyag.toml cannot switch the guard off (host setting)" "pull request" "host knob"

# --- exempt push still meets the backlog lint ------------------------------
fresh; FAKE_GH_MODE="pr"
mkdir -p "$R/backlog/tasks"; printf 'project_name: x\n' >"$R/backlog/config.yml"
git -C "$R" add -A && git -C "$R" commit -q -m store && SYG_DIRECT_PUSH=0 push origin main
printf -- '---\nid: TASK-1\ntitle: a\nstatus: To Do\n---\n' >"$R/backlog/tasks/task-1 - bad.md"
git -C "$R" add -A && git -C "$R" commit -q -m badtask
push origin main
expect_block "exempt backlog push with a lint failure is still refused" "backlog-lint"

echo
[ "$fail" -eq 0 ] && echo "prepush-direct probe: ALL PASSED" || echo "prepush-direct probe: FAILURES"
exit "$fail"
