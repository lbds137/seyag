#!/bin/bash
# Fixture check for session-url-gate.sh — run after ANY edit to the hook.
# Builds throwaway git repos under a mktemp dir (removed on exit) and asserts:
# a Claude session link in a git commit/tag/notes/gh command, in a body file
# those read, in the message of a commit about to be pushed, or in an added
# file line of the commit being made or of a pushed commit, blocks
# (exit 2, id masked in the message); prose naming the bare prefix, commands
# that do not publish, commits already on a remote and an own-prefix bypass
# pass (exit 0).
#
# The fixture id is a fake placeholder; the full link is assembled at run time.
#
# Usage: hooks/session-url-gate.probe.sh   (from anywhere)

set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK="$SCRIPT_DIR/session-url-gate.sh"
# shellcheck source=tests/cpu-time.sh
. "$SCRIPT_DIR/../../../tests/cpu-time.sh"

TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
export GIT_CEILING_DIRECTORIES="$TMP"
# A scratch global config: the caller's global core.hooksPath must not decide
# whether the pre-push "enforces" (lib/prepush_state.py).
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=probe GIT_AUTHOR_EMAIL=probe@example.invalid
export GIT_COMMITTER_NAME=probe GIT_COMMITTER_EMAIL=probe@example.invalid

ID="FIXTUREID0001abcd"
LINK="https://claude.ai/code/session_${ID}"
PREFIX="claude.ai/code/session_"

# --- fixtures ---------------------------------------------------------------
REMOTE="$TMP/remote.git"
git init -q --bare "$REMOTE"
WORK="$TMP/work"
git init -q "$WORK"
git -C "$WORK" remote add origin "$REMOTE"
git -C "$WORK" commit -q --allow-empty -m "base commit"
git -C "$WORK" branch -M main
git -C "$WORK" push -q origin main 2>/dev/null
# A commit carrying a link that IS already on the remote.
git -C "$WORK" commit -q --allow-empty -m "published ${LINK}"
git -C "$WORK" push -q origin main 2>/dev/null
# An unpushed commit with the link on another branch, and a clean one.
git -C "$WORK" checkout -q -b leaky
git -C "$WORK" commit -q --allow-empty -m "subject line" -m "see ${LINK}"
LEAKY_SHA=$(git -C "$WORK" rev-parse --short HEAD)
git -C "$WORK" checkout -q -b clean main
git -C "$WORK" commit -q --allow-empty -m "clean unpushed"
git -C "$WORK" checkout -q leaky

mkdir -p "$TMP/files" "$TMP/plain"
printf 'body with %s\n' "$LINK" >"$TMP/files/leaky.txt"
printf 'body without a link\n' >"$TMP/files/clean.txt"
printf 'prose naming %s `only`\n' "$PREFIX" >"$TMP/files/prefix.txt"

FAILURES=0

# run <expected-exit> <label> <cwd> <extra-env-assigns...> -- <cmd>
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
    | env "${envs[@]}" timeout 30 "$HOOK" >"$TMP/out" 2>&1
  local actual=$?
  if [ "$actual" -eq "$expected" ]; then
    printf 'PASS  (exit %d)  %s\n' "$actual" "$label"
  else
    printf 'FAIL  (exit %d, expected %d)  %s\n' "$actual" "$expected" "$label"
    sed 's/^/      /' "$TMP/out"
    FAILURES=$((FAILURES + 1))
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

NOENV=(SYG_PROBE_NOOP=1)

# =============================================================================
# Group 1: command text (rule 1), each block paired with a near-miss
# =============================================================================
run 2 "git commit -m with a link" "$WORK" "${NOENV[@]}" -- \
  "git commit -m \"fix thing ${LINK}\""
assert_out "message names the command text" present "the command text"
assert_out "message masks the id" present "claude.ai/code/session_…"
assert_out "full id never echoed (positive control: the id IS in the command)" absent "$ID"
run 0 "near-miss: git commit -m with no link" "$WORK" "${NOENV[@]}" -- \
  "git commit -m \"fix thing\""
run 0 "near-miss: bare prefix in prose (space follows)" "$WORK" "${NOENV[@]}" -- \
  "git commit -m \"never paste ${PREFIX} links\""
run 0 "near-miss: bare prefix in backticks" "$WORK" "${NOENV[@]}" -- \
  "git commit -m \"the \`${PREFIX}\` form\""

run 2 "git commit heredoc body" "$WORK" "${NOENV[@]}" -- \
  "git commit -F - <<'EOF'
subject

see ${LINK}
EOF"
run 0 "near-miss: heredoc body without a link" "$WORK" "${NOENV[@]}" -- \
  "git commit -F - <<'EOF'
subject

body
EOF"
run 2 "git commit via \$(cat <<EOF) body" "$WORK" "${NOENV[@]}" -- \
  "git commit -m \"\$(cat <<'EOF'
subject ${LINK}
EOF
)\""

run 2 "git tag -m with a link" "$WORK" "${NOENV[@]}" -- \
  "git tag -a v1 -m \"rel ${LINK}\""
run 2 "git notes add -m with a link" "$WORK" "${NOENV[@]}" -- \
  "git notes add -m \"n ${LINK}\""
run 2 "git global options before the subcommand" "$WORK" "${NOENV[@]}" -- \
  "git --no-pager -c user.name=x commit -m \"x ${LINK}\""
run 2 "git -C dir commit -m" "$TMP/plain" "${NOENV[@]}" -- \
  "git -C $WORK commit -m \"x ${LINK}\""
run 0 "near-miss: git -C dir commit -m clean" "$TMP/plain" "${NOENV[@]}" -- \
  "git -C $WORK commit -m \"x\""

run 2 "gh pr create --body" "$WORK" "${NOENV[@]}" -- \
  "gh pr create --title t --body \"see ${LINK}\""
run 2 "gh pr create --title" "$WORK" "${NOENV[@]}" -- \
  "gh pr create --title \"${LINK}\" --body b"
run 0 "near-miss: gh pr create --body clean" "$WORK" "${NOENV[@]}" -- \
  "gh pr create --title t --body \"see the notes\""
run 2 "gh api -f body=" "$WORK" "${NOENV[@]}" -- \
  "gh api repos/example/one/issues -f title=t -f body=\"${LINK}\""
run 2 "gh issue comment inside bash -c" "$WORK" "${NOENV[@]}" -- \
  "bash -c 'gh issue comment 1 --body \"${LINK}\"'"

run 0 "unrelated command with a link: echo" "$WORK" "${NOENV[@]}" -- \
  "echo ${LINK}"
run 0 "unrelated command with a link: cat" "$WORK" "${NOENV[@]}" -- \
  "cat <<'EOF'
${LINK}
EOF"
run 0 "unrelated git subcommand with a link: git log --grep" "$WORK" "${NOENV[@]}" -- \
  "git log --grep=${LINK}"

