#!/bin/bash
# Fixture check for the pre-push PR-state warning (lib/prepush_pr_state.py; TASK-84):
# a push that continues a merged or closed pull request prints one warning on
# stderr. Real `git push` runs to local bare remotes with the seyag hooks dir as
# core.hooksPath (through a scratch GIT_CONFIG_GLOBAL, never the real one), a fake
# `gh` first on PATH that logs every call and prints $FAKE_PRS, and
# SYG_DIRECT_PUSH_URL_OVERRIDE giving the hook a github URL for the lookup.
# SYG_DIRECT_PUSH=0 keeps the direct-push check out, so only this check calls gh.
#
# Every row also checks that the push exited 0 and the remote ref moved (or, for a
# delete, went away). The check never blocks, so no row expects a refusal.
#
# Usage: tests/prepush-pr-state.probe.sh (from anywhere)

set -uo pipefail
export SYG_CONFIG=0   # the host's config.toml must not leak into the fixtures
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOKS="$REPO/plugins/seyag/git-hooks"
export PYTHONDONTWRITEBYTECODE=1

TMP=$(mktemp -d) || { echo "FAIL: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" GIT_CEILING_DIRECTORIES="$TMP" GIT_CONFIG_SYSTEM=/dev/null
export XDG_CACHE_HOME="$TMP/cache" XDG_CONFIG_HOME="$TMP/xdgcfg"
mkdir -p "$HOME" "$TMP/bin" "$TMP/xdgcfg/seyag"
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_EDITOR
unset SYG_ALLOW_DIRECT_PUSH SYG_DIRECT_PUSH_SKIP SYG_DIRECT_PUSH_EXEMPT_PATHS SYG_DIRECT_PUSH_CACHE_TTL GH_HOST
unset SYG_PRE_PUSH_PR_STATE
export SYG_DIRECT_PUSH=0
printf '[user]\n\tname = probe\n\temail = probe@example.invalid\n' >"$TMP/gbase"
cp "$TMP/gbase" "$TMP/ghook"
printf '[core]\n\thooksPath = %s\n' "$HOOKS" >>"$TMP/ghook"
export GIT_CONFIG_GLOBAL="$TMP/gbase"

export GHLOG="$TMP/gh.log"
export FAKE_PRS='[]' FAKE_GH_MODE=ok
cat >"$TMP/bin/gh" <<'SHIM'
#!/bin/bash
echo "$*" >>"$GHLOG"
case "${FAKE_GH_MODE:-ok}" in
  err) echo "gh: boom" >&2; exit 1 ;;
  junk) echo "not json" ;;
  *) printf '%s\n' "${FAKE_PRS:-[]}" ;;
esac
SHIM
chmod +x "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"
GHURL=https://github.com/o/r.git

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

