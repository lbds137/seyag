#!/bin/bash
# Fixture check for private-term-guard.sh — run after ANY edit to the hook.
# Builds throwaway git repos (some marked public, with bare temp remotes) and a
# temp terms file under a mktemp dir (removed on exit) and asserts: a listed
# term in the command text, a body file, a pushed commit's message or added
# line, or a line of the commit being made blocks (exit 2) in a public repo,
# with the term never echoed; the hook is off without a terms file, and silent
# in a repo not marked public; an own-prefix bypass passes; an invalid term
# line blocks by line number only; `git status` never starts python.
#
# Every call passes SYG_PRIVATE_TERMS_FILE explicitly (or unsets it), so the
# caller's own setting cannot leak in. The terms are invented words.
#
# Usage: hooks/private-term-guard.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/private-term-guard.sh"
# shellcheck source=tests/cpu-time.sh
. "$SCRIPT_DIR/../../../tests/cpu-time.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
export GIT_CEILING_DIRECTORIES="$TMP"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=probe GIT_AUTHOR_EMAIL=probe@example.invalid
export GIT_COMMITTER_NAME=probe GIT_COMMITTER_EMAIL=probe@example.invalid

# --- terms files -------------------------------------------------------------
# Term #1 quennith\s+varr, #2 zorbleflux (the 2nd term line, after a comment),
# #3 a case-sensitive term.
TERMS="$TMP/terms.txt"
printf '%s\n' '# probe terms' 'quennith\s+varr' '' 'zorbleflux' '(?-i:CaseOnlyGlimmet)' >"$TERMS"
COMMENTS="$TMP/comments.txt"
printf '%s\n' '# only a comment' '#zorbleflux' '' >"$COMMENTS"
BADRE="$TMP/badre.txt"
printf '%s\n' 'zorbleflux' '(unclosed[wibbet' >"$BADRE"

# --- repos ---------------------------------------------------------------------
# mkrepo <dir> <true|false|none> -> a repo with one pushed base commit
mkrepo() {
  local d="$1" flag="$2"
  git init -q --bare "$d.remote.git"
  git init -q "$d"
  git -C "$d" remote add origin "$d.remote.git"
  git -C "$d" commit -q --allow-empty -m "base"
  git -C "$d" branch -M main
  git -C "$d" push -q origin main 2>/dev/null
  [ "$flag" = none ] || git -C "$d" config seyag.publicRepo "$flag"
}

PUB="$TMP/pub"; mkrepo "$PUB" true
PRIV="$TMP/priv"; mkrepo "$PRIV" none
OFF="$TMP/off"; mkrepo "$OFF" false
STG="$TMP/stg"; mkrepo "$STG" true
printf 'intro\nthe zorbleflux plan\n' >"$STG/notes.md"
git -C "$STG" add notes.md
UNT="$TMP/unt"; mkrepo "$UNT" true
printf 'about zorbleflux\n' >"$UNT/loose.md"
PMSG="$TMP/pmsg"; mkrepo "$PMSG" true
git -C "$PMSG" commit -q --allow-empty -m "ship zorbleflux docs"
PMSG_SHA=$(git -C "$PMSG" rev-parse --short HEAD)
PLINE="$TMP/pline"; mkrepo "$PLINE" true
printf 'plain\nsee zorbleflux here\n' >"$PLINE/doc.md"
git -C "$PLINE" add doc.md
git -C "$PLINE" commit -q -m "add doc"
PLINE_SHA=$(git -C "$PLINE" rev-parse --short HEAD)
PLAIN="$TMP/plain"; mkdir -p "$PLAIN"
mkdir -p "$TMP/files"
printf 'body about zorbleflux\n' >"$TMP/files/body.txt"

FAILURES=0

# run <expected-exit> <label> <cwd> <extra env words...> -- <cmd>
# A blocking run also asserts that no term's text appears in the output.
run() {
  local expected="$1" label="$2" cwd="$3"
  shift 3
  local envs=()
  while [ "$1" != "--" ]; do
    envs+=("$1")
    shift
  done
  shift
  local cmd="$1"
  printf '%s' "$cmd" \
    | jq -Rsc --arg c "$cwd" '{tool_name:"Bash",tool_input:{command:.},cwd:$c}' \
    | env -u SYG_PRIVATE_TERMS_FILE "${envs[@]}" timeout 30 "$HOOK" >"$TMP/out" 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    sed 's/^/      /' "$TMP/out"
    FAILURES=$((FAILURES + 1))
  fi
  if [ "$expected" -eq 2 ]; then
    if grep -qiF -e zorbleflux -e quennith -e caseonlyglimmet -e wibblequat "$TMP/out"; then
      printf 'FAIL  (output)  term text echoed: %s\n' "$label"
      sed 's/^/      /' "$TMP/out"
      FAILURES=$((FAILURES + 1))
    else
      printf 'PASS  (output)  term text never echoed: %s\n' "$label"
    fi
  fi
}

# assert_out <label> <present|absent> <fixed string>: the LAST run's output.
assert_out() {
  local label="$1" mode="$2" s="$3" ok=1
  case "$mode" in
    present) grep -qF -- "$s" "$TMP/out" || ok=0 ;;
    absent) ! grep -qF -- "$s" "$TMP/out" || ok=0 ;;
  esac
  if [ "$ok" = 1 ]; then
    printf 'PASS  (output)  %s\n' "$label"
  else
    printf 'FAIL  (output)  %s\n' "$label"
    sed 's/^/      /' "$TMP/out"
    FAILURES=$((FAILURES + 1))
  fi
}

T=(SYG_PRIVATE_TERMS_FILE="$TERMS")

# =============================================================================
# Off: no terms file
# =============================================================================
run 0 "off: SYG_PRIVATE_TERMS_FILE unset" "$PUB" -- \
  "git commit -m 'add zorbleflux'"
run 0 "off: terms file missing" "$PUB" SYG_PRIVATE_TERMS_FILE="$TMP/missing.txt" -- \
  "git commit -m 'add zorbleflux'"
run 0 "off: terms file with only comments" "$PUB" SYG_PRIVATE_TERMS_FILE="$COMMENTS" -- \
  "git commit -m 'add zorbleflux'"
# A UTF-8 byte order mark alone is an empty terms file. The message carries the
# BOM character, so a BOM read as a term line would block it.
BOMF="$TMP/bom.txt"; printf '\357\273\277' >"$BOMF"
BOMCHR=$(printf '\357\273\277')
run 0 "off: terms file holding only a UTF-8 BOM" "$PUB" SYG_PRIVATE_TERMS_FILE="$BOMF" -- \
  "git commit -m 'add ${BOMCHR}'"

# =============================================================================
# Not public
# =============================================================================
run 0 "not public: repo without the flag" "$PRIV" "${T[@]}" -- \
  "git commit -m 'add zorbleflux'"
run 0 "not public: flag false" "$OFF" "${T[@]}" -- \
  "git commit -m 'add zorbleflux'"
run 0 "not public: a non-repo cwd" "$PLAIN" "${T[@]}" -- \
  "git commit -m 'add zorbleflux'"

# =============================================================================
# Public: command text and body files
# =============================================================================
run 2 "public: term in git commit -m" "$PUB" "${T[@]}" -- \
  "git commit -m 'add zorbleflux'"
assert_out "message names the command text" present "matched in: the command text"
assert_out "retry line names the reword remedy" present "Retry with the term reworded"
assert_out "the old bare 'Remove it.' line is gone" absent "Remove it."
assert_out "2nd term line after a comment is #2 (header)" present "(#2 in \$SYG_PRIVATE_TERMS_FILE)"
assert_out "context masks the term as #2" present "[private term #2]"
run 0 "near-miss: clean git commit -m" "$PUB" "${T[@]}" -- \
  "git commit -m 'add docs'"
run 2 "public: case-insensitive match" "$PUB" "${T[@]}" -- \
  "git commit -m 'add ZorbleFLUX'"
run 0 "public: (?-i:...) term in another case passes" "$PUB" "${T[@]}" -- \
  "git commit -m 'add caseonlyglimmet'"
run 2 "public: (?-i:...) term in its own case blocks" "$PUB" "${T[@]}" -- \
  "git commit -m 'add CaseOnlyGlimmet'"
assert_out "case-sensitive term is #3" present "[private term #3]"
run 2 "public: term #1 with a regex class" "$PUB" "${T[@]}" -- \
  "git commit -m 'thanks Quennith   Varr'"
assert_out "first term is #1" present "[private term #1]"
run 2 "public: gh pr create --body-file with the term" "$PUB" "${T[@]}" -- \
  "gh pr create --title t --body-file $TMP/files/body.txt"
assert_out "message names a body file, not its path" present "matched in: a body file."
run 2 "public: git commit -F file with the term" "$PUB" "${T[@]}" -- \
  "git commit -F $TMP/files/body.txt"
# git accepts a unique prefix of a long option (--fil is --file); a value option
# spelled by prefix consumes its value (--mess ok, --mess --file f: "--file" is
# the message, so f is not a body file)
run 2 "public: git commit --fil <file with the term>" "$PUB" "${T[@]}" -- \
  "git commit --fil $TMP/files/body.txt"
run 2 "public: git commit --fil=<file with the term>" "$PUB" "${T[@]}" -- \
  "git commit --fil=$TMP/files/body.txt"
run 2 "public: git tag -a v1 --fil <file with the term>" "$PUB" "${T[@]}" -- \
  "git tag -a v1 --fil $TMP/files/body.txt"
run 2 "public: git commit --mess ok --file <file with the term>" "$PUB" "${T[@]}" -- \
  "git commit --mess ok --file $TMP/files/body.txt"
run 0 "public: git commit --mess --file <file>: --file is the message, not a file" "$PUB" "${T[@]}" -- \
  "git commit --mess --file $TMP/files/body.txt"
# A terms list that starts with a UTF-8 byte order mark: its first term still counts.
BOMT="$TMP/bom.txt"; printf '\357\273\277%s\n' zorbleflux >"$BOMT"
run 2 "public: a terms list starting with a BOM: the first term blocks" "$PUB" \
  SYG_PRIVATE_TERMS_FILE="$BOMT" -- "git commit -m 'add zorbleflux'"

# =============================================================================
# Public: lines of the commit being made
# =============================================================================
run 2 "public: staged markdown file holds the term, git commit -m clean" "$STG" "${T[@]}" -- \
  "git commit -m clean"
assert_out "message names staged lines, not the path" present "matched in: staged lines (see git diff --cached)."
run 2 "public: git add of an untracked file with the term, then commit" "$UNT" "${T[@]}" -- \
  "git add loose.md && git commit -m x"
run 0 "near-miss: the untracked file without the git add" "$UNT" "${T[@]}" -- \
  "git commit -m x"
STG_EDIT="$TMP/stg_edit"; mkrepo "$STG_EDIT" true
printf 'old prefix zorbleflux plan\n' >"$STG_EDIT/notes.md"
git -C "$STG_EDIT" add notes.md
git -C "$STG_EDIT" commit -q -m "seed term"
printf 'new prefix zorbleflux plan\n' >"$STG_EDIT/notes.md"
git -C "$STG_EDIT" add notes.md
run 2 "public: editing a committed line that keeps the term still blocks" "$STG_EDIT" "${T[@]}" -- \
  "git commit -m x"
assert_out "edited term line still names staged lines" present "matched in: staged lines (see git diff --cached)."

# =============================================================================
# Public: push
# =============================================================================
run 2 "push: unpushed commit message holds the term" "$PMSG" "${T[@]}" -- \
  "git push origin main"
assert_out "message names the commit message by sha only" present "matched in: commit $PMSG_SHA message."
run 2 "push: unpushed commit's added line holds the term" "$PLINE" "${T[@]}" -- \
  "git push origin main"
assert_out "message names the commit diff by sha only" present "matched in: commit $PLINE_SHA diff."
git -C "$PLINE" push -q origin main 2>/dev/null
run 0 "push: the same commit once already pushed" "$PLINE" "${T[@]}" -- \
  "git push origin main"
# --tags counts every tag as a source; HEAD (main) here is clean, so only the
# tag's unpushed commit can block (--ta is git's prefix of --tags).
PTAG="$TMP/ptag"; mkrepo "$PTAG" true
git -C "$PTAG" checkout -q -b side
git -C "$PTAG" commit -q --allow-empty -m "side zorbleflux"
git -C "$PTAG" tag v1
git -C "$PTAG" checkout -q main
run 0 "push: HEAD alone is clean (control for --tags)" "$PTAG" "${T[@]}" -- \
  "git push origin main"
run 2 "push: git push origin --ta counts a tag's unpushed commit" "$PTAG" "${T[@]}" -- \
  "git push origin --ta"
assert_out "tag's commit message names the commit by sha" present "matched in: commit "
run 2 "push: git push origin --tags counts a tag's unpushed commit" "$PTAG" "${T[@]}" -- \
  "git push origin --tags"
# -fo takes side as -o's value, so side is not a source (HEAD, main, is clean).
# Control: a bare -f leaves side a source, and its unpushed commit blocks.
run 0 "push: -fo <branch>: the branch is -o's value, not a source" "$PTAG" "${T[@]}" -- \
  "git push origin -fo side"
run 2 "push: control: -f <branch> is a source and blocks" "$PTAG" "${T[@]}" -- \
  "git push origin -f side"
# A refspec's destination is text the session sees before git runs (kind: the
# command text). A delete (':name', or the name after --delete) is not a new name.
run 2 "push: refspec destination holding the term" "$PUB" "${T[@]}" -- \
  "git push origin zorbleflux-topic"
run 0 "push: the same refspec from a repo not marked public" "$PRIV" "${T[@]}" -- \
  "git push origin zorbleflux-topic"
run 2 "push: refspec src:dst with the term on the destination" "$PUB" "${T[@]}" -- \
  "git push origin clean:zorbleflux-x"
run 2 "push: +src:dst with the term on the destination" "$PUB" "${T[@]}" -- \
  "git push origin +clean:zorbleflux-x"
run 0 "push: --delete <term name> passes" "$PUB" "${T[@]}" -- \
  "git push origin --delete zorbleflux-topic"
run 0 "push: :<term name> deletion passes" "$PUB" "${T[@]}" -- \
  "git push origin :zorbleflux-topic"
run 0 "push: --del <term name> (prefix of --delete) passes" "$PUB" "${T[@]}" -- \
  "git push origin --del zorbleflux-topic"
run 0 "push: -d <term name> passes" "$PUB" "${T[@]}" -- \
  "git push origin -d zorbleflux-topic"
# git permutes options: a --delete after the names deletes them all; -d counts
# inside a short cluster (-fd); -od is -o with the value d, not a delete; the
# last of --delete and --no-delete wins.
run 0 "push: a trailing --delete passes" "$PUB" "${T[@]}" -- \
  "git push origin zorbleflux-topic --delete"
