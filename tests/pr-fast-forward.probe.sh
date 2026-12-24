#!/usr/bin/env bash
# Hermetic probe for the pr-monitoring skill's fast-forward fallback block
# (the bullet that starts "This branch can't be rebased" in "## Merge
# mechanics"). Extracts the one ```bash fence whose body contains refs/pull/,
# dedents it by two spaces, swaps its first line for real values, and runs it
# against fixture repos: a bare origin plus a clone whose origin is a GitHub-style
# URL that a stub ssh carries to the local bare. The block's branch-rules call
# goes to a stub gh first on PATH, which models the host, repo slug and rules
# pages of the call. Pins:
#   - rows 1-6: a linear head is pushed to the base with its own SHA; a head
#     holding a merge commit, a base that moved past the head, a head that is
#     not the reviewed commit, a refused push, and a PR with no head ref each
#     stop with the right token (or a non-zero exit) and leave the base alone;
#     the stub reports no pull-request rule on the base for these rows;
#   - row 7: the block never forces (no --force, -f, --no-verify or a '+'
#     refspec on its one push line), and the bullet keeps its guardrails;
#   - rows 8-9: a base with a pull-request rule is stopped without the owner's
#     word (SYG_ALLOW_DIRECT_PUSH unset), and with it the push lands and the
#     pre-push hook sees the variable;
#   - row 10: unreadable branch rules stop the block;
#   - row 11: a STOP ends the block's subshell and not the shell it runs in;
#   - rows 12-16: an allow variable inherited from the caller does not pass the
#     rule; the rules come from the repository origin pushes to (row 13), from a
#     second rules page (row 14) and from the host origin pushes to (row 15); an
#     origin that names no host is stopped (row 16), and so are an origin with
#     several push URLs (row 17) and one whose push URL cannot be read (row 18).
# Usage: tests/pr-fast-forward.probe.sh   (from anywhere)
set -uo pipefail
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
unset SYG_ALLOW_DIRECT_PUSH GH_REPO GH_HOST
# git config carried in the environment (a url rewrite) or another ssh command would
# send the fixtures' GitHub-style URLs past the stub ssh
unset GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_ALLOW_PROTOCOL GIT_SSH GIT_SSH_VARIANT GIT_PROXY_COMMAND

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL="$REPO/plugins/seyag/skills/pr-monitoring/SKILL.md"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# --- extraction ----------------------------------------------------------------
if [ ! -f "$SKILL" ]; then
  bad "SKILL.md missing: $SKILL"
  exit 1
fi

awk -v raw="$TMP/block.raw" -v cnt="$TMP/count" '
  /^ *```bash$/ { inb = 1; body = ""; next }
  inb && /^ *```$/ {
    inb = 0
    if (index(body, "refs/pull/")) { n++; found = body }
    next
  }
  inb { l = $0; sub(/^  /, "", l); body = body l "\n" }
  END { printf "%s", found > raw; print n + 0 > cnt }
' "$SKILL"

n=$(cat "$TMP/count")
[ "$n" = 1 ] \
  || { bad "extraction: expected exactly one bash fence with refs/pull/, found $n"; exit 1; }

IFS= read -r first < "$TMP/block.raw"
[ "$first" = 'PR=<N>; BASE=<base branch>; SHA=<full sha that CI and the review passed on>' ] \
  || { bad "extraction: first line of the block is not the expected placeholder line"; exit 1; }

# positive control: the extracted block is the fast-forward block, not a stranger
if grep -qF 'git push origin "$SHA:refs/heads/$BASE"' "$TMP/block.raw" \
   && grep -qF 'git merge-base --is-ancestor' "$TMP/block.raw"; then
  ok "positive controls: extracted block holds the push and the ancestor check"
else
  bad "positive controls: extracted block lacks the push or the ancestor check"
  exit 1
fi