# =============================================================================
# Group 2: bypass
# =============================================================================
run 0 "bypass: assignment in the command's own prefix" "$WORK" "${NOENV[@]}" -- \
  "SYG_ALLOW_SESSION_URL=1 git commit -m \"x ${LINK}\""
run 0 "bypass: env prefix on gh" "$WORK" "${NOENV[@]}" -- \
  "env SYG_ALLOW_SESSION_URL=1 gh pr create --body \"${LINK}\""
run 2 "bypass mentioned elsewhere does not count" "$WORK" "${NOENV[@]}" -- \
  "echo SYG_ALLOW_SESSION_URL=1; git commit -m \"x ${LINK}\""
run 2 "bypass inside the message does not count" "$WORK" "${NOENV[@]}" -- \
  "git commit -m \"SYG_ALLOW_SESSION_URL=1 ${LINK}\""
run 2 "bypass in the session environment does not count" "$WORK" SYG_ALLOW_SESSION_URL=1 -- \
  "git commit -m \"x ${LINK}\""

# =============================================================================
# Group 3: body from a file (rule 2)
# =============================================================================
run 2 "git commit -F file with a link" "$WORK" "${NOENV[@]}" -- \
  "git commit -F $TMP/files/leaky.txt"
assert_out "message names the file" present "file $TMP/files/leaky.txt"
run 0 "near-miss: git commit -F clean file" "$WORK" "${NOENV[@]}" -- \
  "git commit -F $TMP/files/clean.txt"
run 0 "near-miss: git commit -F file with the bare prefix" "$WORK" "${NOENV[@]}" -- \
  "git commit -F $TMP/files/prefix.txt"
run 2 "git commit --file file" "$WORK" "${NOENV[@]}" -- \
  "git commit --file $TMP/files/leaky.txt"
run 2 "git commit --file=file" "$WORK" "${NOENV[@]}" -- \
  "git commit --file=$TMP/files/leaky.txt"
run 2 "git commit -aF cluster" "$WORK" "${NOENV[@]}" -- \
  "git commit -aF $TMP/files/leaky.txt"
run 2 "git commit -F relative path from the event cwd" "$TMP/files" "${NOENV[@]}" -- \
  "git commit -F leaky.txt"
run 2 "git commit -F relative path after cd" "$TMP/plain" "${NOENV[@]}" -- \
  "cd $TMP/files && git commit -F leaky.txt"
run 2 "git commit -F relative path resolved against -C" "$TMP/plain" "${NOENV[@]}" -- \
  "git -C $TMP/files commit -F leaky.txt"
run 0 "near-miss: relative path misses when cwd differs" "$TMP/plain" "${NOENV[@]}" -- \
  "git commit -F leaky.txt"
run 0 "unreadable file is not a block" "$WORK" "${NOENV[@]}" -- \
  "git commit -F $TMP/files/missing.txt"
run 0 "git commit -F - with no link in the text" "$WORK" "${NOENV[@]}" -- \
  "echo hi | git commit -F -"
run 2 "gh pr create --body-file" "$WORK" "${NOENV[@]}" -- \
  "gh pr create --title t --body-file $TMP/files/leaky.txt"
run 0 "near-miss: gh pr create --body-file clean" "$WORK" "${NOENV[@]}" -- \
  "gh pr create --title t --body-file $TMP/files/clean.txt"
run 2 "gh issue create -F" "$WORK" "${NOENV[@]}" -- \
  "gh issue create --title t -F $TMP/files/leaky.txt"
run 2 "gh release create --notes-file=" "$WORK" "${NOENV[@]}" -- \
  "gh release create v1 --notes-file=$TMP/files/leaky.txt"
run 2 "gh api -F body=@file" "$WORK" "${NOENV[@]}" -- \
  "gh api repos/example/one/issues -F body=@$TMP/files/leaky.txt"
run 0 "near-miss: gh api -F body=@clean file" "$WORK" "${NOENV[@]}" -- \
  "gh api repos/example/one/issues -F body=@$TMP/files/clean.txt"
run 2 "gh api --field body=@file" "$WORK" "${NOENV[@]}" -- \
  "gh api repos/example/one/issues --field body=@$TMP/files/leaky.txt"
run 2 "gh api --input file" "$WORK" "${NOENV[@]}" -- \
  "gh api repos/example/one/issues --input $TMP/files/leaky.txt"
run 0 "near-miss: gh api -F n=5 (no file)" "$WORK" "${NOENV[@]}" -- \
  "gh api repos/example/one/issues -F n=5"

# =============================================================================
# Group 4: git push scans the commits being pushed (rule 3)
# =============================================================================
run 2 "push with an offending unpushed commit (HEAD)" "$WORK" "${NOENV[@]}" -- \
  "git push origin"
assert_out "message names the short sha" present "commit $LEAKY_SHA subject line"
assert_out "push message masks the id" absent "$ID"
run 2 "push refspec source: branch name" "$WORK" "${NOENV[@]}" -- \
  "git push origin leaky"
run 2 "push refspec HEAD:refs/heads/x" "$WORK" "${NOENV[@]}" -- \
  "git push origin HEAD:refs/heads/x"
run 2 "push -u with +force refspec" "$WORK" "${NOENV[@]}" -- \
  "git push -u origin +leaky:leaky"
# A refspec-only hit: the new ref NAME carries the link, the source commit is
# clean. The advice must say to push under a ref name, not to amend a commit.
run 2 "push to a ref name carrying a session link (refspec-only hit)" "$WORK" "${NOENV[@]}" -- \
  "git push origin clean:refs/heads/${PREFIX}${ID}"
assert_out "refspec-only hit: the label is push refspec" present "matched in: push refspec."
assert_out "refspec-only hit: advises a ref name without the link" present "Push under a destination ref name without the link."
assert_out "refspec-only hit: no commit-amend advice" absent "git commit --amend"
assert_out "refspec-only hit: full id never echoed" absent "$ID"
# Both kinds: the leaky commit carries the link AND the ref name does.
run 2 "push a leaky commit to a ref name carrying a session link (both kinds)" "$WORK" "${NOENV[@]}" -- \
  "git push origin leaky:refs/heads/${PREFIX}${ID}"
assert_out "both kinds: the commit still gets the amend advice" present "For a commit already made, \`git commit --amend\`"
assert_out "both kinds: the ref name also gets its advice" present "For a ref name, push under a destination name without the link."
run 2 "push via git -C" "$TMP/plain" "${NOENV[@]}" -- \
  "git -C $WORK push origin leaky"
run 0 "near-miss: push a clean unpushed branch by name" "$WORK" "${NOENV[@]}" -- \
  "git push origin clean"
run 0 "near-miss: push main (link commit already on the remote)" "$WORK" "${NOENV[@]}" -- \
  "git push origin main"
run 0 "near-miss: push a delete refspec" "$WORK" "${NOENV[@]}" -- \
  "git push origin :stale"
run 0 "bypass: push with the own-prefix token" "$WORK" "${NOENV[@]}" -- \
  "SYG_ALLOW_SESSION_URL=1 git push origin leaky"
