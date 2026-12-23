#!/bin/bash
# Fixture check for the opt-in secret scan in plugins/seyag/git-hooks/pre-push
# (lib/prepush_secrets.py; SYG_PRE_PUSH_SECRET_SCAN): real `git push` runs to
# local bare remotes with the seyag hooks dir as core.hooksPath (through a
# scratch GIT_CONFIG_GLOBAL, never the real one).
#
# Two groups: the wrapper rows run a fake gitleaks that logs how it was called
# and answers as FAKE_MODE says; the real rows run the gitleaks on PATH. With no
# gitleaks there the real rows are skipped, or fail when
# SYG_PROBE_REQUIRE_SANDBOX=1 (CI and the cloud VM: tests/install-gitleaks.sh).
#
# The key is made at run time and masked in every line this probe prints.
#
# Usage: tests/prepush-secrets.probe.sh (from anywhere)

set -uo pipefail
export SYG_CONFIG=0   # the host's config.toml must not leak into the fixtures
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOKS="$REPO/plugins/seyag/git-hooks"
export PYTHONDONTWRITEBYTECODE=1
GREP=$(type -P grep) || GREP=
[ -n "$GREP" ] || { echo "FAIL: no grep on PATH"; exit 1; }

TMP=$(mktemp -d) || { echo "FAIL: mktemp"; exit 1; }
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
# A version manager's shim does not run under the scratch HOME: link the binary itself.
mkdir -p "$TMP/bin"
real=$(mise which gitleaks 2>/dev/null) || real=$(type -P gitleaks) || real=
[ -z "$real" ] || ln -s "$real" "$TMP/bin/gitleaks"
export PATH="$TMP/bin:$PATH"
export HOME="$TMP/home" GIT_CEILING_DIRECTORIES="$TMP" GIT_CONFIG_SYSTEM=/dev/null
export XDG_CACHE_HOME="$TMP/cache" XDG_CONFIG_HOME="$TMP/xdgcfg" TMPDIR="$TMP/tmpdir"
mkdir -p "$HOME" "$TMPDIR" "$TMP/fake"
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_EDITOR GIT_DIR GIT_WORK_TREE
unset SYG_PRE_PUSH_SECRET_SCAN SYG_PRE_PUSH_SECRET_SCAN_GITLEAKS SYG_PRIVATE_TERMS_FILE SYG_ROLE_DIR SYG_PRE_PUSH_BACKLOG_LINT SYG_DIRECT_PUSH
export GIT_AUTHOR_DATE='1700000000 +0000' GIT_COMMITTER_DATE='1700000000 +0000'
printf '[user]\n\tname = probe\n\temail = probe@example.invalid\n' >"$TMP/gbase"
cp "$TMP/gbase" "$TMP/ghook"
printf '[core]\n\thooksPath = %s\n' "$HOOKS" >>"$TMP/ghook"
export GIT_CONFIG_GLOBAL="$TMP/gbase"