# --- stub transport and gh -----------------------------------------------------
# ssh: the last argument is the remote command (git-receive-pack 'o/r.git' and
# the like); it runs in $FF_REMOTES, so every GitHub-style origin lands on the
# local bare at $FF_REMOTES/o/r.git (or a sibling path) whatever its host.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/ssh" <<'STUB'
#!/usr/bin/env bash
cmd="${*: -1}"
cd "$FF_REMOTES" && eval "git ${cmd#git-}"
STUB
chmod +x "$TMP/bin/ssh"
export PATH="$TMP/bin:$PATH" GIT_SSH_COMMAND="$TMP/bin/ssh"

# gh: the block asks for the branch rules of its base and nothing else. The host
# is the --hostname value, else GH_HOST, else github.com; the slug is the last
# two path segments of GH_REPO, else fallback/repo. Page 1 is
# $FF_STUB_DIR/rules/<host>/<slug>.1 and page 2 (with --paginate) the .2 file;
# $FF_STUB_DIR/rules.rc, when not 0, is the exit code.
cat > "$TMP/bin/gh" <<'STUB'
#!/usr/bin/env bash
[ "${1:-}" = api ] || { echo "stub gh: not an api call: $*" >&2; exit 9; }
shift
hostflag=""
paginate=""
endpoint=""
jq=""
while [ $# -gt 0 ]; do
  case "$1" in
    --hostname) hostflag="${2:-}"; shift ;;
    --paginate) paginate=1 ;;
    --jq) jq="${2:-}"; shift ;;
    -*) echo "stub gh: unexpected flag: $1" >&2; exit 9 ;;
    *) endpoint="$1" ;;
  esac
  shift
done
case "$endpoint" in
  'repos/{owner}/{repo}/rules/branches/main'|'repos/{owner}/{repo}/rules/branches/main?per_page=100') ;;
  *) echo "stub gh: unexpected endpoint: $endpoint" >&2; exit 9 ;;