run 0 "push from a non-repo directory fails open" "$TMP/plain" "${NOENV[@]}" -- \
  "git push origin leaky"

# =============================================================================
# Group 5: gh gist positional files, gh repo create --push, cd ~
# =============================================================================
run 2 "gh gist create <leaky file>" "$WORK" "${NOENV[@]}" -- \
  "gh gist create $TMP/files/leaky.txt"
assert_out "message names the gist file" present "file $TMP/files/leaky.txt"
run 0 "near-miss: gh gist create <clean file>" "$WORK" "${NOENV[@]}" -- \
  "gh gist create $TMP/files/clean.txt"
run 2 "gh gist create with flags before the file" "$WORK" "${NOENV[@]}" -- \
  "gh gist create -d 'a desc' --public $TMP/files/leaky.txt"
run 2 "gh gist create relative file from the event cwd" "$TMP/files" "${NOENV[@]}" -- \
  "gh gist create leaky.txt"
run 0 "near-miss: gh gist create, value of -d is not read as a file" "$WORK" "${NOENV[@]}" -- \
  "gh gist create -d $TMP/files/leaky.txt $TMP/files/clean.txt"
run 2 "gh gist edit --add <leaky file>" "$WORK" "${NOENV[@]}" -- \
  "gh gist edit abc123 --add $TMP/files/leaky.txt"
run 0 "near-miss: gh gist edit --add <clean file>" "$WORK" "${NOENV[@]}" -- \
  "gh gist edit abc123 --add $TMP/files/clean.txt"

CLEAN_REPO="$TMP/clean_repo"
git init -q "$CLEAN_REPO"
git -C "$CLEAN_REPO" commit -q --allow-empty -m "clean only"
run 2 "gh repo create --source <repo> --push, offending unpushed commit" "$TMP/plain" "${NOENV[@]}" -- \
  "gh repo create me/x --private --source $WORK --push"
assert_out "repo create message names the short sha" present "commit $LEAKY_SHA subject line"
run 2 "gh repo create --source . --push from the repo cwd" "$WORK" "${NOENV[@]}" -- \
  "gh repo create me/x --private --source . --push"
run 2 "gh repo create --push with no --source scans the cwd" "$WORK" "${NOENV[@]}" -- \
  "gh repo create me/x --private --push"
run 2 "gh repo create --source=<repo> --push" "$TMP/plain" "${NOENV[@]}" -- \
  "gh repo create me/x --source=$WORK --push"
run 0 "near-miss: gh repo create --source <clean repo> --push" "$TMP/plain" "${NOENV[@]}" -- \
  "gh repo create me/x --private --source $CLEAN_REPO --push"
run 0 "near-miss: gh repo create <offending repo> without --push" "$TMP/plain" "${NOENV[@]}" -- \
  "gh repo create me/x --private --source $WORK"
run 0 "bypass: gh repo create --push with the own-prefix token" "$TMP/plain" "${NOENV[@]}" -- \
  "SYG_ALLOW_SESSION_URL=1 gh repo create me/x --source $WORK --push"

run 2 "cd ~/dir then relative -F (HOME from the environment)" "$TMP/plain" HOME="$TMP" -- \
  "cd ~/files && git commit -F leaky.txt"
run 2 "cd ~ then relative -F" "$TMP/plain" HOME="$TMP/files" -- \
  "cd ~ && git commit -F leaky.txt"
run 0 "near-miss: cd ~/other-dir then relative -F" "$TMP/plain" HOME="$TMP" -- \
  "cd ~/plain && git commit -F leaky.txt"
run 2 "cd \$VAR is followed when VAR is in the environment" "$TMP/plain" HOME="$TMP" -- \
  'cd $HOME/files && git commit -F leaky.txt'
run 2 "git commit -F \"\$PWD/leaky.txt\" expands PWD" "$TMP/files" "${NOENV[@]}" -- \
  'git commit -F "$PWD/leaky.txt"'
run 2 "pushd away then popd back to leaky dir before relative -F" "$TMP/files" "${NOENV[@]}" -- \
  "pushd $TMP/plain >/dev/null && popd >/dev/null && git commit -F leaky.txt"
CHAIN60=$(printf 'cd m%d && x; ' $(seq 1 60))"git commit -F $TMP/files/leaky.txt"
CHAIN60_CPU_MS=5000
syg_cpu_run run 2 "latency: 60 missing-directory cds before git commit -F leaky file" "$WORK" "${NOENV[@]}" -- \
  "$CHAIN60"
if [ "$SYG_CPU_MS" -ge 0 ] && [ "$SYG_CPU_MS" -lt "$CHAIN60_CPU_MS" ]; then
  printf 'PASS  (cpu %s ms < %s ms)  60 missing-directory cds in session-url-gate\n' "$SYG_CPU_MS" "$CHAIN60_CPU_MS"
else
  printf 'FAIL  (cpu %s ms >= %s ms)  60 missing-directory cds in session-url-gate\n' "$SYG_CPU_MS" "$CHAIN60_CPU_MS"
  FAILURES=$((FAILURES + 1))
fi

# =============================================================================
# Group 6: pass-through and the prefilter
# =============================================================================
run 0 "no git or gh word at all" "$WORK" "${NOENV[@]}" -- "ls -la"
run 0 "git status" "$WORK" "${NOENV[@]}" -- "git status"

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
run 0 "prefilter: git status with a link in the text passes" "$WORK" PATH="$SHIM:$PATH" -- \
  "git status # ${LINK}"
spawn_check skipped "git status never spawned python"
rm -f "$TMP/spawned"
run 0 "prefilter positive control: git commit runs python" "$WORK" PATH="$SHIM:$PATH" -- \
  "git commit -m clean"
spawn_check spawned "git commit spawned python (the shim sees spawns)"
rm -f "$TMP/spawned"
run 0 "prefilter positive control: any gh word runs python" "$WORK" PATH="$SHIM:$PATH" -- \
  "gh pr list"
spawn_check spawned "gh pr list spawned python"

# =============================================================================
# Group 7: added file lines of the commit being made and of pushed commits
# =============================================================================
STAGED="$TMP/staged_repo"
git init -q "$STAGED"
git -C "$STAGED" commit -q --allow-empty -m "base"
printf 'notes\nsee %s\n' "$LINK" >"$STAGED/notes.md"
git -C "$STAGED" add notes.md
run 2 "staged file holding a link, git commit -m clean" "$STAGED" "${NOENV[@]}" -- \
  "git commit -m clean"
assert_out "message names the staged path" present "staged notes.md"
assert_out "staged-line message never echoes the id" absent "$ID"
run 0 "bypass: staged link with the own-prefix token" "$STAGED" "${NOENV[@]}" -- \
  "SYG_ALLOW_SESSION_URL=1 git commit -m clean"

