#!/bin/bash
# Fixture check for force-push-guard.sh — run after ANY edit to the hook or lib/force_push.py.
# Builds hermetic throwaway repos under mktemp -d, feeds PreToolUse JSON payloads on
# stdin, and pins: an ask (exit 0, one JSON object on stdout, empty stderr), a pass
# (exit 0, empty stdout and stderr), the allow-list and default-branch rules, the
# temp-root excusal (and its test seam), and the SYG_DISABLE=force-push bypass
# through run.sh.
#
# Usage: hooks/force-push-guard.probe.sh   (from anywhere)

set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
unset SYG_DISABLE SYG_ENABLE SYG_PROFILE SYG_FORCE_PUSH_ALLOW SYG_FORCE_PUSH_ALLOW_MODE SYG_FP_TEMP_ROOTS_OVERRIDE

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/force-push-guard.sh"
RUN="$SCRIPT_DIR/run.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'chmod -R u+w "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
export XDG_CACHE_HOME="$TMP/xdg-cache"

GIT=(git -c user.name=t -c user.email=t@example.invalid)
mkrepo() { # <dir> <branch>
  mkdir -p "$1"
  git -C "$1" init -q -b "$2" >/dev/null 2>&1 || { git -C "$1" init -q; git -C "$1" symbolic-ref HEAD "refs/heads/$2"; }
  "${GIT[@]}" -C "$1" commit -q --allow-empty -m init
}

REPO="$TMP/repo"         # on branch feat/x, no origin/HEAD (default falls back to main and master)
mkrepo "$REPO" feat/x
DETACHED="$TMP/detached" # detached HEAD
mkrepo "$DETACHED" main
git -C "$DETACHED" checkout -q --detach >/dev/null 2>&1
TRUNK="$TMP/trunk"       # origin/HEAD -> origin/trunk
mkrepo "$TRUNK" feat/x
sha=$(git -C "$TRUNK" rev-parse HEAD)
git -C "$TRUNK" update-ref refs/remotes/origin/trunk "$sha"
git -C "$TRUNK" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
SHA=$(git -C "$REPO" rev-parse HEAD)
mkup() { # <name>: <name>.git bare + <name> on feat/x, pushed with upstream origin/feat/x
  git init -q --bare "$TMP/$1.git" >/dev/null 2>&1
  mkrepo "$TMP/$1" feat/x
  git -C "$TMP/$1" remote add origin "$TMP/$1.git"
  git -C "$TMP/$1" push -q -u origin feat/x >/dev/null 2>&1
}
UPREPO="$TMP/uprepo"    # upstream origin/feat/x
mkup uprepo
UPREPO2="$TMP/uprepo2"  # remote.origin.push sends feat/x to main
mkup uprepo2
git -C "$UPREPO2" config remote.origin.push refs/heads/feat/x:refs/heads/main
git -C "$UPREPO2" update-ref refs/remotes/origin/main "$(git -C "$UPREPO2" rev-parse HEAD)"  # @{push} needs the tracking ref
UPREPO3="$TMP/uprepo3"  # push.default=matching
mkup uprepo3
git -C "$UPREPO3" config push.default matching

fail=0
SEAM_UNSET=0
OUT="" ERR="" RC=0
ERRF="$TMP/stderr"

payload() { # <cwd> <command>
  jq -cn --arg c "$2" --arg d "$1" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d, session_id: "fp-probe"}'
}

# run_hook <payload> [VAR=val...]: sets OUT, ERR, RC. The temp-root seam is empty
# (no temp roots) unless SEAM_UNSET=1.
run_hook() {
  local pl=$1
  shift
  if [ "$SEAM_UNSET" = 1 ]; then
    OUT=$(printf '%s' "$pl" | env -u SYG_FP_TEMP_ROOTS_OVERRIDE "$@" bash "$HOOK" 2>"$ERRF")
  else
    OUT=$(printf '%s' "$pl" | env SYG_FP_TEMP_ROOTS_OVERRIDE= "$@" bash "$HOOK" 2>"$ERRF")
  fi
  RC=$?
  ERR=$(cat "$ERRF")
}