esac
[ "$jq" = '.[].type' ] || { echo "stub gh: unexpected --jq: $jq" >&2; exit 9; }
host="${hostflag:-${GH_HOST:-github.com}}"
slug=fallback/repo
if [ -n "${GH_REPO:-}" ]; then
  p=${GH_REPO%.git}
  p=${p%/}
  last=${p##*/}
  p=${p%/*}
  slug="${p##*[/:]}/$last"
fi
rc=$(cat "$FF_STUB_DIR/rules.rc")
[ "$rc" = 0 ] || { echo "stub gh: rules unreadable" >&2; exit "$rc"; }
page1="$FF_STUB_DIR/rules/$host/$slug.1"
[ -f "$page1" ] || { echo "stub gh: no rules for $host $slug" >&2; exit 9; }
cat "$page1"
if [ -n "$paginate" ] && [ -f "$FF_STUB_DIR/rules/$host/$slug.2" ]; then
  cat "$FF_STUB_DIR/rules/$host/$slug.2"
fi
STUB
chmod +x "$TMP/bin/gh"

# set_rules TEXT RC: page 1 of github.com o/r (TEXT, %b escapes) and the stub's
# exit code. Every other rules file is cleared, except github.com fallback/repo
# page 1, which always holds deletion. Rows write other hosts, slugs or pages
# after this call.
set_rules() {
  mkdir -p "$TMP/rules/github.com/o" "$TMP/rules/github.com/fallback"
  find "$TMP/rules" -type f ! -path "$TMP/rules/github.com/fallback/repo.1" -delete
  printf 'deletion\n' > "$TMP/rules/github.com/fallback/repo.1"
  printf '%b\n' "$1" > "$TMP/rules/github.com/o/r.1"
  echo "$2" > "$TMP/rules.rc"
}
set_rules 'deletion' 0

# --- fixture helpers -----------------------------------------------------------
# new_fixture NAME: a fresh bare repo at $FF_REMOTES/o/r.git and a clone of it
# (the clone is the working repo the block runs in) whose origin is the
# GitHub-style URL git@github.com:o/r.git, carried to the bare by the stub ssh.
# Sets BARE, CLONE and FF_REMOTES (exported for the ssh stub).
new_fixture() {
  local d="$TMP/$1"
  FF_REMOTES="$d/remotes"
  export FF_REMOTES
  mkdir -p "$FF_REMOTES/o"
  BARE="$FF_REMOTES/o/r.git"
  CLONE="$d/clone"
  git init -q --bare -b main "$BARE"
  git clone -q "$BARE" "$CLONE" 2>/dev/null
  git -C "$CLONE" remote set-url origin git@github.com:o/r.git
  git -C "$CLONE" config user.name "Test Author"
  git -C "$CLONE" config user.email "test@example.invalid"
  git -C "$CLONE" config commit.gpgsign false
}

# commit_file NAME: one commit that adds NAME.txt in the clone
commit_file() {
  printf '%s\n' "$1" > "$CLONE/$1.txt"
  git -C "$CLONE" add "$1.txt"
  git -C "$CLONE" commit -qm "$1"
}

# linear_pr_fixture NAME: a base with one commit, and a linear head two commits
# on top of it published as the fixture's PR head. Sets HEAD_SHA and BASE_BEFORE.
linear_pr_fixture() {
  new_fixture "$1"
  commit_file a; git -C "$CLONE" push -q origin main
  commit_file b1; commit_file b2
  HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
  git -C "$CLONE" push -q origin "$HEAD_SHA:refs/pull/7/head"
  BASE_BEFORE=$(base_sha)
}

# make_script SHA [LINE]: the block with its placeholder line replaced by real
# values; LINE, when given, is inserted right after the block's
# "unset SYG_ALLOW_DIRECT_PUSH" line
make_script() {
  { printf 'PR=7; BASE=main; SHA=%s\n' "$1"; tail -n +2 "$TMP/block.raw" \
      | awk -v add="${2:-}" '{ print } add != "" && $0 == "unset SYG_ALLOW_DIRECT_PUSH" { print add }'; } > "$TMP/ff.sh"
}

# run_block OUT: runs the block in the clone with the stub gh first on PATH;
# sets RC
run_block() {
  (cd "$CLONE" && PATH="$TMP/bin:$PATH" FF_STUB_DIR="$TMP" bash "$TMP/ff.sh") > "$1" 2>&1
  RC=$?
}

base_sha() { git -C "$BARE" rev-parse refs/heads/main; }

# --- rows ----------------------------------------------------------------------
# row 1: a linear head on top of the base is pushed
linear_pr_fixture r1
make_script "$HEAD_SHA"
run_block "$TMP/r1.out"
if [ "$RC" = 0 ] && [ "$(base_sha)" = "$HEAD_SHA" ]; then
  ok "ff: a linear head on top of the base is pushed"
else
  bad "ff: a linear head on top of the base is pushed (rc=$RC, base=$(base_sha), want $HEAD_SHA)"
  cat "$TMP/r1.out"
fi

# row 2: a head that merged the base in is stopped, though the base is its ancestor
new_fixture r2
commit_file a; git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -b feature
commit_file x
git -C "$CLONE" checkout -q main
commit_file b; git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q feature
git -C "$CLONE" merge -q --no-edit main
commit_file y
HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin "$HEAD_SHA:refs/pull/7/head"
BASE_BEFORE=$(base_sha)
if ! git -C "$CLONE" merge-base --is-ancestor refs/heads/main "$HEAD_SHA"; then
  bad "ff: a head that merged the base in is stopped, though the base is its ancestor (positive control: base is not an ancestor)"
else
  make_script "$HEAD_SHA"
  run_block "$TMP/r2.out"
  if [ "$RC" != 0 ] && grep -qF 'STOP: merge commit' "$TMP/r2.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
    ok "ff: a head that merged the base in is stopped, though the base is its ancestor"
  else
    bad "ff: a head that merged the base in is stopped, though the base is its ancestor (rc=$RC, base unmoved=$([ "$(base_sha)" = "$BASE_BEFORE" ] && echo yes || echo no))"
    cat "$TMP/r2.out"
  fi
fi

# row 3: a base that moved past the head is stopped
new_fixture r3
commit_file a; git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -b feature
commit_file h1; commit_file h2
HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin "$HEAD_SHA:refs/pull/7/head"
git -C "$CLONE" checkout -q main
commit_file b; git -C "$CLONE" push -q origin main
BASE_BEFORE=$(base_sha)
make_script "$HEAD_SHA"
run_block "$TMP/r3.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: base moved' "$TMP/r3.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: a base that moved past the head is stopped"
else
  bad "ff: a base that moved past the head is stopped (rc=$RC)"
  cat "$TMP/r3.out"
fi

# row 4: a head that is not the reviewed commit is stopped
new_fixture r4
commit_file a; git -C "$CLONE" push -q origin main
git -C "$CLONE" checkout -q -b feature
commit_file h1
REVIEWED_SHA=$(git -C "$CLONE" rev-parse HEAD)
commit_file h2
NEWER_SHA=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin "$NEWER_SHA:refs/pull/7/head"
BASE_BEFORE=$(base_sha)
make_script "$REVIEWED_SHA"
run_block "$TMP/r4.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: head moved' "$TMP/r4.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: a head that is not the reviewed commit is stopped"
else
  bad "ff: a head that is not the reviewed commit is stopped (rc=$RC)"
  cat "$TMP/r4.out"
fi

# row 5: a refused push fails and leaves the base alone
new_fixture r5
commit_file a; git -C "$CLONE" push -q origin main
commit_file b1; commit_file b2
HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
git -C "$CLONE" push -q origin "$HEAD_SHA:refs/pull/7/head"
printf '#!/bin/sh\nexit 1\n' > "$BARE/hooks/pre-receive"
chmod +x "$BARE/hooks/pre-receive"
BASE_BEFORE=$(base_sha)
make_script "$HEAD_SHA"
run_block "$TMP/r5.out"
if [ "$RC" != 0 ] && [ "$(base_sha)" = "$BASE_BEFORE" ] && ! grep -qF 'STOP:' "$TMP/r5.out"; then
  ok "ff: a refused push fails and leaves the base alone"
else
  bad "ff: a refused push fails and leaves the base alone (rc=$RC)"
  cat "$TMP/r5.out"
fi

# row 6: a PR that does not exist is stopped
new_fixture r6
commit_file a; git -C "$CLONE" push -q origin main
commit_file b1
HEAD_SHA=$(git -C "$CLONE" rev-parse HEAD)
BASE_BEFORE=$(base_sha)
make_script "$HEAD_SHA"
run_block "$TMP/r6.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: fetch failed' "$TMP/r6.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: a PR that does not exist is stopped"
else
  bad "ff: a PR that does not exist is stopped (rc=$RC)"
  cat "$TMP/r6.out"
fi

# row 7: the block never forces, and the bullet keeps its guardrails.
# The bullet runs from its "- **" line to the next line that starts with "- **"
# in column 1; its phrases are checked there only.
bullet=$(awk -v key='- **`This branch can'\''t be rebased`' '
  !on && index($0, key) == 1 { on = 1; print; next }
  on && /^- \*\*/ { exit }
  on { print }
' "$SKILL")
pushes=$(grep -c 'git push' "$TMP/block.raw")
pushline=$(grep -F 'git push' "$TMP/block.raw")
forced=""
case "$pushline" in
  *--force*|*" -f"*|*--no-verify*|*+*) forced=yes ;;
esac
missing=""
if [ -z "$bullet" ]; then
  missing=" [bullet not found]"
else
  folded=$(printf '%s' "$bullet" | tr '\n' ' ' | tr -s ' ')
  for phrase in \
    'Try the rebase merge first' \
    'its failed merge step is that attempt' \
    'never with force' \
    'the ancestor check alone lets it through' \
    'is final: ask the owner' \
    'must read `MERGED`' \
    'this push is a ruleset bypass' \
    'Never set it on your own word' \
    'Bypassed rule violations' \
    'gh pr checks <N>'; do
    case "$folded" in
      *"$phrase"*) ;;
      *) missing="$missing [$phrase]" ;;
    esac
  done