# A git that does not answer (TASK-305): blocked, never read as "nothing staged".
# A PATH-front git shim sleeps 3 s on a matching call, the knob gives each call 1 s;
# controls run a real git with the knob at 3 (no flake on a loaded machine).
GSHIM="$TMP/gshim"
mkdir -p "$GSHIM"
printf '#!/bin/bash\n[ -n "${SHIM_LOG:-}" ] && printf "%%s\\n" "$*" >>"$SHIM_LOG"\nif [ -n "${SHIM_SLOW:-}" ] && [[ "$*" =~ $SHIM_SLOW ]]; then sleep "${SHIM_SLEEP:-3}" </dev/null >/dev/null 2>&1; fi\nexec "%s" "$@"\n' \
  "$(command -v git)" >"$GSHIM/git"
chmod +x "$GSHIM/git"
GT=(SYG_HOOK_GIT_TIMEOUT_SECONDS=1 PATH="$GSHIM:$PATH")
GC=(SYG_HOOK_GIT_TIMEOUT_SECONDS=3 PATH="$GSHIM:$PATH")
GMSG="git did not answer (a timeout, start failure or signal;"
CLEANSTG="$TMP/clean_staged_repo"
git init -q "$CLEANSTG"
git -C "$CLEANSTG" commit -q --allow-empty -m "base"
printf 'notes\nnothing to see\n' >"$CLEANSTG/notes.md"
git -C "$CLEANSTG" add notes.md
run 2 "slow git: diff --cached on a clean staged file blocks" "$CLEANSTG" "${GT[@]}" SHIM_SLOW='diff --cached' -- \
  "git commit -m clean"
assert_out "slow diff --cached: names git not answering" present "session-url-gate: $GMSG"
assert_out "slow diff --cached: names the raise knob" present "SYG_HOOK_GIT_TIMEOUT_SECONDS"
run 2 "slow git: diff --cached with a link staged blocks" "$STAGED" "${GT[@]}" SHIM_SLOW='diff --cached' -- \
  "git commit -m clean"
assert_out "slow diff --cached, link staged: names git not answering" present "$GMSG"
assert_out "slow diff --cached, link staged: never echoes the id" absent "$ID"
run 0 "slow git control: knob 3, fast git, clean staged file passes" "$CLEANSTG" "${GC[@]}" -- \
  "git commit -m clean"
run 2 "slow git control: knob 3, fast git, staged link still blocks as a link" "$STAGED" "${GC[@]}" -- \
  "git commit -m clean"
assert_out "control: names the staged path" present "staged notes.md"

# The circuit breaker: this hook has no deadline of its own, so after one call
# does not answer the later git calls are skipped. A push reads the pushed
# messages first (`log --format`), then `log -p`; two slow patterns (both logs)
# would each cost the 1 s limit. The shim log shows the `log -p` call never ran,
# which is the proof; no wall-clock bound is needed for it.
BLOG="$TMP/breaker.log"
: >"$BLOG"
run 2 "breaker: a slow first call blocks and later git calls are skipped" "$WORK" "${GT[@]}" \
  SHIM_SLOW='log --format|log -p' SHIM_LOG="$BLOG" -- "git push origin clean"
assert_out "breaker: names git not answering" present "$GMSG"
# A skipped call is not recorded: the message names the call that did not
# answer (log) once, and no skipped subcommand.
assert_out "breaker: names log once and no skipped subcommand" present "signal; log); blocked"
if grep -qF ' log -p ' "$BLOG"; then
  printf 'FAIL  (breaker)  a later git call (log -p) still ran:\n'
  sed 's/^/      /' "$BLOG"
  FAILURES=$((FAILURES + 1))
elif grep -qF ' log --format' "$BLOG"; then
  printf 'PASS  (breaker)  the first call ran and no later git call did\n'
else
  printf 'FAIL  (breaker)  the slow first call never ran (fixture drifted):\n'
  sed 's/^/      /' "$BLOG"
  FAILURES=$((FAILURES + 1))
fi
# A commit then a push: a slow staged diff trips the breaker, and the skipped log reads are
# not named.
run 2 "breaker: a slow staged diff blocks, the skipped log reads are not named" "$CLEANSTG" "${GT[@]}" \
  SHIM_SLOW='diff --cached' -- "git commit -m clean && git push origin main"
assert_out "breaker: names diff once and no skipped subcommand" present "signal; diff); blocked"
# A slow `git log -p` of a pushed commit gets the knob's timer here too.
run 2 "slow git: log -p of a pushed commit times out and blocks" "$WORK" "${GT[@]}" SHIM_SLOW='log -p' -- \
  "git push origin clean"
assert_out "slow log -p: names git not answering" present "$GMSG"

# ONE DEADLINE: the knob (600) is above the hook's own limit (5 s here, so the
# git budget is 2 s) and the shim sleeps 60 s. Without a deadline the call would
# wait out the sleep and the hook would be killed at its limit (rc 124 = allow);
# the budget caps each call, so the block comes first and well inside the limit.
elapsed_lt() { # elapsed_lt <label> <start SECONDS> <max seconds>
  local took=$((SECONDS - $2))
  if [ "$took" -lt "$3" ]; then
    printf 'PASS  (elapsed)  %s: %ds, under %d s\n' "$1" "$took" "$3"
  else
    printf 'FAIL  (elapsed)  %s: %ds, expected under %d s\n' "$1" "$took" "$3"
    FAILURES=$((FAILURES + 1))
  fi
}
DT=(SYG_HOOK_TIMEOUT_SECONDS=5 SYG_HOOK_GIT_TIMEOUT_SECONDS=600 PATH="$GSHIM:$PATH" SHIM_SLEEP=60)
T0=$SECONDS
run 2 "deadline: knob 600 over a 5 s hook limit, a slow diff --cached blocks" "$CLEANSTG" "${DT[@]}" \
  SHIM_SLOW='diff --cached' -- "git commit -m clean"
elapsed_lt "deadline: diff --cached" "$T0" 30
assert_out "deadline: names git not answering" present "session-url-gate: $GMSG"
assert_out "deadline: names the hook limit cap" present "also capped by the hook's own time limit"
T0=$SECONDS
run 2 "deadline: knob 600 over a 5 s hook limit, a slow log -p of a pushed commit blocks" "$WORK" "${DT[@]}" \
  SHIM_SLOW='log -p' -- "git push origin clean"
elapsed_lt "deadline: log -p" "$T0" 30
assert_out "deadline log -p: names git not answering" present "$GMSG"
# A limit at or under the 3 s headroom leaves no budget and blocks.
run 2 "degenerate budget: SYG_HOOK_TIMEOUT_SECONDS=2 blocks before any check" "$CLEANSTG" \
  SYG_HOOK_TIMEOUT_SECONDS=2 PATH="$GSHIM:$PATH" -- "git commit -m clean"
assert_out "degenerate budget: names the missing budget" present "session-url-gate: no time budget to check in"
run 0 "deadline control: a roomy hook limit and a fast git, a clean staged file passes" "$CLEANSTG" \
  SYG_HOOK_TIMEOUT_SECONDS=60 PATH="$GSHIM:$PATH" -- "git commit -m clean"