run 0 "push: a trailing -d passes" "$PUB" "${T[@]}" -- \
  "git push origin zorbleflux-topic -d"
run 0 "push: -fd (d in a cluster) passes" "$PUB" "${T[@]}" -- \
  "git push -fd origin zorbleflux-topic"
run 2 "push: -od (o takes d as its value) is not a delete: blocks" "$PUB" "${T[@]}" -- \
  "git push -od origin zorbleflux-topic"
run 2 "push: --delete then --no-delete: the last wins, blocks" "$PUB" "${T[@]}" -- \
  "git push origin --delete --no-delete zorbleflux-topic"
# git's own option parser, as the push rows read it. Which rows fail on base
# (the pre-fix code) and which pin behavior base already had right:
#   pins, green on base: --no-de (re-enables the scan); --no-d (ambiguous, git
#   refuses it, so it does not re-enable); --recurse-submodules=check; `--recu
#   check origin <term>` (the destination is scanned); the --repo= rows (the
#   first positional is the remote); `-- HEAD:refs/...` (a refspec after --);
#   `$PUB -fo <word>` (the word is -o's value, not a destination); the BOM row.
#   fail on base, fixed here: `-- -<term>` (a dash word after -- is a
#   destination); `--recu check <origin-like> HEAD` (the value is not the
#   remote); `$PTAG -fo side` (side is -o's value, not a source).
run 2 "push: --no-de (prefix of --no-delete) re-enables the scan" "$PUB" "${T[@]}" -- \
  "git push origin --delete --no-de zorbleflux-topic"
run 0 "push: --no-d is ambiguous to git (refused): it does not re-enable" "$PUB" "${T[@]}" -- \
  "git push origin --delete --no-d zorbleflux-topic"
run 2 "push: after --, a -<term> word is a destination" "$PUB" "${T[@]}" -- \
  "git push origin -- -zorbleflux-topic"
run 2 "push: after --, a refspec destination is scanned" "$PUB" "${T[@]}" -- \
  "git push origin -- HEAD:refs/heads/zorbleflux-x"
run 0 "push: --recu check: the value word is not the remote (origin-like name)" "$PUB" "${T[@]}" -- \
  "git push --recu check zorbleflux-origin HEAD"
run 2 "push: --recu check origin <term>: the destination is scanned" "$PUB" "${T[@]}" -- \
  "git push --recu check origin zorbleflux-topic"
run 2 "push: --recurse-submodules=check origin <term>: destination scanned" "$PUB" "${T[@]}" -- \
  "git push --recurse-submodules=check origin zorbleflux-topic"
run 0 "push: --repo=origin: the first positional is the remote, not a destination" "$PUB" "${T[@]}" -- \
  "git push --repo=origin zorbleflux-topic"
run 2 "push: --repo=origin with a term destination after it" "$PUB" "${T[@]}" -- \
  "git push --repo=origin origin zorbleflux-topic"
run 0 "push: -fo <word>: the word is -o's value, not a destination" "$PUB" "${T[@]}" -- \
  "git push origin -fo zorbleflux-topic"
# An anchored term matches the short name of a refs/heads/ destination, as the
# pre-push scans it.
ANCH="$TMP/anch.txt"; printf '%s\n' '^zorbleflux' >"$ANCH"
run 2 "push: anchored term matches the short name of refs/heads/<term>-x" "$PUB" \
  SYG_PRIVATE_TERMS_FILE="$ANCH" -- "git push origin HEAD:refs/heads/zorbleflux-x"

# =============================================================================
# Directory tracking
# =============================================================================
run 2 "tracking: cd <public repo> && git commit from a non-repo cwd" "$PLAIN" "${T[@]}" -- \
  "cd $PUB && git commit -m 'add zorbleflux'"
run 2 "tracking: git -C <public repo> commit from a non-repo cwd" "$PLAIN" "${T[@]}" -- \
  "git -C $PUB commit -m 'add zorbleflux'"
run 0 "tracking: cd <private repo> from a public cwd" "$PUB" "${T[@]}" -- \
  "cd $PRIV && git commit -m 'add zorbleflux'"

# =============================================================================
# Bypass
# =============================================================================
run 0 "bypass: assignment in the commit's own prefix" "$PUB" "${T[@]}" -- \
  "SYG_ALLOW_PRIVATE_TERM=1 git commit -m 'add zorbleflux'"
run 2 "bypass elsewhere in the text does not count" "$PUB" "${T[@]}" -- \
  "echo SYG_ALLOW_PRIVATE_TERM=1; git commit -m 'add zorbleflux'"
run 2 "bypass last assignment wins (=0)" "$PUB" "${T[@]}" -- \
  "SYG_ALLOW_PRIVATE_TERM=1 SYG_ALLOW_PRIVATE_TERM=0 git commit -m 'add zorbleflux'"

# =============================================================================
# Invalid term line
# =============================================================================
run 2 "invalid regex line blocks" "$PUB" SYG_PRIVATE_TERMS_FILE="$BADRE" -- \
  "git commit -m 'add docs'"
assert_out "invalid regex message names line 2" present "$BADRE line 2 is not a valid regex; fix it"
assert_out "invalid regex message omits the line's text" absent "(unclosed[wibbet"
run 0 "invalid regex in a repo not marked public is not reached" "$PRIV" SYG_PRIVATE_TERMS_FILE="$BADRE" -- \
  "git commit -m 'add docs'"

# =============================================================================
# Labels carry no user text: anchored and lookaround terms
# =============================================================================
ANCH="$TMP/anch.txt"
printf '%s\n' '^zorbleflux' '(?<=secret-)wibblequat' >"$ANCH"
A=(SYG_PRIVATE_TERMS_FILE="$ANCH")
ANPUSH="$TMP/anpush"; mkrepo "$ANPUSH" true
git -C "$ANPUSH" commit -q --allow-empty -m "zorbleflux leaks here"
ANPUSH_SHA=$(git -C "$ANPUSH" rev-parse --short HEAD)
run 2 "anchored term over a pushed commit subject" "$ANPUSH" "${A[@]}" -- \
  "git push origin main"
assert_out "anchored subject: named by sha only" present "matched in: commit $ANPUSH_SHA message."
ANSTG="$TMP/anstg"; mkrepo "$ANSTG" true
printf 'zorbleflux first\n' >"$ANSTG/zorbleflux.md"
git -C "$ANSTG" add zorbleflux.md
run 2 "anchored term in a staged file named after the term" "$ANSTG" "${A[@]}" -- \
  "git commit -m clean"
LBSTG="$TMP/lbstg"; mkrepo "$LBSTG" true
printf 'the secret-wibblequat line\n' >"$LBSTG/wibblequat.md"
git -C "$LBSTG" add wibblequat.md
run 2 "lookbehind term in a staged file named after the term" "$LBSTG" "${A[@]}" -- \
  "git commit -m clean"
run 2 "lookbehind term in the command text" "$PUB" "${A[@]}" -- \
  "git commit -m 'the secret-wibblequat plan'"

# =============================================================================
# Directory tracking: ~, cd options, redirections, unresolvable directories
# =============================================================================
run 2 "tracking: git -C ~/pub commit (HOME expanded)" "$PLAIN" "${T[@]}" HOME="$TMP" -- \
  "git -C ~/pub commit -m 'add zorbleflux'"
run 2 "tracking: cd -P <public repo> && git commit" "$PLAIN" "${T[@]}" -- \
  "cd -P $PUB && git commit -m 'add zorbleflux'"
run 2 "tracking: cd <public repo> >/dev/null && git commit" "$PLAIN" "${T[@]}" -- \
  "cd $PUB >/dev/null && git commit -m 'add zorbleflux'"
run 2 "tracking: pushd <public repo> >/dev/null && git commit" "$PLAIN" "${T[@]}" -- \
  "pushd $PUB >/dev/null && git commit -m 'add zorbleflux'"
# The shared outbound cd rules (session-url-gate's cd group), judged by
# directory: the body file's path is absolute, so only the directory decides.
run 2 "tracking: cd <public repo> && git commit -F <file with the term>" "$PLAIN" "${T[@]}" -- \
  "cd $PUB && git commit -F $TMP/files/body.txt"
run 2 "tracking: cd <public>; cd <private>; cd - returns to the public repo" "$PLAIN" "${T[@]}" -- \
  "cd $PUB; cd $PRIV; cd - >/dev/null && git commit -F $TMP/files/body.txt"
run 2 "tracking: unfollowed cd \$VAR still moves OLDPWD: cd - returns to the public repo" "$PLAIN" "${T[@]}" UNSET="$PRIV" -- \
  "cd $PUB && cd \$UNSET && cd - && git commit -F $TMP/files/body.txt"
run 2 "tracking: bare cd goes to \$HOME (the public repo)" "$PLAIN" "${T[@]}" HOME="$PUB" -- \
  "cd && git commit -F $TMP/files/body.txt"
run 0 "near-miss: bare cd leaves the public cwd for \$HOME (a private repo)" "$PUB" "${T[@]}" HOME="$PRIV" -- \
  "cd && git commit -F $TMP/files/body.txt"
# With HOME unset bash's bare cd fails and leaves OLDPWD at the start, so
# `cd -` returns there (a non-repo dir), not to the public repo.
run 0 "tracking: bare cd with HOME unset moves nothing: cd - returns to the start" "$PLAIN" -u HOME "${T[@]}" -- \
  "cd $PUB && cd && cd - && git commit -F $TMP/files/body.txt"
# With no such user bash leaves `~other` literal and cd enters a directory of
# that name in the cwd: here a crafted public repo.
mkdir -p "$TMP/tilde"; mkrepo "$TMP/tilde/~other" true
run 2 "tracking: cd ~other enters a literal ~other public repo" "$TMP/tilde" "${T[@]}" -- \
  "cd ~other && git commit -F $TMP/files/body.txt"
run 0 "near-miss: cd ~other with no literal ~other dir stays put" "$PLAIN" "${T[@]}" -- \
  "cd ~other && git commit -F $TMP/files/body.txt"
run 2 "fail closed: unresolvable directory judged by the public cwd" "$PUB" "${T[@]}" -- \
  "git -C $TMP/missing commit -m 'add zorbleflux'"
run 0 "near-miss: unresolvable directory with a private cwd" "$PRIV" "${T[@]}" -- \
  "git -C $TMP/missing commit -m 'add zorbleflux'"
run 2 "tracking: pushd ../priv >/dev/null; popd; git commit -m <term>" "$PUB" "${T[@]}" -- \
  "pushd ../priv >/dev/null; popd; git commit -m 'add zorbleflux'"
run 2 "tracking: false && cd \$PRIV; git commit -m <term>" "$PUB" "${T[@]}" -- \
  "false && cd $PRIV; git commit -m 'add zorbleflux'"
run 2 "tracking: cd \$PRIV & git commit -m <term>" "$PUB" "${T[@]}" -- \
  "cd $PRIV & git commit -m 'add zorbleflux'"
run 2 "tracking: cd \$UNSETVAR; git commit -m <term> (unknown is scanned)" "$PRIV" -u UNSETVAR "${T[@]}" -- \
  'cd $UNSETVAR; git commit -m "add zorbleflux"'
run 2 "tracking: cd \$PUB; cd \$PRIV; cd \"\$OLDPWD\"; git commit -m <term>" "$PRIV" "${T[@]}" -- \
  "cd $PUB; cd $PRIV; cd \"\$OLDPWD\"; git commit -m 'add zorbleflux'"
mkrepo "$TMP/pub-under-home" true
run 2 "tracking: cd \$HOME/pub-under-home; git commit -m <term>" "$PRIV" "${T[@]}" HOME="$TMP" -- \
  'cd $HOME/pub-under-home; git commit -m "add zorbleflux"'
run 0 "near-miss: cd \$PRIV && git commit -m <term> from public stays out" "$PUB" "${T[@]}" -- \
  "cd $PRIV && git commit -m 'add zorbleflux'"
cp "$TMP/files/body.txt" "$PUB/body.txt"
run 2 "body file: gh pr create --body-file \"\$PWD/body.txt\"" "$PUB" "${T[@]}" -- \
  'gh pr create --title t --body-file "$PWD/body.txt"'
run 2 "body file: gh pr create --body-file with env var" "$PUB" "${T[@]}" JOB_DIR="$TMP/files" -- \
  'gh pr create --title t --body-file "$JOB_DIR/body.txt"'
run 2 "body file: B=body.txt; gh pr create --body-file \"\$B\"" "$PUB" "${T[@]}" -- \
  'B=body.txt; gh pr create --title t --body-file "$B"'
# TASK-200: a body file named in a command a shell runs is read at any depth; the same
# text printed by echo runs nothing and is not read. The term sits only in body.txt.
run 2 "TASK-200: a body file named in text fed to bash is read" "$PUB" "${T[@]}" -- \
  "bash -c \"\$(echo 'x=\$(gh pr create --title t --body-file body.txt)')\""
run 0 "TASK-200: a body file named in printed text is not read" "$PUB" "${T[@]}" -- \
  "echo \"\$(echo 'x=\$(gh pr create --title t --body-file body.txt)')\""
# TASK-568: a command nested up to eight substitution levels deep is read, so the body
# file at three and five levels is judged too; the same five-level text printed runs nothing.
run 2 "TASK-568: a body file named three levels deep in text fed to bash is read" "$PUB" "${T[@]}" -- \
  "bash -c \"\$(echo \"\$(echo 'x=\$(gh pr create --title t --body-file body.txt)')\")\""
run 2 "TASK-568: a body file named five levels deep in text fed to bash is read" "$PUB" "${T[@]}" -- \
  "bash -c \"\$(echo \"\$(echo \"\$(echo \"\$(echo 'x=\$(gh pr create --title t --body-file body.txt)')\")\")\")\""
run 0 "TASK-568: a body file named five levels deep in printed text is not read" "$PUB" "${T[@]}" -- \
  "echo \"\$(echo \"\$(echo \"\$(echo \"\$(echo 'x=\$(gh pr create --title t --body-file body.txt)')\")\")\")\""
run 2 "unknown dir: staged file holding a term in public cwd" "$STG" -u UNSETVAR "${T[@]}" -- \
  'cd $UNSETVAR && git commit -m ok'
run 2 "unknown dir: unpushed commit message holding a term in public cwd" "$PMSG" -u UNSETVAR "${T[@]}" -- \
  'cd $UNSETVAR && git push origin main'
run 2 "unknown dir: relative body file holding a term in public cwd" "$PUB" -u UNSETVAR "${T[@]}" -- \
  'cd $UNSETVAR && gh pr create --body-file body.txt'