fi
if [ -z "$forced" ] && [ -z "$missing" ] && [ "$pushes" = 1 ]; then
  ok "ff: the block never forces, and the bullet keeps its guardrails"
else
  bad "ff: the block never forces, and the bullet keeps its guardrails (forced=$forced missing=$missing git-push-lines=$pushes)"
fi

# row 8: a base with a pull-request rule is stopped without the owner's word
linear_pr_fixture r8
set_rules 'deletion\npull_request' 0
make_script "$HEAD_SHA"
run_block "$TMP/r8.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: PR rule' "$TMP/r8.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: a base with a pull-request rule is stopped without the owner's word"
else
  bad "ff: a base with a pull-request rule is stopped without the owner's word (rc=$RC)"
  cat "$TMP/r8.out"
fi

# row 9: with the owner's word the same push lands, and the hook sees the variable
linear_pr_fixture r9
set_rules 'deletion\npull_request' 0
printf '#!/bin/sh\n[ "${SYG_ALLOW_DIRECT_PUSH:-}" = 1 ] || exit 1\n' > "$CLONE/.git/hooks/pre-push"
chmod +x "$CLONE/.git/hooks/pre-push"
make_script "$HEAD_SHA" 'export SYG_ALLOW_DIRECT_PUSH=1'
run_block "$TMP/r9.out"
if [ "$RC" = 0 ] && [ "$(base_sha)" = "$HEAD_SHA" ]; then
  ok "ff: with the owner's word the same push lands, and the hook sees the variable"