n=0
fresh() { # -> $R: repo with a pushed base commit (a.txt) on main, remote $R.git; lookups reset
  n=$((n + 1)); R="$TMP/r$n"
  git init -q --bare "$R.git" && git init -q -b main "$R" \
    && git -C "$R" remote add origin "$R.git" \
    && echo base >"$R/a.txt" && git -C "$R" add a.txt && git -C "$R" commit -q -m base \
    && git -C "$R" push -q origin main || { echo "FAIL: fixture $R"; exit 1; }
  : >"$GHLOG"; export XDG_CACHE_HOME="$TMP/cache$n"
  FAKE_GH_MODE=ok; FAKE_PRS='[]'
}
commit() { # commit FILE [CONTENT]: add/modify one file in $R, one commit (no hook: plain git)
  mkdir -p "$R/$(dirname "$1")"; printf '%s\n' "${2:-$RANDOM$RANDOM}" >"$R/$1"
  git -C "$R" add -- "$1" && git -C "$R" commit -q -m "edit $1" || { echo "FAIL: commit $1"; exit 1; }
}
seed() { # seed BRANCH: plain-git push of HEAD to BRANCH on the remote (no hook, no lookup)
  git -C "$R" push -q origin "HEAD:refs/heads/$1" || { echo "FAIL: seed $1"; exit 1; }
}
push() { # push ARGS...: git push in $R with the hook on; sets RC and ERR; env passes through
  ERR=$(cd "$R" && GIT_CONFIG_GLOBAL="$TMP/ghook" SYG_DIRECT_PUSH_URL_OVERRIDE="${URLO-$GHURL}" \
    git push "$@" 2>&1 >/dev/null)
  RC=$?
}
calls() { [ -f "$GHLOG" ] && wc -l <"$GHLOG" | tr -d ' ' || echo 0; }
pr_json() { # pr_json NUMBER STATE MERGED_AT(empty = none) HEAD_SHA BRANCH  -> one-PR JSON list
  local merged=null
  [ -n "$3" ] && merged="\"$3\""
  printf '[{"number":%s,"state":"%s","merged_at":%s,"html_url":"https://github.com/o/r/pull/%s","head":{"ref":"%s","sha":"%s"}}]' \
    "$1" "$2" "$merged" "$1" "$5" "$4"
}
# check LABEL GH_CALLS WARN REF WANT [NEEDLE...]
#   WARN yes|no: a "seyag pre-push: warning:" line must / must not be on stderr
#   REF/WANT: the remote ref must resolve to WANT ("" = the ref must be gone)
#   NEEDLE: must appear in stderr; "!NEEDLE" must not; "log:TEXT" must appear in the gh log
check() {
  local label=$1 want_calls=$2 warn=$3 ref=$4 want=$5 got s
  shift 5
  if [ "$RC" -ne 0 ]; then bad "$label: push refused: $ERR"; return; fi
  got=$(git -C "$R.git" rev-parse -q --verify "$ref" 2>/dev/null)
  [ "$got" = "$want" ] || { bad "$label: remote $ref is '$got', wanted '$want'"; return; }
  [ "$(calls)" = "$want_calls" ] || { bad "$label: gh called $(calls) times, wanted $want_calls"; return; }
  case "$warn" in
    yes) case "$ERR" in *"seyag pre-push: warning:"*) ;; *) bad "$label: no warning on stderr: $ERR"; return ;; esac ;;
    no) case "$ERR" in *"seyag pre-push: warning:"*) bad "$label: unexpected warning: $ERR"; return ;; esac ;;
  esac
  for s in "$@"; do
    case "$s" in
      log:*) grep -qF -- "${s#log:}" "$GHLOG" || { bad "$label: gh log lacks '${s#log:}'"; return; } ;;
      !*) case "$ERR" in *"${s#!}"*) bad "$label: stderr has '${s#!}': $ERR"; return ;; esac ;;
      *) case "$ERR" in *"$s"*) ;; *) bad "$label: stderr lacks '$s': $ERR"; return ;; esac ;;
    esac
  done
  ok "$label"
}

# --- warnings ------------------------------------------------------------------
fresh; commit f1.txt; seed feat/a; H=$(git -C "$R" rev-parse HEAD); commit f2.txt
FAKE_PRS=$(pr_json 7 closed 2026-12-20T10:00:00Z "$H" feat/a)
push origin HEAD:feat/a
check "merged PR at the remote tip warns with number, state and URL" 1 yes \
  refs/heads/feat/a "$(git -C "$R" rev-parse HEAD)" "PR #7" "merged" "https://github.com/o/r/pull/7"

fresh; commit f1.txt; seed feat/b; H=$(git -C "$R" rev-parse HEAD); commit f2.txt
FAKE_PRS=$(pr_json 8 closed "" "$H" feat/b)
push origin HEAD:feat/b
check "closed PR at the remote tip warns and mentions reopening" 1 yes \
  refs/heads/feat/b "$(git -C "$R" rev-parse HEAD)" "PR #8" "closed without merging" "https://github.com/o/r/pull/8" "reopen"

fresh; commit f1.txt; seed feat/c; H=$(git -C "$R" rev-parse HEAD); commit f2.txt
FAKE_PRS=$(pr_json 12 closed 2026-12-20T10:00:00Z "$H" feat/c)
push origin HEAD:feat/c
check "merged warning does not mention reopening" 1 yes \
  refs/heads/feat/c "$(git -C "$R" rev-parse HEAD)" "PR #12" "!reopen"

fresh; commit f1.txt; seed feat/d; H=$(git -C "$R" rev-parse HEAD)
git -C "$R" push -q origin --delete feat/d; commit f2.txt
FAKE_PRS=$(pr_json 9 closed 2026-12-20T10:00:00Z "$H" feat/d)
push origin HEAD:feat/d
check "deleted branch pushed again on top of the merged head warns" 1 yes \
  refs/heads/feat/d "$(git -C "$R" rev-parse HEAD)" "PR #9"