LOOSE="$TMP/loose_repo"
git init -q "$LOOSE"
git -C "$LOOSE" commit -q --allow-empty -m "base"
printf 'see %s\n' "$LINK" >"$LOOSE/scratch.md"
run 0 "near-miss: link only in an unstaged, un-added file" "$LOOSE" "${NOENV[@]}" -- \
  "git commit -m clean"
run 2 "same file added in the same command blocks" "$LOOSE" "${NOENV[@]}" -- \
  "git add scratch.md && git commit -m clean"

PUSHED="$TMP/pushed_repo"
PUSHED_REMOTE="$TMP/pushed_remote.git"
git init -q --bare "$PUSHED_REMOTE"
git init -q "$PUSHED"
git -C "$PUSHED" remote add origin "$PUSHED_REMOTE"
git -C "$PUSHED" commit -q --allow-empty -m "base"
git -C "$PUSHED" branch -M main
git -C "$PUSHED" push -q origin main 2>/dev/null
printf 'see %s\n' "$LINK" >"$PUSHED/doc.md"
git -C "$PUSHED" add doc.md
git -C "$PUSHED" commit -q -m "add doc"
DOC_SHA=$(git -C "$PUSHED" rev-parse --short HEAD)
run 2 "push of a commit whose added line holds a link" "$PUSHED" "${NOENV[@]}" -- \
  "git push origin main"
assert_out "message names the commit and path" present "commit $DOC_SHA doc.md"
assert_out "pushed-line message never echoes the id" absent "$ID"
git -C "$PUSHED" push -q origin main 2>/dev/null
run 0 "near-miss: the same commit once it is on the remote" "$PUSHED" "${NOENV[@]}" -- \
  "git push origin main"

NET="$TMP/net_repo"
git init -q "$NET"
git -C "$NET" commit -q --allow-empty -m "base"
printf 'header\nold text %s\n' "$LINK" >"$NET/notes.md"
git -C "$NET" add notes.md
git -C "$NET" commit -q -m "seed link"
printf 'header\nnew text %s\n' "$LINK" >"$NET/notes.md"
git -C "$NET" add notes.md
run 0 "edited line keeps its link" "$NET" "${NOENV[@]}" -- \
  "git commit -m x"
printf 'header\nold text %s\nunrelated line\n' "$LINK" >"$NET/notes.md"
git -C "$NET" add notes.md
run 0 "untouched link + unrelated edit" "$NET" "${NOENV[@]}" -- \
  "git commit -m x"
printf 'header\nnew text %sx\n' "$LINK" >"$NET/notes.md"
git -C "$NET" add notes.md
run 2 "edited line changes the link id" "$NET" "${NOENV[@]}" -- \
  "git commit -m x"
assert_out "changed id names the staged path" present "staged notes.md"
assert_out "changed id never echoes the id" absent "$ID"
printf 'header\nnew text %s\nsecond %s\n' "$LINK" "$LINK" >"$NET/notes.md"
git -C "$NET" add notes.md
run 2 "edited line keeps link + second copy of the same link added" "$NET" "${NOENV[@]}" -- \
  "git commit -m x"
assert_out "second copy names the staged path" present "staged notes.md"
git -C "$NET" reset -q
printf 'header\nnewer text %s\n' "$LINK" >"$NET/notes.md"
run 0 "same-command git add: edited line keeps its link" "$NET" "${NOENV[@]}" -- \
  "git add notes.md && git commit -m x"

NETMV="$TMP/net_mv"
git init -q "$NETMV"
git -C "$NETMV" commit -q --allow-empty -m "base"
printf 'header\nold text %s\n' "$LINK" >"$NETMV/notes.md"
git -C "$NETMV" add notes.md
git -C "$NETMV" commit -q -m "seed link"
git -C "$NETMV" mv notes.md moved.md
run 0 "git mv of a committed file holding a link" "$NETMV" "${NOENV[@]}" -- \
  "git commit -m x"

NETP="$TMP/net_push"
NETP_REMOTE="$TMP/net_push_remote.git"
git init -q --bare "$NETP_REMOTE"
git init -q "$NETP"
git -C "$NETP" remote add origin "$NETP_REMOTE"
git -C "$NETP" commit -q --allow-empty -m "base"
git -C "$NETP" branch -M main
git -C "$NETP" push -q origin main 2>/dev/null
printf 'before %s\n' "$LINK" >"$NETP/doc.md"
git -C "$NETP" add doc.md
git -C "$NETP" commit -q -m "commit A"
A_SHA=$(git -C "$NETP" rev-parse --short HEAD)
printf 'after %s\n' "$LINK" >"$NETP/doc.md"
git -C "$NETP" add doc.md
git -C "$NETP" commit -q -m "commit B"
B_SHA=$(git -C "$NETP" rev-parse --short HEAD)
run 2 "push: commit A adds link, commit B edits that line keeping it" "$NETP" "${NOENV[@]}" -- \
  "git push origin main"
assert_out "push names commit A's sha" present "commit $A_SHA doc.md"
assert_out "push does not name commit B's sha" absent "commit $B_SHA"
git -C "$NETP" push -q origin main 2>/dev/null
printf 'third %s\n' "$LINK" >"$NETP/doc.md"
git -C "$NETP" add doc.md
git -C "$NETP" commit -q -m "commit C"
run 0 "push: remote already has the link line, unpushed commit edits it keeping the link" "$NETP" "${NOENV[@]}" -- \
  "git push origin main"

# =============================================================================
# Group 8: directory tracking for body-file reads
# =============================================================================
run 2 "cd <dir> >/dev/null then relative -F" "$TMP/plain" "${NOENV[@]}" -- \
  "cd $TMP/files >/dev/null && git commit -F leaky.txt"
run 2 "cd -P <dir> then relative -F" "$TMP/plain" "${NOENV[@]}" -- \
  "cd -P $TMP/files && git commit -F leaky.txt"
run 2 "pushd <dir> >/dev/null then relative -F" "$TMP/plain" "${NOENV[@]}" -- \
  "pushd $TMP/files >/dev/null && git commit -F leaky.txt"
run 2 "git -C ~/dir then relative -F (HOME expanded)" "$TMP/plain" HOME="$TMP" -- \
  "git -C ~/files commit -F leaky.txt"
run 0 "near-miss: cd - with no prior cd stays put" "$TMP/plain" "${NOENV[@]}" -- \
  "cd - && git commit -F leaky.txt"
run 0 "cd <leaky dir> then cd - returns before the relative -F" "$TMP/plain" "${NOENV[@]}" -- \
  "cd $TMP/files && cd - && git commit -F leaky.txt"
run 2 "cd <other dir> then cd - returns to the leaky cwd" "$TMP/files" "${NOENV[@]}" -- \
  "cd $TMP/plain && cd - >/dev/null && git commit -F leaky.txt"
run 2 "unfollowed cd \$VAR still moves OLDPWD: cd - returns to the leaky dir" "$TMP/plain" UNSET="$TMP/plain" -- \
  "cd $TMP/files && cd \$UNSET && cd - && git commit -F leaky.txt"
