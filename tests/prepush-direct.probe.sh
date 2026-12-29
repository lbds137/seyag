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
SGH="$REPO/plugins/seyag/bin/seyag-git-hooks"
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

# --- new branch: unprotected push & repeat cache (#793/#794 low (3)) --------
fresh; FAKE_GH_MODE=none; commit backlog/tasks/x.md
push origin HEAD:feat/n
rc1=$RC; c1=$(calls)
push origin HEAD:feat/n
rc2=$RC; c2=$(calls)
if [ "$rc1" -eq 0 ] && [ "$c1" = 1 ] && [ "$rc2" -eq 0 ] && [ "$c2" = 1 ]; then
  ok "new branch: unprotected push makes 1 gh call and repeat hits cache"
else
  bad "new branch: unprotected push makes 1 gh call and repeat hits cache (rc1=$rc1 c1=$c1 rc2=$rc2 c2=$c2)"
fi

# --- fresh none cache skips change-class (#792 r1/r2 low (6)) ---------------
fresh; FAKE_GH_MODE=none; commit code.txt
push origin main
: >"$GHLOG"
CCLOG="$TMP/cc.log"; : >"$CCLOG"
cat >"$TMP/fake-cc" <<SHIM
#!/bin/bash
echo "\$*" >>"$CCLOG"
exit 1
SHIM
chmod +x "$TMP/fake-cc"
printf '%s %s refs/heads/main %s\n' \
  "$(git -C "$R" rev-parse HEAD)" "$(git -C "$R" rev-parse HEAD)" "$(git -C "$R" rev-parse HEAD~1)" >"$TMP/buf"
ERR=$(cd "$R" && FAKE_GH_MODE="pr" python3 -I -B "$REPO/plugins/seyag/hooks/lib/prepush_direct.py" \
  "$TMP/buf" origin "$GHURL" "$TMP/fake-cc" 2>&1 >/dev/null); RC=$?
cc_calls=$(wc -l <"$CCLOG" | tr -d ' ')
if [ "$RC" -eq 0 ] && [ "$cc_calls" = 0 ] && [ "$(calls)" = 0 ]; then
  ok "cache: fresh none cache skips change-class (0 invocations, 0 gh calls)"
else
  bad "cache: fresh none cache skips change-class (0 invocations, 0 gh calls) (rc=$RC cc=$cc_calls gh=$(calls) err=$ERR)"
fi

# --- husky-style repo-local core.hooksPath (TASK-471) -----------------------
MARKER="$TMP/husky-next.ran"
hfresh() { # like fresh, but installs .husky/_/pre-push calling seyag-git-hooks direct-push
  fresh
  git -C "$R" config core.hooksPath .husky/_
  mkdir -p "$R/.husky/_"
  cat >"$R/.husky/_/pre-push" <<HOOK
#!/bin/sh
"$SGH" direct-push "\$1" "\$2" || exit \$?
: >"$MARKER"
HOOK
  chmod +x "$R/.husky/_/pre-push"
  rm -f "$MARKER"
}
hpush() { # hpush ARGS...: runs git push with NO global hooksPath (only .husky/_/pre-push)
  rm -f "$MARKER"
  ERR=$(cd "$R" && PATH="${HPUSH_PATH:-$PATH}" GIT_CONFIG_GLOBAL="$TMP/gbase" FAKE_GH_MODE="$FAKE_GH_MODE" \
    SYG_DIRECT_PUSH_URL_OVERRIDE="${URLO-$GHURL}" git push "$@" 2>&1 >/dev/null)
  RC=$?
}

# 1. Protected branch code push -> blocks and stops the repo hook
hfresh; FAKE_GH_MODE="pr"; commit code.txt
hpush origin main
if [ "$RC" -ne 0 ] && [ ! -e "$MARKER" ] \
  && [[ "$ERR" == *"main"* && "$ERR" == *"pull request"* && "$ERR" == *"42"* && "$ERR" == *"SYG_ALLOW_DIRECT_PUSH=1"* ]]; then
  ok "husky: protected main code push is refused and stops the repo hook"