else
  bad "ff: with the owner's word the same push lands, and the hook sees the variable (rc=$RC, base=$(base_sha), want $HEAD_SHA)"
  cat "$TMP/r9.out"
fi

# row 10: unreadable branch rules are stopped
linear_pr_fixture r10
set_rules '' 1
make_script "$HEAD_SHA"
run_block "$TMP/r10.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: rules unreadable' "$TMP/r10.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: unreadable branch rules are stopped"
else
  bad "ff: unreadable branch rules are stopped (rc=$RC)"
  cat "$TMP/r10.out"
fi

# row 11: a STOP does not close the shell the block is pasted into
linear_pr_fixture r11
set_rules 'deletion\npull_request' 0
make_script "$HEAD_SHA"
printf 'echo still-here\n' >> "$TMP/ff.sh"
run_block "$TMP/r11.out"
if grep -qF 'STOP: PR rule' "$TMP/r11.out" && grep -qF 'still-here' "$TMP/r11.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: a STOP does not close the shell the block is pasted into"
else
  bad "ff: a STOP does not close the shell the block is pasted into (rc=$RC)"
  cat "$TMP/r11.out"
fi

# row 12: an allow variable inherited from the caller does not pass the rule
linear_pr_fixture r12
set_rules 'deletion\npull_request' 0
make_script "$HEAD_SHA"
export SYG_ALLOW_DIRECT_PUSH=1
run_block "$TMP/r12.out"
unset SYG_ALLOW_DIRECT_PUSH
if [ "$RC" != 0 ] && grep -qF 'STOP: PR rule' "$TMP/r12.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: an allow variable inherited from the caller does not pass the pull-request rule"
else
  bad "ff: an allow variable inherited from the caller does not pass the pull-request rule (rc=$RC)"
  cat "$TMP/r12.out"
fi

# row 13: the rules come from the repository origin pushes to, not the fallback
linear_pr_fixture r13
set_rules 'deletion' 0
mkdir -p "$FF_REMOTES/fork" "$TMP/rules/github.com/fork"
git init -q --bare -b main "$FF_REMOTES/fork/r.git"
git -C "$CLONE" push -q git@github.com:fork/r.git "$BASE_BEFORE:refs/heads/main"
FORK_BEFORE=$(git -C "$FF_REMOTES/fork/r.git" rev-parse refs/heads/main)
[ "$FORK_BEFORE" = "$BASE_BEFORE" ] || bad "ff: fixture: the fork holds the base (fork main=$FORK_BEFORE)"
git -C "$CLONE" remote set-url --push origin git@github.com:fork/r.git
printf 'pull_request\n' > "$TMP/rules/github.com/fork/r.1"
make_script "$HEAD_SHA"
run_block "$TMP/r13.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: PR rule' "$TMP/r13.out" \
   && [ "$(git -C "$FF_REMOTES/fork/r.git" rev-parse refs/heads/main)" = "$FORK_BEFORE" ]; then
  ok "ff: the rules come from the repository origin pushes to"