# ask <label> <cwd> <command> [VAR=val...]: one ask object, shape pinned.
ask() {
  local label=$1 cwd=$2 cmd=$3
  shift 3
  run_hook "$(payload "$cwd" "$cmd")" "$@"
  if [ "$RC" != 0 ] || [ -n "$ERR" ]; then
    echo "FAIL [$label]: rc=$RC stderr=$ERR"
    fail=1
  elif ! jq -e '
      (keys == ["hookSpecificOutput"])
      and (.hookSpecificOutput | keys == ["hookEventName", "permissionDecision", "permissionDecisionReason"])
      and .hookSpecificOutput.hookEventName == "PreToolUse"
      and .hookSpecificOutput.permissionDecision == "ask"
      and (.hookSpecificOutput.permissionDecisionReason | startswith("FORCE-PUSH GUARD"))
    ' >/dev/null 2>&1 <<<"$OUT" || [ "$(wc -l <<<"$OUT")" != 1 ]; then
    echo "FAIL [$label]: no exact ask JSON on stdout: $OUT"
    fail=1
  else
    echo "ok   [$label]: ask"
  fi
}

# pass <label> <cwd> <command> [VAR=val...]: silent exit 0.
pass() {
  local label=$1 cwd=$2 cmd=$3
  shift 3
  run_hook "$(payload "$cwd" "$cmd")" "$@"
  if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; then
    echo "ok   [$label]: pass"
  else
    echo "FAIL [$label]: rc=$RC stdout=$OUT stderr=$ERR"
    fail=1
  fi
}

# reason_has <label> <text>: the last ask reason contains text.
reason_has() {
  local r
  r=$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$OUT")
  if grep -qF -- "$2" <<<"$r"; then
    echo "ok   [$1]: reason names '$2'"
  else
    echo "FAIL [$1]: reason does not name '$2': $OUT"
    fail=1
  fi
}
reason_lacks() {
  local r
  r=$(jq -r '.hookSpecificOutput.permissionDecisionReason' <<<"$OUT")
  if grep -qF -- "$2" <<<"$r"; then
    echo "FAIL [$1]: reason names '$2': $OUT"
    fail=1
  else
    echo "ok   [$1]: reason omits '$2'"
  fi
}

# 1. Forcing shapes ask.
ask "1a git push --force origin b" "$REPO" "git push --force origin b"
ask "1b git push -f origin b" "$REPO" "git push -f origin b"
ask "1c -fu bundle" "$REPO" "git push -fu origin b"
ask "1d -uf bundle" "$REPO" "git push -uf origin b"
ask "1e +b refspec" "$REPO" "git push origin +b"
ask "1f --force-with-lease" "$REPO" "git push --force-with-lease origin b"
ask "1g --force-with-lease=b:sha" "$REPO" "git push --force-with-lease=b:$SHA origin b"
ask "1h bare --force-with-lease (no refspec)" "$REPO" "git push --force-with-lease"
ask "1i chained cd && true && push <sha>:refs/heads/b" "$TMP" "cd $REPO && true && git push --force origin $SHA:refs/heads/b"
ask "1j git -C repo push --force" "$TMP" "git -C $REPO push --force"
ask "1k +refs/heads refspec" "$REPO" "git push origin +HEAD:refs/heads/b"
ask "1l -f after --no-force-with-lease" "$REPO" "git push --no-force-with-lease -f origin b"
ask "1m lease after --no-force-with-lease" "$REPO" "git push --no-force-with-lease --force-with-lease origin b"
ask "1n push inside bash -c" "$REPO" "bash -c 'git push --force origin b'"
ask "1o push with option value first" "$REPO" "git push -o ci.skip --force origin b"
ask "1p attached -o value holding n is not dry-run" "$REPO" "git push -f -onotify origin b"
ask "1q bundle ending in o consumes the next word" "$REPO" "git push -fo ci.skip origin b"
ask "1r --no-force before -f still forces" "$REPO" "git push --no-force -f origin b"
ask "1s --no-force does not cancel a lease" "$REPO" "git push --force-with-lease --no-force origin b"
ask "1t --mirror with -f" "$REPO" "git push --mirror -f origin"