else
  bad "husky: protected main code push is refused and stops the repo hook (rc=$RC marker=$( [ -e "$MARKER" ] && echo yes || echo no ) err=$ERR)"
fi

# 2. Protected branch ledger-only fast-forward -> passes (0 gh calls) and runs the repo hook
hfresh; FAKE_GH_MODE="pr"; commit backlog/tasks/t1.md
hpush origin main
if [ "$RC" -eq 0 ] && [ "$(calls)" = 0 ] && [ -e "$MARKER" ]; then
  ok "husky: ledger-only fast-forward passes (0 gh calls) and runs the repo hook"
else
  bad "husky: ledger-only fast-forward passes (0 gh calls) and runs the repo hook (rc=$RC gh=$(calls) marker=$( [ -e "$MARKER" ] && echo yes || echo no ) err=$ERR)"
fi

# 3. Protected branch with SYG_ALLOW_DIRECT_PUSH=1 in env -> passes (0 gh calls)
hfresh; FAKE_GH_MODE="pr"; commit code.txt
SYG_ALLOW_DIRECT_PUSH=1 hpush origin main
expect_pass "husky: SYG_ALLOW_DIRECT_PUSH=1 in env passes (0 gh calls)" 0

# 4. User config.toml syg_allow_direct_push = "1" -> still blocks
hfresh; FAKE_GH_MODE="pr"; commit code.txt
mkdir -p "$TMP/xdgcfg/seyag"; printf 'syg_allow_direct_push = "1"\n' >"$TMP/xdgcfg/seyag/config.toml"
SYG_CONFIG=1 hpush origin main
expect_block "husky: user config.toml cannot set SYG_ALLOW_DIRECT_PUSH" "pull request"
: >"$TMP/xdgcfg/seyag/config.toml"

# 5. Env SYG_DIRECT_PUSH=0 -> passes (0 gh calls)
hfresh; FAKE_GH_MODE="pr"; commit code.txt
SYG_DIRECT_PUSH=0 hpush origin main
expect_pass "husky: SYG_DIRECT_PUSH=0 in env passes (0 gh calls)" 0

# 6. User config.toml syg_direct_push = "0" -> passes (0 gh calls)
hfresh; FAKE_GH_MODE="pr"; commit code.txt
printf 'syg_direct_push = "0"\n' >"$TMP/xdgcfg/seyag/config.toml"
SYG_CONFIG=1 hpush origin main
expect_pass "husky: user config.toml syg_direct_push = 0 passes (0 gh calls)" 0
: >"$TMP/xdgcfg/seyag/config.toml"

# 7. Project .claude/seyag.toml syg_direct_push = "0" -> warns host knob and still blocks
hfresh; FAKE_GH_MODE="pr"; commit code.txt
mkdir -p "$R/.claude"; printf 'syg_direct_push = "0"\n' >"$R/.claude/seyag.toml"
SYG_CONFIG=1 hpush origin main
expect_block "husky: project seyag.toml cannot switch the guard off" "pull request" "host knob"

# 8. Foreign --git-dir push from foreign cwd with malformed .claude/seyag.toml
hfresh; FAKE_GH_MODE="pr"; commit code.txt
git -C "$R" config core.hooksPath "$R/.husky/_"
mkdir -p "$TMP/foreign/.claude"
git init -q "$TMP/foreign"
printf 'not valid toml [[[\n' >"$TMP/foreign/.claude/seyag.toml"
ERR=$(cd "$TMP/foreign" && GIT_CONFIG_GLOBAL="$TMP/gbase" SYG_CONFIG=1 FAKE_GH_MODE="pr" \
  SYG_DIRECT_PUSH_URL_OVERRIDE="$GHURL" git --git-dir="$R/.git" push origin main 2>&1 >/dev/null)