KEY=$(python3 -I -c 'import secrets, string
print("ghp_" + "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(36)))')
[ "${#KEY}" -eq 40 ] || { echo "FAIL: no key made"; exit 1; }

fail=0
ok() { echo "ok:   ${1//"$KEY"/[KEY]}"; }
bad() { echo "FAIL: ${1//"$KEY"/[KEY]}"; fail=1; }

n=0
bare() { # bare [public|private] -> $R: a repo with no commit and an empty remote $R.git
  n=$((n + 1)); R="$TMP/r$n"
  git init -q --bare "$R.git" && git init -q -b main "$R" && git -C "$R" remote add origin "$R.git" \
    || { echo "FAIL: fixture $R"; exit 1; }
  [ "${1:-private}" = private ] || git -C "$R" config seyag.publicRepo true
}
fresh() { # fresh [public|private] -> $R: a repo with one pushed base commit
  bare "${1:-private}"
  commit a.txt base && git -C "$R" push -q origin main || { echo "FAIL: fixture push $R"; exit 1; }
}
commit() { # commit FILE CONTENT [MESSAGE]: write one file in $R and commit it; sets C
  mkdir -p "$R/$(dirname "$1")"; printf '%s\n' "$2" >"$R/$1"
  git -C "$R" add -f -- "$1" && git -C "$R" commit -q -m "${3:-edit}" || { echo "FAIL: commit $1"; exit 1; }
  C=$(git -C "$R" rev-parse HEAD)
}
keyfile() { commit dir/sub/file "one
two
k = \"$KEY\""; }
push() { # push ARGS...: git push in $R with the hook on; sets RC and OUT; env passes through
  OUT=$(cd "$R" && GIT_CONFIG_GLOBAL="$TMP/ghook" git push "$@" 2>&1)
  RC=$?
}
HIT="seyag pre-push: blocked: gitleaks found what looks like a secret"
MISS="seyag pre-push: secret scan did not run: "
has_all() { local s; for s in "$@"; do case "$OUT" in *"$s"*) ;; *) LACKS=$s; return 1 ;; esac; done; }
refused() { # refused LABEL NEEDLE...: a hit, with the key nowhere in the output
  local label=$1; shift
  if [ "$RC" -eq 0 ]; then bad "$label: push went through"
  elif ! has_all "$HIT" "$@"; then bad "$label: output lacks '$LACKS': $OUT"
  elif [[ $OUT == *"$KEY"* || $OUT == *"${KEY:4:12}"* ]]; then bad "$label: the output holds the key"
  elif [[ $OUT == *"did not run"* ]]; then bad "$label: also reads as a failure: $OUT"
  else ok "$label"; fi
}
failed() { # failed LABEL NEEDLE...: the scan did not run, and the push is refused saying so
  local label=$1; shift
  if [ "$RC" -eq 0 ]; then bad "$label: push went through"
  elif ! has_all "$MISS" "$@" "refusing the push (SYG_PRE_PUSH_SECRET_SCAN is set)."; then bad "$label: output lacks '$LACKS': $OUT"
  elif [[ $OUT == *"blocked: gitleaks"* || $OUT == *"to a public repo"* || $OUT == *"$KEY"* ]]; then bad "$label: wrong wording: $OUT"
  else ok "$label"; fi
}
passed() { if [ "$RC" -eq 0 ]; then ok "$1"; else bad "$1: push refused: $OUT"; fi; }

# --- wrapper rows: a fake gitleaks -------------------------------------------------
cat >"$TMP/fake/gitleaks-fake" <<'SHIM'
#!/bin/bash
i=$(($(find "$FLOG" -name 'argv.*' | wc -l) + 1))
printf '%s\n' "$@" >"$FLOG/argv.$i"
ls -A >"$FLOG/cwd.$i"
env >"$FLOG/env.$i"
rep=; prev=
for a in "$@"; do [ "$prev" = --report-path ] && rep=$a; prev=$a; done
one='[{"RuleID":"r","File":"f","Commit":"0123456789abcdef","StartLine":2}]'
case "$FAKE_MODE" in
  clean) echo '[]' >"$rep" ;;
  stderr0) echo '[]' >"$rep"; echo "first line" >&2; echo "git said no" >&2 ;;
  empty42) echo '[]' >"$rep"; exit 42 ;;
  hit0) echo "$one" >"$rep" ;;
  garbage) echo '[{' >"$rep" ;;
  object) echo '{}' >"$rep" ;;
  noreport) ;;
  exit1) echo '[]' >"$rep"; echo "config is odd" >&2; exit 1 ;;
  quiet1) echo '[]' >"$rep"; exit 1 ;;
esac
SHIM
chmod +x "$TMP/fake/gitleaks-fake"
export FLOG="$TMP/flog" FAKE_MODE=clean
export SYG_PRE_PUSH_SECRET_SCAN_GITLEAKS="$TMP/fake/gitleaks-fake"
newlog() { rm -rf "$FLOG"; mkdir -p "$FLOG"; }
runs() { find "$FLOG" -name 'argv.*' | wc -l | tr -d ' '; }
plain() { sed -E "s#$R#REPO#g; s/[0-9a-f]{7,40}/SHA/g" <<<"$OUT"; }

for vis in private public; do
  fresh "$vis"; keyfile
  OUT=$(cd "$R" && git push origin main 2>&1); want=$(plain)
  for v in unset empty 0; do
    fresh "$vis"; keyfile; newlog
    case $v in
      unset) push origin main ;;
      empty) SYG_PRE_PUSH_SECRET_SCAN='' push origin main ;;
      0) SYG_PRE_PUSH_SECRET_SCAN=0 push origin main ;;
    esac
    if [ "$RC" -eq 0 ] && [ "$(runs)" = 0 ] && [ "$(plain)" = "$want" ]; then
      ok "$vis: knob $v starts nothing and the output is that of a push without the hook"
    else bad "$vis: knob $v: rc=$RC, $(runs) runs, output $(plain), wanted $want"; fi
  done