# >64 KiB command: the judge's fd 3 is fed from a temp file (a pipe would block
# past the 64 KiB buffer once the judge reads it at import); the ask verdict
# survives any command size.
BIGPAD=$(printf 'x%.0s' $(seq 1 73623))
ask "1u 73 KB command still asks" "$REPO" "$BIGPAD; git push -f origin b"

# 2. Ask JSON content: first hit only, destinations named.
ask "2a two pushes" "$REPO" "git push --force origin first-b && git push --force origin second-b"
reason_has "2a first hit named" "first-b"
reason_lacks "2a second hit not named" "second-b"
ask "2b refs/heads prefix stripped" "$REPO" "git push --force origin HEAD:refs/heads/dst-b"
reason_has "2b destination" "rewrites remote history on dst-b."
ask "2c no refspec names the upstream branch" "$UPREPO" "git push --force"
reason_has "2c current branch" "on feat/x."
ask "2d detached HEAD, no refspec" "$DETACHED" "git push --force"
reason_has "2d unresolved" "an unresolved branch"
ask "2e label is capped at 160 chars" "$REPO" "git push --force origin $(printf 'x%.0s' $(seq 1 300))"
reason_has "2e label cut at 160 chars (24 of command + 136 x)" "origin $(printf 'x%.0s' $(seq 1 136))' rewrites"
ask "2f no upstream, no refspec" "$REPO" "git push --force"
reason_has "2f unresolved" "an unresolved branch"
ask "2g remote.origin.push sends feat/x to main" "$UPREPO2" "git push --force" SYG_FORCE_PUSH_ALLOW='feat/*'
reason_has "2g destination" "on main."
ask "2h push.default=matching is unresolved" "$UPREPO3" "git push --force" SYG_FORCE_PUSH_ALLOW='*'
ask "2i a remote that is not the push remote" "$UPREPO" "git push --force fork" SYG_FORCE_PUSH_ALLOW='feat/*'

# 3. Not forcing, or not a git push.
pass "3a plain git push origin b" "$REPO" "git push origin b"
pass "3b --dry-run" "$REPO" "git push --force --dry-run origin b"
pass "3c -n" "$REPO" "git push -f -n origin b"
pass "3d --force-if-includes alone" "$REPO" "git push --force-if-includes origin b"
pass "3e lease cancelled by a later --no-force-with-lease" "$REPO" "git push --force-with-lease origin b --no-force-with-lease"
pass "3f fixup-push" "$REPO" "fixup-push --force-with-lease origin b"
pass "3g push word inside an echo string" "$REPO" "echo 'git push --force origin b'"
pass "3h git commit message naming a force push" "$REPO" "git commit -m 'git push --force origin b'"
pass "3i git status (no push)" "$REPO" "git status"
pass "3j -u push" "$REPO" "git push -u origin b"
pass "3k attached -o value holding f does not force" "$REPO" "git push -oforce=1 origin b"
pass "3l --no-force after -f cancels it" "$REPO" "git push -f --no-force origin b"
pass "3m --delete" "$REPO" "git push --delete origin b"
pass "3n -d" "$REPO" "git push -d origin b"
pass "3o --mirror without force" "$REPO" "git push --mirror origin"