run 2 "bare cd goes to \$HOME (the leaky dir)" "$TMP/plain" HOME="$TMP/files" -- \
  "cd && git commit -F leaky.txt"
run 0 "near-miss: bare cd leaves the leaky cwd for \$HOME" "$TMP/files" HOME="$TMP/plain" -- \
  "cd && git commit -F leaky.txt"
# With HOME unset bash's bare cd fails and leaves OLDPWD at the start, so
# `cd -` returns there (plain), not to the leaky dir.
run 0 "bare cd with HOME unset moves nothing: cd - returns to the start" "$TMP/plain" -u HOME "${NOENV[@]}" -- \
  "cd $TMP/files && cd && cd - && git commit -F leaky.txt"
# `cd ~-` is not followed, so the directory stays (files). Not discriminating
# across the known-fail change (the hook's start is the payload cwd); coverage.
run 2 "cd ~- is not followed: the leaky cwd stays" "$TMP/files" "${NOENV[@]}" -- \
  "cd ~- && git commit -F leaky.txt"
# With no such user bash leaves `~other` literal and cd enters a directory of
# that name in the cwd: here a crafted one holding the leaky body.
mkdir -p "$TMP/tilde/~other"
cp "$TMP/files/leaky.txt" "$TMP/tilde/~other/leaky.txt"
run 2 "cd ~other enters a literal ~other dir before the relative -F" "$TMP/tilde" "${NOENV[@]}" -- \
  "cd ~other && git commit -F leaky.txt"
run 0 "near-miss: cd ~other with no literal ~other dir stays put" "$TMP/plain" "${NOENV[@]}" -- \
  "cd ~other && git commit -F leaky.txt"
run 2 'cd "$UNSETVAR" && git commit -F leaky.txt from the leaky dir' "$TMP/files" -u UNSETVAR "${NOENV[@]}" -- \
  'cd "$UNSETVAR" && git commit -F leaky.txt'

# =============================================================================
# Group 9: the added pre-push layer
# =============================================================================
# The pre-push is in force in a repo marked public whose effective
# core.hooksPath is the plugin's git-hooks dir. It is an added layer: rule 1
# still matches git commit|tag|notes text there, exactly as base.
HOOKS_DIR=$(cd "$SCRIPT_DIR/../git-hooks" && pwd)
ACTIVE="$TMP/gactive"
printf '[core]\n\thooksPath = %s\n' "$HOOKS_DIR" >"$ACTIVE"
PUBW="$TMP/pubwork"
git init -q "$PUBW"
git -C "$PUBW" commit -q --allow-empty -m base
git -C "$PUBW" config seyag.publicRepo true
run 2 "in force (public + installed): the git commit text item stays" "$PUBW" GIT_CONFIG_GLOBAL="$ACTIVE" -- \
  "git commit -m \"x ${LINK}\""
assert_out "in force: the commit text matched" present "the command text"
run 2 "in force: the git tag text item stays" "$PUBW" GIT_CONFIG_GLOBAL="$ACTIVE" -- \
  "git tag -a v1 -m \"rel ${LINK}\""
run 2 "active but not public: base (the pre-push checks public repos only)" "$WORK" GIT_CONFIG_GLOBAL="$ACTIVE" -- \
  "git commit -m \"x ${LINK}\""
run 2 "public, hook not installed: base" "$PUBW" "${NOENV[@]}" -- \
  "git commit -m \"x ${LINK}\""
git -C "$PUBW" config core.hooksPath .husky/_
run 2 "public + global install, repo-local hooksPath (husky): base" "$PUBW" GIT_CONFIG_GLOBAL="$ACTIVE" -- \
  "git commit -m \"x ${LINK}\""
git -C "$PUBW" config --unset core.hooksPath
run 2 "in force, a waived bypass token on the push: the commit text still blocks" "$PUBW" GIT_CONFIG_GLOBAL="$ACTIVE" -- \
  "git commit -m \"x ${LINK}\" && SYG_ALLOW_SESSION_URL=1 git push --no-verify origin main"
assert_out "the commit text matched" present "the command text"
run 2 "enforcing: a body file still blocks" "$PUBW" GIT_CONFIG_GLOBAL="$ACTIVE" -- \
  "git commit -F $TMP/files/leaky.txt"
run 2 "enforcing: gh pr create keeps its item" "$PUBW" GIT_CONFIG_GLOBAL="$ACTIVE" -- \
  "gh pr create --title t --body \"see ${LINK}\""

# =============================================================================
# Group 10: pre-push bypass tokens block where the hook is in force, with no
# terms file
# =============================================================================
# This hook never reads SYG_PRIVATE_TERMS_FILE; each run unsets it to show the
# blocks do not need it. NT also carries the install (the scratch global
# hooksPath), so the hook is in force in the public PUBW.
run 0 "public, no install: git push --no-verify passes" "$PUBW" -u SYG_PRIVATE_TERMS_FILE -- \
  "git push --no-verify origin main"
NT=(-u SYG_PRIVATE_TERMS_FILE GIT_CONFIG_GLOBAL="$ACTIVE")
run 2 "public, installed, no terms file: git push --no-verify blocks" "$PUBW" "${NT[@]}" -- \
  "git push --no-verify origin main"
assert_out "names the token and this hook's bypass" present \
  "blocked: --no-verify would get a push past the seyag pre-push"
assert_out "the waiver is this hook's" present "SYG_ALLOW_SESSION_URL=1"
run 2 "public: git push --no-veri (prefix)" "$PUBW" "${NT[@]}" -- "git push --no-veri origin main"
run 0 "public: git push -n (--dry-run) passes" "$PUBW" "${NT[@]}" -- "git push -n origin main"
run 2 "public: git -c core.hooksPath= blocks" "$PUBW" "${NT[@]}" -- "git -c core.hooksPath=/dev/null push"
run 2 "public: git -c include.path= blocks" "$PUBW" "${NT[@]}" -- "git -c include.path=/x push"
# The prefilter's case fold must not follow the locale: under tr_TR, `I`
# lowercases to a dotless i, so an uppercase INCLUDE or ALIAS key would skip
# the whole check. fetch keeps commit/tag/notes/push out of the command, so the
# folded keyword match alone lets these rows through the prefilter.
run 2 "public: git -c INCLUDE.path= fetch blocks (key case)" "$PUBW" "${NT[@]}" -- "git -c INCLUDE.path=/x fetch"
run 2 "public: git -c ALIAS.f= f blocks (key case)" "$PUBW" "${NT[@]}" -- "git -c ALIAS.f='!sh ./x' f"
# shellcheck source=tests/tr-locale.sh
. "$SCRIPT_DIR/../../../tests/tr-locale.sh"
if syg_tr_locale "$TMP/loc"; then
  run 2 "public, tr_TR: git -c INCLUDE.path= fetch blocks" "$PUBW" "${NT[@]}" "${SYG_TR_ENV[@]}" -- \
    "git -c INCLUDE.path=/x fetch"
  run 2 "public, tr_TR: git -c ALIAS.f= f blocks" "$PUBW" "${NT[@]}" "${SYG_TR_ENV[@]}" -- \
    "git -c ALIAS.f='!sh ./x' f"