done

export SYG_PRE_PUSH_SECRET_SCAN=1
fresh; commit b.txt x; newlog; push origin main
if [ "$RC" -eq 0 ] && [ "$(runs)" = 2 ]; then ok "a clean answer passes, with one commit run and one message run"
else bad "clean fake: rc=$RC, $(runs) runs: $OUT"; fi

mode_row() { # mode_row MODE LABEL NEEDLE
  fresh; commit b.txt x; newlog; FAKE_MODE=$1 push origin main; failed "$2" "$3"
}
mode_row stderr0 "exit 0 with text on stderr is a failure" "git said no"
mode_row empty42 "exit 42 with an empty report is a failure" "exit 42 with an empty report"
mode_row hit0 "exit 0 with a non-empty report is a failure" "exit 0 with a report that is not empty"
mode_row garbage "a report that does not parse is a failure" "report"
mode_row object "a report that is not a list is a failure" "report"
mode_row noreport "a missing report is a failure" "report"
mode_row exit1 "exit 1 is a failure and names its stderr reason" "config is odd"
mode_row quiet1 "exit 1 with nothing on stderr is a failure" "exit status 1"

fresh; commit b.txt x; newlog
SYG_PRE_PUSH_SECRET_SCAN_GITLEAKS="$TMP/fake/none" push origin main
failed "a missing gitleaks binary is a failure" "is not installed"
SYG_PRE_PUSH_SECRET_SCAN="$TMP/no-such.toml" push origin main
if [ "$(runs)" = 0 ]; then failed "a missing config path is a failure and starts no gitleaks" "no-such.toml"
else bad "missing config path: gitleaks ran"; fi
fresh; commit b.txt x; newlog
SYG_PRE_PUSH_SECRET_SCAN=true push origin main
if [ "$(runs)" = 0 ]; then failed "a knob value that is no path is a failure that names it" "not 1, 0, an absolute path"
else bad "knob value true: gitleaks ran"; fi
fresh; commit b.txt x; newlog; printf '[extend]\nuseDefault = true\n' >"$R/gl.toml"
SYG_PRE_PUSH_SECRET_SCAN=gl.toml push origin main
if [ "$(runs)" = 0 ]; then failed "a relative config path is a failure that names it" "not 1, 0, an absolute path"
else bad "relative config path: gitleaks ran"; fi
push origin 'HEAD^{tree}:refs/tags/tree'
failed "a pushed tree is a failure" "is a tree"

# python3 missing: the hook is run by hand with a PATH that has none
mkdir -p "$TMP/nopy"
for c in bash sh git cat mktemp rm env readlink dirname grep sed; do ln -s "$(type -P "$c")" "$TMP/nopy/$c"; done
for vis in private public; do
  fresh "$vis"
  OUT=$(cd "$R" && printf 'refs/heads/main %s refs/heads/main %s\n' "$C" "$C" \
    | PATH="$TMP/nopy" bash "$HOOKS/pre-push" origin "$R.git" 2>&1); RC=$?
  failed "$vis: python3 missing with the knob on is a failure" "python3 not found"
done

fresh; newlog
{
  for i in $(seq 1 1005); do
    printf 'commit refs/heads/main\ncommitter probe <probe@example.invalid> %s +0000\ndata 2\nc\n' "$((1700000000 + i))"
    [ "$i" = 1 ] && printf 'from %s\n' "$C"
    printf 'M 100644 inline f\ndata %s\n%s\n' "$((${#i} + 1))" "$i"
  done
} | git -C "$R" fast-import --quiet || bad "fast-import fixture"
GITLEAKS_CONFIG=/nowhere GITLEAKS_CONFIG_TOML=x GIT_TRACE="$TMP/trace.log" GIT_EXTERNAL_DIFF=/bin/true push origin main
git -C "$R" rev-list "$C..main" | sort >"$TMP/want.shas"
gitruns=$("$GREP" -lx git "$FLOG"/argv.* | wc -l)
"$GREP" -hoE '[0-9a-f]{40}' "$FLOG"/argv.* | sort >"$TMP/got.shas"
if [ "$RC" -eq 0 ] && [ "$gitruns" -eq 2 ] && [ "$(wc -l <"$TMP/want.shas")" -eq 1005 ] && cmp -s "$TMP/want.shas" "$TMP/got.shas"; then
  ok "1005 commits make two commit runs that name exactly the rev-list, once each"