RC=$?
if [ "$RC" -ne 0 ] && [[ "$ERR" == *"pull request"* ]] && [[ "$ERR" != *"seyag config:"* ]]; then
  ok "husky: foreign --git-dir push ignores foreign .claude/seyag.toml"
else
  bad "husky: foreign --git-dir push ignores foreign .claude/seyag.toml (rc=$RC err=$ERR)"
fi

# 9. Non-github.com remote with malformed user config.toml -> passes (0 gh calls), no config warning
hfresh; FAKE_GH_MODE="pr"; commit code.txt
printf 'not valid toml [[[\n' >"$TMP/xdgcfg/seyag/config.toml"
SYG_CONFIG=1 URLO="" hpush origin main
if [ "$RC" -eq 0 ] && [ "$(calls)" = 0 ] && [[ "$ERR" != *"seyag config:"* ]]; then
  ok "husky: non-github remote skips config load"
else
  bad "husky: non-github remote skips config load (rc=$RC gh=$(calls) err=$ERR)"
fi
: >"$TMP/xdgcfg/seyag/config.toml"

# 10. No python3 (and no readlink/rm/touch) on PATH=$TMP/nopy
hfresh; FAKE_GH_MODE="pr"; commit code.txt
TMPDIR="$TMP" HPUSH_PATH="$TMP/nopy" hpush origin main
expect_block "husky: no python3 blocks main" "python3 not found"
hfresh; FAKE_GH_MODE="pr"; commit code.txt
TMPDIR="$TMP" HPUSH_PATH="$TMP/nopy" hpush origin HEAD:feat/np
if [ "$RC" -eq 0 ] && [[ "$ERR" == *"note: python3 not found"* ]] && [ -e "$MARKER" ]; then
  ok "husky: no python3 passes feat/np with note"
else
  bad "husky: no python3 passes feat/np with note (rc=$RC marker=$( [ -e "$MARKER" ] && echo yes || echo no ) err=$ERR)"
fi

# 11. Capture-first snippet preserves stdin for a second reader (e.g. git lfs)
SECOND="$TMP/husky-second-reader.out"
hfresh
cat >"$R/.husky/_/pre-push" <<HOOK
#!/bin/sh
refs=\$(cat)
printf '%s\n' "\$refs" | "$SGH" direct-push "\$1" "\$2" || exit \$?
printf '%s\n' "\$refs" | cat >"$SECOND"
HOOK
chmod +x "$R/.husky/_/pre-push"
FAKE_GH_MODE="pr"; commit backlog/tasks/t2.md
rm -f "$SECOND"
hpush origin main
if [ "$RC" -eq 0 ] && [ "$(calls)" = 0 ] && [ -s "$SECOND" ] && grep -qF "refs/heads/main" "$SECOND"; then
  ok "husky: capture-first snippet preserves stdin for a second reader (e.g. git lfs)"
else
  bad "husky: capture-first snippet preserves stdin for a second reader (e.g. git lfs) (rc=$RC gh=$(calls) second=$(cat "$SECOND" 2>/dev/null) err=$ERR)"
fi

hfresh
cat >"$R/.husky/_/pre-push" <<HOOK
#!/bin/sh
refs=\$(cat)
printf '%s\n' "\$refs" | "$SGH" direct-push "\$1" "\$2" || exit \$?
printf '%s\n' "\$refs" | cat >"$SECOND"
HOOK
chmod +x "$R/.husky/_/pre-push"
FAKE_GH_MODE="pr"; commit code.txt
rm -f "$SECOND"
hpush origin main
if [ "$RC" -ne 0 ] && [ ! -e "$SECOND" ]; then
  ok "husky: capture-first snippet stops before second reader on blocked push"
else
  bad "husky: capture-first snippet stops before second reader on blocked push (rc=$RC second=$( [ -e "$SECOND" ] && echo yes || echo no ) err=$ERR)"
fi

echo
[ "$fail" -eq 0 ] && echo "prepush-direct probe: ALL PASSED" || echo "prepush-direct probe: FAILURES"
exit "$fail"