elif syg_tr_required; then
  printf 'FAIL  no tr_TR locale on this host, and SYG_PROBE_REQUIRE_SANDBOX=1 requires the Turkish-locale prefilter rows\n'
  FAILURES=$((FAILURES + 1))
else
  printf 'SKIP  no tr_TR locale on this host: the Turkish-locale prefilter rows\n'
fi
run 2 "public: git config --unset core.hooksPath blocks" "$PUBW" "${NT[@]}" -- \
  "git config --unset core.hooksPath"
run 0 "public, read twin: git config --get core.hooksPath" "$PUBW" "${NT[@]}" -- \
  "git config --get core.hooksPath"
run 2 "public: git config --edit blocks" "$PUBW" "${NT[@]}" -- "git config --edit"
run 2 "public: GIT_CONFIG_GLOBAL= blocks" "$PUBW" "${NT[@]}" -- "GIT_CONFIG_GLOBAL=/dev/null git push"
run 2 "public: HOME= on a push blocks" "$PUBW" "${NT[@]}" -- "HOME=/tmp/acme git push origin main"
run 2 "public: git update-ref refs/remotes/ blocks" "$PUBW" "${NT[@]}" -- \
  "git update-ref refs/remotes/origin/main HEAD"
run 2 "public: git send-pack blocks" "$PUBW" "${NT[@]}" -- "git send-pack /tmp/acme.git main"
run 2 "a --global hooksPath write from a non-public repo blocks (global install present)" "$WORK" "${NT[@]}" -- \
  "git config --global core.hooksPath /tmp/elsewhere"
run 0 "twin: the same write with no global install" "$WORK" -u SYG_PRIVATE_TERMS_FILE -- \
  "git config --global core.hooksPath /tmp/elsewhere"
run 0 "bypass: SYG_ALLOW_SESSION_URL=1 on the push" "$PUBW" "${NT[@]}" -- \
  "SYG_ALLOW_SESSION_URL=1 git push --no-verify origin main"
run 2 "bypass last assignment wins (=0)" "$PUBW" "${NT[@]}" -- \
  "SYG_ALLOW_SESSION_URL=1 SYG_ALLOW_SESSION_URL=0 git push --no-verify origin main"
run 0 "bypass: SYG_ALLOW_SESSION_URL=1 GIT_CONFIG_GLOBAL= on the push itself is waived" "$PUBW" "${NT[@]}" -- \
  "SYG_ALLOW_SESSION_URL=1 GIT_CONFIG_GLOBAL=/dev/null git push origin main"
run 2 "a bypass on another command does not waive an export of GIT_CONFIG_GLOBAL" "$PUBW" "${NT[@]}" -- \
  "SYG_ALLOW_SESSION_URL=1 true; export GIT_CONFIG_GLOBAL=/tmp/x; git push origin main"
assert_out "names GIT_CONFIG_GLOBAL past another command's bypass" present "blocked: GIT_CONFIG_GLOBAL would get"
run 2 "a bypass on another command does not waive a GIT_CONFIG_GLOBAL= prefix" "$PUBW" "${NT[@]}" -- \
  "SYG_ALLOW_SESSION_URL=1 true; GIT_CONFIG_GLOBAL=/tmp/x git push origin main"
run 2 "a bypassed-looking command inside double quotes is not waived" "$PUBW" "${NT[@]}" -- \
  "echo \"x; SYG_ALLOW_SESSION_URL=1 GIT_CONFIG_GLOBAL=/tmp/x git push\""
run 2 "a bypassed-looking command inside single quotes is not waived" "$PUBW" "${NT[@]}" -- \
  "echo 'x; SYG_ALLOW_SESSION_URL=1 GIT_CONFIG_GLOBAL=/tmp/x git push'"
run 2 "env --unset HOME on a push (space form) blocks" "$PUBW" "${NT[@]}" -- "env --unset HOME git push origin main"
run 2 "env - on a push blocks" "$PUBW" "${NT[@]}" -- "env - git push origin main"
run 2 "env --uns HOME on a push (abbreviated --unset) blocks" "$PUBW" "${NT[@]}" -- "env --uns HOME git push origin main"
assert_out "names env -u HOME for --uns" present "blocked: env -u HOME on a push would get"
run 0 "twin: env --uns FOO on a push passes" "$PUBW" "${NT[@]}" -- "env --uns FOO git push origin main"
run 2 "path-qualified env: /usr/bin/env -i on a push blocks" "$PUBW" "${NT[@]}" -- "/usr/bin/env -i git push origin main"
run 2 "path-qualified env: /usr/bin/env -u HOME on a push blocks" "$PUBW" "${NT[@]}" -- "/usr/bin/env -u HOME git push origin main"
run 2 "path-qualified env: /usr/bin/env - on a push blocks" "$PUBW" "${NT[@]}" -- "/usr/bin/env - git push origin main"
run 2 "path-qualified env: /usr/bin/env --uns HOME on a push blocks" "$PUBW" "${NT[@]}" -- "/usr/bin/env --uns HOME git push origin main"
assert_out "names env -u HOME for /usr/bin/env --uns" present "blocked: env -u HOME on a push would get"
run 0 "twin: /usr/bin/env -u FOO on a push passes" "$PUBW" "${NT[@]}" -- "/usr/bin/env -u FOO git push origin main"
run 2 "env --ignore-e on a push (abbreviated --ignore-environment) blocks" "$PUBW" "${NT[@]}" -- \
  "env --ignore-e git push origin main"
run 2 "env --i on a push (shortest abbreviation of --ignore-environment) blocks" "$PUBW" "${NT[@]}" -- \
  "env --i git push origin main"
run 2 "comment-hidden opener before git push --no-verify blocks" "$PUBW" "${NT[@]}" -- \
  $'# <<x\ngit push --no-verify origin main\nx'
run 2 "quote-hidden opener before git push --no-verify blocks" "$PUBW" "${NT[@]}" -- \
  $'echo "<<x"\ngit push --no-verify origin main\nx'
run 0 "not public: git push --no-verify passes" "$WORK" "${NT[@]}" -- \
  "git push --no-verify origin main"

# =============================================================================
# Group 11: read-only gh commands' text is not scanned; write gh commands block
# =============================================================================
run 0 "gh read-only command with a session link in the text: gh pr view" "$WORK" "${NOENV[@]}" -- \
  "gh pr view 1 --json body # ${LINK}"
run 2 "gh write command with a session link in the text: gh pr create" "$WORK" "${NOENV[@]}" -- \
  "gh pr create --title t --body \"${LINK}\""

# =============================================================================
# Group 12: wrapper-invoked gh commands (SYG_GH_WRAPPERS)
# =============================================================================
run 2 "gh wrapper colon-form write with --body-file blocks" "$WORK" SYG_GH_WRAPPERS=myops -- \
  "myops gh:pr-edit --body-file $TMP/files/leaky.txt"