else bad "1005 commits: rc=$RC, $gitruns commit runs, $(wc -l <"$TMP/got.shas") shas: $OUT"; fi
if "$GREP" -qE '^(GITLEAKS_|GIT_TRACE|GIT_WORK_TREE=|GIT_INDEX_FILE=|GIT_PREFIX=|GIT_EXTERNAL_DIFF=|GIT_DIFF_OPTS=)' "$FLOG"/env.*; then
  bad "the caller's gitleaks or git settings reach gitleaks"
elif [ "$("$GREP" -lxF "GIT_DIR=$R/.git" "$FLOG"/env.* | wc -l)" = 3 ] \
  && [ "$("$GREP" -lx 'GIT_NO_REPLACE_OBJECTS=1' "$FLOG"/env.* | wc -l)" = 3 ] \
  && [ "$("$GREP" -lx 'GIT_GRAFT_FILE=/dev/null/none' "$FLOG"/env.* | wc -l)" = 3 ]; then
  ok "GITLEAKS_CONFIG, GIT_TRACE and the like do not reach gitleaks; the git dir, the replace and the graft settings do"
else bad "gitleaks environment: GIT_DIR or GIT_NO_REPLACE_OBJECTS is missing"; fi
if [ -f "$FLOG/cwd.3" ] && [ -z "$(cat "$FLOG"/cwd.*)" ]; then ok "gitleaks runs in an empty directory"
else bad "gitleaks cwd holds: $(cat "$FLOG"/cwd.*)"; fi
unset SYG_PRE_PUSH_SECRET_SCAN_GITLEAKS

# --- real rows ------------------------------------------------------------------
finish() {
  left=$(ls -A "$TMPDIR")
  if [ -z "$left" ]; then ok "no temp file is left behind"; else bad "temp files left: $left"; fi
  echo
  [ "$fail" -eq 0 ] && echo "prepush-secrets probe: ALL PASSED" || echo "prepush-secrets probe: FAILURES"
  exit "$fail"
}
if ! command -v gitleaks >/dev/null 2>&1; then
  if [ "${SYG_PROBE_REQUIRE_SANDBOX:-}" = 1 ]; then bad "gitleaks is not on PATH and this run may not skip the real rows"
  else echo "skip: gitleaks is not on PATH; the real rows did not run"; fi
  finish
fi

for vis in private public; do
  fresh "$vis"; keyfile; push origin main
  refused "$vis: a key in a pushed file is refused" "commit ${C:0:12} dir/sub/file:3 (rule github-pat)" "rotate"
done
fresh; commit b.txt x; push origin main
passed "a clean commit passes"
fresh; commit 'qu"o te.md' "k = \"$KEY\""; push origin main
refused "a key in a file whose name git quotes is refused" 'qu"o te.md:1 (rule github-pat)'
fresh; commit b.txt x "subject

body $KEY"; push origin main
refused "a key in a commit message is refused" "commit ${C:0:12} message line 3 (rule github-pat)"
fresh; git -C "$R" tag -a v1 -m "tag

see $KEY"; T=$(git -C "$R" rev-parse v1); push origin v1
refused "a key in an annotated tag is refused" "tag ${T:0:12} message line 3 (rule github-pat)"
fresh; git -C "$R" tag -a inner -m "k $KEY"; T=$(git -C "$R" rev-parse inner)
git -C "$R" tag -a outer -m "clean" inner 2>/dev/null; push origin outer
refused "a key in a tag that a pushed tag points to is refused" "tag ${T:0:12} message line 1 (rule github-pat)"
bare; keyfile; ROOTC=$C; commit b.txt x; push origin main
refused "a key only in the root commit of a first push is refused" "commit ${ROOTC:0:12} dir/sub/file:3"
fresh; keyfile; KC=$C; commit dir/sub/file gone; push origin main
refused "a key removed by a later commit of the same push is refused" "commit ${KC:0:12} dir/sub/file:3"
fresh; keyfile; git -C "$R" push -q origin main; commit b.txt x; push origin main
passed "a key already on the remote plus a clean commit passes"
fresh; git -C "$R" push -q origin main:side; push origin :side
passed "a delete push passes"