run 0 'tracking: cd "$(git rev-parse --show-toplevel)" in a private repo stays private' "$PRIV" "${T[@]}" -- \
  'cd "$(git rev-parse --show-toplevel)" && git commit -m "add zorbleflux"'
run 2 'tracking: cd "$(git rev-parse --show-toplevel)" in a public repo stays public' "$PUB" "${T[@]}" -- \
  'cd "$(git rev-parse --show-toplevel)" && git commit -m "add zorbleflux"'
mkdir -p "$PUB/sub"
run 2 'tracking: cd "$(git rev-parse --show-toplevel)" from a public subdir resolves top-level body.txt' "$PUB/sub" "${T[@]}" -- \
  'cd "$(git rev-parse --show-toplevel)" && gh pr create --body-file body.txt'
run 2 'tracking: cd "$(dirname x)" in a private repo is unknown and scans text' "$PRIV" "${T[@]}" -- \
  'cd "$(dirname x)" && git commit -m "add zorbleflux"'

# =============================================================================
# Latency: a repo not marked public gets no diff work
# =============================================================================
GITSHIM="$TMP/gitshim"
mkdir -p "$GITSHIM"
REAL_GIT=$(command -v git)
printf '#!/bin/bash\nprintf "%%s\\n" "$*" >>"%s/gitlog"\nexec "%s" "$@"\n' "$TMP" "$REAL_GIT" >"$GITSHIM/git"
chmod +x "$GITSHIM/git"
PRIVSTG="$TMP/privstg"; mkrepo "$PRIVSTG" none
printf 'the zorbleflux plan\n' >"$PRIVSTG/notes.md"
git -C "$PRIVSTG" add notes.md
diff_check() { # diff_check <expect ran|none> <label>
  local got=none
  grep -qE '(^| )diff( |$)' "$TMP/gitlog" 2>/dev/null && got=ran
  if [ "$got" = "$1" ]; then
    printf 'PASS  (git shim)  %s\n' "$2"
  else
    printf 'FAIL  (git shim, %s, expected %s)  %s\n' "$got" "$1" "$2"
    FAILURES=$((FAILURES + 1))
  fi
}
rm -f "$TMP/gitlog"
run 0 "latency: staged term in a private repo" "$PRIVSTG" "${T[@]}" PATH="$GITSHIM:$PATH" -- \
  "git commit -m clean"
diff_check none "private repo: no git diff ran"
rm -f "$TMP/gitlog"
run 2 "latency positive control: staged term in a public repo" "$STG" "${T[@]}" PATH="$GITSHIM:$PATH" -- \
  "git commit -m clean"
diff_check ran "public repo: git diff ran (the shim sees diffs)"
# One scanned call asks each git question once per directory. Only prepush_state's
# per-directory questions are cached (rev-parse and config), so only those lines count.
DUPQ='(^| )(rev-parse --is-inside-work-tree --git-dir|config )'
QLINES=$(grep -E "$DUPQ" "$TMP/gitlog" || true)
if [ -z "$QLINES" ]; then
  printf 'FAIL  (git shim)  the rev-parse/config filter matched no line (positive control)\n'
  FAILURES=$((FAILURES + 1))
elif [ -n "$(printf '%s\n' "$QLINES" | sort | uniq -d)" ]; then
  printf 'FAIL  (git shim)  no rev-parse or config git command ran twice for one call\n'
  printf '%s\n' "$QLINES" | sort | uniq -d | sed 's/^/      /'
  FAILURES=$((FAILURES + 1))
else
  printf 'PASS  (git shim)  no rev-parse or config git command ran twice for one call (checked %s lines)\n' \
    "$(printf '%s\n' "$QLINES" | wc -l)"
fi
CHAIN60=$(printf 'cd m%d && x; ' $(seq 1 60))"git commit -m ok"
rm -f "$TMP/gitlog"
run 2 "latency: 60 missing-directory cds before git commit in public repo with staged term" "$STG" "${T[@]}" PATH="$GITSHIM:$PATH" -- \
  "$CHAIN60"
if grep -qE '(^| )-C [^ ]*/m[0-9]+( |$)' "$TMP/gitlog"; then
  printf 'FAIL  (git shim)  a missing directory spawned git\n'; FAILURES=$((FAILURES + 1))
else
  printf 'PASS  (git shim)  a missing directory spawned no git\n'
fi
run 2 "a repeated commit sees the git add between the two" "$UNT" "${T[@]}" -- \
  "git commit -m ok; git add loose.md; git commit -m ok"

# =============================================================================
# Output ceiling: many hits stay under 2 KB
# =============================================================================
BIG="$TMP/big"; mkrepo "$BIG" true
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do
  printf 'line zorbleflux %s %s\n' "$i" "$(printf 'x%.0s' {1..200})" >"$BIG/f$i.md"
  git -C "$BIG" add "f$i.md"
  git -C "$BIG" commit -q -m "zorbleflux commit $i"
done
for i in $(seq 1 30); do
  printf 'zorbleflux staged %s\n' "$i" >"$BIG/s$i.md"
done
git -C "$BIG" add .
run 2 "worst case: many staged files and pushed commits" "$BIG" "${T[@]}" -- \
  "git commit -F $TMP/files/body.txt -m 'zorbleflux' && git push origin main"
size=$(wc -c <"$TMP/out")
if [ "$size" -lt 2048 ]; then
  printf 'PASS  (output)  worst-case message is %d bytes (< 2048)\n' "$size"
else
  printf 'FAIL  (output)  worst-case message is %d bytes (>= 2048)\n' "$size"
  FAILURES=$((FAILURES + 1))
fi
ctx_lines=$(grep -c '^  ' "$TMP/out")
if [ "$ctx_lines" -le 5 ]; then
  printf 'PASS  (output)  worst case shows %d context lines (<= 5)\n' "$ctx_lines"
else
  printf 'FAIL  (output)  worst case shows %d context lines (> 5)\n' "$ctx_lines"
  FAILURES=$((FAILURES + 1))
fi

# =============================================================================
# Catastrophic pattern: matching is time-boxed
# =============================================================================
REDOS="$TMP/redos.txt"
printf '%s\n' '(a+)+$' >"$REDOS"
# The box is shortened to 1 s for this row only (never probe-wide: a short box
# elsewhere would spuriously block at high load).
run 2 "catastrophic pattern blocks after the time box" "$PUB" SYG_PRIVATE_TERMS_FILE="$REDOS" SYG_PRIVATE_TERMS_MATCH_SECONDS=1 -- \
  "git commit -m '$(printf 'a%.0s' {1..40})b'"
assert_out "time-box message names the file" present "matching the terms took over 1 s; simplify the patterns in $REDOS"
assert_out "time-box message omits the pattern" absent "(a+)+"

# The whole check is bounded by the hook's own limit less 3 s (SYG_HOOK_TIMEOUT_SECONDS,
# which run.sh event mode sets to its per-hook timeout). ms_since START_NS prints the
# milliseconds since a `date +%s%N` reading.
ms_since() { echo $(( ($(date +%s%N) - $1) / 1000000 )); }

# a. Event mode: a copy of the hooks dir whose hooks.json wires only this guard, with
# SYG_PRIVATE_TERMS_MATCH_SECONDS at its max. run.sh sets the guard's limit to 4 s
# (budget 1 s); the catastrophic pattern must still block inside the event limit.
EVG="$TMP/evg"
mkdir -p "$EVG/hooks"
cp "$SCRIPT_DIR/run.sh" "$EVG/hooks/run.sh"
cp -R "$SCRIPT_DIR/lib" "$EVG/hooks/lib"
cp "$SCRIPT_DIR/components.tsv" "$HOOK" "$EVG/hooks/"
printf '%s\n' '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" private-term-guard"}]}]}}' \
  >"$EVG/hooks/hooks.json"
EVPAY=$(jq -nc --arg c "git commit -m '$(printf 'a%.0s' {1..40})b'" --arg d "$PUB" \
  '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}')
printf '%s' "$EVPAY" >"$TMP/evg-payload"
EV_T0=$(date +%s%N)
env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u CLAUDE_CODE_ENTRYPOINT -u SYG_HOOK_TIMEOUT_SECONDS \
  SYG_CONFIG=0 CLAUDE_PROJECT_DIR="$TMP/proj-none" SYG_EVENT_HOOK_TIMEOUT=4 \
  SYG_PRIVATE_TERMS_MATCH_SECONDS=3600 SYG_PRIVATE_TERMS_FILE="$REDOS" \
  timeout 30 bash "$EVG/hooks/run.sh" --event PreToolUse <"$TMP/evg-payload" >"$TMP/evg-out" 2>"$TMP/evg-err"
evrc=$?
EV_MS=$(ms_since "$EV_T0")
# No elapsed bound: the budget message is written only when the guard's own 1 s
# budget expires, so exit 2 plus that message proves the block came from the budget,
# not from the event kill at its limit, however long the machine takes to get there.
if [ "$evrc" -eq 2 ] && grep -qF "private-term-guard:" "$TMP/evg-err" \
  && grep -qF "checking took longer than its 1 s budget" "$TMP/evg-err"; then
  printf 'PASS  (event)  knob at max still blocks inside the event limit (exit 2, %s ms)\n' "$EV_MS"
else
  printf 'FAIL  (event)  knob at max: exit %s, %s ms (want exit 2, the 1 s budget message)\n' "$evrc" "$EV_MS"
  sed 's/^/      /' "$TMP/evg-err"
  FAILURES=$((FAILURES + 1))
fi

# b. Collection is bounded too: git diff sleeps 60 s, the guard's limit is 4 s (budget 1 s).
GITSLOW="$TMP/gitslow"
mkdir -p "$GITSLOW"
printf '#!/bin/bash\ncase " $* " in *" diff "*) sleep 60 ;; esac\nexec "%s" "$@"\n' "$REAL_GIT" >"$GITSLOW/git"
chmod +x "$GITSLOW/git"
CLEANSTG="$TMP/cleanstg"; mkrepo "$CLEANSTG" true
printf 'plain text\n' >"$CLEANSTG/clean.md"
git -C "$CLEANSTG" add clean.md
B_T0=$(date +%s%N)
run 2 "collection bounded: a git diff slower than the budget blocks" "$CLEANSTG" \
  SYG_HOOK_TIMEOUT_SECONDS=4 PATH="$GITSLOW:$PATH" "${T[@]}" -- \
  "git commit -m ok"
B_MS=$(ms_since "$B_T0")
assert_out "collection budget message names the 1 s budget" present "checking took longer than its 1 s budget"
if [ "$B_MS" -lt 30000 ]; then
  printf 'PASS  (timing)  collection budget run finished in %s ms (under 30000)\n' "$B_MS"
else
  printf 'FAIL  (timing)  collection budget run took %s ms (want under 30000)\n' "$B_MS"
  FAILURES=$((FAILURES + 1))
fi

# c. Degenerate budget: limit 2 s less 3 s leaves -1 s; blocks before any check runs.
# The message proves which path blocked; the CPU bound shows it did no work, not that it did not wait.
C_CPU_LIMIT_MS=2000
syg_cpu_run run 2 "degenerate budget: SYG_HOOK_TIMEOUT_SECONDS=2 blocks before any check" "$PUB" \
  SYG_HOOK_TIMEOUT_SECONDS=2 "${T[@]}" -- \
  "git commit -m ok"
C_MS=$SYG_CPU_MS
assert_out "degenerate budget message names the no-budget case" present \
  "no time budget to check in (the hook's 2 s limit is at most the 3 s headroom)"
if [ "$C_MS" -ge 0 ] && [ "$C_MS" -lt "$C_CPU_LIMIT_MS" ]; then
  printf 'PASS  (cpu)  degenerate budget decided at %s ms CPU (under %s)\n' "$C_MS" "$C_CPU_LIMIT_MS"
else
  printf 'FAIL  (cpu)  degenerate budget used %s ms CPU (want under %s)\n' "$C_MS" "$C_CPU_LIMIT_MS"
  FAILURES=$((FAILURES + 1))
fi

# d. events.json's (fallback hooks.json's) private-term-guard timeout and the python
# constant agree, and both are above the headroom.
MANIFEST="$SCRIPT_DIR/events.json"
[ -e "$MANIFEST" ] || MANIFEST="$SCRIPT_DIR/hooks.json"
HJ_T=$(jq -r '([.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[]
  | select(.command | endswith(" private-term-guard")) | .timeout] | .[0]) // "missing"' \
  "$MANIFEST")