fresh; commit f1.txt; seed feat/r; H=$(git -C "$R" rev-parse HEAD)
git -C "$R" checkout -q -b alt HEAD~1; commit f3.txt
FAKE_PRS=$(pr_json 13 closed 2026-12-20T10:00:00Z "$H" feat/r)
push -f origin HEAD:feat/r
check "force-push that rewrites the merged head warns" 1 yes \
  refs/heads/feat/r "$(git -C "$R" rev-parse HEAD)" "PR #13"

# --- silent --------------------------------------------------------------------
fresh; commit f1.txt; seed feat/o; H=$(git -C "$R" rev-parse HEAD); commit f2.txt
FAKE_PRS='[{"number":10,"state":"open","merged_at":null,"html_url":"https://github.com/o/r/pull/10","head":{"ref":"feat/o","sha":"'"$H"'"}},{"number":11,"state":"closed","merged_at":"2026-12-20T10:00:00Z","html_url":"https://github.com/o/r/pull/11","head":{"ref":"feat/o","sha":"'"$H"'"}}]'
push origin HEAD:feat/o
check "an open PR beside a merged one is silent" 1 no \
  refs/heads/feat/o "$(git -C "$R" rev-parse HEAD)"

fresh; commit f1.txt
FAKE_PRS='[]'
push origin HEAD:feat/n
check "no PR for the branch is silent" 1 no refs/heads/feat/n "$(git -C "$R" rev-parse HEAD)"

fresh; commit f1.txt; seed feat/u; commit f2.txt
FAKE_PRS=$(pr_json 14 closed 2026-12-20T10:00:00Z 1111111111111111111111111111111111111111 feat/u)
push origin HEAD:feat/u
check "a reused branch name whose old PR head is unrelated is silent" 1 no \
  refs/heads/feat/u "$(git -C "$R" rev-parse HEAD)"

fresh; commit f1.txt; seed feat/v; H=$(git -C "$R" rev-parse HEAD)
git -C "$R" push -q origin --delete feat/v
git -C "$R" checkout -q -b alt HEAD~1; commit f3.txt
FAKE_PRS=$(pr_json 24 closed 2026-12-20T10:00:00Z "$H" feat/v)
push origin HEAD:feat/v
check "a deleted branch name reused for unrelated work is silent" 1 no \
  refs/heads/feat/v "$(git -C "$R" rev-parse HEAD)"

fresh; commit f1.txt
FAKE_PRS=$(pr_json 25 closed 2026-12-20T10:00:00Z 1111111111111111111111111111111111111111 feat/w)
push origin HEAD:feat/w
check "a deleted branch whose old PR head is not in this clone is silent" 1 no \
  refs/heads/feat/w "$(git -C "$R" rev-parse HEAD)" "!fatal"

fresh; commit f1.txt; seed feat/s; H=$(git -C "$R" rev-parse HEAD); commit f2.txt
FAKE_PRS=$(pr_json 15 closed 2026-12-20T10:00:00Z "$H" feat/s)
push origin HEAD:feat/s
commit f3.txt; : >"$GHLOG"
push origin HEAD:feat/s
check "a second push past the merged head is silent" 1 no \
  refs/heads/feat/s "$(git -C "$R" rev-parse HEAD)"

# --- no lookup -----------------------------------------------------------------
fresh; commit f1.txt; FAKE_PRS=$(pr_json 16 closed 2026-12-20T10:00:00Z "$(git -C "$R" rev-parse HEAD)" main)
push origin main
check "default branch makes no lookup" 0 no refs/heads/main "$(git -C "$R" rev-parse HEAD)"

fresh; commit f1.txt; FAKE_PRS=$(pr_json 17 closed 2026-12-20T10:00:00Z "$(git -C "$R" rev-parse HEAD)" cloud-test/x)
push origin HEAD:cloud-test/x
check "cloud-test branch makes no lookup" 0 no refs/heads/cloud-test/x "$(git -C "$R" rev-parse HEAD)"

fresh; commit f1.txt; seed feat/z; FAKE_PRS=$(pr_json 18 closed 2026-12-20T10:00:00Z "$(git -C "$R" rev-parse HEAD)" feat/z)
: >"$GHLOG"
push origin --delete feat/z
check "branch delete makes no lookup" 0 no refs/heads/feat/z ""

