#!/bin/bash
# Fixture check for plugins/seyag/git-hooks (the pre-push and the passthrough
# stubs), end to end: scratch repos with scratch bare remotes, the hooks dir
# as core.hooksPath through a scratch GIT_CONFIG_GLOBAL (never the real one).
#
# Purpose canary: each shape below really runs, then `git push` runs. Without
# the hook (base) every push succeeds; with it every push of a public repo is
# refused. Then: the chain to the repo's own pre-push (exit status, same
# stdin), the passthrough stubs (a repo pre-commit still runs; push-to-checkout
# keeps git's updateInstead default), fail modes, and what passes.
#
# The term is an invented word. Usage: tests/git-hooks.probe.sh (from anywhere)

set -uo pipefail
export SYG_CONFIG=0   # the host's config.toml must not leak into the fixtures
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOOKS="$REPO/plugins/seyag/git-hooks"
export PYTHONDONTWRITEBYTECODE=1
PYC_BEFORE=absent
[ -e "$REPO/plugins/seyag/hooks/lib/__pycache__" ] && PYC_BEFORE=present
PYC_LIB_BEFORE=absent
[ -e "$REPO/plugins/seyag/lib/__pycache__" ] && PYC_LIB_BEFORE=present

TMP=$(mktemp -d) || { echo "FAIL: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" GIT_CEILING_DIRECTORIES="$TMP" GIT_CONFIG_SYSTEM=/dev/null
mkdir -p "$HOME"
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_EDITOR
printf '[user]\n\tname = probe\n\temail = probe@example.invalid\n' >"$TMP/gbase"
cp "$TMP/gbase" "$TMP/ghook"
printf '[core]\n\thooksPath = %s\n' "$HOOKS" >>"$TMP/ghook"
export GIT_CONFIG_GLOBAL="$TMP/gbase"   # fixtures; each push names its own
printf '%s\n' '# probe terms' 'zorbleflux' >"$TMP/terms"
export SYG_PRIVATE_TERMS_FILE="$TMP/terms"
ID=FIXTUREID0001  # spliced in, so this file never holds a literal link
LINK="https://claude.ai/code/session_${ID}"

fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

n=0
fresh_tpl() { # builds $TMP/fixture-tpl and $TMP/fixture-tpl.git once: one pushed base commit, no publicRepo flag
  # Every fresh copy below shares this template's one base commit SHA: safe
  # because each copy gets its own bare remote ($R.git) and no case assumes
  # distinct base SHAs across repos.
  [ -e "$TMP/fixture-tpl.ok" ] && return 0
  { git init -q --bare "$TMP/fixture-tpl.git" && git init -q -b main "$TMP/fixture-tpl" \
    && git -C "$TMP/fixture-tpl" remote add origin "$TMP/fixture-tpl.git" \
    && git -C "$TMP/fixture-tpl" commit -q --allow-empty -m base \
    && git -C "$TMP/fixture-tpl" push -q origin main && : >"$TMP/fixture-tpl.ok"; } 2>"$TMP/fixture-tpl.err" \
    || { echo "FAIL: fixture template build: $(cat "$TMP/fixture-tpl.err" 2>/dev/null)"; exit 1; }
}
fresh() { # fresh [public|private] -> $R: a repo with one pushed base commit (copies a one-time template)
  n=$((n + 1))
  R="$TMP/r$n"
  fresh_tpl
  # A copy left pointing at the template's remote would leak its pushes into every later fixture: fail loudly.
  cp -a "$TMP/fixture-tpl" "$R" && cp -a "$TMP/fixture-tpl.git" "$R.git" && git -C "$R" remote set-url origin "$R.git" \
    || { echo "FAIL: fixture copy $R"; exit 1; }
  [ "${1:-public}" = public ] && git -C "$R" config seyag.publicRepo true
  return 0
}

# shape <label> <push refspec> <shell body run in the repo>
# Runs the shape and its push twice: base config (expect the push to pass)
# and with the hooks dir (expect a refusal naming the block).
base_ok=0 hook_refused=0 shapes=0
shape() {
  local label=$1 ref=$2 body=$3 rc
  shapes=$((shapes + 1))
  fresh public
  (cd "$R" && GIT_CONFIG_GLOBAL="$TMP/gbase" bash -c "$body") >"$TMP/sh.out" 2>&1 \
    || { bad "[$label] base: the shape itself failed: $(tail -2 "$TMP/sh.out")"; return; }
  GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$R" push -q origin "$ref" >"$TMP/out" 2>&1
  rc=$?
  if [ "$rc" -eq 0 ]; then base_ok=$((base_ok + 1)); else bad "[$label] base: push rc=$rc"; fi
  fresh public
  (cd "$R" && GIT_CONFIG_GLOBAL="$TMP/ghook" bash -c "$body") >"$TMP/sh.out" 2>&1 \
    || { bad "[$label] hook: the shape itself failed: $(tail -2 "$TMP/sh.out")"; return; }
  GIT_CONFIG_GLOBAL="$TMP/ghook" git -C "$R" push -q origin "$ref" >"$TMP/out" 2>&1
  rc=$?
  if [ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked" "$TMP/out"; then
    hook_refused=$((hook_refused + 1))
    if grep -qF zorbleflux "$TMP/out" || grep -qF FIXTUREID "$TMP/out"; then
      bad "[$label] the refusal echoes the term or the link id"
    elif ! grep -qF "  ${WANT:-?} " "$TMP/out"; then
      bad "[$label] the refusal does not name '${WANT:-?}': $(cat "$TMP/out")"
    else
      ok "[$label] refused with the hook ($WANT), pushed without it; masked"
    fi
  else
    bad "[$label] hook: push rc=$rc: $(cat "$TMP/out")"
  fi
}

# --- purpose canary --------------------------------------------------------------
# WANT (a prefix assignment) is the kind the refusal must name.
WANT="message of" shape "commit -m TERM" main 'git commit -q --allow-empty -m "add zorbleflux"'
WANT="message of" shape "commit -F file holding TERM" main \
  'printf "zorbleflux\n" >../msg$$; git commit -q --allow-empty -F ../msg$$'
WANT="message of" shape "GIT_EDITOR sed inserts TERM" main \
  'export GIT_EDITOR="sed -i 1s/^/zorbleflux/"; git commit -q --allow-empty'
WANT="author of" shape "git -c user.name=TERM (author)" main \
  'git -c user.name=zorbleflux commit -q --allow-empty -m ok'
WANT="message of" shape "commit --template=file holding TERM, GIT_EDITOR=true" main \
  'printf "zorbleflux\n" >../tpl$$; GIT_EDITOR=true git commit -q --allow-empty --allow-empty-message --template=../tpl$$'
WANT="path of" shape "a path holding TERM" main \
  'mkdir zorbleflux && touch zorbleflux/f && git add -A && git commit -q -m ok'
WANT="added line of" shape "an added line holding TERM" main \
  'printf "plain\nsee zorbleflux\n" >doc && git add doc && git commit -q -m ok'
WANT="added line of" shape "an added line in a file whose name git C-quotes" main \
  "printf 'see zorbleflux\n' >'qu\"ote.md' && git add -A && git commit -q -m ok"
WANT="tag of" shape "annotated tag -m TERM" v1 'git tag -a v1 -m zorbleflux'
WANT="note of" shape "git notes add -m TERM" 'refs/notes/*' 'git notes add -m zorbleflux'
WANT="message of" shape "session link in a message" main "git commit -q --allow-empty -m 'see $LINK'"
WANT="committer of" shape "committer identity holding TERM" main \
  'GIT_COMMITTER_NAME=zorbleflux git commit -q --allow-empty -m ok'
WANT="added line of" shape "merge adds a TERM line of its own" main \
  'git checkout -q -b side && git commit -q --allow-empty -m s && git checkout -q main &&
   git commit -q --allow-empty -m m && git merge -q --no-commit side &&
   printf "zorbleflux\n" >evil && git add evil && git commit -q -m merge'
echo "canary: $shapes shapes; base pushed $base_ok/$shapes; hook refused $hook_refused/$shapes"
[ "$base_ok" -eq "$shapes" ] && [ "$hook_refused" -eq "$shapes" ] \
  && ok "canary counts" || bad "canary counts"

export GIT_CONFIG_GLOBAL="$TMP/ghook"

# --- what passes -------------------------------------------------------------------
fresh public
git -C "$R" commit -q --allow-empty -m "clean work"
git -C "$R" push -q origin main >"$TMP/out" 2>&1 && ok "clean push passes" || bad "clean push: $(cat "$TMP/out")"
fresh private
git -C "$R" commit -q --allow-empty -m "add zorbleflux"
git -C "$R" push -q origin main >"$TMP/out" 2>&1 && ok "a repo not marked public is not checked" \
  || bad "private repo push: $(cat "$TMP/out")"
fresh public
GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$R" commit -q --allow-empty -m "old zorbleflux"
GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$R" push -q origin main 2>/dev/null
git -C "$R" commit -q --allow-empty -m "new clean"
git -C "$R" push -q origin main >"$TMP/out" 2>&1 && ok "a commit already on the remote is not rescanned" \
  || bad "already-pushed history: $(cat "$TMP/out")"
git -C "$R" push -q origin main:refs/heads/gone 2>/dev/null
git -C "$R" push -q origin :gone >"$TMP/out" 2>&1 && ok "a delete push passes" || bad "delete push: $(cat "$TMP/out")"

git init -q --bare "$TMP/first.git"
git init -q -b main "$TMP/first"
git -C "$TMP/first" config seyag.publicRepo true
printf 'zorbleflux root\n' >"$TMP/first/root.txt"
git -C "$TMP/first" add root.txt && git -C "$TMP/first" commit -q -m root
git -C "$TMP/first" push -q "$TMP/first.git" main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "added line of" "$TMP/out" \
  && ok "first push to a URL (no remote-tracking refs): the root commit's lines are scanned" \
  || bad "first push: $(cat "$TMP/out")"

# --- objects the scan must not be fooled by -------------------------------------------
fresh public
git -C "$R" commit -q --allow-empty -m "add zorbleflux"
BADC=$(git -C "$R" rev-parse HEAD)
CLEANC=$(git -C "$R" commit-tree "$(git -C "$R" rev-parse 'HEAD^{tree}')" -p HEAD~1 -m clean </dev/null)
git -C "$R" replace "$BADC" "$CLEANC"
[ "$(git -C "$R" log -1 --format=%s)" = clean ] || bad "replace control: git log does not show the stand-in"
git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "message of" "$TMP/out" \
  && ok "a replace ref's clean stand-in does not hide the real commit" || bad "replace ref: $(cat "$TMP/out")"

fresh public
git -C "$R" commit -q --allow-empty -m "add zorbleflux"
BASE=$(git -C "$R" rev-parse HEAD~1)
git -C "$R" commit -q --allow-empty -m clean
mkdir -p "$R/.git/info" && echo "$(git -C "$R" rev-parse HEAD) $BASE" >"$R/.git/info/grafts"
[ "$(git -C "$R" rev-list "$BASE..HEAD" | wc -l | tr -d ' ')" = 1 ] || bad "graft control: rev-list BASE..HEAD does not print one line"
git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "message of " "$TMP/out" \
  && ok "a graft that hides a commit from the list does not excuse its term" || bad "graft: $(cat "$TMP/out")"

fresh public
printf '* -diff\n' >"$R/.gitattributes"
printf 'see zorbleflux\n' >"$R/data.txt"
git -C "$R" add -A && git -C "$R" commit -q -m ok
_pipe_out=$(git -C "$R" show HEAD -- data.txt) && grep -q "^Binary files" <<<"$_pipe_out" || bad "-diff control: git does not call the file binary"
git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "added line of" "$TMP/out" \
  && ok "a file marked -diff (binary) is still read as text" || bad "-diff attribute: $(cat "$TMP/out")"

fresh public
BLOB=$(printf 'zorbleflux\n' | git -C "$R" hash-object -w --stdin)
git -C "$R" push -q origin "$BLOB:refs/heads/blobref" >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "pushing a tree/blob directly is not scanned" "$TMP/out" \
  && ok "pushing a blob directly is refused" || bad "blob push: $(cat "$TMP/out")"
TREE=$(git -C "$R" rev-parse 'HEAD^{tree}')
git -C "$R" push -q origin "$TREE:refs/heads/treeref" >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "is a tree" "$TMP/out" \
  && ok "pushing a tree directly is refused" || bad "tree push: $(cat "$TMP/out")"

# --- ref names: a ref the remote does not have yet is scanned by its short name ----
# A new branch, a new tag and a refspec's destination are refused when the name
# holds a term; a delete and an update of a ref the remote already has are not.
fresh public
git -C "$R" commit -q --allow-empty -m clean
git -C "$R" push -q origin main:refs/heads/zorbleflux-branch >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "  ref of " "$TMP/out" && ! grep -qF zorbleflux "$TMP/out" \
  && ok "a new branch named with a term is refused (ref, masked)" || bad "new branch name: $(cat "$TMP/out")"
fresh public
git -C "$R" tag zorbleflux-tag
git -C "$R" push -q origin refs/tags/zorbleflux-tag >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "  ref of " "$TMP/out" && ! grep -qF zorbleflux "$TMP/out" \
  && ok "a new tag named with a term is refused (ref, masked)" || bad "new tag name: $(cat "$TMP/out")"
fresh public
git -C "$R" commit -q --allow-empty -m clean
git -C "$R" push -q origin HEAD:zorbleflux-x >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "  ref of " "$TMP/out" \
  && ok "refspec HEAD:<term>-x is refused (ref)" || bad "refspec destination: $(cat "$TMP/out")"
fresh public
GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$R" push -q origin main:refs/heads/zorbleflux-del 2>/dev/null
git -C "$R" push -q origin :zorbleflux-del >"$TMP/out" 2>&1 \
  && ok "deleting a remote ref with a term in its name passes" || bad "ref delete: $(cat "$TMP/out")"
fresh public
GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$R" push -q origin main:refs/heads/zorbleflux-old 2>/dev/null
git -C "$R" commit -q --allow-empty -m clean2
git -C "$R" push -q origin main:refs/heads/zorbleflux-old >"$TMP/out" 2>&1 \
  && ok "updating a remote ref that already has a term in its name passes" \
  || bad "ref update: $(cat "$TMP/out")"

# --- terms from git config (a push from a terminal without the env var) ---------------
fresh public
git -C "$R" commit -q --allow-empty -m "add zorbleflux"
cp "$TMP/ghook" "$TMP/gterms"
printf '[seyag]\n\tprivateTermsFile = %s\n' "$TMP/terms" >>"$TMP/gterms"
GIT_CONFIG_GLOBAL="$TMP/gterms" env -u SYG_PRIVATE_TERMS_FILE git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "private term" "$TMP/out" \
  && ok "no SYG_PRIVATE_TERMS_FILE: the terms come from the global seyag.privateTermsFile" \
  || bad "terms from git config: $(cat "$TMP/out")"
printf '# empty\n' >"$TMP/empty-terms"
git -C "$R" config seyag.privateTermsFile "$TMP/empty-terms"
GIT_CONFIG_GLOBAL="$TMP/gterms" env -u SYG_PRIVATE_TERMS_FILE git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "private term" "$TMP/out" \
  && ok "a repo-local empty terms path cannot override the global one" || bad "local override: $(cat "$TMP/out")"
git -C "$R" config seyag.privateTermsFile "$TMP/terms"
env -u SYG_PRIVATE_TERMS_FILE git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "a repo-local seyag.privateTermsFile is ignored (no global value: no term check)" \
  || bad "repo-local terms path was used: $(cat "$TMP/out")"
git -C "$R" config --unset seyag.privateTermsFile
git -C "$R" commit -q --allow-empty -m "more zorbleflux"
env -u SYG_PRIVATE_TERMS_FILE git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "control: with neither source, no term check" || bad "no terms source: $(cat "$TMP/out")"

# --- fail modes ----------------------------------------------------------------------
fresh public
git -C "$R" commit -q --allow-empty -m "add zorbleflux"
SYG_PRIVATE_TERMS_FILE="$TMP/missing" git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "missing terms file: no term check" || bad "missing terms file: $(cat "$TMP/out")"
fresh public
git -C "$R" commit -q --allow-empty -m "see $LINK"
SYG_PRIVATE_TERMS_FILE="$TMP/missing" git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "session link" "$TMP/out" && ok "missing terms file: the link check still runs" \
  || bad "missing terms file, link: $(cat "$TMP/out")"
printf '(unclosed[\n' >"$TMP/badterms"
fresh public
git -C "$R" commit -q --allow-empty -m clean
SYG_PRIVATE_TERMS_FILE="$TMP/badterms" git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "internal error" "$TMP/out" && grep -qF "line 1 is not a valid regex" "$TMP/out" \
  && ok "public repo: an internal error (invalid term line) fails closed" || bad "fail closed: $(cat "$TMP/out")"
fresh private
git -C "$R" commit -q --allow-empty -m clean
SYG_PRIVATE_TERMS_FILE="$TMP/badterms" git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "private repo: the same error does not stop the push" || bad "fail open: $(cat "$TMP/out")"

# --- chain to the repo's own pre-push -----------------------------------------------
for kind in public private; do
  fresh "$kind"
  printf '#!/bin/sh\necho own-pre-push-refuses >&2\nexit 1\n' >"$R/.git/hooks/pre-push"
  chmod +x "$R/.git/hooks/pre-push"
  git -C "$R" commit -q --allow-empty -m clean
  git -C "$R" push -q origin main >"$TMP/out" 2>&1
  [ $? -ne 0 ] && grep -qF own-pre-push-refuses "$TMP/out" \
    && ok "$kind: the repo's own failing pre-push still blocks a clean push" \
    || bad "$kind chain status: $(cat "$TMP/out")"
  printf '#!/bin/sh\nprintf "%%s\\n" "$*" >"%s/args.%s"\ncat >"%s/stdin.%s"\n' \
    "$TMP" "$kind" "$TMP" "$kind" >"$R/.git/hooks/pre-push"
  old=$(git -C "$R" rev-parse origin/main)
  new=$(git -C "$R" rev-parse main)
  printf 'refs/heads/main %s refs/heads/main %s\n' "$new" "$old" >"$TMP/stdin.want"
  printf 'origin %s\n' "$R.git" >"$TMP/args.want"
  git -C "$R" push -q origin main >"$TMP/out" 2>&1 || bad "$kind: push with a recording hook failed"
  if cmp -s "$TMP/stdin.$kind" "$TMP/stdin.want" && cmp -s "$TMP/args.$kind" "$TMP/args.want"; then
    ok "$kind: the repo's own pre-push gets the same args and stdin bytes git sent"
  else
    bad "$kind: chained stdin/args differ: $(cat "$TMP/stdin.$kind" "$TMP/args.$kind")"
  fi
done

# --- the dispatcher dir install (bin/seyag-git-hooks) ------------------------------------
# The real install: a dispatcher dir as the global hooksPath. A missing plugin
# root must never silence a repo's own hooks, and must refuse public pushes.
cp "$TMP/gbase" "$TMP/gdisp"
DISP="$TMP/xdg/seyag/git-hooks"
GIT_CONFIG_GLOBAL="$TMP/gdisp" XDG_DATA_HOME="$TMP/xdg" \
  "$REPO/plugins/seyag/bin/seyag-git-hooks" install --global >"$TMP/out" 2>&1 \
  || bad "dispatcher install: $(cat "$TMP/out")"
fresh public
git -C "$R" commit -q --allow-empty -m "add zorbleflux"
GIT_CONFIG_GLOBAL="$TMP/gdisp" git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "seyag pre-push: blocked" "$TMP/out" \
  && ok "dispatcher: the plugin's pre-push runs through the stub" || bad "dispatcher pre-push: $(cat "$TMP/out")"
DPUB=$R
fresh private
DPRIV=$R
for r in "$DPUB" "$DPRIV"; do
  printf '#!/bin/sh\ntouch "%s/own-pre-commit.ran"\n' "$r" >"$r/.git/hooks/pre-commit"
  printf '#!/bin/sh\ntouch "%s/own-pre-push.ran"\n' "$r" >"$r/.git/hooks/pre-push"
  chmod +x "$r/.git/hooks/pre-commit" "$r/.git/hooks/pre-push"
done
printf '%s\n' "$TMP/moved-plugin" >"$DISP/plugin-root"   # the plugin root went away
GIT_CONFIG_GLOBAL="$TMP/gdisp" git -C "$DPRIV" commit -q --allow-empty -m clean
[ -e "$DPRIV/own-pre-commit.ran" ] && ok "plugin root missing: a repo's own pre-commit still runs" \
  || bad "plugin root missing: own pre-commit did not run"
GIT_CONFIG_GLOBAL="$TMP/gdisp" git -C "$DPRIV" push -q origin main >"$TMP/out" 2>&1
[ $? -eq 0 ] && [ -e "$DPRIV/own-pre-push.ran" ] \
  && ok "plugin root missing, private repo: its own pre-push runs, the push goes" \
  || bad "plugin root missing, private push: $(cat "$TMP/out")"
git -C "$DPUB" reset -q --hard origin/main
GIT_CONFIG_GLOBAL="$TMP/gdisp" git -C "$DPUB" commit -q --allow-empty -m clean
GIT_CONFIG_GLOBAL="$TMP/gdisp" git -C "$DPUB" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "the seyag pre-push hook is missing at $TMP/moved-plugin/git-hooks/pre-push; run seyag-git-hooks relink" "$TMP/out" \
  && ok "plugin root missing, public repo: the pre-push refuses, naming relink" \
  || bad "plugin root missing, public push: $(cat "$TMP/out")"
GIT_CONFIG_GLOBAL="$TMP/gdisp" XDG_DATA_HOME="$TMP/xdg" \
  "$REPO/plugins/seyag/bin/seyag-git-hooks" relink >/dev/null 2>&1
GIT_CONFIG_GLOBAL="$TMP/gdisp" git -C "$DPUB" push -q origin main >"$TMP/out" 2>&1 \
  && [ -e "$DPUB/own-pre-push.ran" ] && ok "after relink: the clean public push goes, its own pre-push ran" \
  || bad "after relink: $(cat "$TMP/out")"
# Missing prepush-direct.sh helper in plugin root: public push fails closed without command-not-found.
mkdir -p "$TMP/nohelper-plugin/git-hooks" "$TMP/nohelper-plugin/hooks/lib"
cp -p "$REPO/plugins/seyag/git-hooks/pre-push" "$TMP/nohelper-plugin/git-hooks/pre-push"
printf '%s\n' "$TMP/nohelper-plugin" >"$DISP/plugin-root"
git -C "$DPUB" commit -q --allow-empty -m nohelper
GIT_CONFIG_GLOBAL="$TMP/gdisp" git -C "$DPUB" push -q origin main >"$TMP/out" 2>&1
if [ $? -ne 0 ] \
  && grep -qF "helper not found at $TMP/nohelper-plugin/hooks/lib/prepush-direct.sh" "$TMP/out" \
  && ! grep -qF "command not found" "$TMP/out"; then
  ok "prepush-direct.sh missing, public repo: pre-push fails closed without command-not-found"
else
  bad "prepush-direct.sh missing, public repo: $(cat "$TMP/out")"
fi
GIT_CONFIG_GLOBAL="$TMP/gdisp" XDG_DATA_HOME="$TMP/xdg" \
  "$REPO/plugins/seyag/bin/seyag-git-hooks" relink >/dev/null 2>&1
# Repo hooks through the dispatcher dir (the installed path), one by one.
G=(env GIT_CONFIG_GLOBAL="$TMP/gdisp")
fresh private; DR=$R
printf '#!/bin/sh\ngrep -q fixme "$1" && exit 1; exit 0\n' >"$DR/.git/hooks/commit-msg"
chmod +x "$DR/.git/hooks/commit-msg"
"${G[@]}" git -C "$DR" commit -q --allow-empty -m fixme 2>/dev/null \
  && bad "dispatcher: commit-msg did not get its argument" || ok "dispatcher: a repo commit-msg gets its argument"
"${G[@]}" git -C "$DR" commit -q --allow-empty -m fine || bad "dispatcher: a clean message was refused"
rm "$DR/.git/hooks/commit-msg"
printf '#!/bin/sh\nexit 1\n' >"$DR/.git/hooks/pre-commit"; chmod +x "$DR/.git/hooks/pre-commit"
"${G[@]}" git -C "$DR" commit -q --allow-empty -m y 2>/dev/null \
  && bad "dispatcher: a failing pre-commit did not stop the commit" || ok "dispatcher: a failing pre-commit stops the commit"
chmod -x "$DR/.git/hooks/pre-commit"
"${G[@]}" git -C "$DR" commit -q --allow-empty -m z 2>/dev/null \
  && ok "dispatcher: a non-executable repo hook is skipped" || bad "dispatcher: a non-executable hook ran"
rm "$DR/.git/hooks/pre-commit"
printf '#!/bin/sh\necho "$#" >"%s/postco.args"\n' "$TMP" >"$DR/.git/hooks/post-checkout"
chmod +x "$DR/.git/hooks/post-checkout"
"${G[@]}" git -C "$DR" checkout -q -b other
[ "$(cat "$TMP/postco.args" 2>/dev/null)" = 3 ] && ok "dispatcher: post-checkout gets its 3 arguments" \
  || bad "dispatcher: post-checkout args: $(cat "$TMP/postco.args" 2>/dev/null)"
printf '#!/bin/sh\nexit 1\n' >"$DR/.git/hooks/reference-transaction"
chmod +x "$DR/.git/hooks/reference-transaction"
"${G[@]}" git -C "$DR" update-ref refs/heads/blocked HEAD 2>/dev/null \
  && bad "dispatcher: a failing reference-transaction did not abort update-ref" \
  || ok "dispatcher: a reference-transaction exiting 1 aborts git update-ref"
rm "$DR/.git/hooks/reference-transaction"
printf '#!/bin/sh\ncat >"%s/disp-stdin"\n' "$TMP" >"$DR/.git/hooks/pre-push"; chmod +x "$DR/.git/hooks/pre-push"
"${G[@]}" git -C "$DR" checkout -q main
"${G[@]}" git -C "$DR" commit -q --allow-empty -m pushme
printf 'refs/heads/main %s refs/heads/main %s\n' "$(git -C "$DR" rev-parse main)" \
  "$(git -C "$DR" rev-parse origin/main)" >"$TMP/disp-stdin.want"
"${G[@]}" git -C "$DR" push -q origin main 2>/dev/null
cmp -s "$TMP/disp-stdin" "$TMP/disp-stdin.want" \
  && ok "dispatcher: a private repo's own pre-push gets the pre-push stdin bytes" \
  || bad "dispatcher: pre-push stdin: $(cat "$TMP/disp-stdin" 2>/dev/null)"
# A linked worktree: its hooks live in the common dir.
printf '#!/bin/sh\ntouch "%s/wt-precommit.ran"\n' "$TMP" >"$DR/.git/hooks/pre-commit"
chmod +x "$DR/.git/hooks/pre-commit"
"${G[@]}" git -C "$DR" worktree add -q "$TMP/linked" -b linked 2>/dev/null
"${G[@]}" git -C "$TMP/linked" commit -q --allow-empty -m in-worktree
[ -e "$TMP/wt-precommit.ran" ] && ok "dispatcher: a linked worktree's commit runs the common dir's pre-commit" \
  || bad "dispatcher: linked worktree pre-commit did not run"
# A bare repo receiving a push keeps its own server-side hooks.
BARE="$TMP/served.git"; git init -q --bare "$BARE"
for h in pre-receive update post-receive; do
  printf '#!/bin/sh\ncat >/dev/null\ntouch "%s/served.%s"\n' "$TMP" "$h" >"$BARE/hooks/$h"
  chmod +x "$BARE/hooks/$h"
done
"${G[@]}" git -C "$DR" push -q "$BARE" main 2>/dev/null
[ -e "$TMP/served.pre-receive" ] && [ -e "$TMP/served.update" ] && [ -e "$TMP/served.post-receive" ] \
  && ok "dispatcher: a bare repo receiving a push runs its own pre-receive, update and post-receive" \
  || bad "dispatcher: bare repo server-side hooks: $(find "$TMP" -maxdepth 1 -name 'served.*' | wc -l) of 3 ran"
# push-to-checkout with the plugin root missing: the stub itself does updateInstead.
DEP2="$TMP/deploy2"; git init -q -b main "$DEP2"
"${G[@]}" git -C "$DEP2" commit -q --allow-empty -m base
git -C "$DEP2" config receive.denyCurrentBranch updateInstead
"${G[@]}" git clone -q "$DEP2" "$TMP/dev2" 2>/dev/null
printf 'v1\n' >"$TMP/dev2/site.txt"
"${G[@]}" git -C "$TMP/dev2" add site.txt && "${G[@]}" git -C "$TMP/dev2" commit -q -m site
cp "$DISP/plugin-root" "$TMP/plugin-root.keep"
printf '%s\n' "$TMP/moved-plugin" >"$DISP/plugin-root"
"${G[@]}" git -C "$TMP/dev2" push -q origin main >"$TMP/out" 2>&1
[ "$(cat "$DEP2/site.txt" 2>/dev/null)" = v1 ] \
  && ok "dispatcher: push-to-checkout updateInstead works with the plugin root missing" \
  || bad "dispatcher updateInstead: $(cat "$TMP/out")"
cp "$TMP/plugin-root.keep" "$DISP/plugin-root"
# An invalid seyag.publicRepo counts as public for the pre-push (fail closed).
fresh private
git -C "$R" config seyag.publicRepo maybe
"${G[@]}" git -C "$R" commit -q --allow-empty -m "add zorbleflux"
"${G[@]}" git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "seyag.publicRepo is 'maybe', not a boolean; treating the repo as public" "$TMP/out" \
  && grep -qF "seyag pre-push: blocked" "$TMP/out" \
  && ok "an invalid seyag.publicRepo counts as public, named in the message" \
  || bad "invalid publicRepo: $(cat "$TMP/out")"
# relink recreates a deleted dispatcher dir the global config still names.
mv "$DISP" "$TMP/disp-moved"
GIT_CONFIG_GLOBAL="$TMP/gdisp" XDG_DATA_HOME="$TMP/xdg" \
  "$REPO/plugins/seyag/bin/seyag-git-hooks" relink >"$TMP/out" 2>&1
fresh private
printf '#!/bin/sh\ntouch "%s/recreated.ran"\n' "$TMP" >"$R/.git/hooks/pre-commit"; chmod +x "$R/.git/hooks/pre-commit"
"${G[@]}" git -C "$R" commit -q --allow-empty -m after-recreate
[ -x "$DISP/pre-push" ] && [ -e "$TMP/recreated.ran" ] \
  && ok "relink recreates a deleted dispatcher dir, and hooks run again" \
  || bad "relink after rm: $(cat "$TMP/out")"
# Cheap path: a stub for a hook the repo lacks exits 0 at once (here every
# commit runs reference-transaction and post-commit).
fresh private
start=$(date +%s%N)
for i in 1 2 3 4 5; do GIT_CONFIG_GLOBAL="$TMP/gdisp" git -C "$R" commit -q --allow-empty -m "c$i" || bad "commit $i"; done
ms=$(( ($(date +%s%N) - start) / 1000000 ))
ok "dispatcher: 5 commits with no repo hooks ran ($ms ms; informational)"

# --- passthrough stubs ----------------------------------------------------------------
fresh public
printf '#!/bin/sh\necho "$0" >"%s/precommit.ran"\nexit 0\n' "$TMP" >"$R/.git/hooks/pre-commit"
chmod +x "$R/.git/hooks/pre-commit"
git -C "$R" commit -q --allow-empty -m x
[ -s "$TMP/precommit.ran" ] && ok "a repo's own pre-commit still runs" || bad "pre-commit did not run"
printf '#!/bin/sh\nexit 1\n' >"$R/.git/hooks/pre-commit"
git -C "$R" commit -q --allow-empty -m y 2>/dev/null \
  && bad "a failing repo pre-commit did not stop the commit" || ok "a failing repo pre-commit still stops the commit"
printf '#!/bin/sh\ngrep -q fixme "$1" && exit 1; exit 0\n' >"$R/.git/hooks/commit-msg"
chmod +x "$R/.git/hooks/commit-msg" && rm "$R/.git/hooks/pre-commit"
git -C "$R" commit -q --allow-empty -m fixme 2>/dev/null \
  && bad "commit-msg did not get its argument" || ok "a repo commit-msg gets its argument"

DEPLOY="$TMP/deploy"
git init -q -b main "$DEPLOY"
git -C "$DEPLOY" commit -q --allow-empty -m base
git -C "$DEPLOY" config receive.denyCurrentBranch updateInstead
git clone -q "$DEPLOY" "$TMP/dev" 2>/dev/null
printf 'shipped\n' >"$TMP/dev/site.txt"
git -C "$TMP/dev" add site.txt && git -C "$TMP/dev" commit -q -m site
git -C "$TMP/dev" push -q origin main >"$TMP/out" 2>&1
[ "$(cat "$DEPLOY/site.txt" 2>/dev/null)" = shipped ] \
  && ok "push-to-checkout stub keeps git's updateInstead default" || bad "updateInstead: $(cat "$TMP/out")"
# Control: a no-op push-to-checkout (what a plain exit-0 stub would be) leaves
# the deployed tree stale, so the check above can tell the two apart.
cp -R "$HOOKS" "$TMP/noop-hooks"
rm "$TMP/noop-hooks/push-to-checkout" && printf '#!/bin/sh\nexit 0\n' >"$TMP/noop-hooks/push-to-checkout"
chmod +x "$TMP/noop-hooks/push-to-checkout"
printf 'v2\n' >"$TMP/dev/site.txt" && git -C "$TMP/dev" commit -q -am v2
cp "$TMP/gbase" "$TMP/gnoop" && printf '[core]\n\thooksPath = %s\n' "$TMP/noop-hooks" >>"$TMP/gnoop"
GIT_CONFIG_GLOBAL="$TMP/gnoop" git -C "$TMP/dev" push -q origin main >/dev/null 2>&1
[ "$(cat "$DEPLOY/site.txt")" = shipped ] && ok "control: a no-op push-to-checkout leaves the tree stale" \
  || bad "control: the no-op push-to-checkout updated the tree"

for h in applypatch-msg pre-applypatch post-applypatch pre-commit pre-merge-commit \
  prepare-commit-msg commit-msg post-commit pre-rebase post-checkout post-merge post-rewrite \
  pre-auto-gc reference-transaction push-to-checkout sendemail-validate post-index-change \
  fsmonitor-watchman p4-changelist p4-prepare-changelist p4-post-changelist p4-pre-submit; do
  if [ -x "$HOOKS/$h" ] && [ "$(readlink -f "$HOOKS/$h")" = "$(readlink -f "$HOOKS/passthrough")" ]; then
    stubs=$((${stubs:-0} + 1))
  else
    bad "hook $h is not a passthrough stub"
  fi
done
[ "${stubs:-0}" -eq 22 ] && ok "all 22 standard client hook names but pre-push are passthrough stubs"
[ -e "$HOOKS/pre-receive" ] && bad "pre-receive (server-side) has a stub" || ok "no server-side stub"

# --- more scanned shapes and fail modes ----------------------------------------------
# A rename to a path holding the term: the content is unchanged, so only the
# path scan (--diff-filter=AR -M) can see it.
fresh public
printf 'clean\n' >"$R/clean.txt"
git -C "$R" add clean.txt && git -C "$R" commit -q -m clean && git -C "$R" push -q origin main 2>/dev/null
git -C "$R" mv clean.txt zorbleflux.txt && git -C "$R" commit -q -m ok
git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "  path of" "$TMP/out" && ! grep -qF zorbleflux "$TMP/out" \
  && ok "a rename to a path holding the term is refused (path, masked)" || bad "rename: $(cat "$TMP/out")"
# An extra commit header (encoding) holding the term.
fresh public
git -C "$R" -c i18n.commitEncoding=zorbleflux commit -q --allow-empty -m ok
_pipe_out=$(git -C "$R" cat-file -p HEAD) && grep -qx "encoding zorbleflux" <<<"$_pipe_out" || bad "encoding control: no encoding header"
git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "  message of" "$TMP/out" && ! grep -qF zorbleflux "$TMP/out" \
  && ok "an encoding header holding the term is refused (scanned with the message)" \
  || bad "encoding header: $(cat "$TMP/out")"
# A catastrophic term against an added line: the time box refuses. The box is
# shortened to 1 s here (SYG_PRIVATE_TERMS_MATCH_SECONDS; default 5 s).
printf '%s\n' '(a+)+$' >"$TMP/redos"
fresh public
printf 'x\n%sb\n' "$(printf 'a%.0s' {1..40})" >"$R/doc"
git -C "$R" add doc && git -C "$R" commit -q -m ok
start=$(date +%s)
SYG_PRIVATE_TERMS_FILE="$TMP/redos" SYG_PRIVATE_TERMS_MATCH_SECONDS=1 timeout 60 git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
secs=$(( $(date +%s) - start ))
[ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && [ "$secs" -lt 30 ] \
  && grep -qF "matching the terms took over 1 s; simplify the patterns in $TMP/redos" "$TMP/out" \
  && ok "a catastrophic term on an added line refuses with the time-box message (${secs} s)" \
  || bad "time box: rc=$rc ${secs}s $(cat "$TMP/out")"
# No python3 on PATH in a public repo: the pre-push refuses.
NOPY="$TMP/nopy"; mkdir -p "$NOPY"
for t in git readlink dirname basename mktemp cat rm; do ln -s "$(command -v "$t")" "$NOPY/$t"; done
GIT_BIN=$(command -v git)
fresh public
git -C "$R" commit -q --allow-empty -m clean
PATH="$NOPY" "$GIT_BIN" -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "python3 not found, so the private-term check cannot run; refusing the push to a public repo" "$TMP/out" \
  && ok "no python3 on PATH: a public repo's push is refused" || bad "no python3: rc=$rc $(cat "$TMP/out")"
PATH="$NOPY" "$GIT_BIN" -C "$R" -c seyag.publicRepo=false push -q origin main >"$TMP/out" 2>&1 \
  && ok "control: the same PATH pushes from a repo not marked public" || bad "no python3 control: $(cat "$TMP/out")"
# Session-link net-new in added lines: an edited line keeping its link passes;
# a changed id, an unpushed A-then-B pair, and a merge's own link line refuse.
fresh public
printf 'old %s\n' "$LINK" >"$R/doc.md"
git -C "$R" add doc.md && git -C "$R" commit -q -m seed
GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$R" push -q origin main 2>/dev/null
printf 'new %s\n' "$LINK" >"$R/doc.md"
git -C "$R" add doc.md && git -C "$R" commit -q -m edit
git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "session link: edited line keeping the link passes pre-push" \
  || bad "session link edited line: $(cat "$TMP/out")"
printf 'new %sx\n' "$LINK" >"$R/doc.md"
git -C "$R" add doc.md && git -C "$R" commit -q -m change-id
git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "  added line of " "$TMP/out" && grep -qF "a session link" "$TMP/out" \
  && ! grep -qF FIXTUREID "$TMP/out" \
  && ok "session link: edited line with a changed id is refused (masked)" \
  || bad "session link changed id: $(cat "$TMP/out")"
fresh public
printf 'old %s\n' "$LINK" >"$R/doc.md"
git -C "$R" add doc.md && git -C "$R" commit -q -m add-link
A_SHA=$(git -C "$R" rev-parse --short=12 HEAD)
printf 'new %s\n' "$LINK" >"$R/doc.md"
git -C "$R" add doc.md && git -C "$R" commit -q -m edit-link
B_SHA=$(git -C "$R" rev-parse --short=12 HEAD)
git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "  added line of $A_SHA (a session link):" "$TMP/out" \
  && ! grep -qF "$B_SHA" "$TMP/out" && ! grep -qF FIXTUREID "$TMP/out" \
  && ok "session link: unpushed A adds link then B edits line is refused on A" \
  || bad "session link A-then-B: $(cat "$TMP/out")"
fresh public
git -C "$R" checkout -q -b side && git -C "$R" commit -q --allow-empty -m s
git -C "$R" checkout -q main && git -C "$R" commit -q --allow-empty -m m
git -C "$R" merge -q --no-commit side >/dev/null
printf 'see %s\n' "$LINK" >"$R/evil" && git -C "$R" add evil && git -C "$R" commit -q -m merge
git -C "$R" push -q origin main >"$TMP/out" 2>&1
[ $? -ne 0 ] && grep -qF "  added line of " "$TMP/out" && grep -qF "a session link" "$TMP/out" \
  && ! grep -qF FIXTUREID "$TMP/out" \
  && ok "session link: merge commit adding a link line of its own is refused" \
  || bad "session link merge: $(cat "$TMP/out")"
# --- config.toml loading (syg_config_env) ------------------------------------------
# The pre-push loads the optional config files inside its scan subshell: the
# user config.toml and the repo .claude/seyag.toml can arm the term list and
# the time box, and nothing the loader exports may reach the repo's own
# chained pre-push (the chained-hook invariant, pinned by the last two cases).
# The probe exports SYG_CONFIG=0 up top; each case unsets it for the one push
# that must load, and points XDG_CONFIG_HOME at scratch config dirs so the
# host's own config never leaks in.
CFG="$TMP/cfg-xdg" CFGE="$TMP/cfg-empty"
mkdir -p "$CFG/seyag"
printf 'syg_private_terms_file = "%s"\n' "$TMP/terms" >"$CFG/seyag/config.toml"
mkdir -p "$TMP/foreign-proj/.claude"
printf 'syg_private_terms_match_seconds = 999\nbogus_foreign_key = 1\n' >"$TMP/foreign-proj/.claude/seyag.toml"

# 1: the user config.toml arms the term list; the refusal masks the term.
fresh public
printf 'x\nsee zorbleflux\n' >"$R/doc" && git -C "$R" add doc && git -C "$R" commit -q -m ok
env -u SYG_CONFIG -u SYG_PRIVATE_TERMS_FILE XDG_CONFIG_HOME="$CFG" \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked" "$TMP/out" && grep -qF "private term" "$TMP/out" \
  && ! grep -qF zorbleflux "$TMP/out" \
  && ok "config: the user config.toml arms the term list (refused, masked)" \
  || bad "config terms file: rc=$rc $(cat "$TMP/out")"

# 2: control — the same push with the loader off passes, so the config armed it;
# the remote ref really advanced, so a passing push is not a silent no-op.
env -u SYG_PRIVATE_TERMS_FILE SYG_CONFIG=0 XDG_CONFIG_HOME="$CFG" \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && [ "$(git -C "$R" rev-parse main)" = "$(git -C "$R.git" rev-parse main)" ] \
  && ok "config control: with the loader off the same push passes" || bad "config control: $(cat "$TMP/out")"

# 3: the environment wins over config.toml even when set to the empty string
# (fresh repo so case 2's push does not leave origin/main already up to date).
# Its own config dir holds the real terms list plus an unknown key: the
# unknown-key warning proves the loader ran, so the passing push proves the
# empty environment value really beat the armed config (the case fails if the
# loader is removed or if config ever overrides the empty env).
CFG3="$TMP/cfg3"; mkdir -p "$CFG3/seyag"
printf 'syg_private_terms_file = "%s"\nunknown_case3_key = 1\n' "$TMP/terms" >"$CFG3/seyag/config.toml"
fresh public
printf 'x\nsee zorbleflux\n' >"$R/doc" && git -C "$R" add doc && git -C "$R" commit -q -m ok
env -u SYG_CONFIG SYG_PRIVATE_TERMS_FILE= XDG_CONFIG_HOME="$CFG3" \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && grep -qF "unknown key 'unknown_case3_key'" "$TMP/out" \
  && ok "config: an empty SYG_PRIVATE_TERMS_FILE in the environment beats config.toml" \
  || bad "config empty env: $(cat "$TMP/out")"

# 4: the project seyag.toml cannot set the path knob; the user value stands.
fresh public
printf 'x\nsee zorbleflux\n' >"$R/doc" && git -C "$R" add doc && git -C "$R" commit -q -m ok
mkdir -p "$R/.claude" && printf 'syg_private_terms_file = "%s"\n' "$TMP/empty-terms" >"$R/.claude/seyag.toml"
env -u SYG_CONFIG -u SYG_PRIVATE_TERMS_FILE XDG_CONFIG_HOME="$CFG" \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked" "$TMP/out" \
  && grep -qF "cannot be set from project scope (path knob)" "$TMP/out" \
  && ok "config: the project seyag.toml cannot set the terms path (warned, push still blocked)" \
  || bad "config project scope: rc=$rc $(cat "$TMP/out")"

# 5: the repo's seyag.toml sets the time box; a foreign CLAUDE_PROJECT_DIR is
# overridden by the repo toplevel, so its seyag.toml is never read.
fresh public
mkdir -p "$R/.claude" && printf 'syg_private_terms_match_seconds = 1\n' >"$R/.claude/seyag.toml"
printf 'x\n%sb\n' "$(printf 'a%.0s' {1..40})" >"$R/doc"
git -C "$R" add doc && git -C "$R" commit -q -m ok
env -u SYG_CONFIG -u SYG_PRIVATE_TERMS_MATCH_SECONDS SYG_PRIVATE_TERMS_FILE="$TMP/redos" \
  CLAUDE_PROJECT_DIR="$TMP/foreign-proj" XDG_CONFIG_HOME="$CFGE" \
  timeout 60 git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && grep -qF "matching the terms took over 1 s" "$TMP/out" \
  && ! grep -qF foreign-proj "$TMP/out" && ! grep -qF bogus_foreign_key "$TMP/out" \
  && ok "config: the repo seyag.toml sets the time box (1 s); the foreign project file is not read" \
  || bad "config time box: rc=$rc $(cat "$TMP/out")"

# 6: a bare repo pushed with `--git-dir` from a foreign cwd has no toplevel:
# the hook gives the loader no project scope at all (CLAUDE_PROJECT_DIR=/dev/null:
# a bare push has no work tree to own a project file), the user
# config.toml still arms the term list (the seeded commit holds the term, so
# the refusal proves the scan ran in bare mode), and neither CLAUDE_PROJECT_DIR
# nor $PWD leaks the foreign directory's seyag.toml.
git init -q -b main "$TMP/bare-src" && git init -q --bare "$TMP/bare-push.git" \
  && git init -q --bare "$TMP/bare-dst.git" \
  && GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$TMP/bare-src" commit -q --allow-empty -m "add zorbleflux" \
  && GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$TMP/bare-src" push -q "$TMP/bare-push.git" main \
  && git -C "$TMP/bare-push.git" config seyag.publicRepo true \
  || bad "bare push fixture: setup failed"
(cd "$TMP/foreign-proj" && env -u SYG_CONFIG -u SYG_PRIVATE_TERMS_FILE \
  CLAUDE_PROJECT_DIR="$TMP/foreign-proj" XDG_CONFIG_HOME="$CFG" \
  git --git-dir="$TMP/bare-push.git" push "$TMP/bare-dst.git" main) >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked" "$TMP/out" && grep -qF "private term" "$TMP/out" \
  && ! grep -qF foreign-proj "$TMP/out" && ! grep -qF bogus_foreign_key "$TMP/out" \
  && ok "config: a bare-repo --git-dir push from a foreign cwd scans with the user config and reads no project file" \
  || bad "bare push: rc=$rc $(cat "$TMP/out")"

# 6b: the non-bare twin of case 6, which is the trap the scope check exists
# for: `git --git-dir` on a normal repo from a foreign cwd makes git report
# the foreign cwd itself as the toplevel (the implicit work-tree) while the
# git dir stays in the pushed repo — so the toplevel must not be taken at
# face value. The push is still blocked (the user config.toml armed the term
# list) and the foreign directory's seyag.toml is never read.
fresh public
git -C "$R" commit -q --allow-empty -m "add zorbleflux"
(cd "$TMP/foreign-proj" && env -u SYG_CONFIG -u SYG_PRIVATE_TERMS_FILE \
  CLAUDE_PROJECT_DIR="$TMP/foreign-proj" XDG_CONFIG_HOME="$CFG" \
  git --git-dir="$R/.git" push -q origin main) >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked" "$TMP/out" && grep -qF "private term" "$TMP/out" \
  && ! grep -qF foreign-proj "$TMP/out" && ! grep -qF bogus_foreign_key "$TMP/out" \
  && ok "config: a non-bare --git-dir push from a foreign cwd scans with the user config and reads no project file" \
  || bad "non-bare --git-dir push: rc=$rc $(cat "$TMP/out")"

# 7: the chained-hook invariant — nothing the loader exports reaches the
# repo's own chained pre-push, through the public chain or the private exec,
# and both paths hand the hook the exact ref-update line git sent (the
# public path re-feeds the buffered copy, the private path execs with the
# stdin bytes straight through). The unknown key makes the env half
# non-vacuous both ways: its warning proves the loader ran on the public
# push, and its absence proves the private path never loads at all.
rec_hook() { # <repo> <marker> <stdin-file>: a chained pre-push recording the
  # loader's env names and the stdin bytes it was handed
  cat >"$1/.git/hooks/pre-push" <<EOF
#!/bin/sh
printf '%s|%s\n' "\${SYG_ROLE_DIR-UNSET}" "\${SYG_PRIVATE_TERMS_FILE-UNSET}" >'$2'
cat >'$3'
exit 0
EOF
  chmod +x "$1/.git/hooks/pre-push"
}
printf 'syg_role_dir = "%s"\nsyg_private_terms_file = "%s"\nunknown_chain_probe_key = 1\n' \
  "$TMP/leaked-roles" "$TMP/terms" >"$CFG/seyag/config.toml"
fresh public
rec_hook "$R" "$TMP/marker-pub" "$TMP/stdin-pub"
before=$(git -C "$R.git" rev-parse main)
git -C "$R" commit -q --allow-empty -m clean
after=$(git -C "$R" rev-parse main)
env -u SYG_CONFIG -u SYG_ROLE_DIR -u SYG_PRIVATE_TERMS_FILE XDG_CONFIG_HOME="$CFG" \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && grep -qF "unknown key 'unknown_chain_probe_key'" "$TMP/out" \
  && [ "$(cat "$TMP/marker-pub")" = "UNSET|UNSET" ] \
  && [ "$(cat "$TMP/stdin-pub")" = "refs/heads/main $after refs/heads/main $before" ] \
  && ok "config: a public repo's chained pre-push sees no loader-exported env, gets the ref-update line" \
  || bad "config chain public: $(cat "$TMP/out") marker $(cat "$TMP/marker-pub" 2>/dev/null) stdin $(cat "$TMP/stdin-pub" 2>/dev/null)"
fresh private
rec_hook "$R" "$TMP/marker-priv" "$TMP/stdin-priv"
before_priv=$(git -C "$R.git" rev-parse main)
git -C "$R" commit -q --allow-empty -m clean
after_priv=$(git -C "$R" rev-parse main)
env -u SYG_CONFIG -u SYG_ROLE_DIR -u SYG_PRIVATE_TERMS_FILE XDG_CONFIG_HOME="$CFG" \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ! grep -qF "unknown_chain_probe_key" "$TMP/out" \
  && [ "$(cat "$TMP/marker-priv")" = "UNSET|UNSET" ] \
  && [ "$(cat "$TMP/stdin-priv")" = "refs/heads/main $after_priv refs/heads/main $before_priv" ] \
  && ok "config: a private repo's chained pre-push sees no loader-exported env, gets the ref-update line" \
  || bad "config chain private: $(cat "$TMP/out") marker $(cat "$TMP/marker-priv" 2>/dev/null) stdin $(cat "$TMP/stdin-priv" 2>/dev/null)"

# 8: a configured terms path that is not readable warns and falls back to the
# global seyag.privateTermsFile: a stale config.toml entry must not silently
# disarm the check the install recorded. The refusal proves the fallback
# armed the scan; the warning names the stale path. Without the fallback the
# push would pass unscanned (rc=0); without the warning the refusal would
# come with no mention of the stale path.
fresh public
printf 'x\nsee zorbleflux\n' >"$R/doc" && git -C "$R" add doc && git -C "$R" commit -q -m ok
printf 'syg_private_terms_file = "%s"\n' "$TMP/no-such-terms" >"$CFG/seyag/config.toml"
cp "$TMP/ghook" "$TMP/gfallback"
printf '[seyag]\n\tprivateTermsFile = %s\n' "$TMP/terms" >>"$TMP/gfallback"
env -u SYG_CONFIG -u SYG_PRIVATE_TERMS_FILE XDG_CONFIG_HOME="$CFG" \
  GIT_CONFIG_GLOBAL="$TMP/gfallback" git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked" "$TMP/out" && grep -qF "private term" "$TMP/out" \
  && grep -qF "is not readable" "$TMP/out" && grep -qF "$TMP/no-such-terms" "$TMP/out" \
  && ok "config: a stale configured terms path warns and falls back to the global value" \
  || bad "config stale path: rc=$rc $(cat "$TMP/out")"

# 9: a linked-worktree push is granted project scope: the worktree's own
# seyag.toml sets the time box, so an over-tightened ownership check that
# refused worktrees would drop to the default 5 s box and let this push pass.
fresh public
printf 'x\nsee zorbleflux\n' >"$R/doc" && git -C "$R" add doc && git -C "$R" commit -q -m ok
git -C "$R" worktree add -q "$TMP/wt9" -b wt9
printf 'x\n%sb\n' "$(printf 'a%.0s' {1..40})" >"$TMP/wt9/doc"
git -C "$TMP/wt9" add doc && git -C "$TMP/wt9" commit -q -m ok
mkdir -p "$TMP/wt9/.claude" && printf 'syg_private_terms_match_seconds = 1\n' >"$TMP/wt9/.claude/seyag.toml"
env -u SYG_CONFIG -u SYG_PRIVATE_TERMS_MATCH_SECONDS SYG_PRIVATE_TERMS_FILE="$TMP/redos" \
  XDG_CONFIG_HOME="$CFGE" timeout 60 git -C "$TMP/wt9" push -q origin wt9 >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && grep -qF "matching the terms took over 1 s" "$TMP/out" \
  && ok "config: a linked-worktree push is granted project scope (time box from the worktree)" \
  || bad "config worktree scope: rc=$rc $(cat "$TMP/out")"

# --- backlog-lint pre-push enforcement (public or private, SYG_PRE_PUSH_BACKLOG_LINT) ---
init_backlog() { # init_backlog <repo>
  mkdir -p "$1/backlog/tasks"
  printf 'project_name: probe\ndefault_status: To Do\n' >"$1/backlog/config.yml"
}
write_task() { # write_task <repo> <filename> <id> <status> [priority]
  local repo=$1 fname=$2 id=$3 status=$4 prio=${5:-}
  mkdir -p "$repo/backlog/tasks"
  {
    printf '%s\n' '---' "id: $id" "title: Probe task $id" "status: $status"
    [ -n "$prio" ] && printf 'priority: %s\n' "$prio"
    printf '%s\n\nBody.\n' '---'
  } >"$repo/backlog/tasks/$fname"
}

# B1: duplicate task IDs in a pushed backlog/tasks/ tree on a PRIVATE repo ->
# refused at push naming both duplicate files; passes without the hook.
fresh private
init_backlog "$R"
write_task "$R" "task-1 - First.md" "TASK-1" "To Do" "medium"
write_task "$R" "task-1 - Second.md" "TASK-1" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "add duplicate tasks"
git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked: backlog-lint" "$TMP/out" \
  && grep -qF "task-1 - First.md" "$TMP/out" && grep -qF "task-1 - Second.md" "$TMP/out" \
  && grep -qF "SYG_PRE_PUSH_BACKLOG_LINT=0" "$TMP/out" \
  && ok "backlog-lint: duplicate task IDs on a private repo are refused naming both files" \
  || bad "backlog-lint dup private: rc=$rc $(cat "$TMP/out")"
GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "backlog-lint control: the same duplicate-ID push passes without the hook" \
  || bad "backlog-lint dup base: $(cat "$TMP/out")"

# B2: missing priority on a To Do task in a pushed backlog/tasks/ tree ->
# refused at push with the backlog-lint finding.
fresh private
init_backlog "$R"
write_task "$R" "task-2 - Missing Priority.md" "TASK-2" "To Do"
git -C "$R" add backlog && git -C "$R" commit -q -m "add unprioritized task"
git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked: backlog-lint" "$TMP/out" \
  && grep -qF "task-2 - Missing Priority.md" "$TMP/out" && grep -qF "has no priority" "$TMP/out" \
  && ok "backlog-lint: missing priority on a To Do task is refused at push" \
  || bad "backlog-lint missing priority: rc=$rc $(cat "$TMP/out")"

# B3: clean backlog/** push on a private repo passes and chains to the repo's
# own pre-push with exact stdin bytes and zero leaked config env.
CFG_B3="$TMP/cfg-b3"; mkdir -p "$CFG_B3/seyag"
printf 'syg_role_dir = "%s"\nsyg_private_terms_file = "%s"\nunknown_chain_probe_key = 1\n' \
  "$TMP/leaked-roles" "$TMP/terms" >"$CFG_B3/seyag/config.toml"
fresh private
rec_hook "$R" "$TMP/marker-b3" "$TMP/stdin-b3"
init_backlog "$R"
write_task "$R" "task-3 - Clean.md" "TASK-3" "To Do" "medium"
before_b3=$(git -C "$R.git" rev-parse main)
git -C "$R" add backlog && git -C "$R" commit -q -m "add clean task"
after_b3=$(git -C "$R" rev-parse main)
env -u SYG_CONFIG -u SYG_ROLE_DIR -u SYG_PRIVATE_TERMS_FILE XDG_CONFIG_HOME="$CFG_B3" \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && grep -qF "unknown_chain_probe_key" "$TMP/out" \
  && [ "$(cat "$TMP/marker-b3")" = "UNSET|UNSET" ] \
  && [ "$(cat "$TMP/stdin-b3")" = "refs/heads/main $after_b3 refs/heads/main $before_b3" ] \
  && ok "backlog-lint: clean backlog push on a private repo passes and chains with exact stdin and zero leaked env" \
  || bad "backlog-lint clean chain: $(cat "$TMP/out") marker $(cat "$TMP/marker-b3" 2>/dev/null) stdin $(cat "$TMP/stdin-b3" 2>/dev/null)"

# B4: non-backlog push on a repo whose backlog/tasks/ ALREADY has a duplicate ID
# passes unaffected (commits not touching backlog/** do not trigger backlog-lint).
fresh private
init_backlog "$R"
write_task "$R" "task-4 - Dup A.md" "TASK-4" "To Do" "medium"
write_task "$R" "task-4 - Dup B.md" "TASK-4" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "seed broken store"
GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$R" push -q origin main 2>/dev/null
printf 'unrelated change\n' >"$R/README.md"
git -C "$R" add README.md && git -C "$R" commit -q -m "non-backlog edit"
git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "backlog-lint: non-backlog push on a repo with an already-broken store passes unaffected" \
  || bad "backlog-lint non-backlog: $(cat "$TMP/out")"
git -C "$R" checkout -q -b feat-nonbacklog
printf 'branch edit\n' >"$R/README.md"
git -C "$R" add README.md && git -C "$R" commit -q -m "branch non-backlog edit"
git -C "$R" push -q origin feat-nonbacklog >"$TMP/out" 2>&1 \
  && ok "backlog-lint: new-branch non-backlog push on a repo with an already-broken store passes unaffected" \
  || bad "backlog-lint new-branch non-backlog: $(cat "$TMP/out")"

# B5: toggle SYG_PRE_PUSH_BACKLOG_LINT=0 disables the check both via env AND
# via .claude/seyag.toml (syg_pre_push_backlog_lint = 0).
fresh private
init_backlog "$R"
write_task "$R" "task-5 - Dup A.md" "TASK-5" "To Do" "medium"
write_task "$R" "task-5 - Dup B.md" "TASK-5" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "dup for env toggle"
SYG_PRE_PUSH_BACKLOG_LINT=0 git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && [ "$(git -C "$R" rev-parse main)" = "$(git -C "$R.git" rev-parse main)" ] \
  && ok "backlog-lint: SYG_PRE_PUSH_BACKLOG_LINT=0 in env disables the block" \
  || bad "backlog-lint env toggle: $(cat "$TMP/out")"

fresh private
init_backlog "$R"
write_task "$R" "task-5b - Dup A.md" "TASK-5" "To Do" "medium"
write_task "$R" "task-5b - Dup B.md" "TASK-5" "To Do" "low"
mkdir -p "$R/.claude" && printf 'syg_pre_push_backlog_lint = 0\n' >"$R/.claude/seyag.toml"
git -C "$R" add backlog && git -C "$R" commit -q -m "dup for config toggle"
env -u SYG_CONFIG -u SYG_PRE_PUSH_BACKLOG_LINT XDG_CONFIG_HOME="$CFGE" \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && [ "$(git -C "$R" rev-parse main)" = "$(git -C "$R.git" rev-parse main)" ] \
  && ok "backlog-lint: syg_pre_push_backlog_lint = 0 in .claude/seyag.toml disables the block" \
  || bad "backlog-lint config toggle: $(cat "$TMP/out")"

# B6: non-HEAD ref push (`git push origin side:main`) where HEAD is clean on
# main but `side` has duplicate IDs in backlog/ -> refused (lints pushed commit
# tree, not working tree).
fresh private
init_backlog "$R"
write_task "$R" "task-6 - Clean.md" "TASK-6" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "seed clean store"
git -C "$R" push -q origin main >"$TMP/out" 2>&1 || bad "backlog-lint B6 seed: $(cat "$TMP/out")"
git -C "$R" checkout -q -b side
write_task "$R" "task-6 - Dup.md" "TASK-6" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "add duplicate on side"
git -C "$R" checkout -q main
git -C "$R" push -q origin side:main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked: backlog-lint" "$TMP/out" \
  && grep -qF "task-6 - Dup.md" "$TMP/out" \
  && ok "backlog-lint: non-HEAD ref push (side:main) with duplicate IDs is refused even when HEAD is clean" \
  || bad "backlog-lint non-HEAD push: rc=$rc $(cat "$TMP/out")"

# B7: public repo touching backlog/** runs BOTH the public-repo term/link scan
# AND backlog-lint.
fresh public
init_backlog "$R"
write_task "$R" "task-7 - Term.md" "TASK-7" "To Do" "medium"
printf 'contains zorbleflux\n' >>"$R/backlog/tasks/task-7 - Term.md"
git -C "$R" add backlog && git -C "$R" commit -q -m "task with private term"
git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked" "$TMP/out" && grep -qF "private term" "$TMP/out" \
  && ! grep -qF zorbleflux "$TMP/out" \
  && ok "backlog-lint public: private term in backlog task is refused by the public-repo scan" \
  || bad "backlog-lint public term: rc=$rc $(cat "$TMP/out")"

fresh public
init_backlog "$R"
write_task "$R" "task-7b - Dup A.md" "TASK-7" "To Do" "medium"
write_task "$R" "task-7b - Dup B.md" "TASK-7" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "clean text with duplicate ids"
git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked: backlog-lint" "$TMP/out" \
  && grep -qF "task-7b - Dup A.md" "$TMP/out" && grep -qF "task-7b - Dup B.md" "$TMP/out" \
  && ok "backlog-lint public: duplicate IDs with clean text pass public scan and are refused by backlog-lint" \
  || bad "backlog-lint public dup: rc=$rc $(cat "$TMP/out")"

fresh public
init_backlog "$R"
write_task "$R" "task-7c - Clean.md" "TASK-7" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "clean public backlog push"
git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "backlog-lint public: clean backlog push passes both public scan and backlog-lint" \
  || bad "backlog-lint public clean: $(cat "$TMP/out")"

# --- reused task IDs (TASK-570: the pre-push id check, SYG_PRE_PUSH_TASK_ID_CHECK) ---
# The check reads the pushed commit's task files against the integration tip
# (refs/remotes/<remote>/HEAD, else main, else master, refreshed by a fetch when
# the branch adds an id). Fixtures: a seeded base holds backlog/config.yml; the
# branch and main diverge from it.
seed_store() { # seed_store <repo>: one pushed base commit holding backlog/config.yml
  init_backlog "$1"
  git -C "$1" add backlog && git -C "$1" commit -q -m "seed store" && git -C "$1" push -q origin main
}
write_dated() { # write_dated <repo> <filename> <id> <created_date>: a task with a created_date
  local repo=$1 fname=$2 id=$3 created=$4
  mkdir -p "$repo/backlog/tasks"
  {
    printf '%s\n' '---' "id: $id" "title: Probe task $id" "status: To Do" "priority: medium" "created_date: '$created'"
    printf '%s\n\nBody.\n' '---'
  } >"$repo/backlog/tasks/$fname"
}
stale_clash() { # stale_clash <repo> <clone>: branch mine (from the seed) adds task-2 - Mine.md;
  # main gains task-2 - Theirs.md from <clone>; <repo> has not fetched since the seed.
  seed_store "$1"
  git -C "$1" checkout -q -b mine
  write_task "$1" "task-2 - Mine.md" "TASK-2" "To Do" "medium"
  git -C "$1" add backlog && git -C "$1" commit -q -m "stale branch adds task 2"
  git -C "$1" checkout -q main
  git clone -q -b main "$1.git" "$2" && mkdir -p "$2/backlog/tasks" \
    && write_task "$2" "task-2 - Theirs.md" "TASK-2" "To Do" "low"
  git -C "$2" add backlog && git -C "$2" commit -q -m "second clone adds task 2"
  GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$2" push -q origin main \
    || bad "reused id fixture: the second clone's push to main failed"
}

# R1: a stale branch adds task-2 - Mine.md, main has gained task-2 - Theirs.md
# from a second clone, and the pushing clone has not fetched: refused, both
# names in the output. Control: the same push without the hook passes.
fresh private
stale_clash "$R" "$TMP/second-r1"
git -C "$R" push -q origin mine >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "task-2 - Mine.md" "$TMP/out" && grep -qF "task-2 - Theirs.md" "$TMP/out" \
  && grep -qF "adds a task id that origin/main already uses" "$TMP/out" \
  && ok "reused id: a stale branch adding a task id main gained since its base is refused, both names named" \
  || bad "reused id R1: rc=$rc $(cat "$TMP/out")"
GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$R" push -q origin mine >"$TMP/out" 2>&1 \
  && ok "reused id R1 control: the same stale push without the hook passes" \
  || bad "reused id R1 control: $(cat "$TMP/out")"

# R2: a retitle of a task the base already had passes (the id is not new).
fresh private
seed_store "$R"
write_task "$R" "task-2 - Old.md" "TASK-2" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 2" && git -C "$R" push -q origin main
git -C "$R" mv "backlog/tasks/task-2 - Old.md" "backlog/tasks/task-2 - New.md"
git -C "$R" commit -q -m "retitle task 2" && git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "reused id R2: a retitle of a task the base already had passes" \
  || bad "reused id R2 retitle: $(cat "$TMP/out")"

# R3: a move from tasks/ to completed/ of a task the base already had passes.
fresh private
seed_store "$R"
write_task "$R" "task-3 - Moved.md" "TASK-3" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 3" && git -C "$R" push -q origin main
mkdir -p "$R/backlog/completed" && git -C "$R" mv "backlog/tasks/task-3 - Moved.md" "backlog/completed/task-3 - Moved.md"
git -C "$R" commit -q -m "move task 3 to completed" && git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "reused id R3: a move from tasks/ to completed/ passes" \
  || bad "reused id R3 move: $(cat "$TMP/out")"

# R4: the same id and file name on main (already merged) passes.
fresh private
seed_store "$R"
git -C "$R" checkout -q -b same
write_task "$R" "task-4 - Same.md" "TASK-4" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "same task on branch"
git -C "$R" checkout -q main
write_task "$R" "task-4 - Same.md" "TASK-4" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "same task on main" && git -C "$R" push -q origin main
git -C "$R" push -q origin same >"$TMP/out" 2>&1 \
  && ok "reused id R4: the same id and file name already on main passes" \
  || bad "reused id R4 same name: $(cat "$TMP/out")"

# R5: main commits task-5 - Mine.md, then a second commit renames it to
# task-5 - Theirs.md; the branch adds task-5 - Mine.md: passes (main held this file name).
fresh private
seed_store "$R"
git -C "$R" checkout -q -b retitle
write_task "$R" "task-5 - Mine.md" "TASK-5" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 5 on branch"
git -C "$R" checkout -q main
write_task "$R" "task-5 - Mine.md" "TASK-5" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 5 added on main" \
  && git -C "$R" mv "backlog/tasks/task-5 - Mine.md" "backlog/tasks/task-5 - Theirs.md" \
  && git -C "$R" commit -q -m "task 5 renamed on main" && git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  || bad "reused id R5 fixture: the main push failed: $(cat "$TMP/out")"
git -C "$R" push -q origin retitle >"$TMP/out" 2>&1 \
  && ok "reused id R5: a task merged and renamed on main, whose file name the branch re-adds, passes" \
  || bad "reused id R5 renamed on main: $(cat "$TMP/out")"

# R5b: two different tasks with one id and the SAME created_date with a time: refused,
# both names named (equal dates do not prove one task).
fresh private
seed_store "$R"
git -C "$R" checkout -q -b retitle
write_dated "$R" "task-5 - Mine.md" "TASK-5" "2026-12-20 10:00"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 5 on branch"
git -C "$R" checkout -q main
write_dated "$R" "task-5 - Theirs.md" "TASK-5" "2026-12-20 10:00"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 5 on main with the same date" && git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  || bad "reused id R5b fixture: the main push failed: $(cat "$TMP/out")"
git -C "$R" push -q origin retitle >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "task-5 - Mine.md" "$TMP/out" && grep -qF "task-5 - Theirs.md" "$TMP/out" \
  && ok "reused id R5b: two different tasks with an equal created_date (with a time) are refused" \
  || bad "reused id R5b equal dates: rc=$rc $(cat "$TMP/out")"

# R5c: as R5, but main gets the add and the rename on a side branch merged with --no-ff:
# passes. Canary: it must fail when `--full-history` is dropped from _was_on_branch.
fresh private
seed_store "$R"
git -C "$R" checkout -q -b retitle
write_task "$R" "task-5 - Mine.md" "TASK-5" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 5 on branch"
git -C "$R" checkout -q main && git -C "$R" checkout -q -b side5
write_task "$R" "task-5 - Mine.md" "TASK-5" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 5 added on side" \
  && git -C "$R" mv "backlog/tasks/task-5 - Mine.md" "backlog/tasks/task-5 - Theirs.md" \
  && git -C "$R" commit -q -m "task 5 renamed on side" \
  && git -C "$R" checkout -q main && git -C "$R" merge -q --no-ff -m "merge task 5 side" side5 \
  && git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  || bad "reused id R5c fixture: the merge or main push failed: $(cat "$TMP/out")"
git -C "$R" push -q origin retitle >"$TMP/out" 2>&1 \
  && ok "reused id R5c: a task added and renamed on a merged side branch passes" \
  || bad "reused id R5c no-ff merge: $(cat "$TMP/out")"

# R6: a new id that main holds only under completed/ is refused.
fresh private
seed_store "$R"
git -C "$R" checkout -q -b cmp
write_task "$R" "task-6 - Mine.md" "TASK-6" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 6 on branch"
git -C "$R" checkout -q main
write_task "$R" "task-6 - Done.md" "TASK-6" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 6 on main" \
  && mkdir -p "$R/backlog/completed" && git -C "$R" mv "backlog/tasks/task-6 - Done.md" "backlog/completed/task-6 - Done.md" \
  && git -C "$R" commit -q -m "task 6 completed on main" && git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  || bad "reused id R6 fixture: the main push failed: $(cat "$TMP/out")"
git -C "$R" push -q origin cmp >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "task-6 - Mine.md" "$TMP/out" && grep -qF "backlog/completed/task-6 - Done.md" "$TMP/out" \
  && ok "reused id R6: a new id main holds only under completed/ is refused" \
  || bad "reused id R6 completed: rc=$rc $(cat "$TMP/out")"

# R6b: as R6, with main holding the id under backlog/archive/tasks/: refused.
fresh private
seed_store "$R"
git -C "$R" checkout -q -b cmp6b
write_task "$R" "task-6 - Mine.md" "TASK-6" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 6 on branch"
git -C "$R" checkout -q main
write_task "$R" "task-6 - Old.md" "TASK-6" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 6 on main" \
  && mkdir -p "$R/backlog/archive/tasks" && git -C "$R" mv "backlog/tasks/task-6 - Old.md" "backlog/archive/tasks/task-6 - Old.md" \
  && git -C "$R" commit -q -m "task 6 archived on main" && git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  || bad "reused id R6b fixture: the main push failed: $(cat "$TMP/out")"
git -C "$R" push -q origin cmp6b >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "task-6 - Mine.md" "$TMP/out" && grep -qF "backlog/archive/tasks/task-6 - Old.md" "$TMP/out" \
  && ok "reused id R6b: a new id main holds only under archive/tasks/ is refused" \
  || bad "reused id R6b archive: rc=$rc $(cat "$TMP/out")"

# R7: the id compares without case: TASK-7 - x.md against main's task-7 - Theirs.md is refused.
fresh private
seed_store "$R"
git -C "$R" checkout -q -b upper
write_task "$R" "TASK-7 - x.md" "TASK-7" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "upper-case id on branch"
git -C "$R" checkout -q main
write_task "$R" "task-7 - Theirs.md" "TASK-7" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 7 on main" && git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  || bad "reused id R7 fixture: the main push failed: $(cat "$TMP/out")"
git -C "$R" push -q origin upper >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "TASK-7 - x.md" "$TMP/out" && grep -qF "task-7 - Theirs.md" "$TMP/out" \
  && ok "reused id R7: an id differing only in case is refused" \
  || bad "reused id R7 case: rc=$rc $(cat "$TMP/out")"

# R12: origin/HEAD names trunk, trunk holds the clash, main does not: refused, and the
# message names origin/trunk.
fresh private
seed_store "$R"
git -C "$R" checkout -q -b trunk
write_task "$R" "task-12 - Theirs.md" "TASK-12" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 12 on trunk" && git -C "$R" push -q origin trunk >"$TMP/out" 2>&1 \
  || bad "reused id R12 fixture: the trunk push failed: $(cat "$TMP/out")"
git -C "$R" remote set-head origin trunk
git -C "$R" checkout -q main && git -C "$R" checkout -q -b mine12
write_task "$R" "task-12 - Mine.md" "TASK-12" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 12 on branch"
git -C "$R" push -q origin mine12 >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "adds a task id that origin/trunk already uses" "$TMP/out" \
  && grep -qF "task-12 - Mine.md" "$TMP/out" && grep -qF "task-12 - Theirs.md" "$TMP/out" \
  && ok "reused id R12: origin/HEAD names trunk, which holds the clash: refused, origin/trunk named" \
  || bad "reused id R12 origin/HEAD: rc=$rc $(cat "$TMP/out")"

# R12b: only master exists on the remote and holds the clash: refused, origin/master named.
n=$((n + 1)); R="$TMP/r$n"
git init -q -b master "$R" && git init -q --bare "$R.git" && git -C "$R" remote add origin "$R.git" \
  && git -C "$R" config seyag.publicRepo false
init_backlog "$R"
git -C "$R" add backlog && git -C "$R" commit -q -m "seed master" && git -C "$R" push -q origin master
git -C "$R" checkout -q -b mine12b
write_task "$R" "task-12 - Mine.md" "TASK-12" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 12 on branch"
git -C "$R" checkout -q master
write_task "$R" "task-12 - Theirs.md" "TASK-12" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 12 on master" && git -C "$R" push -q origin master >"$TMP/out" 2>&1 \
  || bad "reused id R12b fixture: the master push failed: $(cat "$TMP/out")"
git -C "$R" push -q origin mine12b >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "adds a task id that origin/master already uses" "$TMP/out" \
  && ok "reused id R12b: with only master on the remote, a clash on master is refused, origin/master named" \
  || bad "reused id R12b master only: rc=$rc $(cat "$TMP/out")"

# R13: one push that fails both checks (a task without a priority, which the lint
# refuses, under a reused id): both messages appear.
fresh private
seed_store "$R"
git -C "$R" checkout -q -b bad13
write_task "$R" "task-13 - Mine.md" "TASK-13" "To Do"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 13 without priority on branch"
git -C "$R" checkout -q main
write_task "$R" "task-13 - Theirs.md" "TASK-13" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 13 on main" && git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  || bad "reused id R13 fixture: the main push failed: $(cat "$TMP/out")"
git -C "$R" push -q origin bad13 >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked: backlog-lint" "$TMP/out" \
  && grep -qF "adds a task id that origin/main already uses" "$TMP/out" \
  && ok "reused id R13: a push failing the lint and the id check shows both messages" \
  || bad "reused id R13 both checks: rc=$rc $(cat "$TMP/out")"

# R14: an error inside the id check refuses the push and names SYG_PRE_PUSH_TASK_ID_CHECK=0.
# Reached by calling the helper directly with a commit that does not exist: the merge base
# lookup fails inside check_reused_ids.
fresh private
seed_store "$R"
printf 'refs/heads/probe 0123456789012345678901234567890123456789\n' \
  | (cd "$R" && python3 -I -B "$REPO/plugins/seyag/hooks/lib/prepush_backlog.py" --reused-ids origin) >"$TMP/out" 2>&1; rc=$?
[ "$rc" -eq 1 ] && grep -qF "internal error" "$TMP/out" && grep -qF "SYG_PRE_PUSH_TASK_ID_CHECK=0" "$TMP/out" \
  && ok "reused id R14: an error inside the id check refuses the push and names SYG_PRE_PUSH_TASK_ID_CHECK=0" \
  || bad "reused id R14 internal error: rc=$rc $(cat "$TMP/out")"

# R8: SYG_PRE_PUSH_TASK_ID_CHECK=0 in the environment, and in .claude/seyag.toml,
# passes R1's push; with SYG_PRE_PUSH_BACKLOG_LINT=0 alone R1 is still refused.
fresh private
stale_clash "$R" "$TMP/second-r8"
SYG_PRE_PUSH_TASK_ID_CHECK=0 git -C "$R" push -q origin mine >"$TMP/out" 2>&1 \
  && ok "reused id R8: SYG_PRE_PUSH_TASK_ID_CHECK=0 in the environment lets the stale push through" \
  || bad "reused id R8 env off: $(cat "$TMP/out")"
fresh private
stale_clash "$R" "$TMP/second-r8b"
mkdir -p "$R/.claude" && printf 'syg_pre_push_task_id_check = 0\n' >"$R/.claude/seyag.toml"
env -u SYG_CONFIG -u SYG_PRE_PUSH_TASK_ID_CHECK XDG_CONFIG_HOME="$CFGE" \
  git -C "$R" push -q origin mine >"$TMP/out" 2>&1 \
  && ok "reused id R8: syg_pre_push_task_id_check = 0 in .claude/seyag.toml lets the stale push through" \
  || bad "reused id R8 toml off: $(cat "$TMP/out")"
fresh private
stale_clash "$R" "$TMP/second-r8c"
SYG_PRE_PUSH_BACKLOG_LINT=0 git -C "$R" push -q origin mine >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "task-2 - Mine.md" "$TMP/out" \
  && ok "reused id R8: SYG_PRE_PUSH_BACKLOG_LINT=0 alone leaves the id check on" \
  || bad "reused id R8 lint off alone: rc=$rc $(cat "$TMP/out")"

# R9: the remote cannot be fetched: the check judges from the last fetch and
# says so. The pushing clone fetched after the second clone's push (so the
# tracking ref holds task-9 - Theirs.md), then its fetch URL is broken.
fresh private
seed_store "$R"
git -C "$R" checkout -q -b mine
write_task "$R" "task-9 - Mine.md" "TASK-9" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "stale branch adds task 9"
git -C "$R" checkout -q main
git clone -q -b main "$R.git" "$TMP/second-r9" && mkdir -p "$TMP/second-r9/backlog/tasks" \
  && write_task "$TMP/second-r9" "task-9 - Theirs.md" "TASK-9" "To Do" "low"
git -C "$TMP/second-r9" add backlog && git -C "$TMP/second-r9" commit -q -m "second clone adds task 9"
GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$TMP/second-r9" push -q origin main \
  || bad "reused id R9 fixture: the second clone's push to main failed"
git -C "$R" fetch -q origin
git -C "$R" config remote.origin.pushurl "$R.git"
git -C "$R" remote set-url origin "$TMP/gone-r9.git"
git -C "$R" push -q origin mine >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "task-9 - Mine.md" "$TMP/out" && grep -qF "task-9 - Theirs.md" "$TMP/out" \
  && grep -qF "checked against the last fetch" "$TMP/out" \
  && ok "reused id R9: an unfetchable remote is judged from the last fetch, with the note" \
  || bad "reused id R9 unfetchable: rc=$rc $(cat "$TMP/out")"

# R10: the first push to an empty remote passes (no integration tip yet).
n=$((n + 1)); R="$TMP/r$n"
git init -q -b main "$R" && git init -q --bare "$R.git" && git -C "$R" remote add origin "$R.git" \
  && git -C "$R" config seyag.publicRepo false
init_backlog "$R"
write_task "$R" "task-10 - First.md" "TASK-10" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "first push" \
  && git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "reused id R10: the first push to an empty remote passes" \
  || bad "reused id R10 empty remote: $(cat "$TMP/out")"

# R11: a push that adds no task id makes no fetch. Positive control: an id-adding
# push through the same trace does fetch.
fresh private
seed_store "$R"
printf 'project_name: probe\ndefault_status: To Do\n# no id here\n' >"$R/backlog/config.yml"
git -C "$R" add backlog && git -C "$R" commit -q -m "config note only"
GIT_TRACE="$TMP/trace-r11a" git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ! grep -q 'git fetch' "$TMP/trace-r11a" \
  && ok "reused id R11: a push that adds no task id makes no fetch" \
  || bad "reused id R11 no-id fetch: $(cat "$TMP/out") trace $(grep -c 'git fetch' "$TMP/trace-r11a" 2>/dev/null)"
write_task "$R" "task-11 - Adds.md" "TASK-11" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "task 11"
GIT_TRACE="$TMP/trace-r11b" git -C "$R" push -q origin main >"$TMP/out" 2>&1
grep -q 'git fetch' "$TMP/trace-r11b" \
  && ok "reused id R11 control: an id-adding push does fetch (the trace is not blind)" \
  || bad "reused id R11 control: no fetch in trace $(cat "$TMP/out")"

# B8: delete push on a repo with a broken backlog/tasks/ store passes;
# annotated tag push pointing at a commit with duplicate IDs is refused.
fresh private
init_backlog "$R"
write_task "$R" "task-8 - Dup A.md" "TASK-8" "To Do" "medium"
write_task "$R" "task-8 - Dup B.md" "TASK-8" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "broken store for delete"
GIT_CONFIG_GLOBAL="$TMP/gbase" git -C "$R" push -q origin main:refs/heads/broken-del 2>/dev/null
git -C "$R" push -q origin :broken-del >"$TMP/out" 2>&1 \
  && ok "backlog-lint: deleting a branch on a repo with a broken store passes unaffected" \
  || bad "backlog-lint delete push: $(cat "$TMP/out")"

fresh private
init_backlog "$R"
write_task "$R" "task-8t - Dup A.md" "TASK-8" "To Do" "medium"
write_task "$R" "task-8t - Dup B.md" "TASK-8" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "broken store for tag"
git -C "$R" tag -a v-dup -m "tag pointing at broken store"
git -C "$R" push -q origin refs/tags/v-dup >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked: backlog-lint" "$TMP/out" \
  && grep -qF "task-8t - Dup A.md" "$TMP/out" && grep -qF "task-8t - Dup B.md" "$TMP/out" \
  && ok "backlog-lint: annotated tag pointing at duplicate IDs is refused" \
  || bad "backlog-lint annotated tag: rc=$rc $(cat "$TMP/out")"

# A graft that makes the commit with the backlog change look like a copy of its
# parent: the store lint must read the real tree, so it refuses the push anyway.
fresh private
init_backlog "$R"
write_task "$R" "task-8g - Clean.md" "TASK-8G" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "clean store"
git -C "$R" push -q origin main || bad "backlog-lint graft fixture: push of the clean store"
BASE=$(git -C "$R" rev-parse HEAD)
write_task "$R" "task-8h - No Priority.md" "TASK-8H" "To Do"
git -C "$R" add backlog && git -C "$R" commit -q -m "task with no priority"
TIP=$(git -C "$R" rev-parse HEAD)
SAME=$(git -C "$R" commit-tree -m same "$TIP^{tree}")
mkdir -p "$R/.git/info" && printf '%s %s\n%s %s\n' "$TIP" "$SAME" "$BASE" "$SAME" >"$R/.git/info/grafts"
# A new branch, not main: git's own fast-forward check rejects a grafted main before
# the hook runs ("non-fast-forward"), so only a ref with no old tip reaches the hook.
git -C "$R" push -q origin "$TIP:refs/heads/graft-probe" >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked: backlog-lint" "$TMP/out" \
  && ok "backlog-lint: a graft that hides the backlog change does not excuse it" \
  || bad "backlog-lint graft: rc=$rc $(cat "$TMP/out")"

# B9: symlink inside backlog/tasks/ alongside a valid regular task file is
# skipped safely; adding a real duplicate regular file still refuses the push.
fresh private
init_backlog "$R"
write_task "$R" "task-9 - Valid.md" "TASK-9" "To Do" "medium"
ln -s "task-9 - Valid.md" "$R/backlog/tasks/task-9 - Link.md"
git -C "$R" add backlog && git -C "$R" commit -q -m "valid task plus symlink"
git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "backlog-lint: symlink in backlog/tasks/ is skipped safely" \
  || bad "backlog-lint symlink: $(cat "$TMP/out")"
write_task "$R" "task-9 - Dup.md" "TASK-9" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "add real duplicate alongside symlink"
git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked: backlog-lint" "$TMP/out" \
  && grep -qF "task-9 - Valid.md" "$TMP/out" && grep -qF "task-9 - Dup.md" "$TMP/out" \
  && ok "backlog-lint: real duplicate alongside symlink is still refused" \
  || bad "backlog-lint symlink dup: rc=$rc $(cat "$TMP/out")"
# B9b: symlinked backlog/config.yml is skipped with a diagnostic note on stderr.
fresh private
mkdir -p "$R/backlog/tasks"
printf 'project_name: probe\ndefault_status: To Do\n' >"$R/other.yml"
ln -s "../other.yml" "$R/backlog/config.yml"
write_task "$R" "task-9b - Dup A.md" "TASK-9" "To Do" "medium"
write_task "$R" "task-9b - Dup B.md" "TASK-9" "To Do" "low"
git -C "$R" add other.yml backlog && git -C "$R" commit -q -m "symlinked backlog config"
git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && grep -qF "skipping backlog-lint" "$TMP/out" \
  && grep -qF "backlog/config.yml is not a regular file" "$TMP/out" \
  && ok "backlog-lint: symlinked backlog/config.yml is skipped with a stderr note" \
  || bad "backlog-lint symlink config: $(cat "$TMP/out")"

# B10: SYG_BACKLOG_PRIORITY_STATUSES from .claude/seyag.toml propagates into
# backlog-lint during pre-push, causing a Review task with no priority to block.
fresh private
init_backlog "$R"
write_task "$R" "task-10 - Review.md" "TASK-10" "Review"
mkdir -p "$R/.claude" && printf 'syg_backlog_priority_statuses = "Review"\n' >"$R/.claude/seyag.toml"
git -C "$R" add backlog && git -C "$R" commit -q -m "add unprioritized Review task"
env -u SYG_CONFIG -u SYG_BACKLOG_PRIORITY_STATUSES XDG_CONFIG_HOME="$CFGE" \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked: backlog-lint" "$TMP/out" \
  && grep -qF "task-10 - Review.md" "$TMP/out" && grep -qF "has no priority" "$TMP/out" \
  && ok "backlog-lint: syg_backlog_priority_statuses from .claude/seyag.toml propagates into pre-push" \
  || bad "backlog-lint config priority statuses: rc=$rc $(cat "$TMP/out")"
SYG_CONFIG=0 env -u SYG_BACKLOG_PRIORITY_STATUSES \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "backlog-lint B10 control: without config loading, Review task with no priority passes" \
  || bad "backlog-lint B10 control: $(cat "$TMP/out")"

# B11: private repo without python3 on PATH skips backlog-lint (even with
# duplicate tasks) and chains to the repo's own pre-push cleanly.
NOPY_B11="$TMP/nopy-b11"; mkdir -p "$NOPY_B11"
for t in git dirname readlink cat rm mktemp printf env sh bash; do
  p=$(type -P "$t") && ln -s "$p" "$NOPY_B11/$t"
done
fresh private
rec_hook "$R" "$TMP/marker-b11" "$TMP/stdin-b11"
init_backlog "$R"
write_task "$R" "task-11 - Dup A.md" "TASK-11" "To Do" "medium"
write_task "$R" "task-11 - Dup B.md" "TASK-11" "To Do" "low"
git -C "$R" add backlog && git -C "$R" commit -q -m "dup tasks for no-python3 private push"
PATH="$NOPY_B11" "$GIT_BIN" -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && [ -s "$TMP/marker-b11" ] && [ -s "$TMP/stdin-b11" ] \
  && ok "backlog-lint: private repo without python3 on PATH skips check and chains to repo pre-push" \
  || bad "backlog-lint no-python3 private: $(cat "$TMP/out") marker $(cat "$TMP/marker-b11" 2>/dev/null)"

# B12-B14: a store declaring Merged; the pushed tree's finished folders are linted too.
init_merged() { # init_merged <repo>: a store whose statuses list declares Merged
  init_backlog "$1"
  printf 'statuses:\n  - To Do\n  - Done\n  - Merged\n' >>"$1/backlog/config.yml"
}
write_merged() { # write_merged <repo> <parent-id>: TASK-2, folded into the parent
  printf -- '---\nid: TASK-2\ntitle: Folded\nstatus: Merged\nmerged_into: %s\n---\n\nBody.\n' "$2" \
    >"$1/backlog/tasks/task-2 - Folded.md"
}
fresh private
init_merged "$R"
write_task "$R" "task-1 - Parent.md" "TASK-1" "Done"
mkdir -p "$R/backlog/completed" && mv "$R/backlog/tasks/task-1 - Parent.md" "$R/backlog/completed/"
write_merged "$R" TASK-1
git -C "$R" add backlog && git -C "$R" commit -q -m "merged into a completed task"
git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "backlog-lint B12: a Merged card whose parent is in backlog/completed/ pushes clean" \
  || bad "backlog-lint B12 completed parent: $(cat "$TMP/out")"

fresh private
init_merged "$R"
write_merged "$R" TASK-99
git -C "$R" add backlog && git -C "$R" commit -q -m "merged into no task"
git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "seyag pre-push: blocked: backlog-lint" "$TMP/out" \
  && grep -qF "TASK-2 is merged into TASK-99, which is not in this backlog" "$TMP/out" \
  && ok "backlog-lint B13: a Merged card whose parent does not exist is refused" \
  || bad "backlog-lint B13 missing parent: rc=$rc $(cat "$TMP/out")"

fresh private
init_merged "$R"
write_task "$R" "task-1 - Parent.md" "TASK-1" "To Do" "medium"
write_merged "$R" TASK-1
printf 'not a directory\n' >"$R/backlog/completed"
mkdir -p "$R/backlog/archive" && printf 'not a directory\n' >"$R/backlog/archive/tasks"
git -C "$R" add backlog && git -C "$R" commit -q -m "finished folders committed as files"
git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "backlog-lint B14: backlog/completed committed as a plain file does not break a clean push" \
  || bad "backlog-lint B14 completed is a file: $(cat "$TMP/out")"

# B15-B16: finished folders are extracted only for a store that declares Merged, and a symlink under
# them is never extracted. Observed by importing _extract_backlog_tree on the pushed commit.
extract_b() { # extract_b <repo> <dest>: run the extraction of HEAD into dest; sets xrc
  rm -rf "$2"; mkdir -p "$2"
  (cd "$1" && python3 -I -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import prepush_backlog as p; p._extract_backlog_tree("HEAD", sys.argv[2])' \
    "$REPO/plugins/seyag/hooks/lib" "$2") >"$TMP/extract.out" 2>&1; xrc=$?
}
fresh private
init_backlog "$R"
write_task "$R" "task-1 - Parent.md" "TASK-1" "Done"
mkdir -p "$R/backlog/completed" && mv "$R/backlog/tasks/task-1 - Parent.md" "$R/backlog/completed/"
git -C "$R" add backlog && git -C "$R" commit -q -m "a finished card in a store without Merged"
git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
extract_b "$R" "$TMP/b15-dest"
if [ "$rc" = 0 ] && [ "$xrc" = 0 ] && [ ! -e "$TMP/b15-dest/backlog/completed" ]; then
  ok "backlog-lint B15: a store without Merged pushes clean and its finished folder is not extracted"
else
  bad "backlog-lint B15 finished folder extracted: rc=$rc xrc=$xrc $(cat "$TMP/out" "$TMP/extract.out") $(cd "$TMP/b15-dest" && find . | sort | tr '\n' ' ')"
fi

fresh private
init_merged "$R"
write_task "$R" "task-1 - Parent.md" "TASK-1" "To Do" "medium"
mkdir -p "$R/backlog/completed" && ln -s "../tasks/task-1 - Parent.md" "$R/backlog/completed/link.md"
git -C "$R" add backlog && git -C "$R" commit -q -m "a symlink under the finished folder"
git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
extract_b "$R" "$TMP/b16-dest"
if [ "$rc" = 0 ] && [ "$xrc" = 0 ] && [ ! -e "$TMP/b16-dest/backlog/completed/link.md" ] && [ ! -L "$TMP/b16-dest/backlog/completed/link.md" ]; then
  ok "backlog-lint B16: a symlink under backlog/completed/ pushes clean and is not extracted"
else
  bad "backlog-lint B16 symlink: rc=$rc xrc=$xrc $(cat "$TMP/out" "$TMP/extract.out")"
fi

# B17: linked-worktree push of a non-HEAD branch passes even when HEAD has more notes.
fresh private
init_backlog "$R"
cat >"$R/backlog/tasks/task-1 - notes.md" <<'EOF'
---
id: TASK-1
title: Notes card
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Note line one.
<!-- SECTION:NOTES:END -->
EOF
git -C "$R" add backlog && git -C "$R" commit -q -m "seed notes card"
git -C "$R" push -q origin main
git -C "$R" checkout -q -b side
write_task "$R" "task-2 - extra.md" "TASK-2" "To Do" "medium"
git -C "$R" add backlog && git -C "$R" commit -q -m "side branch card"
git -C "$R" checkout -q main
cat >"$R/backlog/tasks/task-1 - notes.md" <<'EOF'
---
id: TASK-1
title: Notes card
status: To Do
priority: medium
---

## Implementation Notes

<!-- SECTION:NOTES:BEGIN -->
Note line one.
Note line two.
<!-- SECTION:NOTES:END -->
EOF
git -C "$R" add backlog && git -C "$R" commit -q -m "add second note on main"
git -C "$R" worktree add -q "$TMP/wt-b17" -b wt-b17 main
git -C "$TMP/wt-b17" push -q origin side:side >"$TMP/out" 2>&1; rc=$?
if [ "$rc" = 0 ]; then
  ok "backlog-lint B17: linked-worktree push of non-HEAD branch passes even when HEAD has more notes"
else
  bad "backlog-lint B17 linked-worktree non-HEAD push: rc=$rc $(cat "$TMP/out")"
fi

# python3 -I ignores PYTHONDONTWRITEBYTECODE, so the hook must pass -B itself.
if [ "$PYC_BEFORE" = absent ] && [ -e "$REPO/plugins/seyag/hooks/lib/__pycache__" ]; then
  bad "the pre-push left a __pycache__ beside hooks/lib"
else
  ok "no __pycache__ left beside hooks/lib (was $PYC_BEFORE before the run)"
fi
if [ "$PYC_LIB_BEFORE" = absent ] && [ -e "$REPO/plugins/seyag/lib/__pycache__" ]; then
  bad "the pre-push left a __pycache__ beside lib"
else
  ok "no __pycache__ left beside lib (was $PYC_LIB_BEFORE before the run)"
fi

# --- dropped notes (TASK-608: the pre-push notes check, SYG_PRE_PUSH_NOTES_CHECK) ---
# A push that leaves a task card with most of its recorded notes gone is refused.
# Fixtures: a seeded base; the card carries 60 words of notes under real section
# markers (or, for the older shape, under a plain ## Implementation Notes). The
# notes words share no word with the frontmatter or the replacement text, so a
# drop keeps 0% and an intact move keeps every shingle.
NOTES_WORDS="anchor bitter cedar dusk ember flint grove harbor ivory jasper kettle lantern meadow nectar opal prairie quartz rivulet summit tundra umbra velvet willow xenon yonder zephyr amber basil cobalt dandelion evergreen fjord glacier hazel indigo juniper kimono lagoon marzipan needle oat palm quiver rosemary saffron thistle umami vanilla walnut yucca zeal basilisk cairn dome eddy fen gully hammock inlet jetty"
CONDENSED_WORDS="kept only a short line"
write_noted() { # write_noted <repo> <filename> <id> <notes words>: a card whose
  # notes sit between real section markers
  local repo=$1 fname=$2 id=$3 words=$4
  mkdir -p "$repo/backlog/tasks"
  {
    printf '%s\n' '---' "id: $id" "title: Probe task $id" 'status: To Do' 'priority: medium' '---' ''
    printf '%s\n' '<!-- SECTION:NOTES:BEGIN -->' "$words" '' '<!-- SECTION:NOTES:END -->'
  } >"$repo/backlog/tasks/$fname"
}
write_oldnotes() { # write_oldnotes <repo> <filename> <id> <notes words>: the older
  # card shape: notes under ## Implementation Notes, no markers
  local repo=$1 fname=$2 id=$3 words=$4
  mkdir -p "$repo/backlog/tasks"
  {
    printf '%s\n' '---' "id: $id" "title: Probe task $id" 'status: To Do' 'priority: medium' '---' ''
    printf '%s\n' '## Implementation Notes' "$words" ''
  } >"$repo/backlog/tasks/$fname"
}
write_condensed() { # write_condensed <repo> <filename> <id>: the card rewritten with
  # its notes one short line
  write_noted "$1" "$2" "$3" "$CONDENSED_WORDS"
}
commit_push() { # commit_push <repo> <message> <ref>: commit backlog and push <ref>
  git -C "$1" add backlog && git -C "$1" commit -q -m "$2" && git -C "$1" push -q origin "$3"
}

# N1: a card with 60+ words of notes is pushed; the next commit replaces the notes
# with one short line: refused, naming the id, the base path, --append-notes and
# the off switch.
fresh private
seed_store "$R"
write_noted "$R" "task-21 - Noted.md" "TASK-21" "$NOTES_WORDS"
commit_push "$R" "card with notes" main || bad "dropped notes N1 fixture: the notes push failed"
write_condensed "$R" "task-21 - Noted.md" "TASK-21"
git -C "$R" add backlog && git -C "$R" commit -q -m "condense the notes"
git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "drops most of a task card's notes" "$TMP/out" \
  && grep -qF "task-21: backlog/tasks/task-21 - Noted.md keeps 0% of its notes" "$TMP/out" \
  && grep -qFe "--append-notes" "$TMP/out" && grep -qF "SYG_PRE_PUSH_NOTES_CHECK=0" "$TMP/out" \
  && ok "dropped notes N1: replacing a noted card's notes with one short line is refused" \
  || bad "dropped notes N1: rc=$rc $(cat "$TMP/out")"

# N1 control: the same push with SYG_PRE_PUSH_NOTES_CHECK=0 in the environment
# passes (a second fixture: the first push would be up to date otherwise).
fresh private
seed_store "$R"
write_noted "$R" "task-22 - Noted.md" "TASK-22" "$NOTES_WORDS"
commit_push "$R" "card with notes" main || bad "dropped notes N1 control fixture: the notes push failed"
write_condensed "$R" "task-22 - Noted.md" "TASK-22"
git -C "$R" add backlog && git -C "$R" commit -q -m "condense the notes"
SYG_PRE_PUSH_NOTES_CHECK=0 git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "dropped notes N1 control: the same condensing push with SYG_PRE_PUSH_NOTES_CHECK=0 passes" \
  || bad "dropped notes N1 control: $(cat "$TMP/out")"

# N2: appending to the notes passes.
fresh private
seed_store "$R"
write_noted "$R" "task-23 - Noted.md" "TASK-23" "$NOTES_WORDS"
commit_push "$R" "card with notes" main || bad "dropped notes N2 fixture: the notes push failed"
write_noted "$R" "task-23 - Noted.md" "TASK-23" "$NOTES_WORDS plus a few more words appended"
commit_push "$R" "append to the notes" main >"$TMP/out" 2>&1 \
  && ok "dropped notes N2: appending to a card's notes passes" \
  || bad "dropped notes N2: $(cat "$TMP/out")"

# N3: the notes move to a new card (a split): passes.
fresh private
seed_store "$R"
write_noted "$R" "task-24 - Noted.md" "TASK-24" "$NOTES_WORDS"
commit_push "$R" "card with notes" main || bad "dropped notes N3 fixture: the notes push failed"
write_condensed "$R" "task-24 - Noted.md" "TASK-24"
write_noted "$R" "task-24b - Split.md" "TASK-24B" "$NOTES_WORDS"
commit_push "$R" "split the notes into a new card" main >"$TMP/out" 2>&1 \
  && ok "dropped notes N3: the notes moved to a new card in the same push passes" \
  || bad "dropped notes N3: $(cat "$TMP/out")"

# N4: the card is retitled and moved to backlog/completed/ with its text intact:
# passes.
fresh private
seed_store "$R"
write_noted "$R" "task-25 - Noted.md" "TASK-25" "$NOTES_WORDS"
commit_push "$R" "card with notes" main || bad "dropped notes N4 fixture: the notes push failed"
mkdir -p "$R/backlog/completed"
git -C "$R" mv "backlog/tasks/task-25 - Noted.md" "backlog/completed/task-25 - Renamed.md"
commit_push "$R" "complete and retitle the card" main >"$TMP/out" 2>&1 \
  && ok "dropped notes N4: a retitle and move to completed/ with the text intact passes" \
  || bad "dropped notes N4: $(cat "$TMP/out")"

# N5: an older-shape card (plain ## Implementation Notes, no markers) whose notes
# are replaced: refused.
fresh private
seed_store "$R"
write_oldnotes "$R" "task-26 - Old.md" "TASK-26" "$NOTES_WORDS"
commit_push "$R" "old-shape card with notes" main || bad "dropped notes N5 fixture: the notes push failed"
write_oldnotes "$R" "task-26 - Old.md" "TASK-26" "$CONDENSED_WORDS"
git -C "$R" add backlog && git -C "$R" commit -q -m "condense the old-shape notes"
git -C "$R" push -q origin main >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "drops most of a task card's notes" "$TMP/out" \
  && grep -qF "task-26: backlog/tasks/task-26 - Old.md keeps 0% of its notes" "$TMP/out" \
  && ok "dropped notes N5: replacing an older-shape card's notes is refused too" \
  || bad "dropped notes N5: rc=$rc $(cat "$TMP/out")"

# N6: short notes (under 30 words) replaced: passes.
fresh private
seed_store "$R"
write_noted "$R" "task-27 - Short.md" "TASK-27" "$CONDENSED_WORDS"
commit_push "$R" "card with short notes" main || bad "dropped notes N6 fixture: the notes push failed"
write_noted "$R" "task-27 - Short.md" "TASK-27" "entirely different tiny stub text now"
commit_push "$R" "replace the short notes" main >"$TMP/out" 2>&1 \
  && ok "dropped notes N6: replacing notes shorter than 30 words passes" \
  || bad "dropped notes N6: $(cat "$TMP/out")"

# N7: a branch pushed once with new notes, then a second commit drops them and is
# pushed again: refused (only the remote_sha base sees this drop).
fresh private
seed_store "$R"
git -C "$R" checkout -q -b mine
write_noted "$R" "task-28 - Noted.md" "TASK-28" "$NOTES_WORDS"
commit_push "$R" "card with notes on the branch" mine || bad "dropped notes N7 fixture: the first push failed"
write_condensed "$R" "task-28 - Noted.md" "TASK-28"
git -C "$R" add backlog && git -C "$R" commit -q -m "drop the notes"
git -C "$R" push -q origin mine >"$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && grep -qF "drops most of a task card's notes" "$TMP/out" \
  && grep -qF "task-28: backlog/tasks/task-28 - Noted.md keeps 0% of its notes" "$TMP/out" \
  && ok "dropped notes N7: a drop pushed after the notes were pushed once is refused" \
  || bad "dropped notes N7: rc=$rc $(cat "$TMP/out")"

# N8: the check off in .claude/seyag.toml (syg_pre_push_notes_check = 0) passes.
fresh private
seed_store "$R"
write_noted "$R" "task-29 - Noted.md" "TASK-29" "$NOTES_WORDS"
commit_push "$R" "card with notes" main || bad "dropped notes N8 fixture: the notes push failed"
write_condensed "$R" "task-29 - Noted.md" "TASK-29"
git -C "$R" add backlog && git -C "$R" commit -q -m "condense the notes"
mkdir -p "$R/.claude" && printf 'syg_pre_push_notes_check = 0\n' >"$R/.claude/seyag.toml"
env -u SYG_CONFIG -u SYG_PRE_PUSH_NOTES_CHECK XDG_CONFIG_HOME="$CFGE" \
  git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "dropped notes N8: syg_pre_push_notes_check = 0 in .claude/seyag.toml lets the condensing push through" \
  || bad "dropped notes N8: $(cat "$TMP/out")"

# N9: two task files share one id (different file names, both carrying 60+ words
# of different notes), pushed with SYG_PRE_PUSH_BACKLOG_LINT=0 because the lint
# refuses duplicate ids. A later push (same env) changes only an unrelated third
# card: it must pass — the untouched duplicate is not judged against the other
# file that shares its id.
NOTES_WORDS2="apricot butter crumble donut eggnog fudge gingerbread honeycomb icing jelly ketchup lasagna meatball noodle omelette pancake quesadilla ravioli spaghetti tiramisu uptime vichyssoise waffle xacuti yogurt zabaglione artichoke broccoli cabbage dill endive fennel garlic habanero irish jackfruit kale leek mooli nutmeg onion parsley radish shallot turnip wasabi yam zucchini almond brazil cashew date elderberry fig gooseberry huckleberry imbe jambalaya kiwifruit lentil macaroni nectarine"
fresh private
seed_store "$R"
write_noted "$R" "task-31 - Alpha.md" "TASK-31" "$NOTES_WORDS"
write_noted "$R" "task-31 - Beta.md" "TASK-31" "$NOTES_WORDS2"
write_noted "$R" "task-32 - Watched.md" "TASK-32" "$NOTES_WORDS"
git -C "$R" add backlog && git -C "$R" commit -q -m "two cards share an id"
SYG_PRE_PUSH_BACKLOG_LINT=0 git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  || bad "dropped notes N9 fixture: the duplicate-id push failed: $(cat "$TMP/out")"
write_noted "$R" "task-32 - Watched.md" "TASK-32" "$NOTES_WORDS plus a few more words appended"
git -C "$R" add backlog && git -C "$R" commit -q -m "change the unrelated card"
SYG_PRE_PUSH_BACKLOG_LINT=0 git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  && ok "dropped notes N9: an untouched card that shares its id with another passes" \
  || bad "dropped notes N9: $(cat "$TMP/out")"

# N10: a card with notes is on main; branch mine is pushed from there; main then
# condenses the card (pushed with SYG_PRE_PUSH_NOTES_CHECK=0); mine adds a
# backlog change of its own so the merge commit itself reaches the check, merges
# main and is pushed: it must pass — the integration branch already holds that
# exact file, so the remote_sha base must not refuse the merge.
fresh private
seed_store "$R"
write_noted "$R" "task-33 - Noted.md" "TASK-33" "$NOTES_WORDS"
commit_push "$R" "card with notes" main || bad "dropped notes N10 fixture: the notes push failed"
git -C "$R" checkout -q -b mine
git -C "$R" push -q origin mine || bad "dropped notes N10 fixture: the branch push failed"
git -C "$R" checkout -q main
write_condensed "$R" "task-33 - Noted.md" "TASK-33"
git -C "$R" add backlog && git -C "$R" commit -q -m "condense the notes on main"
SYG_PRE_PUSH_NOTES_CHECK=0 git -C "$R" push -q origin main >"$TMP/out" 2>&1 \
  || bad "dropped notes N10 fixture: the condense push failed: $(cat "$TMP/out")"
git -C "$R" checkout -q mine
write_noted "$R" "task-34 - Own.md" "TASK-34" "$NOTES_WORDS2"
git -C "$R" add backlog && git -C "$R" commit -q -m "mine adds its own card"
git -C "$R" merge -q --no-edit main
git -C "$R" push -q origin mine >"$TMP/out" 2>&1 \
  && ok "dropped notes N10: a condense already on the integration branch passes on a branch that merges it" \
  || bad "dropped notes N10: $(cat "$TMP/out")"

# N11: a noted card is on main; it is demoted to backlog/drafts/ the way
# `backlog task demote` does — the file moves to drafts/draft-1 - Noted.md with
# its id: line changed and the notes intact: passes. The pool must read the
# moved file even though drafts/ is not a task folder.
fresh private
seed_store "$R"
write_noted "$R" "task-35 - Noted.md" "TASK-35" "$NOTES_WORDS"
commit_push "$R" "card with notes" main || bad "dropped notes N11 fixture: the notes push failed"
mkdir -p "$R/backlog/drafts"
git -C "$R" mv "backlog/tasks/task-35 - Noted.md" "backlog/drafts/draft-1 - Noted.md"
sed -i 's/^id: TASK-35$/id: DRAFT-1/' "$R/backlog/drafts/draft-1 - Noted.md"
commit_push "$R" "demote the card to drafts" main >"$TMP/out" 2>&1 \
  && ok "dropped notes N11: a demote to drafts/ with the notes intact passes" \
  || bad "dropped notes N11: $(cat "$TMP/out")"

# N12: a noted card is on main; branch mine pushes a condense of it with
# SYG_PRE_PUSH_NOTES_CHECK=0 (the bypass was given); a second commit on mine
# adds an unrelated card and is pushed with the check ON: it must pass — the
# branch's own old tip is the base, and there the condense was already allowed.
fresh private
seed_store "$R"
write_noted "$R" "task-36 - Noted.md" "TASK-36" "$NOTES_WORDS"
commit_push "$R" "card with notes" main || bad "dropped notes N12 fixture: the notes push failed"
git -C "$R" checkout -q -b mine
write_condensed "$R" "task-36 - Noted.md" "TASK-36"
git -C "$R" add backlog && git -C "$R" commit -q -m "condense the notes on mine"
SYG_PRE_PUSH_NOTES_CHECK=0 git -C "$R" push -q origin mine >"$TMP/out" 2>&1 \
  || bad "dropped notes N12 fixture: the bypassed condense push failed: $(cat "$TMP/out")"
write_noted "$R" "task-37 - Later.md" "TASK-37" "$NOTES_WORDS2"
git -C "$R" add backlog && git -C "$R" commit -q -m "mine adds an unrelated card"
git -C "$R" push -q origin mine >"$TMP/out" 2>&1 \
  && ok "dropped notes N12: a bypassed condense is not refused again on the next push" \
  || bad "dropped notes N12: $(cat "$TMP/out")"

[ "$fail" -eq 0 ]