PIN=$(python3 -I -B -c '
import sys
sys.path.insert(0, sys.argv[1])
import private_terms as p
hj = sys.argv[2]
ok = hj.isdigit() and int(hj) == p.HOOK_TIMEOUT_SECONDS and p.HOOK_TIMEOUT_SECONDS > p.HOOK_HEADROOM_SECONDS
print("yes" if ok else f"no: hooks.json {hj}, HOOK_TIMEOUT_SECONDS {p.HOOK_TIMEOUT_SECONDS}, headroom {p.HOOK_HEADROOM_SECONDS}")
' "$SCRIPT_DIR/lib" "$HJ_T" 2>&1)
if [ "$PIN" = yes ]; then
  printf 'PASS  (pin)  hooks.json timeout %s = private_terms.HOOK_TIMEOUT_SECONDS, above the headroom\n' "$HJ_T"
else
  printf 'FAIL  (pin)  %s\n' "$PIN"
  FAILURES=$((FAILURES + 1))
fi

# e. In-process arithmetic for the hook limit and the seconds text (no hook run).
ARITH_CASES=('limit:<unset>=600' 'limit:45=45' 'limit:1000=600' 'limit:0=600' 'limit:abc=600' 'limit:nan=600'
  'text:5=5' 'text:0.5=0.5' 'text:0.00001=0.00001' 'text:3600=3600' 'text:597=597')
ARITH_PY='import os, sys
sys.path.insert(0, sys.argv[1])
from private_terms import hook_limit_seconds, seconds_text
for case in sys.argv[2:]:
    kind, _, rest = case.partition(":")
    raw, _, want = rest.partition("=")
    if kind == "limit":
        if raw == "<unset>":
            os.environ.pop("SYG_HOOK_TIMEOUT_SECONDS", None)
        else:
            os.environ["SYG_HOOK_TIMEOUT_SECONDS"] = raw
        got = seconds_text(hook_limit_seconds())
    else:
        got = seconds_text(float(raw))
    verdict = "PASS" if got == want else "FAIL"
    print(f"{verdict}\t{got}\t{want}")'
python3 -I -B -c "$ARITH_PY" "$SCRIPT_DIR/lib" "${ARITH_CASES[@]}" >"$TMP/ar-out" 2>"$TMP/ar-err"
ar_rc=$?
if [ "$ar_rc" -ne 0 ]; then
  printf 'FAIL  (arithmetic)  python exited %d\n' "$ar_rc"
  sed 's/^/      /' "$TMP/ar-err"
  FAILURES=$((FAILURES + 1))
fi
ar_i=0
for case in "${ARITH_CASES[@]}"; do
  ar_i=$((ar_i + 1))
  line=$(sed -n "${ar_i}p" "$TMP/ar-out")
  IFS=$'\t' read -r verdict got _ <<<"$line"
  want=${case#*=}  # from the case, so a python crash still prints what was expected
  if [ "$verdict" = PASS ]; then
    printf 'PASS  (arithmetic)  %s gives %s\n' "$case" "$got"
  else
    printf 'FAIL  (arithmetic)  %s: got "%s", expected "%s"\n' "$case" "$got" "$want"
    FAILURES=$((FAILURES + 1))
  fi
done

# The knob's default, fallbacks and cap, read in-process (no wait on a time
# box). Each case is `<env value>=<expected seconds_text>` (<unset> drops the
# variable); python compares match_seconds() as a string and prints one
# `PASS|FAIL<TAB>got<TAB>expected` line per case.
MS_CASES=('<unset>=5' '0.5=0.5' '0=5' '-1=5' 'abc=5' 'inf=5' 'nan=5' '=5' '1e300=5' '3600=3600' '3601=5' '0.00001=0.00001')
MS_PY='import os, sys
sys.path.insert(0, sys.argv[1])
from private_terms import match_seconds, seconds_text
for case in sys.argv[2:]:
    raw, _, want = case.partition("=")
    if raw == "<unset>":
        os.environ.pop("SYG_PRIVATE_TERMS_MATCH_SECONDS", None)
    else:
        os.environ["SYG_PRIVATE_TERMS_MATCH_SECONDS"] = raw
    got = seconds_text(match_seconds())
    verdict = "PASS" if got == want else "FAIL"
    print(f"{verdict}\t{got}\t{want}")'
python3 -I -B -c "$MS_PY" "$SCRIPT_DIR/lib" "${MS_CASES[@]}" >"$TMP/ms-out" 2>"$TMP/ms-err"
ms_rc=$?
if [ "$ms_rc" -ne 0 ]; then
  printf 'FAIL  (knob)  match-seconds check: python exited %d\n' "$ms_rc"
  sed 's/^/      /' "$TMP/ms-err"
  FAILURES=$((FAILURES + 1))
fi
ms_i=0
for case in "${MS_CASES[@]}"; do
  ms_i=$((ms_i + 1))
  raw=${case%%=*}
  want=${case#*=}
  line=$(sed -n "${ms_i}p" "$TMP/ms-out")
  IFS=$'\t' read -r verdict got _ <<<"$line"
  if [ "$verdict" = PASS ]; then
    printf 'PASS  (knob)  SYG_PRIVATE_TERMS_MATCH_SECONDS=%s gives %s\n' "$raw" "$want"
  else
    printf 'FAIL  (knob)  SYG_PRIVATE_TERMS_MATCH_SECONDS=%s: got "%s", expected "%s"\n' "$raw" "$got" "$want"
    sed 's/^/      /' "$TMP/ms-err"
    FAILURES=$((FAILURES + 1))
  fi
done

# =============================================================================
# Terms file: CRLF, trailing whitespace, indented comments
# =============================================================================
CRLF="$TMP/crlf.txt"
printf '   # quennith\r\nzorbleflux  \r\n' >"$CRLF"
run 2 "CRLF and trailing spaces stripped from a term line" "$PUB" SYG_PRIVATE_TERMS_FILE="$CRLF" -- \
  "git commit -m 'add zorbleflux'"
assert_out "an indented comment is not a term line (term is #1)" present "[private term #1]"
INDENT="$TMP/indent.txt"
printf '   # zorbleflux\n' >"$INDENT"
run 0 "a file with only an indented comment is off" "$PUB" SYG_PRIVATE_TERMS_FILE="$INDENT" -- \
  "git commit -m 'note:   # zorbleflux'"

# =============================================================================
# Prefilter
# =============================================================================
# A python3 shim records each spawn; it is the only way to tell "prefilter
# skipped" from "python ran and allowed".
SHIM="$TMP/shim"
mkdir -p "$SHIM"
REAL_PY=$(command -v python3)
printf '#!/bin/bash\n: >"%s/spawned"\nexec "%s" "$@"\n' "$TMP" "$REAL_PY" >"$SHIM/python3"
chmod +x "$SHIM/python3"

spawn_check() { # spawn_check <expect spawned|skipped> <label>
  local got=skipped
  [ -e "$TMP/spawned" ] && got=spawned
  if [ "$got" = "$1" ]; then
    printf 'PASS  (shim)  %s\n' "$2"
  else
    printf 'FAIL  (shim, %s, expected %s)  %s\n' "$got" "$1" "$2"
    FAILURES=$((FAILURES + 1))
  fi
}
rm -f "$TMP/spawned"
run 0 "prefilter: git status with a term in the text" "$PUB" "${T[@]}" PATH="$SHIM:$PATH" -- \
  "git status # zorbleflux"
spawn_check skipped "git status never spawned python"
rm -f "$TMP/spawned"
run 2 "prefilter positive control: git commit runs python" "$PUB" "${T[@]}" PATH="$SHIM:$PATH" -- \
  "git commit -m 'add zorbleflux'"
spawn_check spawned "git commit spawned python (the shim sees spawns)"

# =============================================================================
# The added layer: with git-hooks/pre-push in force and owning the terms, the
# commit text is handed over; every other item stays
# =============================================================================
# "In force" = the scratch global config's core.hooksPath is the plugin's
# git-hooks dir (lib/prepush_state.py); the repos above are marked public.
# The hand-over also needs the pre-push's own terms source (the global
# seyag.privateTermsFile, so a terminal push is checked with these terms);
# ACTIVEN drops only that, for the twin row.
HOOKS_DIR=$(cd "$SCRIPT_DIR/../git-hooks" && pwd)
ACTIVE="$TMP/gactive"
printf '[core]\n\thooksPath = %s\n[seyag]\n\tprivateTermsFile = %s\n' "$HOOKS_DIR" "$TERMS" >"$ACTIVE"
ACTIVEN="$TMP/gactive-noterms"
printf '[core]\n\thooksPath = %s\n' "$HOOKS_DIR" >"$ACTIVEN"
AC=(GIT_CONFIG_GLOBAL="$ACTIVE")
ANC=(GIT_CONFIG_GLOBAL="$ACTIVEN")
HUSKY="$TMP/husky"; mkrepo "$HUSKY" true
git -C "$HUSKY" config core.hooksPath .husky/_
run 0 "hand-over: pre-push in force, git commit -m text is the hook's" "$PUB" "${T[@]}" "${AC[@]}" -- \
  "git commit -m 'add zorbleflux'"
run 0 "hand-over: git tag -a -m text is the hook's" "$PUB" "${T[@]}" "${AC[@]}" -- \
  "git tag -a v9 -m 'zorbleflux'"
run 0 "hand-over: git notes add -m text is the hook's" "$PUB" "${T[@]}" "${AC[@]}" -- \
  "git notes add -m 'zorbleflux'"
# No global seyag.privateTermsFile: a terminal push would run the pre-push
# with no terms, so the guard keeps the commit text.
run 2 "hand-over twin: no terms path recorded, the commit text stays" "$PUB" "${T[@]}" "${ANC[@]}" -- \
  "git commit -m 'add zorbleflux'"
assert_out "no hand-over: the commit text matched" present "matched in: the command text"
# A clean push in the same command is covered by the pre-push at push time,
# so the text is handed over all the same.
run 0 "hand-over: a clean push in the same command" "$PUB" "${T[@]}" "${AC[@]}" -- \
  "git commit -m 'add zorbleflux' && git push origin main"
run 2 "pre-push active: a body file still blocks" "$PUB" "${T[@]}" "${AC[@]}" -- \
  "git commit -F $TMP/files/body.txt"
run 2 "pre-push active: staged lines still block" "$STG" "${T[@]}" "${AC[@]}" -- \
  "git commit -m clean"
run 2 "pre-push active: pushed commit messages still block" "$PMSG" "${T[@]}" "${AC[@]}" -- \
  "git push origin main"
run 2 "husky-style repo-local hooksPath: base behaviour" "$HUSKY" "${T[@]}" "${AC[@]}" -- \
  "git commit -m 'add zorbleflux'"
assert_out "husky repo: the command text matched" present "matched in: the command text"
run 2 "pre-push in force, a waived bypass token on the push: the commit text still blocks" "$PUB" "${T[@]}" "${AC[@]}" -- \
  "git commit -m 'add zorbleflux' && SYG_ALLOW_PRIVATE_TERM=1 git push --no-verify origin main"
assert_out "the commit text matched" present "matched in: the command text"
run 0 "pre-push active in a repo not marked public: unchanged (not checked)" "$PRIV" "${T[@]}" "${AC[@]}" -- \
  "git commit -m 'add zorbleflux'"

# =============================================================================
# Pre-push bypass tokens: blocks only where the hook is in force
# =============================================================================
run 0 "no install: git push --no-verify passes" "$PUB" "${T[@]}" -- "git push --no-verify origin main"
run 0 "husky repo with the install: git push --no-verify passes" "$HUSKY" "${T[@]}" "${AC[@]}" -- \
  "git push --no-verify origin main"
# Where the pre-push is in force it owns the text of a push: the text guard
# stands down for a literal refspec, and the pre-push reads the new ref exactly.
# With the pre-push off, the text guard still names the destination.
run 0 "pre-push owns the text: a new term-named ref passes the text guard" "$PUB" \
  SYG_PRIVATE_TERMS_FILE="$TERMS" GIT_CONFIG_GLOBAL="$ACTIVE" -- \
  "git push origin zorbleflux-topic"
run 2 "pre-push off: the text guard names a new term-named ref (positive control)" "$PUB" \
  SYG_PRIVATE_TERMS_FILE="$TERMS" GIT_CONFIG_GLOBAL=/dev/null -- \
  "git push origin zorbleflux-topic"
# The stand-down needs the same terms file in the global config: a pre-push
# with another terms file does not own this terms file's text.
printf '%s\n' 'quennith' >"$TMP/other-terms.txt"
OTHERG="$TMP/gother"
printf '[core]\n\thooksPath = %s\n[seyag]\n\tprivateTermsFile = %s\n' "$HOOKS_DIR" "$TMP/other-terms.txt" >"$OTHERG"
run 2 "pre-push with a different global terms file does not stand down" "$PUB" \
  SYG_PRIVATE_TERMS_FILE="$TERMS" GIT_CONFIG_GLOBAL="$OTHERG" -- \
  "git push origin zorbleflux-topic"

# From here on T carries the install, so each case runs where the hook is in force.
T=(SYG_PRIVATE_TERMS_FILE="$TERMS" GIT_CONFIG_GLOBAL="$ACTIVE")
run 2 "block: git push --no-verify" "$PUB" "${T[@]}" -- "git push --no-verify origin main"
assert_out "names the token" present "blocked: --no-verify would get a push past the seyag pre-push"
run 2 "block: pushd ../priv; popd; git push --no-verify returns to public repo" "$PUB" "${T[@]}" -- \
  "pushd ../priv >/dev/null; popd; git push --no-verify origin main"
run 2 "block: cd \$PUB; pushd ../priv; popd; git push --no-verify returns to public repo" "$PRIV" "${T[@]}" -- \
  "cd $PUB && pushd ../priv >/dev/null; popd >/dev/null; git push --no-verify origin main"
run 2 "block: false && cd ../priv; git push --no-verify keeps public repo" "$PUB" "${T[@]}" -- \
  "false && cd ../priv; git push --no-verify origin main"
run 2 "block: false && cd ../pub; git push --no-verify reaches public repo" "$PRIV" "${T[@]}" -- \
  "false && cd ../pub; git push --no-verify origin main"
run 0 "twin: cd ../priv && git push --no-verify leaves public repo" "$PUB" "${T[@]}" -- \
  "cd ../priv && git push --no-verify origin main"
run 2 "block: cd \$UNSETVAR; git push --no-verify from a private repo counts (unknown)" "$PRIV" -u UNSETVAR "${T[@]}" -- \
  'cd $UNSETVAR && git push --no-verify origin main'
run 2 "block: git push --no-verif (a prefix git accepts)" "$PUB" "${T[@]}" -- "git push --no-verif origin main"
run 2 "block: git push --no-v (shortest prefix)" "$PUB" "${T[@]}" -- "git push --no-v origin main"
run 0 "twin: git push -n (push's -n is --dry-run)" "$PUB" "${T[@]}" -- "git push -n origin main"
run 0 "twin: git push -fn (cluster, still --dry-run)" "$PUB" "${T[@]}" -- "git push -fn origin main"
run 0 "twin: git push origin main" "$PUB" "${T[@]}" -- "git push origin main"
run 0 "twin: git commit -n (no-verify of commit hooks, not the push)" "$PUB" "${T[@]}" -- "git commit -n -m ok"
run 0 "twin: git commit --no-verify (pre-push still runs)" "$PUB" "${T[@]}" -- "git commit --no-verify -m ok"
run 2 "block: git -c core.hooksPath=/dev/null push" "$PUB" "${T[@]}" -- "git -c core.hooksPath=/dev/null push origin main"
assert_out "names -c core.hooksPath" present "blocked: -c core.hooksPath would get"
run 2 "block: git -c core.HOOKSPATH= (key case)" "$PUB" "${T[@]}" -- "git -c core.HOOKSPATH=x commit -m ok"
run 2 "block: git --config-env=core.hooksPath=V" "$PUB" "${T[@]}" -- "git --config-env=core.hooksPath=V push"
run 0 "twin: git -c user.name=x commit -m ok" "$PUB" "${T[@]}" -- "git -c user.name=x commit -m ok"
run 2 "block: git -c include.path=" "$PUB" "${T[@]}" -- "git -c include.path=/tmp/acme.cfg push origin main"
assert_out "names -c include.path" present "blocked: -c include.path would get"
run 2 "block: git -c includeIf.*.path=" "$PUB" "${T[@]}" -- "git -c includeIf.gitdir:/x/.path=/tmp/acme.cfg push"
run 0 "twin: git -c user.email= (not an include)" "$PUB" "${T[@]}" -- "git -c user.email=a@b.c commit -m ok"
# The prefilter's case fold must not follow the locale: under tr_TR, `I`
# lowercases to a dotless i, so an uppercase INCLUDE or ALIAS key would skip
# the whole check. fetch keeps commit/tag/notes/push out of the command, so the
# folded keyword match alone lets these rows through the prefilter.
run 2 "block: git -c INCLUDE.path= fetch (key case)" "$PUB" "${T[@]}" -- "git -c INCLUDE.path=/tmp/acme.cfg fetch"
run 2 "block: git -c ALIAS.f= f (key case)" "$PUB" "${T[@]}" -- "git -c ALIAS.f='!sh ./x' f"
# shellcheck source=tests/tr-locale.sh
. "$SCRIPT_DIR/../../../tests/tr-locale.sh"
if syg_tr_locale "$TMP/loc"; then
  run 2 "block under tr_TR: git -c INCLUDE.path= fetch" "$PUB" "${T[@]}" "${SYG_TR_ENV[@]}" -- \
    "git -c INCLUDE.path=/tmp/acme.cfg fetch"
  run 2 "block under tr_TR: git -c ALIAS.f= f" "$PUB" "${T[@]}" "${SYG_TR_ENV[@]}" -- \
    "git -c ALIAS.f='!sh ./x' f"
elif syg_tr_required; then
  printf 'FAIL  no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale prefilter rows\n'
  FAILURES=$((FAILURES + 1))
else
  printf 'SKIP  no tr_TR locale on this host: the Turkish-locale prefilter rows\n'
fi
# git config: writes and edits block, reads pass.
run 2 "block: git config core.hooksPath <value>" "$PUB" "${T[@]}" -- "git config core.hooksPath /tmp/elsewhere"
assert_out "names the write" present "blocked: git config write of core.hooksPath would get"
run 2 "block: git config --global core.hookspath <value>" "$PUB" "${T[@]}" -- "git config --global core.hookspath /x"
run 2 "block: git config --worktree core.hooksPath <value>" "$PUB" "${T[@]}" -- "git config --worktree core.hooksPath /x"
run 2 "block: git config --file f core.hooksPath <value>" "$PUB" "${T[@]}" -- "git config --file .git/config core.hooksPath /x"
run 2 "block: git config --unset core.hooksPath" "$PUB" "${T[@]}" -- "git config --unset core.hooksPath"
run 2 "block: git config --unset-all core.hooksPath" "$PUB" "${T[@]}" -- "git config --local --unset-all core.hooksPath"
run 2 "block: git config --replace-all core.hooksPath" "$PUB" "${T[@]}" -- "git config --replace-all core.hooksPath /x"
run 2 "block: git config --add core.hooksPath" "$PUB" "${T[@]}" -- "git config --add core.hooksPath /x"
run 2 "block: git config set core.hooksPath (verb form)" "$PUB" "${T[@]}" -- "git config set --global core.hooksPath /x"
run 2 "block: git config unset core.hooksPath (verb form)" "$PUB" "${T[@]}" -- "git config unset core.hooksPath"
run 2 "block: git config --local include.path <file>" "$PUB" "${T[@]}" -- "git config --local include.path /tmp/acme.cfg"
run 2 "block: git config -e" "$PUB" "${T[@]}" -- "git config -e"
assert_out "names the edit" present "blocked: git config --edit would get"
run 2 "block: git config --global --edit" "$PUB" "${T[@]}" -- "git config --global --edit"
run 2 "block: git config edit (verb form)" "$PUB" "${T[@]}" -- "git config edit --local"
run 0 "read twin: git config core.hooksPath" "$PUB" "${T[@]}" -- "git config core.hooksPath"
run 0 "read twin: git config --get core.hooksPath" "$PUB" "${T[@]}" -- "git config --get core.hooksPath"
run 0 "read twin: git config --show-origin --get-all core.hooksPath" "$PUB" "${T[@]}" -- \
  "git config --show-origin --get-all core.hooksPath"
run 0 "read twin: git config --type=path --get core.hooksPath" "$PUB" "${T[@]}" -- \
  "git config --type=path --get core.hooksPath"
run 0 "read twin: git config get core.hooksPath (verb form)" "$PUB" "${T[@]}" -- "git config get core.hooksPath"
run 0 "read twin: git config --get include.path" "$PUB" "${T[@]}" -- "git config --get include.path"
run 0 "read twin: git config --list" "$PUB" "${T[@]}" -- "git config --list"
run 0 "twin: git config user.name probe" "$PUB" "${T[@]}" -- "git config user.name probe"
run 2 "block: GIT_CONFIG_GLOBAL= prefix" "$PUB" "${T[@]}" -- "GIT_CONFIG_GLOBAL=/dev/null git push origin main"
assert_out "names GIT_CONFIG_GLOBAL" present "blocked: GIT_CONFIG_GLOBAL would get"
run 2 "block: export GIT_CONFIG_COUNT" "$PUB" "${T[@]}" -- \
  "export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/x; git push origin main"
run 2 "block: GIT_CONFIG_PARAMETERS= in a commit's prefix" "$PUB" "${T[@]}" -- \
  "GIT_CONFIG_PARAMETERS=\"'core.hookspath'='/x'\" git commit -m ok"
run 2 "block: declare -x GIT_CONFIG_SYSTEM" "$PUB" "${T[@]}" -- "declare -x GIT_CONFIG_SYSTEM; git push origin main"
run 0 "twin: reading \$GIT_CONFIG_GLOBAL" "$PUB" "${T[@]}" -- "echo \"\$GIT_CONFIG_GLOBAL\"; git commit -m ok"
run 2 "block: HOME= on a push" "$PUB" "${T[@]}" -- "HOME=/tmp/acme git push origin main"
assert_out "names HOME=" present "blocked: HOME= on a push would get"
run 2 "block: XDG_CONFIG_HOME= on a push" "$PUB" "${T[@]}" -- "XDG_CONFIG_HOME=/tmp/acme git push origin main"
run 2 "block: env -i on a push" "$PUB" "${T[@]}" -- "env -i git push origin main"
run 2 "block: env -u HOME on a push" "$PUB" "${T[@]}" -- "env -u HOME git push origin main"
run 0 "twin: HOME= on a commit (not a push)" "$PUB" "${T[@]}" -- "HOME=/tmp/acme git commit -m ok"
run 0 "twin: env -u FOO on a push" "$PUB" "${T[@]}" -- "env -u FOO git push origin main"
run 2 "block: git -c seyag.publicRepo=false push" "$PUB" "${T[@]}" -- "git -c seyag.publicRepo=false push origin main"
run 2 "block: git config seyag.publicRepo false" "$PUB" "${T[@]}" -- "git config seyag.publicRepo false"
run 0 "read twin: git config --get seyag.publicRepo" "$PUB" "${T[@]}" -- "git config --get seyag.publicRepo"
run 2 "block: git config --global seyag.privateTermsFile <path>" "$PUB" "${T[@]}" -- \
  "git config --global seyag.privateTermsFile /tmp/empty"
run 2 "block: git -c alias.p= ... p" "$PUB" "${T[@]}" -- "git -c alias.p='push --no-verify' p origin main"
assert_out "names -c alias.*" present "blocked: -c alias.* would get"
run 2 "block: git config alias.p <value>" "$PUB" "${T[@]}" -- "git config alias.p 'push --no-verify'"
run 0 "read twin: git config --get-regexp alias" "$PUB" "${T[@]}" -- "git config --get-regexp '^alias\\.'"
run 2 "block: git config --remove-section core" "$PUB" "${T[@]}" -- "git config --remove-section core"
assert_out "names the section" present "blocked: git config remove/rename of section core would get"
run 2 "block: git config --rename-section seyag" "$PUB" "${T[@]}" -- "git config --rename-section seyag old"
run 2 "block: git config remove-section core (verb form)" "$PUB" "${T[@]}" -- "git config remove-section --local core"
run 0 "twin: git config --remove-section user" "$PUB" "${T[@]}" -- "git config --remove-section user"
run 2 "block: git update-ref refs/remotes/…" "$PUB" "${T[@]}" -- "git update-ref refs/remotes/origin/main HEAD"
run 0 "twin: git update-ref refs/heads/…" "$PUB" "${T[@]}" -- "git update-ref refs/heads/scratch HEAD"
run 2 "block: a push argument holding \$" "$PUB" "${T[@]}" -- "git push origin \"\$BRANCH\""
run 2 "block: a push argument holding a backtick" "$PUB" "${T[@]}" -- "git push origin \`cat ref\`"
run 2 "block: git send-pack" "$PUB" "${T[@]}" -- "git send-pack ../pub.remote.git main"
assert_out "names send-pack" present "blocked: git send-pack would get"
run 0 "twin: git send-pack in a repo not marked public" "$PRIV" "${T[@]}" -- "git send-pack ../priv.remote.git main"
# Global and --file config writes are judged where they land, not by the cwd.
run 2 "block: --global hooksPath write from a private repo's cwd (global install present)" "$PRIV" "${T[@]}" -- \
  "git config --global core.hooksPath /tmp/elsewhere"
run 2 "block: --system alias write from a private repo's cwd" "$PRIV" "${T[@]}" -- \
  "git config --system alias.p 'push --no-verify'"
run 0 "twin: --global write of a plain key from a private repo's cwd" "$PRIV" "${T[@]}" -- \
  "git config --global user.name probe"
run 0 "twin: --global hooksPath write with no global install" "$PRIV" SYG_PRIVATE_TERMS_FILE="$TERMS" -- \
  "git config --global core.hooksPath /tmp/elsewhere"
run 2 "block: --file <public repo's config> from a private repo's cwd" "$PRIV" "${T[@]}" -- \
  "git config --file $PUB/.git/config core.hooksPath /tmp/elsewhere"
run 0 "twin: --file <private repo's config>" "$PUB" "${T[@]}" -- \
  "git config --file $PRIV/.git/config core.hooksPath /tmp/elsewhere"
run 2 "block: --file <the global config file> from a private repo's cwd" "$PRIV" "${T[@]}" -- \
  "git config --file $ACTIVE core.hooksPath /tmp/elsewhere"
run 0 "bypass: own-prefix token on the push" "$PUB" "${T[@]}" -- \
  "SYG_ALLOW_PRIVATE_TERM=1 git push --no-verify origin main"
run 0 "bypass: own-prefix token waives a GIT_CONFIG_ assignment" "$PUB" "${T[@]}" -- \
  "SYG_ALLOW_PRIVATE_TERM=1 GIT_CONFIG_GLOBAL=/dev/null git push origin main"
run 2 "block: a bypass on another command does not waive an export of GIT_CONFIG_GLOBAL" "$PUB" "${T[@]}" -- \
  "SYG_ALLOW_PRIVATE_TERM=1 true; export GIT_CONFIG_GLOBAL=/tmp/x; git push origin main"
assert_out "names GIT_CONFIG_GLOBAL past another command's bypass" present "blocked: GIT_CONFIG_GLOBAL would get"
run 2 "block: a bypass on another command does not waive a GIT_CONFIG_GLOBAL= prefix" "$PUB" "${T[@]}" -- \
  "SYG_ALLOW_PRIVATE_TERM=1 true; GIT_CONFIG_GLOBAL=/tmp/x git push origin main"
run 2 "block: a bypassed push does not waive a later push's GIT_CONFIG_GLOBAL= prefix" "$PUB" "${T[@]}" -- \
  "SYG_ALLOW_PRIVATE_TERM=1 GIT_CONFIG_GLOBAL=/tmp/x git push origin main; GIT_CONFIG_GLOBAL=/tmp/y git push origin main"
run 0 "bypass: env BYPASS GIT_CONFIG_GLOBAL= on the push itself is waived" "$PUB" "${T[@]}" -- \
  "env SYG_ALLOW_PRIVATE_TERM=1 GIT_CONFIG_GLOBAL=/dev/null git push origin main"
# Text that only looks like a bypassed command (quoted, commented, a heredoc
# body, a string another program runs) waives nothing; these block at base too.
run 2 "block: a bypassed-looking command inside double quotes is not waived" "$PUB" "${T[@]}" -- \
  "echo \"x; SYG_ALLOW_PRIVATE_TERM=1 GIT_CONFIG_GLOBAL=/tmp/x git push\""
run 2 "block: a bypassed-looking command inside single quotes is not waived" "$PUB" "${T[@]}" -- \
  "echo 'x; SYG_ALLOW_PRIVATE_TERM=1 GIT_CONFIG_GLOBAL=/tmp/x git push'"
run 2 "block: a bypassed-looking command in a comment is not waived" "$PUB" "${T[@]}" -- \
  "# note; SYG_ALLOW_PRIVATE_TERM=1 GIT_CONFIG_GLOBAL=/tmp/x git push"
run 2 "block: a bypassed-looking command in a commit message is not waived" "$PUB" "${T[@]}" -- \
  "git commit -m \"fix (SYG_ALLOW_PRIVATE_TERM=1 GIT_CONFIG_GLOBAL=/tmp/x git push)\""
run 2 "block: a bypassed-looking line in a heredoc body is not waived" "$PUB" "${T[@]}" -- \
  $'cat <<X; git push\nx\nSYG_ALLOW_PRIVATE_TERM=1 GIT_CONFIG_GLOBAL=/tmp/x foo\nX'
PYSYS="python3 -c \"import os; os.system('x; SYG_ALLOW_PRIVATE_TERM=1 GIT_CONFIG_GLOBAL=/tmp/x git push')\""
run 2 "block: a bypassed-looking command in a python string is not waived" "$PUB" "${T[@]}" -- "$PYSYS"
run 2 "block: a bypassed prefix with only a redirection (no command) is not waived" "$PUB" "${T[@]}" -- \
  "set -a; SYG_ALLOW_PRIVATE_TERM=1 GIT_CONFIG_GLOBAL=/tmp/x >/dev/null; git push origin main"
run 2 "block: env --unset HOME on a push (space form)" "$PUB" "${T[@]}" -- "env --unset HOME git push origin main"
assert_out "names env -u HOME" present "blocked: env -u HOME on a push would get"
run 2 "block: env - on a push (GNU env's -i)" "$PUB" "${T[@]}" -- "env - git push origin main"
assert_out "names env -i" present "blocked: env -i on a push would get"
run 0 "twin: env --unset FOO on a push" "$PUB" "${T[@]}" -- "env --unset FOO git push origin main"
run 2 "block: env --uns HOME on a push (abbreviated --unset)" "$PUB" "${T[@]}" -- "env --uns HOME git push origin main"
assert_out "names env -u HOME for --uns" present "blocked: env -u HOME on a push would get"
run 0 "twin: env --uns FOO on a push" "$PUB" "${T[@]}" -- "env --uns FOO git push origin main"
run 2 "block: /usr/bin/env -i on a push" "$PUB" "${T[@]}" -- "/usr/bin/env -i git push origin main"
assert_out "names env -i for /usr/bin/env -i" present "blocked: env -i on a push would get"
run 2 "block: /usr/bin/env -u HOME on a push" "$PUB" "${T[@]}" -- "/usr/bin/env -u HOME git push origin main"
assert_out "names env -u HOME for /usr/bin/env -u HOME" present "blocked: env -u HOME on a push would get"
run 2 "block: /usr/bin/env - on a push" "$PUB" "${T[@]}" -- "/usr/bin/env - git push origin main"
run 2 "block: /usr/bin/env --uns HOME on a push" "$PUB" "${T[@]}" -- "/usr/bin/env --uns HOME git push origin main"
run 0 "twin: /usr/bin/env -u FOO on a push" "$PUB" "${T[@]}" -- "/usr/bin/env -u FOO git push origin main"
run 2 "block: env --ignore-e on a push (abbreviated --ignore-environment)" "$PUB" "${T[@]}" -- \
  "env --ignore-e git push origin main"
run 2 "block: env --i on a push (shortest abbreviation of --ignore-environment)" "$PUB" "${T[@]}" -- \
  "env --i git push origin main"
# An abbreviated --unset before git: git is still read as the program (as at
# base), so its own tokens still block.
run 2 "block: env --un git push --no-verify (git stays the program)" "$PUB" "${T[@]}" -- \
  "env --un git push --no-verify origin main"
run 2 "block: env --u git push --no-verify" "$PUB" "${T[@]}" -- "env --u git push --no-verify"
run 2 "block: env --uns git -c core.hooksPath= push" "$PUB" "${T[@]}" -- "env --uns git -c core.hooksPath=/x push"
run 2 "block: env --un git config --global core.hooksPath" "$PUB" "${T[@]}" -- \
  "env --un git config --global core.hooksPath /x"
run 2 "block: comment-hidden opener before git push --no-verify" "$PUB" "${T[@]}" -- \
  $'# <<x\ngit push --no-verify origin main\nx'
run 2 "block: quote-hidden opener before git push --no-verify" "$PUB" "${T[@]}" -- \
  $'echo "<<x"\ngit push --no-verify origin main\nx'
run 0 "not public: git push --no-verify in a repo not marked public" "$PRIV" "${T[@]}" -- \
  "git push --no-verify origin main"
run 0 "off without a terms file: git push --no-verify (session-url-gate blocks it)" "$PUB" \
  GIT_CONFIG_GLOBAL="$ACTIVE" -- "git push --no-verify origin main"
# An alias that skips the hook means it is not in force: status reports it,
# and these blocks stand down (the text items still run).
ALIASED="$TMP/aliased"; mkrepo "$ALIASED" true
git -C "$ALIASED" config alias.yeet 'push --no-verify'
run 0 "an alias holding --no-verify: hook not in force, the token passes" "$ALIASED" "${T[@]}" -- \
  "git push --no-verify origin main"
T=(SYG_PRIVATE_TERMS_FILE="$TERMS")

# An invalid seyag.publicRepo counts as public (fail closed, as the pre-push
# reads it); a valid false stays off (the "not public: flag false" case).
INVAL="$TMP/inval"; mkrepo "$INVAL" yesplz
run 2 "an invalid seyag.publicRepo (yesplz) counts as public" "$INVAL" "${T[@]}" -- \
  "git commit -m 'add zorbleflux'"
assert_out "invalid publicRepo: the commit text matched" present "matched in: the command text"

# =============================================================================
# Read-only gh commands: command text is not scanned; writes/unknowns fail closed
# =============================================================================
mkdir -p "$PUB/zorbleflux"
run 0 "gh read (1): cd <dir-with-private-term> && gh pr view 1 --json number" "$PUB" "${T[@]}" -- \
  "cd $PUB/zorbleflux && gh pr view 1 --json number"
run 0 "gh read (2): gh api repos/x/y --jq .name with a private term in the text" "$PUB" "${T[@]}" -- \
  "gh api repos/x/y --jq .name # zorbleflux"
run 2 "gh write (3): gh api -X POST repos/x/y --input body.json with a private term" "$PUB" "${T[@]}" -- \
  "gh api -X POST repos/x/y --input body.json # zorbleflux"
run 2 "gh write (4): gh api -f note=x with a private term (fields without explicit GET stay scanned)" "$PUB" "${T[@]}" -- \
  "gh api repos/x/y -f note=zorbleflux"
run 2 "gh write (5): gh pr create -t <term>" "$PUB" "${T[@]}" -- \
  "gh pr create -t zorbleflux --body clean"
run 2 "gh unknown subcommand (6): gh frobnicate <term> fails closed" "$PUB" "${T[@]}" -- \
  "gh frobnicate zorbleflux"
run 2 "compound (7): git commit -m <term> && gh pr view 1 still scans the commit" "$PUB" "${T[@]}" -- \
  "git commit -m 'add zorbleflux' && gh pr view 1"
run 0 "gh read (8): gh run list with a private term" "$PUB" "${T[@]}" -- \
  "gh run list # zorbleflux"
run 0 "gh read (9): gh api with fields and explicit -X GET" "$PUB" "${T[@]}" -- \
  "gh api -X GET repos/x/y -f q=zorbleflux"
run 2 "gh write (10): gh api --method=POST with a private term" "$PUB" "${T[@]}" -- \
  "gh api --method=POST repos/x/y # zorbleflux"
run 2 "gh write (11): gh api clustered -XPOST with a private term" "$PUB" "${T[@]}" -- \
  "gh api -XPOST repos/x/y # zorbleflux"
run 0 "gh read (12): gh -R owner/repo before the subcommand" "$PUB" "${T[@]}" -- \
  "gh -R owner/repo pr view 1 # zorbleflux"
run 0 "gh read (13): bare gh with a private term in a comment" "$PUB" "${T[@]}" -- \
  "gh # zorbleflux"
run 2 "gh write (14): unknown flag before verb (gh pr --body view create) fails closed" "$PUB" "${T[@]}" -- \
  "gh pr --body view create --title zorbleflux"
run 2 "gh write (15): long-option value -XGET (gh api --jq -XGET -f) is not a method flag" "$PUB" "${T[@]}" -- \
  "gh api repos/x/y --jq -XGET -f title=zorbleflux"

# =============================================================================
# Read-only gh under the closed-text rule: the skip needs a clean command
# =============================================================================
run 0 "closed-text: gh pr list" "$PUB" "${T[@]}" -- "gh pr list # zorbleflux"
run 0 "closed-text: gh pr view 1 --json state" "$PUB" "${T[@]}" -- \
  "gh pr view 1 --json state # zorbleflux"
run 0 "closed-text: gh repo view" "$PUB" "${T[@]}" -- "gh repo view # zorbleflux"
run 0 "closed-text: an allowlisted local filter in the pipe" "$PUB" "${T[@]}" -- \
  "gh issue list | head -5 # zorbleflux"
run 0 "closed-text: a filter with its own flags after the read verb" "$PUB" "${T[@]}" -- \
  "gh pr list --state merged | tail -3 # zorbleflux"
run 2 "closed-text: a write verb still scans (gh pr edit)" "$PUB" "${T[@]}" -- \
  "gh pr edit 1 --title zorbleflux"
run 2 "closed-text: a write verb still scans (gh release create)" "$PUB" "${T[@]}" -- \
  "gh release create v1 --notes zorbleflux"
run 2 "closed-text: a gh api write method still scans" "$PUB" "${T[@]}" -- \
  "gh api -X POST repos/x/y # zorbleflux"
run 2 "closed-text: --web keeps the text" "$PUB" "${T[@]}" -- \
  "gh pr list --web # zorbleflux"
run 2 "closed-text: --hostname keeps the text" "$PUB" "${T[@]}" -- \
  "gh pr list --hostname x # zorbleflux"
run 2 "closed-text: -H keeps the text" "$PUB" "${T[@]}" -- \
  "gh -H x pr list # zorbleflux"
run 2 "closed-text: -H as a gh api header flag keeps the text too (fail closed)" "$PUB" "${T[@]}" -- \
  "gh api -H 'Accept: application/json' repos/o/r # zorbleflux"
run 2 "closed-text: a prefix assignment keeps the text" "$PUB" "${T[@]}" -- \
  "FOO=1 gh pr list # zorbleflux"
run 2 "closed-text: a swallowed second gh command keeps the text" "$PUB" "${T[@]}" -- \
  "gh pr list; gh pr edit 1 --title zorbleflux"
run 2 "closed-text: a push in the compound still scans what it sends" "$PMSG" "${T[@]}" -- \
  "gh pr list && git push origin main"

# =============================================================================
# Wrapper-invoked gh commands (SYG_GH_WRAPPERS)
# =============================================================================
run 2 "gh wrapper colon write: myops gh:pr-edit --body-file with the term" "$PUB" "${T[@]}" SYG_GH_WRAPPERS=myops -- \
  "myops gh:pr-edit --body-file $TMP/files/body.txt"
assert_out "wrapper write names term #2 in header" present "(#2 in \$SYG_PRIVATE_TERMS_FILE)"
assert_out "wrapper write masks the term as #2" present "[private term #2]"
assert_out "wrapper write names a body file, not its path" present "matched in: a body file."
run 2 "gh wrapper plain write: myops gh pr edit --body-file with the term" "$PUB" "${T[@]}" SYG_GH_WRAPPERS=myops -- \
  "myops gh pr edit --body-file $TMP/files/body.txt"
assert_out "wrapper plain write names term #2 in header" present "(#2 in \$SYG_PRIVATE_TERMS_FILE)"
assert_out "wrapper plain write masks the term as #2" present "[private term #2]"
assert_out "wrapper plain write names a body file, not its path" present "matched in: a body file."
run 0 "gh wrapper colon read: myops gh:pr-view stays silent" "$PUB" "${T[@]}" SYG_GH_WRAPPERS=myops -- \
  "myops gh:pr-view 1 # zorbleflux"
run 0 "gh wrapper opt-in boundary: unset SYG_GH_WRAPPERS leaves myops gh:pr-edit silent" "$PUB" -u SYG_GH_WRAPPERS "${T[@]}" -- \
  "myops gh:pr-edit --body-file $TMP/files/body.txt"
run 2 "gh wrapper plain two-token form without literal gh: myops ci pr edit --body-file" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci pr edit --body-file $TMP/files/body.txt"
assert_out "two-token plain wrapper names a body file" present "matched in: a body file."
run 0 "gh wrapper plain two-token read without literal gh stays silent" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci pr view 1 # zorbleflux"
run 2 "gh wrapper gh:api -F x=@file with the term" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci gh:api repos/x/y -F x=@$TMP/files/body.txt"
assert_out "wrapper gh:api -F names a body file" present "matched in: a body file."
run 2 "gh wrapper gh:api --input file with the term" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci gh:api repos/x/y --input $TMP/files/body.txt"
assert_out "wrapper gh:api --input names a body file" present "matched in: a body file."
run 0 "gh wrapper bypass: own-prefix SYG_ALLOW_PRIVATE_TERM=1 passes" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "SYG_ALLOW_PRIVATE_TERM=1 myops ci pr edit --body-file $TMP/files/body.txt"
run 2 "gh wrapper closed-text: plain VAR= prefix on a read keeps the text" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "FOO=1 myops ci pr list # zorbleflux"
assert_out "wrapper VAR= prefix scans the command text" present "matched in: the command text"
run 2 "gh wrapper repo create --source <repo> --push captures the directory" "$PLAIN" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci repo create me/x --private --source $PMSG --push"
assert_out "wrapper repo create names the commit message by sha only" present "matched in: commit $PMSG_SHA message."
run 2 "gh wrapper intervening word before gh:pr-view forces text scan" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci --quiet gh:pr-view 1 # zorbleflux"
assert_out "wrapper intervening word scans the command text" present "matched in: the command text"
run 0 "gh wrapper anchored plain form: later subcommand-looking word is not a gh command" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci task run unit --body-file $TMP/files/body.txt"
run 2 "gh wrapper colon single-split: gh:repo-set-default scans text" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci gh:repo-set-default o/r # zorbleflux"
run 2 "gh wrapper basename match on argv[0]" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="myops ci" -- \
  "/usr/local/bin/myops ci pr edit --body-file $TMP/files/body.txt"
run 2 "gh wrapper basename match on configured token" "$PUB" "${T[@]}" SYG_GH_WRAPPERS="./bin/myops ci" -- \
  "myops ci pr edit --body-file $TMP/files/body.txt"
assert_out "path-qualified wrapper masks the term as #2" present "[private term #2]"
assert_out "path-qualified wrapper names a body file, not its path" present "matched in: a body file."
run 0 "gh wrapper flag before anchored plain-form operation leaves command unscanned" "$PUB" "${T[@]}" SYG_GH_WRAPPERS=myops -- \
  "myops --verbose pr edit --body-file $TMP/files/body.txt"

# =============================================================================
# A git that does not answer (TASK-305): the guard blocks, it never reads the
# silence as "nothing to check". A PATH-front git shim sleeps (its output and
# stdin closed, so the timeout kill ends the call at once) when "$*" matches
# $SHIM_SLOW, then runs the real git; SYG_HOOK_GIT_TIMEOUT_SECONDS=1 makes each
# call give up after 1 s, the shim sleeps 3. Controls run a REAL git with the
# knob at 3, so a loaded machine cannot time them out.
# =============================================================================
GSHIM="$TMP/gshim"
mkdir -p "$GSHIM"
REAL_GIT=$(command -v git)
printf '#!/bin/bash\n[ -n "${SHIM_LOG:-}" ] && printf "%%s\\n" "$*" >>"$SHIM_LOG"\nif [ -n "${SHIM_SLOW:-}" ] && [[ "$*" =~ $SHIM_SLOW ]]; then sleep "${SHIM_SLEEP:-3}" </dev/null >/dev/null 2>&1; fi\nexec "%s" "$@"\n' \
  "$REAL_GIT" >"$GSHIM/git"
chmod +x "$GSHIM/git"
mkdir -p "$STG/sub"
GT=(SYG_PRIVATE_TERMS_FILE="$TERMS" SYG_HOOK_GIT_TIMEOUT_SECONDS=1 PATH="$GSHIM:$PATH")
GC=(SYG_PRIVATE_TERMS_FILE="$TERMS" SYG_HOOK_GIT_TIMEOUT_SECONDS=3 PATH="$GSHIM:$PATH")
GMSG="git did not answer (a timeout, start failure or signal;"
PCLEAN="$TMP/pclean"; mkrepo "$PCLEAN" true
printf 'plain\nnothing here\n' >"$PCLEAN/doc.md"
git -C "$PCLEAN" add doc.md
git -C "$PCLEAN" commit -q -m "add a clean doc"

run 2 "slow git: public-flag read blocks" "$STG" "${GT[@]}" SHIM_SLOW='config --get seyag.publicRepo' -- \
  "git commit -m x"
assert_out "slow public-flag read: names git not answering" present "$GMSG"
assert_out "slow public-flag read: names the raise knob" present "SYG_HOOK_GIT_TIMEOUT_SECONDS"
assert_out "slow public-flag read: names the hook-limit cap" present "also capped by the hook's own time limit"
run 2 "slow git: diff --cached blocks" "$STG" "${GT[@]}" SHIM_SLOW='diff --cached' -- \
  "git commit -m x"
assert_out "slow diff --cached: names git not answering" present "$GMSG"
run 2 "slow git: log of pushed messages blocks" "$PMSG" "${GT[@]}" SHIM_SLOW='log --format' -- \
  "git push origin main"
assert_out "slow pushed-message log: names git not answering" present "$GMSG"
# Exit level: the term is only in the command text, nothing staged matches. A
# slow alias read reads as no bad alias, the pre-push looks in force and owns
# the same terms, so the commit text is handed to it and nothing is left to
# check: without the record the command exits 0.
run 2 "slow git: alias read where the pre-push is in force blocks" "$PUB" "${GT[@]}" \
  GIT_CONFIG_GLOBAL="$ACTIVE" SHIM_SLOW='--get-regexp' -- "git commit -m 'add zorbleflux'"
assert_out "slow alias read: names git not answering" present "$GMSG"
run 0 "slow git control: the same commit with a fast alias read is handed over" "$PUB" "${GC[@]}" \
  GIT_CONFIG_GLOBAL="$ACTIVE" -- "git commit -m 'add zorbleflux'"
# shell_state's toplevel read of a `cd` target (the payload cwd is not public,
# so no other read can block first). The pattern is anchored to shell_state's
# argv (`-C <dir> rev-parse --show-toplevel`, no `-c diff.` options, which
# commit_diff's own toplevel call carries) and to that one directory.
run 2 "slow git: toplevel read of a cd target blocks" "$PRIV" "${GT[@]}" \
  SHIM_SLOW="^-C $STG/sub rev-parse --show-toplevel\$" -- "cd $STG/sub && cd \$(git rev-parse --show-toplevel) && git commit -m x"
assert_out "slow show-toplevel: names git not answering" present "$GMSG"
# `git log -p` of pushed commits: unbounded unarmed; the timer gives it the
# knob's limit. The pushed commit is clean, so a read that finishes passes.
run 2 "slow git: log -p of a clean pushed commit times out and blocks" "$PCLEAN" "${GT[@]}" SHIM_SLOW='log -p' -- \
  "git push origin main"
assert_out "slow log -p: names git not answering" present "$GMSG"
run 0 "slow git control: log -p of a clean pushed commit, fast git, passes" "$PCLEAN" "${GC[@]}" -- \
  "git push origin main"
# The message names git subcommand words only, never user text.
assert_out "slow git message carries no term text" absent "zorbleflux"

# ONE DEADLINE: the knob (600) is above the hook's own limit (6 s, so the budget
# is 3 s) and the shim sleeps 60 s. Every git call is capped by the time left in
# the budget, so a slow call is recorded and the block comes before the hook's
# own kill (which reads as allow). Exit 2 with the message is the proof; the 30 s
# elapsed bound only backstops a git that is never cut.
elapsed_lt() { # elapsed_lt <label> <start SECONDS> <max seconds>
  local took=$((SECONDS - $2))
  if [ "$took" -lt "$3" ]; then
    printf 'PASS  (elapsed)  %s: %ds, under %d s\n' "$1" "$took" "$3"
  else
    printf 'FAIL  (elapsed)  %s: %ds, expected under %d s\n' "$1" "$took" "$3"
    FAILURES=$((FAILURES + 1))
  fi
}
DT=(SYG_PRIVATE_TERMS_FILE="$TERMS" SYG_HOOK_TIMEOUT_SECONDS=6 SYG_HOOK_GIT_TIMEOUT_SECONDS=600 PATH="$GSHIM:$PATH" SHIM_SLEEP=60)
T0=$SECONDS
run 2 "deadline: knob 600 over a 6 s hook limit, a slow diff --cached blocks" "$STG" "${DT[@]}" \
  SHIM_SLOW='diff --cached' -- "git commit -m x"
elapsed_lt "deadline: diff --cached" "$T0" 30
# The git deadline and the alarm both fall at the budget, so which of the two blocks
# is a race (the alarm has won on every run so far); either message blocks.
assert_out "deadline: blocked, not let through" present "blocked so the command does not run unchecked"
# `git log -p` read in the middle when the deadline fires: the git is killed at
# once (its whole process group), not waited for, so the block is not delayed
# past the hook's kill.
T0=$SECONDS
run 2 "deadline: a slow log -p cut short by the deadline blocks inside the limit" "$PCLEAN" "${DT[@]}" \
  SHIM_SLOW='log -p' -- "git push origin main"
elapsed_lt "deadline: log -p" "$T0" 30

# Controls: a fast git is unchanged, with the knob set.
run 2 "slow git control: no slow pattern, the staged term still blocks as a term" "$STG" "${GC[@]}" -- \
  "git commit -m x"
assert_out "control: the staged lines matched" present "matched in: staged lines"
assert_out "control: git did not answer is absent" absent "$GMSG"
run 0 "slow git control: knob 3, fast git, commit in an unset-config repo is silent" "$PRIV" "${GC[@]}" -- \
  "git commit -m x"
run 0 "slow git control: knob 3, fast git, push from an unset-config repo is silent" "$PRIV" "${GC[@]}" -- \
  "git push origin main"
run 0 "slow git control: git status starts no git work (prefilter)" "$STG" "${GT[@]}" SHIM_SLOW='.' -- \
  "git status"

# SYG_HOOK_GIT_TIMEOUT_SECONDS: unarmed, the knob is ignored (every other
# consumer of the libs keeps its own limit); armed, a positive plain number up
# to 600 (int or decimal) is the per-call limit and anything else keeps the
# call's own default.
GT_PY='import os
import sys
sys.path.insert(0, sys.argv[1])
import git_unanswered as g
os.environ["SYG_HOOK_GIT_TIMEOUT_SECONDS"] = "1"
print("unarmed:1", g.timeout(10))
g.arm()
for v in sys.argv[2:]:
    if v == "UNSET":
        os.environ.pop("SYG_HOOK_GIT_TIMEOUT_SECONDS", None)
    else:
        os.environ["SYG_HOOK_GIT_TIMEOUT_SECONDS"] = v
    print(v, g.timeout(10))'
GT_OUT=$(python3 -I -B -c "$GT_PY" "$SCRIPT_DIR/lib" UNSET 1 2.5 600 abc 0 -3 601 nan inf 1e2 2>"$TMP/gt-err")
gt_row() { # gt_row <input> <expected result>
  if grep -qFx -- "$1 $2" <<<"$GT_OUT"; then
    printf 'PASS  (git timeout knob)  %s -> %s\n' "$1" "$2"
  else
    printf 'FAIL  (git timeout knob)  %s: expected %s\n' "$1" "$2"
    sed 's/^/      /' "$TMP/gt-err"
    FAILURES=$((FAILURES + 1))
  fi
}
GD_PY='import os
import sys
sys.path.insert(0, sys.argv[1])
import git_unanswered as g
os.environ["SYG_HOOK_GIT_TIMEOUT_SECONDS"] = "600"
g.arm(2)
print("budget2:knob600", g.timeout(10) <= 2, g.remaining() <= 2, g.spent())
g.arm(0)
print("budget0", g.remaining() <= 0, g.spent(), g.timeout(10) <= 0)
g.arm()
print("nobudget", g.remaining(), g.spent(), g.timeout(10))
g.reset()
print("unarmed", g.remaining(), g.spent(), g.timeout(10))'
GD_OUT=$(python3 -I -B -c "$GD_PY" "$SCRIPT_DIR/lib" 2>"$TMP/gd-err")
gd_row() { # gd_row <name> <expected rest of the row>
  if grep -qFx -- "$1 $2" <<<"$GD_OUT"; then
    printf 'PASS  (git deadline)  %s -> %s\n' "$1" "$2"
  else
    printf 'FAIL  (git deadline)  %s: expected %s\n' "$1" "$2"
    sed 's/^/      /' "$TMP/gd-err"
    FAILURES=$((FAILURES + 1))
  fi
}
gd_row budget2:knob600 "True True False"
gd_row budget0 "True True True"
gd_row nobudget "None False 600.0"
gd_row unarmed "None False 10"
gt_row unarmed:1 10
gt_row UNSET 10
gt_row 1 1.0
gt_row 2.5 2.5
gt_row 600 600.0
gt_row abc 10
gt_row 0 10
gt_row -3 10
gt_row 601 10
gt_row nan 10
gt_row inf 10
gt_row 1e2 10

# _repo_probe(d) from prepush_state: (is a repo, inside a work tree), one row per directory kind.
RP_BARE="$TMP/rp-bare.git"
git init -q --bare "$RP_BARE"
RP_WT="$TMP/rp-wt"
git init -q "$RP_WT"
RP_NONE="$TMP/rp-none"
mkdir -p "$RP_NONE"
RP_PY='import sys
sys.path.insert(0, sys.argv[1])
from prepush_state import _repo_probe
for d in sys.argv[2:]:
    print(*_repo_probe(d))'
RP_OUT=$(python3 -I -B -c "$RP_PY" "$SCRIPT_DIR/lib" "$RP_BARE" "$RP_WT/.git" "$RP_WT" "$RP_NONE" 2>"$TMP/rp-err")
rp_row() { # rp_row <row number> <label> <expected "True False" text>
  local got
  got=$(sed -n "${1}p" <<<"$RP_OUT")
  if [ "$got" = "$3" ]; then
    printf 'PASS  (repo probe)  %s: (%s)\n' "$2" "$3"
  else
    printf 'FAIL  (repo probe)  %s: got "(%s)", expected "(%s)"\n' "$2" "$got" "$3"
    sed 's/^/      /' "$TMP/rp-err"
    FAILURES=$((FAILURES + 1))
  fi
}
rp_row 1 "a bare repo" "True False"
rp_row 2 "a repo's .git dir" "True False"
rp_row 3 "a work tree" "True True"
rp_row 4 "a non-repo directory" "False False"

# =============================================================================
# except Exception propagation (#517 low 4, R3 c) & unarmed _log_patch (#517 low 2)
# =============================================================================
EXC_DIR="$TMP/exc_copy"
mkdir -p "$EXC_DIR/lib"
cp "$HOOK" "$EXC_DIR/private-term-guard.sh"
cp "$SCRIPT_DIR"/lib/*.py "$EXC_DIR/lib/"
cat >"$EXC_DIR/lib/outbound.py" <<'PYEOF'
import os
import git_unanswered

COMMAND_TEXT_LABEL = "the command text"

def prepush_bypasses(*_a, **_kw):
    return []

def bypass_block_message(*_a, **_kw):
    return ""

def outbound_items(*_a, **_kw):
    if os.environ.get("SHIM_RECORD") == "1":
        git_unanswered.note(["git", "diff"])
    raise RuntimeError("injected")
PYEOF
ORIG_HOOK="$HOOK"
HOOK="$EXC_DIR/private-term-guard.sh"
run 2 "except Exception with non-empty git record blocks on git did not answer" "$PUB" \
  SYG_PRIVATE_TERMS_FILE="$TERMS" SHIM_RECORD=1 -- "git commit -m clean"
assert_out "except Exception (non-empty record): names git did not answer" present "git did not answer"
assert_out "except Exception (non-empty record): names diff" present "diff"
run 1 "except Exception with empty git record propagates non-zero exit (1)" "$PUB" \
  SYG_PRIVATE_TERMS_FILE="$TERMS" SHIM_RECORD=0 -- "git commit -m clean"
HOOK="$ORIG_HOOK"

# Unarmed commit_diff._log_patch: a fake git that writes a small patch, closes
# stdout (EOF), then sleeps 60 s must return under 30 s and leave git_unanswered empty.
UNARMED_BIN="$TMP/unarmed_git"
mkdir -p "$UNARMED_BIN"
cat >"$UNARMED_BIN/git" <<'EOF'
#!/bin/bash
printf '\x01abc1234\x02sub\ndiff --git a/f b/f\n+++ b/f\n@@ -0,0 +1 @@\n+hello\n'
exec >&-
exec sleep 60
EOF
chmod +x "$UNARMED_BIN/git"
LP_OUT=$(PATH="$UNARMED_BIN:$PATH" python3 -I -B -c '
import sys, time
sys.path.insert(0, sys.argv[1])
import commit_diff, git_unanswered
git_unanswered.reset()
t0 = time.monotonic()
patch = commit_diff._log_patch(sys.argv[2], "HEAD")
elapsed = time.monotonic() - t0
print("OK" if ("+hello" in patch and elapsed < 30 and not git_unanswered.unanswered())
      else f"BAD elapsed={elapsed:.2f}s unanswered={git_unanswered.unanswered()} patch={patch!r}")
' "$SCRIPT_DIR/lib" "$PUB" 2>&1)
if [ "$LP_OUT" = OK ]; then
  printf 'PASS  (unarmed _log_patch)  returned patch under 30 s without post-EOF wait and empty git_unanswered\n'
else
  printf 'FAIL  (unarmed _log_patch)  %s\n' "$LP_OUT"
  FAILURES=$((FAILURES + 1))
fi

# =============================================================================
# Home-dir path wrappers (TASK-359): exempt ONLY the $HOME prefix inside the
# directory argument of command-position `cd` and global `git -C` when scanning
# "the command text"; every other position and item kind stays untouched.
# =============================================================================
FAKE_HOME="$TMP/zorbleflux-home"
mkrepo "$FAKE_HOME/pub" true
mkrepo "$FAKE_HOME/quennith varr" true
mkrepo "$TMP/zorbleflux-home-extra/pub" true
FH=(SYG_PRIVATE_TERMS_FILE="$TERMS" HOME="$FAKE_HOME")

# Must PASS (exit 0) — exempt cd / git -C home-dir wrappers:
run 0 "home wrapper: unquoted cd \$FAKE_HOME/pub && gh pr create" "$PLAIN" "${FH[@]}" -- \
  "cd $FAKE_HOME/pub && gh pr create --title clean --body clean"
run 0 "home wrapper: double-quoted cd \"\$FAKE_HOME/pub\" && gh pr create" "$PLAIN" "${FH[@]}" -- \
  "cd \"$FAKE_HOME/pub\" && gh pr create --title \"clean\" --body \"clean\""
run 0 "home wrapper: single-quoted cd '\$FAKE_HOME/pub' && gh pr create" "$PLAIN" "${FH[@]}" -- \
  "cd '$FAKE_HOME/pub' && gh pr create --title 'clean' --body 'clean'"
run 0 "home wrapper: cd -- \"\$FAKE_HOME/pub\" && gh pr create" "$PLAIN" "${FH[@]}" -- \
  "cd -- \"$FAKE_HOME/pub\" && gh pr create --title \"clean\""
run 0 "home wrapper: cd -P \"\$FAKE_HOME/pub\" && gh pr create" "$PLAIN" "${FH[@]}" -- \
  "cd -P \"$FAKE_HOME/pub\" && gh pr create --title \"clean\""
run 0 "home wrapper: subshell (cd \"\$FAKE_HOME/pub\" && git commit)" "$PLAIN" "${FH[@]}" -- \
  "(cd \"$FAKE_HOME/pub\" && git commit --allow-empty -m \"clean\")"
run 0 "home wrapper: git -C \"\$FAKE_HOME/pub\" commit" "$PLAIN" "${FH[@]}" -- \
  "git -C \"$FAKE_HOME/pub\" commit --allow-empty -m \"clean\""
run 0 "home wrapper: attached git -C\"\$FAKE_HOME/pub\" commit" "$PLAIN" "${FH[@]}" -- \
  "git -C\"$FAKE_HOME/pub\" commit --allow-empty -m \"clean\""
run 0 "home wrapper: single-quoted git -C '\$FAKE_HOME/pub' commit" "$PLAIN" "${FH[@]}" -- \
  "git -C '$FAKE_HOME/pub' commit --allow-empty -m 'clean'"
run 0 "home wrapper: git --no-pager -C \"\$FAKE_HOME/pub\" commit" "$PLAIN" "${FH[@]}" -- \
  "git --no-pager -C \"$FAKE_HOME/pub\" commit --allow-empty -m \"clean\""
run 0 "home wrapper: exact == HOME boundary on cd + git -C" "$PLAIN" "${FH[@]}" -- \
  "cd \"$FAKE_HOME\" && git -C \"$FAKE_HOME/pub\" commit --allow-empty -m \"clean\""
run 0 "home wrapper: builtin cd \"\$FAKE_HOME/pub\"" "$PLAIN" "${FH[@]}" -- \
  "builtin cd \"$FAKE_HOME/pub\" && gh pr create --title \"clean\""
run 0 "home wrapper: command git -C \"\$FAKE_HOME/pub\"" "$PLAIN" "${FH[@]}" -- \
  "command git -C \"$FAKE_HOME/pub\" commit --allow-empty -m \"clean\""
HEREDOC_OK=$(printf 'cd "%s/pub" && gh pr create --title "clean" --body "$(cat <<'\''EOF'\''\nit'\''s a "clean" body\nEOF\n)"' "$FAKE_HOME")
run 0 "home wrapper: cd + quoted heredoc body inside \$() passes" "$PLAIN" "${FH[@]}" -- \
  "$HEREDOC_OK"

# Must BLOCK (exit 2) — negative/security pins (zero bypasses):
run 2 "home wrapper pin: cd inside quoted --body blocks" "$PUB" "${FH[@]}" -- \
  "gh pr create --title \"fix\" --body \"run: cd $FAKE_HOME/pub && make\""
run 2 "home wrapper pin: cd inside git commit -m blocks" "$PUB" "${FH[@]}" -- \
  "git commit --allow-empty -m \"cd $FAKE_HOME/pub\""
run 2 "home wrapper pin: git -C inside git commit -m blocks" "$PUB" "${FH[@]}" -- \
  "git commit --allow-empty -m \"git -C $FAKE_HOME/pub\""
HEREDOC_LEAK=$(printf 'gh pr create --title "clean" --body "$(cat <<'\''EOF'\''\ncd %s/pub\nEOF\n)"' "$FAKE_HOME")
run 2 "home wrapper pin: cd inside heredoc body in \$() blocks" "$PUB" "${FH[@]}" -- \
  "$HEREDOC_LEAK"
HEREDOC_TOP=$(printf 'cat <<'\''EOF'\'' && gh pr create --title "clean"\ncd %s/pub\nEOF' "$FAKE_HOME")
run 2 "home wrapper pin: cd inside top-level heredoc body blocks" "$PUB" "${FH[@]}" -- \
  "$HEREDOC_TOP"
HEREDOC_CROSS_CMDSUB=$(printf 'gh pr create --title "clean" --body "$(cat <<EOF)"\ncd %s/pub\nEOF' "$FAKE_HOME")
run 2 "home wrapper pin: heredoc opened inside \$() and closed after ) blocks" "$PUB" "${FH[@]}" -- \
  "$HEREDOC_CROSS_CMDSUB"
HEREDOC_CROSS_PROCSUB=$(printf 'gh pr create --title "clean" --body-file <(cat <<EOF)\ncd %s/pub\nEOF' "$FAKE_HOME")
run 2 "home wrapper pin: heredoc opened inside <() and closed after ) blocks" "$PUB" "${FH[@]}" -- \
  "$HEREDOC_CROSS_PROCSUB"
run 2 "home wrapper pin: cd scrubbed, --title mention still blocks" "$PLAIN" "${FH[@]}" -- \
  "cd \"$FAKE_HOME/pub\" && gh pr create --title \"mentions $FAKE_HOME/pub\""
run 2 "home wrapper pin: private term after \$HOME/ in cd path blocks" "$PLAIN" "${FH[@]}" -- \
  "cd \"$FAKE_HOME/quennith varr\" && gh pr create --title \"clean\""
assert_out "term after \$HOME/ in cd reports term #1" present "[private term #1]"
run 2 "home wrapper pin: private term after \$HOME/ in pushd path blocks" "$PLAIN" "${FH[@]}" -- \
  "pushd \"$FAKE_HOME/quennith varr\" && gh pr create --title \"clean\""
run 2 "home wrapper pin: private term after \$HOME/ in git -C path blocks" "$PLAIN" "${FH[@]}" -- \
  "git -C \"$FAKE_HOME/quennith varr\" commit --allow-empty -m \"clean\""
assert_out "term after \$HOME/ in git -C reports term #1" present "[private term #1]"
run 2 "home wrapper pin: \$FAKE_HOME-extra boundary miss blocks" "$PLAIN" "${FH[@]}" -- \
  "cd \"$TMP/zorbleflux-home-extra/pub\" && gh pr create --title \"clean\""
run 2 "home wrapper pin: -C after git commit subcommand blocks" "$PUB" "${FH[@]}" -- \
  "git commit --allow-empty -C \"$FAKE_HOME/pub\" -m \"clean\""
run 2 "home wrapper pin: bash \$FAKE_HOME/script.sh blocks" "$PUB" "${FH[@]}" -- \
  "bash \"$FAKE_HOME/script.sh\" && gh pr create --title \"clean\""
run 2 "home wrapper pin: git -c user.name=\$FAKE_HOME blocks" "$PUB" "${FH[@]}" -- \
  "git -c user.name=\"$FAKE_HOME\" commit --allow-empty -m \"clean\""
run 2 "home wrapper pin: unterminated quote fails closed and blocks" "$PLAIN" "${FH[@]}" -- \
  "cd \"$FAKE_HOME/pub\" && gh pr create --title \"unclosed"
FLOOR_TERMS="$TMP/floor-terms.txt"
printf '%s\n' '/tmp/pub-floor' '^cd /' >"$FLOOR_TERMS"
run 2 "home wrapper pin: HOME=/tmp (count('/') < 2) does not scrub" "$PUB" \
  SYG_PRIVATE_TERMS_FILE="$FLOOR_TERMS" HOME="/tmp" -- \
  "cd /tmp/pub-floor && gh pr create --title clean"
run 2 "home wrapper pin: HOME=/ (count('/') < 2) does not scrub" "$PUB" \
  SYG_PRIVATE_TERMS_FILE="$FLOOR_TERMS" HOME="/" -- \
  "cd /tmp/pub-floor && gh pr create --title clean"
run 2 "home wrapper pin: push refspec with private term blocks even with git -C \$FAKE_HOME/pub" "$PLAIN" "${FH[@]}" -- \
  "git -C \"$FAKE_HOME/pub\" push origin HEAD:refs/heads/zorbleflux"
run 2 "home wrapper pin: cd in comment blocks" "$PUB" "${FH[@]}" -- \
  "gh pr create --title clean # cd $FAKE_HOME/pub"
run 2 "home wrapper pin: cd inside unquoted \$() blocks" "$PUB" "${FH[@]}" -- \
  "gh pr create --title clean --body \$(cd $FAKE_HOME/pub && echo hi)"
run 2 "home wrapper pin: cd inside backticks blocks" "$PUB" "${FH[@]}" -- \
  "gh pr create --title clean --body \`cd $FAKE_HOME/pub && echo hi\`"
run 2 "home wrapper pin: VAR=\$FAKE_HOME/pub assignment blocks" "$PUB" "${FH[@]}" -- \
  "W=\"$FAKE_HOME/pub\" gh pr create --title clean"
run 2 "home wrapper pin: cd < \$FAKE_HOME/pub redirection blocks" "$PUB" "${FH[@]}" -- \
  "cd < \"$FAKE_HOME/pub\" && gh pr create --title clean"

# Unit checks on scrub_home_path_wrappers for subtle lexer edge cases.
HW_OUT=$(python3 -I -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from private_terms import scrub_home_path_wrappers as scrub
H = "/tmp/zorbleflux-home"
cases = [
    ("floor /", "cd /x", "/", "cd /x"),
    ("floor /tmp", "cd /tmp/x", "/tmp", "cd /tmp/x"),
    ("trailing slash home", f"cd {H}/pub", H + "/", "cd ~/pub"),
    ("heredoc <<- tab strip", f"cat <<-EOF\n\tcd {H}/pub\n\tEOF\ncd {H}/pub", H,
     f"cat <<-EOF\n\tcd {H}/pub\n\tEOF\ncd ~/pub"),
    ("here-string <<< not heredoc", f"cat <<< EOF\ncd {H}/pub", H,
     "cat <<< EOF\ncd ~/pub"),
    ("case inside $() does not leak", f"echo $(case x in a) cd {H}/pub ;; esac)", H,
     f"echo $(case x in a) cd {H}/pub ;; esac)"),
    ("case at top level", f"case x in a) cd {H}/pub ;; esac", H,
     "case x in a) cd ~/pub ;; esac"),
    ("git -- stops global opts", f"git -- -C {H}/pub commit", H,
     f"git -- -C {H}/pub commit"),
    ("git -C attached unquoted", f"git -C{H}/pub commit", H,
     "git -C~/pub commit"),
    ("cd 2nd arg untouched", f"cd {H}/a {H}/b", H,
     f"cd ~/a {H}/b"),
    ("heredoc crossing $) fails closed", f"gh pr create --body \"$(cat <<EOF)\"\ncd {H}/pub\nEOF", H,
     f"gh pr create --body \"$(cat <<EOF)\"\ncd {H}/pub\nEOF"),
    ("heredoc crossing <() fails closed", f"gh pr create --body-file <(cat <<EOF)\ncd {H}/pub\nEOF", H,
     f"gh pr create --body-file <(cat <<EOF)\ncd {H}/pub\nEOF"),
    ("deep nesting fails closed on RecursionError",
     f"cd {H}/pub && echo " + "$(" * 1500 + "x" + ")" * 1500, H,
     f"cd {H}/pub && echo " + "$(" * 1500 + "x" + ")" * 1500),
    ("keyword prefix if", f"if cd {H}/pub; then :; fi", H,
     f"if cd ~/pub; then :; fi"),
    ("keyword prefix then", f"if :; then cd {H}/pub; fi", H,
     f"if :; then cd ~/pub; fi"),
    ("keyword prefix do", f"while :; do cd {H}/pub; done", H,
     f"while :; do cd ~/pub; done"),
    ("keyword prefix !", f"! cd {H}/pub", H, f"! cd ~/pub"),
    ("keyword prefix time", f"time cd {H}/pub", H, f"time cd ~/pub"),
    ("keyword prefix time -p", f"time -p cd {H}/pub", H, f"time -p cd ~/pub"),
    ("keyword prefix brace", f"{{ cd {H}/pub; }}", H, f"{{ cd ~/pub; }}"),
    ("leading assignment VAR=x cd", f"VAR=x cd {H}/pub", H,
     f"VAR=x cd ~/pub"),
    ("exec cd", f"exec cd {H}/pub", H, f"exec cd ~/pub"),
    ("exec -a name cd", f"exec -a myname cd {H}/pub", H,
     f"exec -a myname cd ~/pub"),
    ("command -v cd is a lookup: no scrub", f"command -v cd {H}/pub", H,
     f"command -v cd {H}/pub"),
    ("cd -e in option skip set", f"cd -e {H}/pub", H, f"cd -e ~/pub"),
    ("cd -@ in option skip set", f"cd -@ {H}/pub", H, f"cd -@ ~/pub"),
    ("cd after a pipeline", f"echo hi | cd {H}/pub", H, f"echo hi | cd ~/pub"),
    ("git --git-dir space form, later -C", f"git --git-dir /tmp/xrepo -C {H}/pub commit", H,
     "git --git-dir /tmp/xrepo -C ~/pub commit"),
    ("partly quoted $HOME is a substitution: no scrub", "cd \"$HOME\"/pub", H,
     "cd \"$HOME\"/pub"),
    ("pushd scrubs dir arg", f"pushd {H}/pub", H, "pushd ~/pub"),
    ("pushd -n still scrubs dir arg", f"pushd -n {H}/pub", H,
     "pushd -n ~/pub"),
    ("pushd -N rotate operand untouched", "pushd -1", H, "pushd -1"),
    ("pushd +N rotate operand untouched", "pushd +1", H, "pushd +1"),
]
bad = []
for name, cmd, home, want in cases:
    got = scrub(cmd, home=home)
    if got != want:
        bad.append(f"{name}: got {got!r}, want {want!r}")
doc = scrub.__doc__ or ""
if "pre-push" in doc:
    bad.append("docstring: false pre-push standalone-import clause still present")
print("OK" if not bad else "; ".join(bad))
' "$SCRIPT_DIR/lib" 2>&1)
if [ "$HW_OUT" = OK ]; then
  printf 'PASS  (home wrapper unit)  all subtle lexer edge cases matched\n'
else
  printf 'FAIL  (home wrapper unit)  %s\n' "$HW_OUT"
  FAILURES=$((FAILURES + 1))
fi

if [ "$FAILURES" -ne 0 ]; then
  printf '\n%d probe case(s) FAILED\n' "$FAILURES"
  exit 1
fi
printf '\nall private-term-guard probe cases passed\n'