fresh; commit f1.txt; git -C "$R" tag v1; FAKE_PRS=$(pr_json 19 closed 2026-12-20T10:00:00Z "$(git -C "$R" rev-parse HEAD)" v1)
push origin v1
check "tag push makes no lookup" 0 no refs/tags/v1 "$(git -C "$R" rev-parse HEAD)"

fresh; commit f1.txt; FAKE_PRS=$(pr_json 20 closed 2026-12-20T10:00:00Z "$(git -C "$R" rev-parse HEAD)" feat/nh)
URLO="" push origin HEAD:feat/nh
check "non-github remote makes no lookup" 0 no refs/heads/feat/nh "$(git -C "$R" rev-parse HEAD)"

fresh; commit f1.txt; FAKE_PRS=$(pr_json 21 closed 2026-12-20T10:00:00Z "$(git -C "$R" rev-parse HEAD)" feat/k)
SYG_PRE_PUSH_PR_STATE=0 push origin HEAD:feat/k
check "SYG_PRE_PUSH_PR_STATE=0 in the environment makes no lookup" 0 no refs/heads/feat/k "$(git -C "$R" rev-parse HEAD)"

fresh; commit f1.txt; FAKE_PRS=$(pr_json 22 closed 2026-12-20T10:00:00Z "$(git -C "$R" rev-parse HEAD)" feat/uc)
printf 'syg_pre_push_pr_state = "0"\n' >"$TMP/xdgcfg/seyag/config.toml"
SYG_CONFIG=1 push origin HEAD:feat/uc
: >"$TMP/xdgcfg/seyag/config.toml"
check "SYG_PRE_PUSH_PR_STATE=0 in the user config makes no lookup" 0 no refs/heads/feat/uc "$(git -C "$R" rev-parse HEAD)"

# --- lookup shape and failures -------------------------------------------------
fresh; commit f1.txt
push origin HEAD:refs/heads/feat/a+b
check "the lookup names owner, branch and state=all" 1 no \
  refs/heads/feat/a+b "$(git -C "$R" rev-parse HEAD)" "log:head=o%3Afeat%2Fa%2Bb&state=all"

fresh; commit f1.txt
FAKE_GH_MODE=err
push origin HEAD:feat/g
check "gh error passes with a note naming the branch" 1 no \
  refs/heads/feat/g "$(git -C "$R" rev-parse HEAD)" "note:" "feat/g"

fresh; commit f1.txt
FAKE_GH_MODE=junk
push origin HEAD:feat/j
check "junk output passes with a note" 1 no \
  refs/heads/feat/j "$(git -C "$R" rev-parse HEAD)" "note:" "feat/j"

# --- the repo's own pre-push still runs --------------------------------------
fresh; commit f1.txt; seed feat/own; H=$(git -C "$R" rev-parse HEAD); commit f2.txt
LSHA=$(git -C "$R" rev-parse HEAD)
OWNLOG="$TMP/own$n"; export OWNLOG
cat >"$R/.git/hooks/pre-push" <<'OWN'
#!/bin/bash
cat >"$OWNLOG.stdin"; printf '%s\n' "$@" >"$OWNLOG.args"; exit 0
OWN
chmod +x "$R/.git/hooks/pre-push"
FAKE_PRS=$(pr_json 23 closed 2026-12-20T10:00:00Z "$H" feat/own)
push origin HEAD:feat/own
got_stdin=$(cat "$OWNLOG.stdin" 2>/dev/null)
if [ "$got_stdin" != "HEAD $LSHA refs/heads/feat/own $H" ]; then
  bad "the repo's own pre-push still runs after a warning, with the same stdin: stdin was '$got_stdin'"
else
  check "the repo's own pre-push still runs after a warning, with the same stdin" 1 yes \
    refs/heads/feat/own "$LSHA" "PR #23"
fi

# --- the five-branch cap ---------------------------------------------------------
fresh; commit f1.txt; : >"$GHLOG"
push origin HEAD:refs/heads/feat/m1 HEAD:refs/heads/feat/m2 HEAD:refs/heads/feat/m3 \
  HEAD:refs/heads/feat/m4 HEAD:refs/heads/feat/m5 HEAD:refs/heads/feat/m6
check "more than five branches: five lookups and a note" 5 no \
  refs/heads/feat/m6 "$(git -C "$R" rev-parse HEAD)" "note:" "not checked"

echo
[ "$fail" -eq 0 ] && echo "prepush-pr-state probe: ALL PASSED" || echo "prepush-pr-state probe: FAILURES"
exit "$fail"