# 4. Allow list.
pass "4a feat/* allows feat/x" "$REPO" "git push --force origin feat/x" SYG_FORCE_PUSH_ALLOW='feat/*'
pass "4b comma-separated list" "$REPO" "git push --force origin feat/x" SYG_FORCE_PUSH_ALLOW='release/*,feat/*'
pass "4c +refspec to an allowed branch" "$REPO" "git push origin +feat/y" SYG_FORCE_PUSH_ALLOW='feat/*'
pass "4d no refspec: current branch feat/x allowed" "$UPREPO" "git push --force-with-lease" SYG_FORCE_PUSH_ALLOW='feat/*'
ask "4e glob * still asks for main (default branch)" "$REPO" "git push --force origin main" SYG_FORCE_PUSH_ALLOW='*'
ask "4f glob * still asks for master (default branch)" "$REPO" "git push --force origin master" SYG_FORCE_PUSH_ALLOW='*'
ask "4g one unmatched destination asks" "$REPO" "git push --force origin feat/x other" SYG_FORCE_PUSH_ALLOW='feat/*'
ask "4h glob * asks for a \$VAR destination" "$REPO" 'git push --force origin "feat/$B"' SYG_FORCE_PUSH_ALLOW='*'
ask "4i glob * asks for a bare SHA source" "$REPO" "git push --force origin $SHA" SYG_FORCE_PUSH_ALLOW='*'
ask "4j glob * asks for detached HEAD with no refspec" "$DETACHED" "git push --force" SYG_FORCE_PUSH_ALLOW='*'
ask "4k glob * asks for --all" "$REPO" "git push --force --all origin" SYG_FORCE_PUSH_ALLOW='*'
ask "4l empty allow list asks" "$REPO" "git push --force origin feat/x" SYG_FORCE_PUSH_ALLOW=''
ask "4m origin/HEAD names the default: trunk asks under *" "$TRUNK" "git push --force origin trunk" SYG_FORCE_PUSH_ALLOW='*'
pass "4n origin/HEAD names the default: main passes under *" "$TRUNK" "git push --force origin main" SYG_FORCE_PUSH_ALLOW='*'
ask "4o other remote without origin/HEAD: main still the default" "$TRUNK" "git push --force upstream main" SYG_FORCE_PUSH_ALLOW='*'
ask "4p unresolvable cwd asks even when the branch matches" "$REPO" 'cd $X && git push -f origin feat/x' SYG_FORCE_PUSH_ALLOW='feat/*'

# 4.5 Lease-only mode (SYG_FORCE_PUSH_ALLOW_MODE): an allowed branch passes only a lease.
LM=(SYG_FORCE_PUSH_ALLOW='feat/*' SYG_FORCE_PUSH_ALLOW_MODE=lease)
pass "4q lease mode: --force-with-lease passes" "$REPO" "git push --force-with-lease origin feat/x" "${LM[@]}"
pass "4r lease mode: --force-with-lease=ref:sha passes" "$REPO" "git push --force-with-lease=feat/x:0123abc origin feat/x" "${LM[@]}"
pass "4s lease mode: lease plus --force-if-includes passes" "$REPO" "git push --force-with-lease --force-if-includes origin feat/x" "${LM[@]}"
ask "4t lease mode: --force asks" "$REPO" "git push --force origin feat/x" "${LM[@]}"
ask "4u lease mode: -f asks" "$REPO" "git push -f origin feat/x" "${LM[@]}"
ask "4v lease mode: -uf bundle asks" "$REPO" "git push -uf origin feat/x" "${LM[@]}"
ask "4w lease mode: +refspec asks" "$REPO" "git push origin +feat/x" "${LM[@]}"
ask "4x lease mode: lease plus --force asks (hard wins)" "$REPO" "git push --force-with-lease --force origin feat/x" "${LM[@]}"
ask "4y mode typo (leese) is lease mode: --force asks" "$REPO" "git push --force origin feat/x" SYG_FORCE_PUSH_ALLOW='feat/*' SYG_FORCE_PUSH_ALLOW_MODE=leese
pass "4z mode any: --force passes as before" "$REPO" "git push --force origin feat/x" SYG_FORCE_PUSH_ALLOW='feat/*' SYG_FORCE_PUSH_ALLOW_MODE=any
ask "4aa lease mode: a lease to the default branch still asks" "$REPO" "git push --force-with-lease origin main" "${LM[@]}"
clause_out=$(printf '%s' "$(payload "$REPO" "git push --force origin feat/x")" | env SYG_FP_TEMP_ROOTS_OVERRIDE= "${LM[@]}" bash "$HOOK" 2>/dev/null)
if [[ "$clause_out" == *"SYG_FORCE_PUSH_ALLOW_MODE=lease: only --force-with-lease passes on allowed branches."* ]]; then
  echo "ok   [4ab lease-mode ask names the clause]"
else
  echo "FAIL [4ab lease-mode ask names the clause]: $clause_out"; fail=1