# A first message that puts "ustar" at byte 257 of the message stream: gitleaks
# takes such a stream for a tar file and skips it.
fresh; commit b.txt x m
head_len=$(git -C "$R" cat-file commit HEAD | sed '/^$/q' | "$GREP" -vE '^(tree|parent) ' | wc -c)
pad=$(printf '%*s' "$((257 - head_len))" ''); pad=${pad// /x}
git -C "$R" commit -q --amend -m "${pad}ustar

$KEY"; C=$(git -C "$R" rev-parse HEAD)
at=$(git -C "$R" cat-file commit HEAD | "$GREP" -vaE '^(tree|parent) ' | "$GREP" -abo ustar)
[ "$at" = 257:ustar ] || bad "filler fixture: ustar is at $at"
push origin main
refused "a key in messages that start like a tar file is refused" "commit ${C:0:12} message line 3 (rule github-pat)"

fresh; commit dir/conf.txt base; git -C "$R" push -q origin main
git -C "$R" checkout -q -b side; commit dir/conf.txt side; git -C "$R" checkout -q main; commit dir/conf.txt main
git -C "$R" merge -q side >/dev/null 2>&1
commit dir/conf.txt "k = \"$KEY\"" merged; push origin main
refused "a merge that resolves a conflict with a key names the path without a prefix" "commit ${C:0:12} dir/conf.txt:1 (rule github-pat)"

octopus() { # three branches merged at once; sets C
  fresh; local i
  for i in 1 2 3; do git -C "$R" checkout -q -b "b$i" main; commit "own$i" "$i"; done
  git -C "$R" checkout -q main; commit m.txt m
  git -C "$R" merge -q -m octo b1 b2 b3 >/dev/null 2>&1; C=$(git -C "$R" rev-parse HEAD)
  [ "$(git -C "$R" rev-list --parents -1 HEAD | wc -w)" -gt 3 ] || bad "octopus fixture"
}
octopus; push origin main
passed "a clean merge of more than two parents passes"
octopus; printf 'k = "%s"\n' "$KEY" >"$R/evil"; git -C "$R" add evil; git -C "$R" commit -q --amend -m octo
C=$(git -C "$R" rev-parse HEAD); push origin main
failed "a merge of more than two parents with a key of its own is a failure" "commit ${C:0:12} merges more than two parents and adds changes of its own" "SYG_PRE_PUSH_SECRET_SCAN=0"
fresh; tree=$(git -C "$R" rev-parse 'HEAD^{tree}'); parents=()
for i in $(seq 1 33); do parents+=(-p "$(git -C "$R" commit-tree -p "$C" -m "p$i" "$tree")"); done
C=$(git -C "$R" commit-tree "${parents[@]}" -m many "$tree"); push origin "$C:refs/heads/many"
failed "a merge of 33 parents is a failure" "commit ${C:0:12} merges 33 parents" "SYG_PRE_PUSH_SECRET_SCAN=0"

fresh; git -C "$R" config advice.graftFileDeprecated false; BASE=$C; keyfile; KC=$C; commit b.txt x
mkdir -p "$R/.git/info"; echo "$C $BASE" >"$R/.git/info/grafts"; push origin main
refused "a graft that hides the key's commit from the commit list does not excuse it" "commit ${KC:0:12} dir/sub/file:3"
fresh; git -C "$R" config advice.graftFileDeprecated false; keyfile
SAME=$(git -C "$R" commit-tree -m same "$C^{tree}")
mkdir -p "$R/.git/info"; echo "$C $SAME" >"$R/.git/info/grafts"; push origin main:new
refused "a graft that hides the key from the diff does not excuse it" "commit ${C:0:12} dir/sub/file:3"

fresh; printf '[extend]\nuseDefault = true\n[[allowlists]]\npaths = [".*"]\n' >"$R/.gitleaks.toml"
git -C "$R" add .gitleaks.toml; keyfile; push origin main
refused "an in-repo .gitleaks.toml allowlist does not excuse a key" "commit ${C:0:12} dir/sub/file:3"
fresh; keyfile; echo "$C:dir/sub/file:github-pat:3" >"$R/.gitleaksignore"; push origin main
refused "an in-repo .gitleaksignore does not excuse a key" "commit ${C:0:12} dir/sub/file:3"
fresh; commit dir/sub/file "k = \"$KEY\" # gitleaks:allow"; push origin main
refused "a gitleaks:allow comment does not excuse a key" "commit ${C:0:12} dir/sub/file:1"
fresh; commit .gitattributes 'dir/** -diff'; keyfile; push origin main
refused "a -diff attribute does not excuse a key" "commit ${C:0:12} dir/sub/file:3"
# The scan runs outside the work tree, where git reads no .gitattributes; these two reach it.
fresh; mkdir -p "$R/.git/info"; echo 'dir/** -diff' >"$R/.git/info/attributes"; keyfile; push origin main
refused "a -diff attribute in .git/info/attributes does not excuse a key" "commit ${C:0:12} dir/sub/file:3"
fresh; printf 'a\0b\nk = "%s"\n' "$KEY" >"$R/data.dat"; git -C "$R" add data.dat; git -C "$R" commit -q -m bin
C=$(git -C "$R" rev-parse HEAD); push origin main
refused "a file that git takes for binary does not excuse a key" "commit ${C:0:12} data.dat:2"

for kv in log.showRoot=false color.ui=always diff.noprefix=true log.date=relative format.pretty=oneline; do
  bare; keyfile; git -C "$R" config "${kv%%=*}" "${kv#*=}"; push origin main
  refused "git config $kv does not blind the scan" "commit ${C:0:12} dir/sub/file:3 (rule github-pat)"
done

printf '[extend]\nuseDefault = true\n[[allowlists]]\npaths = ["^dir/sub/file$"]\n' >"$HOME/gl.toml"
fresh; keyfile
# shellcheck disable=SC2088  # the literal ~ is what the scan must expand
SYG_PRE_PUSH_SECRET_SCAN='~/gl.toml' push origin main
passed "a knob path to a config that allowlists the file passes"
fresh; commit other "k = \"$KEY\""; SYG_PRE_PUSH_SECRET_SCAN="$HOME/gl.toml" push origin main
refused "that config still finds a key in another file" "commit ${C:0:12} other:1"
echo '[extend' >"$TMP/broken.toml"
fresh; keyfile; SYG_PRE_PUSH_SECRET_SCAN="$TMP/broken.toml" push origin main
failed "a broken config is a failure, not a hit"

# The tracked files of this repo hold nothing the default rules flag; the control
# is the same scan with one key added.
mkdir -p "$TMP/tree"
git -C "$REPO" ls-files -z | tar -C "$REPO" --null --ignore-failed-read -cf - -T - 2>/dev/null | tar -xf - -C "$TMP/tree"
tree_scan() { OUT=$(cd "$TMP/tree" && gitleaks dir --no-banner --no-color --redact -v --exit-code 42 --ignore-gitleaks-allow . 2>&1); RC=$?; }
tree_scan
if [ "$RC" -eq 0 ] && [ -f "$TMP/tree/CLAUDE.md" ]; then ok "the tracked files of this repo hold nothing gitleaks flags"
else bad "tracked files: rc=$RC: $OUT"; fi
printf 'k = "%s"\n' "$KEY" >"$TMP/tree/planted"; tree_scan
if [ "$RC" -eq 42 ]; then ok "control: a planted key in that copy is found"; else bad "control: rc=$RC"; fi

# --- config rows ----------------------------------------------------------------
unset SYG_PRE_PUSH_SECRET_SCAN
UCFG="$XDG_CONFIG_HOME/seyag/config.toml"; mkdir -p "${UCFG%/*}"
FLAT='syg_pre_push_secret_scan = 1'
export SYG_CONFIG=1
for vis in private public; do
  for form in "$FLAT" $'[syg]\npre_push_secret_scan = "1"'; do
    printf '%s\n' "$form" >"$UCFG"; fresh "$vis"; keyfile; push origin main
    refused "$vis: user config.toml '${form//$'\n'/ }' turns the scan on" "commit ${C:0:12} dir/sub/file:3"
  done
done
# The user file under HOME alone: XDG_CONFIG_HOME unset for the push, so the loader's
# own rule (hooks/lib/config-env.sh) takes $HOME/.config. The XDG file names no scan.
HUCFG="$HOME/.config/seyag/config.toml"; mkdir -p "${HUCFG%/*}"; printf '%s\n' "$FLAT" >"$HUCFG"
printf '# no scan here\n' >"$UCFG"
fresh; keyfile
XDG_SAVE=$XDG_CONFIG_HOME; unset XDG_CONFIG_HOME; push origin main; export XDG_CONFIG_HOME=$XDG_SAVE
rm -f "$HUCFG"
refused "a user config under HOME alone turns the scan on" "commit ${C:0:12} dir/sub/file:3"
# The two lines that choose the user file: the hook copies the loader's rule, so both must match.
ufile_rule() { "$GREP" -F -A1 'if [ -n "${XDG_CONFIG_HOME:-}" ]' "$1" | sed 's/^[[:space:]]*//'; }
PP_RULE=$(ufile_rule "$HOOKS/pre-push"); LIB_RULE=$(ufile_rule "$REPO/plugins/seyag/hooks/lib/config-env.sh")
if [ "$(printf '%s\n' "$PP_RULE" | wc -l)" -eq 2 ] && [ "$(printf '%s\n' "$LIB_RULE" | wc -l)" -eq 2 ] \
  && [ "$PP_RULE" = "$LIB_RULE" ]; then
  ok "the hook finds the user config by the loader's own rule"
else bad "the user-file rule differs: pre-push [$PP_RULE] config-env.sh [$LIB_RULE]"; fi
printf '%s\n' "$FLAT" >"$UCFG"
for v in 0 "$HOME/gl.toml"; do
  fresh; keyfile; mkdir -p "$R/.claude"; printf 'syg_pre_push_secret_scan = "%s"\n' "$v" >"$R/.claude/seyag.toml"; push origin main
  refused "a project seyag.toml with ${v/#"$HOME"/\~} changes nothing" "commit ${C:0:12} dir/sub/file:3"
done
fresh; keyfile; SYG_PRE_PUSH_SECRET_SCAN='' push origin main
passed "an empty value in the environment beats the user config"
fresh; keyfile; SYG_CONFIG=0 push origin main
passed "SYG_CONFIG=0 ignores the user config"

fresh; keyfile; printf 'syg_pre_push_secret_scan = yes\n' >"$UCFG"; push origin main
failed "a user config that names the scan on a line the loader rejects is a failure" "the user config names the secret scan but it did not load"
printf '[syg.pre_push.secret]\nscan = yes\n' >"$UCFG"; push origin main
failed "the same with the name spread over a section header is a failure" "the user config names the secret scan but it did not load"
if [ "$(id -u)" -ne 0 ]; then
  chmod 000 "$UCFG"; push origin main; chmod 600 "$UCFG"
  failed "an unreadable user config is a failure" "cannot be read"
elif [ "${SYG_PROBE_REQUIRE_SANDBOX:-}" = 1 ]; then bad "the unreadable-config row cannot run as root"
else echo "skip: the unreadable-config row cannot run as root"; fi
printf '# the secret scan stays off here\n' >"$UCFG"; push origin main
passed "a comment that names the scan leaves it off"

printf '%s\nsyg_role_dir = "%s"\n' "$FLAT" "$TMP/leaked" >"$UCFG"
own_hook() { # a repo hook that records the knobs, a loader export and its stdin
  mkdir -p "$R/.git/hooks"
  printf '#!/bin/sh\nenv | grep -E "^(SYG_PRE_PUSH_SECRET|SYG_ROLE_DIR|GIT_GRAFT|_syg)" >"%s"\ncat >"%s"\n' "$TMP/own.env" "$TMP/own.in" >"$R/.git/hooks/pre-push"
  chmod +x "$R/.git/hooks/pre-push"; rm -f "$TMP/own.env" "$TMP/own.in"
}
fresh; own_hook; B=$C; commit b.txt x; push origin main
if [ "$RC" -eq 0 ] && [ -e "$TMP/own.env" ] && [ ! -s "$TMP/own.env" ] \
  && [ "$(cat "$TMP/own.in")" = "refs/heads/main $C refs/heads/main $B" ]; then
  ok "the repo's own pre-push sees no knob and no loader export, and gets the same stdin"
else bad "own hook: rc=$RC env '$(cat "$TMP/own.env" 2>&1)' stdin '$(cat "$TMP/own.in" 2>&1)': $OUT"; fi
fresh; own_hook; keyfile; push origin main
if [ ! -e "$TMP/own.in" ]; then refused "a refused push never runs the repo's own pre-push" "dir/sub/file:3"
else bad "a refused push ran the repo's own pre-push"; fi
finish