assert_out "wrapper colon write names the body file" present "file $TMP/files/leaky.txt"
assert_out "wrapper colon write masks the session id" absent "$ID"
run 2 "gh wrapper plain two-word form with --body-file blocks" "$WORK" SYG_GH_WRAPPERS=myops -- \
  "myops gh pr edit --body-file $TMP/files/leaky.txt"
assert_out "wrapper plain write names the body file" present "file $TMP/files/leaky.txt"
assert_out "wrapper plain write masks the session id" absent "$ID"
run 0 "gh wrapper colon-form read stays silent" "$WORK" SYG_GH_WRAPPERS=myops -- \
  "myops gh:pr-view 1 --json body # ${LINK}"
run 0 "gh wrapper plain read stays silent" "$WORK" SYG_GH_WRAPPERS=myops -- \
  "myops gh pr view 1 --json body # ${LINK}"
run 0 "gh wrapper opt-in boundary: unset SYG_GH_WRAPPERS stays silent" "$WORK" -u SYG_GH_WRAPPERS -- \
  "myops gh:pr-edit --body-file $TMP/files/leaky.txt"
run 2 "gh wrapper plain two-token form without literal gh: myops ci pr edit --body-file blocks" "$WORK" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci pr edit --body-file $TMP/files/leaky.txt"
assert_out "wrapper plain two-token write names the body file" present "file $TMP/files/leaky.txt"
assert_out "wrapper plain two-token write masks the session id" absent "$ID"
run 0 "gh wrapper plain two-token read without literal gh stays silent" "$WORK" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci pr view 1 --json body # ${LINK}"
run 2 "gh wrapper gh:api -F x=@file blocks" "$WORK" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci gh:api repos/example/one/issues -F x=@$TMP/files/leaky.txt"
assert_out "wrapper gh:api -F names the file" present "file $TMP/files/leaky.txt"
run 2 "gh wrapper gh:api --input file blocks" "$WORK" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci gh:api repos/example/one/issues --input $TMP/files/leaky.txt"
assert_out "wrapper gh:api --input names the file" present "file $TMP/files/leaky.txt"
run 0 "gh wrapper bypass: own-prefix SYG_ALLOW_SESSION_URL=1 passes" "$WORK" SYG_GH_WRAPPERS="myops ci" -- \
  "SYG_ALLOW_SESSION_URL=1 myops ci pr edit --body-file $TMP/files/leaky.txt"
run 2 "gh wrapper closed-text: plain VAR= prefix on a read keeps the text" "$WORK" SYG_GH_WRAPPERS="myops ci" -- \
  "FOO=1 myops ci pr list # ${LINK}"
assert_out "wrapper VAR= prefix names the command text" present "the command text"
run 2 "gh wrapper repo create --source <repo> --push captures the directory" "$TMP/plain" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci repo create me/x --private --source $WORK --push"
assert_out "wrapper repo create message names the short sha" present "commit $LEAKY_SHA subject line"
run 2 "gh wrapper intervening word before gh:pr-view forces text scan" "$WORK" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci --quiet gh:pr-view 1 --json body # ${LINK}"
assert_out "wrapper intervening word names the command text" present "the command text"
run 0 "gh wrapper anchored plain form: later subcommand-looking word is not a gh command" "$WORK" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci task run unit --body-file $TMP/files/leaky.txt"
run 2 "gh wrapper colon single-split: gh:repo-set-default scans text" "$WORK" SYG_GH_WRAPPERS="myops ci" -- \
  "myops ci gh:repo-set-default o/r # ${LINK}"
run 2 "gh wrapper basename match on argv[0]" "$WORK" SYG_GH_WRAPPERS="myops ci" -- \
  "/usr/local/bin/myops ci pr edit --body-file $TMP/files/leaky.txt"
run 2 "gh wrapper basename match on configured token" "$WORK" SYG_GH_WRAPPERS="./bin/myops ci" -- \
  "myops ci pr edit --body-file $TMP/files/leaky.txt"
assert_out "path-qualified wrapper write names the body file" present "file $TMP/files/leaky.txt"
assert_out "path-qualified wrapper write masks the session id" absent "$ID"
run 0 "gh wrapper flag before anchored plain-form operation leaves command unscanned" "$WORK" SYG_GH_WRAPPERS=myops -- \
  "myops --verbose pr edit --body-file $TMP/files/leaky.txt"

# =============================================================================
# Group 13: manifest timeout pin (#517 low 1) & except Exception propagation (#517 low 4, R3 c)
# =============================================================================
MANIFEST="$SCRIPT_DIR/events.json"
[ -e "$MANIFEST" ] || MANIFEST="$SCRIPT_DIR/hooks.json"
HJ_T=$(jq -r '([.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[]
  | select(.command | endswith(" session-url-gate")) | .timeout] | .[0]) // "missing"' \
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

EXC_DIR="$TMP/exc_copy"
mkdir -p "$EXC_DIR/lib/checks"
cp "$HOOK" "$EXC_DIR/session-url-gate.sh"
cp "$SCRIPT_DIR"/lib/*.py "$EXC_DIR/lib/"
# The judgment lives in lib/checks/session-url-gate.py now; the wrapper only
# execs lib/cli_runner.py, so the copy needs the checks dir too.
cp "$SCRIPT_DIR"/lib/checks/*.py "$EXC_DIR/lib/checks/"
cat >"$EXC_DIR/lib/outbound.py" <<'PYEOF'
import os
import git_unanswered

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
HOOK="$EXC_DIR/session-url-gate.sh"
run 2 "except Exception with non-empty git record blocks on git did not answer" "$WORK" SHIM_RECORD=1 -- \
  "git commit -m clean"
assert_out "except Exception (non-empty record): names git did not answer" present "git did not answer"
assert_out "except Exception (non-empty record): names diff" present "diff"
run 1 "except Exception with empty git record propagates non-zero exit (1)" "$WORK" SHIM_RECORD=0 -- \
  "git commit -m clean"

SYN_DIR="$TMP/syn_copy"
mkdir -p "$SYN_DIR/lib/checks"
cp "$HOOK" "$SYN_DIR/session-url-gate.sh"
cp "$SCRIPT_DIR"/lib/*.py "$SYN_DIR/lib/"
cp "$SCRIPT_DIR"/lib/checks/*.py "$SYN_DIR/lib/checks/"
cat >"$SYN_DIR/lib/outbound.py" <<'PYEOF'
def broken(:
PYEOF
HOOK="$SYN_DIR/session-url-gate.sh"
run 0 "SyntaxError in lazily imported lib stays fail-open (exit 0)" "$WORK" -- \
  "git commit -m clean"
HOOK="$ORIG_HOOK"

if [ "$FAILURES" -ne 0 ]; then
  printf '\n%d probe case(s) FAILED\n' "$FAILURES"
  exit 1
fi
printf '\nall session-url-gate probe cases passed\n'