fi
clause_out=$(printf '%s' "$(payload "$REPO" "git push --force origin other")" | env SYG_FP_TEMP_ROOTS_OVERRIDE= "${LM[@]}" bash "$HOOK" 2>/dev/null)
if [[ "$clause_out" != *"only --force-with-lease passes"* ]] && [[ -n "$clause_out" ]]; then
  echo "ok   [4ac unallowed branch: ask without the lease clause]"
else
  echo "FAIL [4ac unallowed branch clause]: $clause_out"; fail=1
fi

# 5. Temp-root excusal and its seam.
SEAM_UNSET=1
pass "5a fixture under the temp dir passes with the seam unset" "$REPO" "git push --force origin main"
pass "5b same for -C" "$TMP" "git -C $REPO push --force origin main"
SEAM_UNSET=0
ask "5c asks with the seam empty" "$REPO" "git push --force origin main"
ask "5d asks with the seam naming another root" "$REPO" "git push --force origin main" SYG_FP_TEMP_ROOTS_OVERRIDE="$TMP/elsewhere"
pass "5e passes with the seam naming a root above the repo" "$REPO" "git push --force origin main" SYG_FP_TEMP_ROOTS_OVERRIDE="$TMP"
ask "5f a non-repo cwd is not excused" "$TMP" "git push --force origin main"
# The excusal is decided by the git common dir, not the worktree path.
mkdir -p "$TMP/troot"
git -C "$REPO" worktree add -q -b wt-in "$TMP/troot/wt" >/dev/null 2>&1
mkrepo "$TMP/troot/main" main
git -C "$TMP/troot/main" worktree add -q -b wt-out "$TMP/outwt" >/dev/null 2>&1
ask "5g worktree under a temp root of a repo outside one asks" "$TMP/troot/wt" "git push --force origin wt-in" SYG_FP_TEMP_ROOTS_OVERRIDE="$TMP/troot"
pass "5h worktree outside the temp roots of a repo under one passes" "$TMP/outwt" "git push --force origin wt-out" SYG_FP_TEMP_ROOTS_OVERRIDE="$TMP/troot"

# 6. Fail-open and scope.
run_hook "$(jq -cn --arg d "$REPO" '{tool_name: "Edit", tool_input: {command: "git push --force origin b"}, cwd: $d}')"
if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; then echo "ok   [6a non-Bash tool]: pass"; else echo "FAIL [6a non-Bash tool]: rc=$RC out=$OUT err=$ERR"; fail=1; fi
run_hook '{not json'
if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; then echo "ok   [6b malformed JSON]: exit 0 silent"; else echo "FAIL [6b malformed JSON]: rc=$RC out=$OUT err=$ERR"; fail=1; fi
run_hook ''
if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; then echo "ok   [6c empty input]: exit 0 silent"; else echo "FAIL [6c empty input]: rc=$RC out=$OUT err=$ERR"; fail=1; fi
run_hook "$(jq -cn '{tool_name: "Bash", tool_input: {command: "git push --force origin b"}}')"
if [ "$RC" = 0 ] && [ -z "$OUT" ] && [ -z "$ERR" ]; then echo "ok   [6d no cwd]: exit 0 silent"; else echo "FAIL [6d no cwd]: rc=$RC out=$OUT err=$ERR"; fail=1; fi