else
  bad "ff: the rules come from the repository origin pushes to (rc=$RC)"
  cat "$TMP/r13.out"
fi

# row 14: a pull-request rule on the second page is stopped
linear_pr_fixture r14
set_rules 'deletion' 0
printf 'pull_request\n' > "$TMP/rules/github.com/o/r.2"
make_script "$HEAD_SHA"
run_block "$TMP/r14.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: PR rule' "$TMP/r14.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: a pull-request rule on the second page is stopped"
else
  bad "ff: a pull-request rule on the second page is stopped (rc=$RC)"
  cat "$TMP/r14.out"
fi

# row 15: the rules come from the host origin pushes to, not github.com
linear_pr_fixture r15
git -C "$CLONE" remote set-url origin git@ghe.example.invalid:o/r.git
set_rules 'deletion' 0
mkdir -p "$TMP/rules/ghe.example.invalid/o"
printf 'pull_request\n' > "$TMP/rules/ghe.example.invalid/o/r.1"
make_script "$HEAD_SHA"
run_block "$TMP/r15.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: PR rule' "$TMP/r15.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: the rules come from the host origin pushes to"
else
  bad "ff: the rules come from the host origin pushes to (rc=$RC)"
  cat "$TMP/r15.out"
fi

# row 16: an origin that names no host is stopped
linear_pr_fixture r16
git -C "$CLONE" remote set-url origin "$BARE"
set_rules 'deletion' 0
make_script "$HEAD_SHA"
run_block "$TMP/r16.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: origin names no host' "$TMP/r16.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: an origin that names no host is stopped"
else
  bad "ff: an origin that names no host is stopped (rc=$RC)"
  cat "$TMP/r16.out"
fi

# row 17: an origin with several push URLs is stopped, even when only the second carries the rule
linear_pr_fixture r17
set_rules 'deletion' 0
mkdir -p "$FF_REMOTES/fork" "$TMP/rules/github.com/fork"
git init -q --bare -b main "$FF_REMOTES/fork/r.git"
git -C "$CLONE" push -q git@github.com:fork/r.git "$BASE_BEFORE:refs/heads/main"
FORK_BEFORE=$(git -C "$FF_REMOTES/fork/r.git" rev-parse refs/heads/main)
git -C "$CLONE" remote set-url --push origin git@github.com:o/r.git
git -C "$CLONE" remote set-url --add --push origin git@github.com:fork/r.git
printf 'pull_request\n' > "$TMP/rules/github.com/fork/r.1"
make_script "$HEAD_SHA"
run_block "$TMP/r17.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: origin has several push URLs' "$TMP/r17.out" \
   && [ "$(base_sha)" = "$BASE_BEFORE" ] \
   && [ "$(git -C "$FF_REMOTES/fork/r.git" rev-parse refs/heads/main)" = "$FORK_BEFORE" ]; then
  ok "ff: an origin with several push URLs is stopped"
else
  bad "ff: an origin with several push URLs is stopped (rc=$RC)"
  cat "$TMP/r17.out"
fi

# row 18: an origin whose push URL cannot be read is stopped on its own line. The remote is
# removed and a folder named origin in the clone holds the bare, so the fetch still works.
linear_pr_fixture r18
git -C "$CLONE" remote remove origin
ln -s "$BARE" "$CLONE/origin"
make_script "$HEAD_SHA"
run_block "$TMP/r18.out"
if [ "$RC" != 0 ] && grep -qF 'STOP: origin push URL unreadable' "$TMP/r18.out" && [ "$(base_sha)" = "$BASE_BEFORE" ]; then
  ok "ff: an origin whose push URL cannot be read is stopped on its own line"
else
  bad "ff: an origin whose push URL cannot be read is stopped on its own line (rc=$RC)"
  cat "$TMP/r18.out"
fi

exit $fail