# 6.5 The lib/json_fields.py port of this module's bare
# json.loads/json.dumps sites, pinned in-process (the same way event-bundle
# mode runs it): the wrapper's own jq prefilter fails open on an unpaired
# \ud800 escape (jq 1.8.2 exits non-zero) before check() is reached. The
# lone-surrogate row: at base the raw surrogate rode into the judge's fd-3
# command text and its emit crashed the write, surfacing as the silent
# allow; the port normalizes to U+FFFD and the command still judges —
# decision ask, U+FFFD in the reason. Red at base. The emitter row pins the
# shared s() the dumps site (the module's inline `_s` at base) now goes
# through, against jq's tostring for exactly the classes the port changed
# there — DEL in a non-string value (jq escapes it, bare json.dumps did
# not) and the bool/int words. The integral-float format is pinned to the
# DECIDED unified form (cwd-drift's `_s`: 600.0 renders "600") and not to
# jq, which since 1.7 preserves the literal's decimals ("600.0" on this
# machine's jq 1.8.2) — the same version-dependent class as the huge ints
# the cwd-drift probe pins at verdict-outcome parity only. Red at base
# (json_fields.py does not exist there).
fpout=$(env SYG_FP_TEMP_ROOTS_OVERRIDE= python3 -I -B - "$SCRIPT_DIR/lib/checks/force-push-guard.py" "$REPO" <<'PYEOF' 2>&1
import importlib.util, json, os, subprocess, sys
# hooks/lib on sys.path BEFORE exec_module for the module's top-level
# `import json_fields` (the one-loader contract); entry left in place —
# check() and the json_fields read below need it too.
lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(sys.argv[1])))
sys.path.insert(0, lib_dir)
spec = importlib.util.spec_from_file_location("syg_probe_fpg", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
import json_fields
rc, out, err = m.check('{"tool_name":"Bash","tool_input":{"command":"git push --force origin a\\ud800b"},'
                       '"cwd":"%s","session_id":"s-lone-surrogate"}' % sys.argv[2])
if rc != 0 or not out:
    print("FAIL|lone surrogate: check returned (%r, %r, %r)" % (rc, out, err)); sys.exit(1)
decision = json.loads(out)["hookSpecificOutput"]["permissionDecision"]
reason = json.loads(out)["hookSpecificOutput"]["permissionDecisionReason"]
if decision != "ask" or "\ufffd" not in reason:
    print("FAIL|lone surrogate: decision=%r reason=%r" % (decision, reason)); sys.exit(1)
for fixture, prog in [
    (True, "true | tostring"),
    (7, "7 | tostring"),
    ({"x": "a\u007fb"}, '{x: ("a" + ([127] | implode) + "b")} | tostring'),
]:
    ref = subprocess.run(["jq", "-jn", prog], capture_output=True).stdout.rstrip(b"\n")
    new = json_fields.s(fixture).encode("utf-8")
    if ref != new:
        print("FAIL|shared emitter: %r jq=%r module=%r" % (fixture, ref, new)); sys.exit(1)
if json_fields.s(600.0) != "600":
    print("FAIL|shared emitter: 600.0 rendered %r" % json_fields.s(600.0)); sys.exit(1)
print("PASS|lone surrogate judges (ask, U+FFFD); shared emitter matches jq tostring")
PYEOF
) && fp_rc=0 || fp_rc=$?
if [ "$fp_rc" = 0 ] && grep -q '^PASS|' <<<"$fpout"; then
  echo "ok   [json_fields port]: lone-surrogate command still judges (ask, U+FFFD); shared emitter matches jq"
else
  echo "FAIL [json_fields port]: $fpout"
  fail=1
fi

# 7. Through run.sh: the ask is forwarded; SYG_DISABLE=force-push passes.
via_run() { # <disable-value>
  payload "$REPO" "git push --force origin b" \
    | env -u SYG_PROFILE -u SYG_ENABLE SYG_DISABLE="$1" SYG_FP_TEMP_ROOTS_OVERRIDE= bash "$RUN" force-push-guard 2>"$ERRF"
}
out=$(via_run "") ; rc=$?
if [ "$rc" = 0 ] && jq -e '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null 2>&1 <<<"$out"; then
  echo "ok   [7a run.sh forwards the ask]: ask"
else
  echo "FAIL [7a run.sh forwards the ask]: rc=$rc out=$out err=$(cat "$ERRF")"
  fail=1
fi
out=$(via_run "force-push") ; rc=$?
if [ "$rc" = 0 ] && [ -z "$out" ] && [ ! -s "$ERRF" ]; then
  echo "ok   [7b SYG_DISABLE=force-push via run.sh]: pass"
else
  echo "FAIL [7b SYG_DISABLE=force-push via run.sh]: rc=$rc out=$out err=$(cat "$ERRF")"
  fail=1
fi

[ "$fail" = 0 ] && echo "force-push-guard probe: all ok" || echo "force-push-guard probe: FAILED"
exit "$fail"
