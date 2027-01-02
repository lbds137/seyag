#!/bin/bash
# Fixture check for run.sh (the seyag hook dispatcher).
#   1. a project-local .claude/hooks/<name>.sh that the project's settings wire →
#      silent exit 0 (yield); a copy no settings file names leaves the plugin hook on
#   2. no project copy → the plugin hook runs; exit 2 + stderr pass through
#   3. stdin reaches the hook; stdout passes through
#   4. PYTHONPYCACHEPREFIX points hooks at a per-user bytecode cache (a caller's
#      absolute prefix wins; a relative one is ignored; no absolute cache dir →
#      PYTHONDONTWRITEBYTECODE=1); the same prefix reaches `python3 -I` hooks as
#      SYG_PY_CACHE_ARG (-B when none)
#   5. sdk-* entrypoints skip the turn-shape hooks; a background session a person
#      drives (entrypoint cli, SESSION_ATTENDED=0) keeps them
#   6. GIT_OPTIONAL_LOCKS=0 reaches every git call a hook makes
#   7. components: SYG_PROFILE / SYG_ENABLE / SYG_DISABLE pick which hooks run;
#      a missing registry, an unknown profile or a broken resolver fails toward on
#   8. event mode (run.sh --event <Event>): matcher selection, parallel runs, and
#      the merge of blocks, context, systemMessage and stderr in hooks.json order
#      (8f forces the plain-C locale fallback and asserts strict UTF-8 JSON)
#   9. stdin contract: every skip path drains the caller's pipe (a >64KB payload
#      makes a non-draining exit deterministic), and the exec path consumes
# Uses throwaway fake hooks placed next to run.sh in temp copies, so the real
# hooks are never involved (except the one real SessionStart case in 8 and the
# agy Stop rows in 8d, which run the real gates over converted agy transcripts).
#
# Usage: hooks/run.probe.sh   (from anywhere)

set -uo pipefail
unset SYG_EVENT_CMD # a machine that sets it would get fake events from this probe

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# run.sh's syntax-ok stamps go under the cache dir: fixture runs write to this
# probe's own cache, never the real ~/.cache/seyag (runsh unsets it per call).
export XDG_CACHE_HOME="$TMP/xdg-cache"

mkdir -p "$TMP/plugin/hooks" "$TMP/proj-with/.claude/hooks" "$TMP/proj-without"
cp "$SCRIPT_DIR/run.sh" "$TMP/plugin/hooks/run.sh"
# The component registry and its resolver sit next to run.sh, as in the plugin.
mkdir -p "$TMP/plugin/hooks/lib"
cp "$SCRIPT_DIR/components.tsv" "$TMP/plugin/hooks/components.tsv"
cp "$SCRIPT_DIR/lib/components.sh" "$TMP/plugin/hooks/lib/components.sh"
RUN="$TMP/plugin/hooks/run.sh"
# Every run.sh call starts without the caller's entrypoint/attended env, so a probe
# run inside an sdk-* or background session cannot flip the cases below. A case
# sets them itself with leading NAME=value arguments.
runsh() {
  local -a set=()
  while [[ "${1:-}" == *=* ]]; do set+=("$1"); shift; done
  env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE \
    -u SYG_FAIL_CLOSED_HOOKS -u PYTHONPYCACHEPREFIX -u PYTHONDONTWRITEBYTECODE -u XDG_CACHE_HOME \
    HOME="$TMP/home" "${set[@]+"${set[@]}"}" bash "$RUN" "$@"
}

cat > "$TMP/plugin/hooks/fake-guard.sh" <<'EOF'
#!/bin/bash
IN=$(cat)
echo "stdout:$IN:${PYTHONPYCACHEPREFIX:-unset}:${PYTHONDONTWRITEBYTECODE:-unset}"
echo "BLOCKED by fake-guard" >&2
exit 2
EOF
echo '#!/bin/bash' > "$TMP/proj-with/.claude/hooks/fake-guard.sh"
# The project's settings wire its copy: that is what makes the copy win.
proj_wires() { # $1 settings file, $2.. hook names
  local f=$1; shift
  printf '%s\n' "$@" | jq -R . | jq -s '{hooks: {PreToolUse: [{matcher: "Bash", hooks: [.[]
    | {type: "command", command: ("bash \"$CLAUDE_PROJECT_DIR/.claude/hooks/" + . + ".sh\"")}]}]}}' > "$f"
}
proj_wires "$TMP/proj-with/.claude/settings.json" fake-guard
# Copies no settings file wires: a stray file, a settings file naming another
# hook, and a name that only contains the hook's name.
for p in proj-stray proj-other proj-longer; do
  mkdir -p "$TMP/$p/.claude/hooks"
  echo '#!/bin/bash' > "$TMP/$p/.claude/hooks/fake-guard.sh"
done
proj_wires "$TMP/proj-other/.claude/settings.json" other-guard
proj_wires "$TMP/proj-longer/.claude/settings.json" not-fake-guard
mkdir -p "$TMP/proj-local/.claude/hooks"
echo '#!/bin/bash' > "$TMP/proj-local/.claude/hooks/fake-guard.sh"
proj_wires "$TMP/proj-local/.claude/settings.local.json" fake-guard

fail=0
check() { # $1 label, $2 want-rc, $3 got-rc, $4 want-stdout, $5 got-stdout, $6 want-stderr, $7 got-stderr
  if [ "$3" = "$2" ] && [ "$5" = "$4" ] && [ "$7" = "$6" ]; then
    echo "ok   [$3]: $1"
  else
    echo "FAIL [rc $3 want $2 | stdout '$5' want '$4' | stderr '$7' want '$6']: $1"
    fail=1
  fi
}

# --- 1. project copy exists → yield silently ----------------------------------
OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-with" runsh fake-guard 2>"$TMP/err")
RC=$?
check "project copy present → silent exit 0" 0 "$RC" "" "$OUT" "" "$(cat "$TMP/err")"

# --- 1b. CLAUDE_PROJECT_DIR unset → falls back to PWD --------------------------
OUT=$(cd "$TMP/proj-with" && printf 'payload' | (unset CLAUDE_PROJECT_DIR; runsh fake-guard) 2>"$TMP/err")
RC=$?
check "no CLAUDE_PROJECT_DIR, project copy in PWD → yield" 0 "$RC" "" "$OUT" "" "$(cat "$TMP/err")"

# --- 1c. a copy only settings.local.json wires → yield -------------------------
OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-local" runsh fake-guard 2>"$TMP/err")
RC=$?
check "project copy wired by settings.local.json → silent exit 0" 0 "$RC" "" "$OUT" "" "$(cat "$TMP/err")"

# --- 1d. a copy the project's settings do not wire → the plugin's hook runs ----
# A file with a guard's name that nothing runs must not switch the guard off.
for p in proj-stray proj-other proj-longer; do
  OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/$p" runsh fake-guard 2>"$TMP/err")
  RC=$?
  check "project copy not wired in the project's settings ($p) → the plugin's hook runs" \
    2 "$RC" "stdout:payload:$TMP/home/.cache/seyag/pycache:unset" "$OUT" "BLOCKED by fake-guard" "$(cat "$TMP/err")"
done

# --- 2. no project copy → passthrough of rc 2, stdout, stderr ------------------
OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh HOME="$TMP/home" fake-guard 2>"$TMP/err")
RC=$?
check "no project copy → exit 2, stdin/stdout/stderr pass through, PYTHONPYCACHEPREFIX under HOME/.cache" \
  2 "$RC" "stdout:payload:$TMP/home/.cache/seyag/pycache:unset" "$OUT" "BLOCKED by fake-guard" "$(cat "$TMP/err")"

# --- 2a-2e. the bytecode cache prefix: XDG, a relative XDG, a caller's prefix, no cache dir
OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh XDG_CACHE_HOME="$TMP/xdg" fake-guard 2>"$TMP/err")
RC=$?
check "XDG_CACHE_HOME absolute → PYTHONPYCACHEPREFIX under it" \
  2 "$RC" "stdout:payload:$TMP/xdg/seyag/pycache:unset" "$OUT" "BLOCKED by fake-guard" "$(cat "$TMP/err")"

OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh XDG_CACHE_HOME=rel/xdg HOME="$TMP/home" fake-guard 2>"$TMP/err")
RC=$?
check "relative XDG_CACHE_HOME → falls back to HOME/.cache" \
  2 "$RC" "stdout:payload:$TMP/home/.cache/seyag/pycache:unset" "$OUT" "BLOCKED by fake-guard" "$(cat "$TMP/err")"

OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh PYTHONPYCACHEPREFIX="$TMP/mine" HOME="$TMP/home" fake-guard 2>"$TMP/err")
RC=$?
check "caller's PYTHONPYCACHEPREFIX wins" \
  2 "$RC" "stdout:payload:$TMP/mine:unset" "$OUT" "BLOCKED by fake-guard" "$(cat "$TMP/err")"

OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh HOME= fake-guard 2>"$TMP/err")
RC=$?
check "no cache dir (HOME empty, XDG unset) → no prefix, PYTHONDONTWRITEBYTECODE=1" \
  2 "$RC" "stdout:payload:unset:1" "$OUT" "BLOCKED by fake-guard" "$(cat "$TMP/err")"

OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh PYTHONDONTWRITEBYTECODE=1 HOME="$TMP/home" fake-guard 2>"$TMP/err")
RC=$?
check "caller's PYTHONDONTWRITEBYTECODE=1 is kept alongside the cache prefix" \
  2 "$RC" "stdout:payload:$TMP/home/.cache/seyag/pycache:1" "$OUT" "BLOCKED by fake-guard" "$(cat "$TMP/err")"

# --- 2f-2i. SYG_PY_CACHE_ARG: the carrier of the prefix for hooks' `python3 -I` ------
# python3 -I ignores PYTHONPYCACHEPREFIX, so run.sh exports the prefix as an -X
# argument (one word); with no cache to use it exports -B.
cat > "$TMP/plugin/hooks/fake-arg.sh" <<'EOF'
#!/bin/bash
echo "arg:${SYG_PY_CACHE_ARG-unset}"
exit 2
EOF
OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh HOME="$TMP/home" fake-arg 2>"$TMP/err")
RC=$?
check "SYG_PY_CACHE_ARG: HOME default → -Xpycache_prefix=<HOME>/.cache/seyag/pycache" \
  2 "$RC" "arg:-Xpycache_prefix=$TMP/home/.cache/seyag/pycache" "$OUT" "" "$(cat "$TMP/err")"

OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh PYTHONPYCACHEPREFIX="$TMP/mine" HOME="$TMP/home" fake-arg 2>"$TMP/err")
RC=$?
check "SYG_PY_CACHE_ARG: caller's PYTHONPYCACHEPREFIX → -Xpycache_prefix=<that prefix>" \
  2 "$RC" "arg:-Xpycache_prefix=$TMP/mine" "$OUT" "" "$(cat "$TMP/err")"

OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh HOME= fake-arg 2>"$TMP/err")
RC=$?
check "SYG_PY_CACHE_ARG: no cache dir → -B, no absolute cache dir" \
  2 "$RC" "arg:-B" "$OUT" "" "$(cat "$TMP/err")"

OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh PYTHONDONTWRITEBYTECODE=1 HOME="$TMP/home" fake-arg 2>"$TMP/err")
RC=$?
check "SYG_PY_CACHE_ARG: caller's PYTHONDONTWRITEBYTECODE=1 → -B" \
  2 "$RC" "arg:-B" "$OUT" "" "$(cat "$TMP/err")"

OUT=$(printf 'payload' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh PYTHONPYCACHEPREFIX=rel/pc HOME="$TMP/home" fake-arg 2>"$TMP/err")
RC=$?
check "SYG_PY_CACHE_ARG: caller's relative PYTHONPYCACHEPREFIX → -B (not a relative -X)" \
  2 "$RC" "arg:-B" "$OUT" "" "$(cat "$TMP/err")"

# --- 3. unknown / unsafe hook names fail open ----------------------------------
printf '' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh no-such-hook >/dev/null 2>&1
RC=$?
[ "$RC" = 0 ] && echo "ok   [0]: unknown hook name fails open" || { echo "FAIL [$RC]: unknown hook name"; fail=1; }
printf '' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh ../fake-guard >/dev/null 2>&1
RC=$?
[ "$RC" = 0 ] && echo "ok   [0]: path-traversal name refused" || { echo "FAIL [$RC]: path-traversal name"; fail=1; }

# --- 4. a hook with a syntax error fails open instead of exiting 2 -------------
printf '#!/bin/bash\nif then fi (\n' > "$TMP/plugin/hooks/broken-guard.sh"
printf '' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh broken-guard >/dev/null 2>"$TMP/err"
RC=$?
[ "$RC" = 0 ] && grep -q "syntax error" "$TMP/err" && echo "ok   [0]: syntax error fails open with a note" \
  || { echo "FAIL [$RC]: syntax error should fail open"; fail=1; }

# --- 5. headless (sdk-*) runs skip turn-shape hooks but keep shell guards -------
# Leading NAME=value args to runsh are set after the base unset, so each case
# controls the entrypoint/attended env itself.
cp "$TMP/plugin/hooks/fake-guard.sh" "$TMP/plugin/hooks/turn-end-shape-gate.sh"
cp "$TMP/plugin/hooks/fake-guard.sh" "$TMP/plugin/hooks/promise-ledger-check.sh"
printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh CLAUDE_CODE_ENTRYPOINT=sdk-cli turn-end-shape-gate >/dev/null 2>&1
RC=$?
[ "$RC" = 0 ] && echo "ok   [0]: sdk-cli run skips a turn-shape hook" || { echo "FAIL [$RC]: sdk-cli turn-shape hook should be skipped"; fail=1; }
printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh CLAUDE_CODE_ENTRYPOINT=sdk-cli promise-ledger-check >/dev/null 2>&1
RC=$?
[ "$RC" = 0 ] && echo "ok   [0]: sdk-cli run skips promise-ledger-check" || { echo "FAIL [$RC]: sdk-cli promise-ledger-check should be skipped"; fail=1; }
printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh CLAUDE_CODE_ENTRYPOINT=sdk-cli fake-guard >/dev/null 2>&1
RC=$?
[ "$RC" = 2 ] && echo "ok   [2]: sdk-cli run still runs a shell guard" || { echo "FAIL [$RC]: sdk-cli shell guard should still run"; fail=1; }
printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh CLAUDE_CODE_ENTRYPOINT=sdk-ts turn-end-shape-gate >/dev/null 2>&1
RC=$?
[ "$RC" = 0 ] && echo "ok   [0]: sdk-ts run skips a turn-shape hook" || { echo "FAIL [$RC]: sdk-ts turn-shape hook should be skipped"; fail=1; }
printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CODE_SESSION_ATTENDED=0 turn-end-shape-gate >/dev/null 2>&1
RC=$?
[ "$RC" = 2 ] && echo "ok   [2]: background session a person drives (cli, ATTENDED=0) keeps turn-shape hooks" || { echo "FAIL [$RC]: background session (cli, ATTENDED=0) turn-shape hook should run"; fail=1; }
printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh turn-end-shape-gate >/dev/null 2>&1
RC=$?
[ "$RC" = 2 ] && echo "ok   [2]: entrypoint unset keeps turn-shape hooks" || { echo "FAIL [$RC]: unset entrypoint turn-shape hook should run"; fail=1; }

cp "$TMP/plugin/hooks/fake-guard.sh" "$TMP/plugin/hooks/route-check.sh"
printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh CLAUDE_CODE_ENTRYPOINT=sdk-cli route-check >/dev/null 2>&1
RC=$?
[ "$RC" = 2 ] && echo "ok   [2]: route-check is not on the sdk skip list (a headless run on the wrong route is still wrong)" || { echo "FAIL [$RC]: route-check must run under sdk-cli"; fail=1; }

# --- 6. GIT_OPTIONAL_LOCKS=0 reaches every git call a hook makes ---------------
# A fake git first on PATH records the variable per call. The real
# temporal-marker-guard runs (a worktree `git diff` on git add / commit), via the
# real run.sh next to this probe.
mkdir -p "$TMP/fakebin" "$TMP/scratch-repo"
cat > "$TMP/fakebin/git" <<'EOF'
#!/bin/bash
echo "${GIT_OPTIONAL_LOCKS-unset}" >> "$GIT_LOCKS_LOG"
exit 0
EOF
chmod +x "$TMP/fakebin/git"
: > "$TMP/git-locks.log"
EV=$(jq -n --arg d "$TMP/scratch-repo" '{tool_name:"Bash",tool_input:{command:"git add f && git commit -m x"},cwd:$d}')
printf '%s' "$EV" | env -u GIT_OPTIONAL_LOCKS -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS GIT_LOCKS_LOG="$TMP/git-locks.log" PATH="$TMP/fakebin:$PATH" \
  CLAUDE_PROJECT_DIR="$TMP/proj-without" bash "$SCRIPT_DIR/run.sh" temporal-marker-guard >/dev/null 2>&1
calls=$(wc -l < "$TMP/git-locks.log")
nonzero=$(grep -vxc '0' "$TMP/git-locks.log")
if [ "$calls" -ge 1 ] && [ "$nonzero" = 0 ]; then
  echo "ok   [0]: hook git calls all see GIT_OPTIONAL_LOCKS=0 ($calls recorded)"
else
  echo "FAIL [calls $calls, non-zero values $nonzero: $(tr '\n' ' ' < "$TMP/git-locks.log")]: hook git calls must see GIT_OPTIONAL_LOCKS=0"
  fail=1
fi

# --- 7. components: profiles, SYG_ENABLE, SYG_DISABLE -------------------------
# Every stub below exits 2 when it runs, so rc 2 = the hook ran, rc 0 = skipped.
for h in turn-end-shape-gate recursive-rm-guard context-size-reminder lossy-pipe-guard \
  publish-gate temporal-marker-guard session-start; do
  cp "$TMP/plugin/hooks/fake-guard.sh" "$TMP/plugin/hooks/$h.sh"
done
comp() { # $1 want (ran|skipped), $2 label, then runsh args: NAME=value ... hook
  local want=$1 label=$2 rc wantrc
  shift 2
  printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh "$@" >/dev/null 2>&1
  rc=$?
  if [ "$want" = ran ]; then wantrc=2; else wantrc=0; fi
  if [ "$rc" = "$wantrc" ]; then echo "ok   [$rc]: $label"; else echo "FAIL [rc $rc, want $wantrc ($want)]: $label"; fail=1; fi
}

comp ran     "default: turn-end-shape-gate runs"                          turn-end-shape-gate
comp ran     "default: recursive-rm-guard runs"                           recursive-rm-guard
comp skipped "profile guards: turn-end-shape-gate skipped"                SYG_PROFILE=guards turn-end-shape-gate
comp ran     "profile guards: recursive-rm-guard runs"                    SYG_PROFILE=guards recursive-rm-guard
comp ran     "profile guards: context-size-reminder runs"                 SYG_PROFILE=guards context-size-reminder
comp skipped "profile none: recursive-rm-guard skipped"                   SYG_PROFILE=none recursive-rm-guard
comp ran     "profile none: session-start runs"                           SYG_PROFILE=none session-start
comp ran     "profile bogus behaves as full: turn-end-shape-gate runs"    SYG_PROFILE=bogus turn-end-shape-gate
comp ran     "profile bogus behaves as full: recursive-rm-guard runs"     SYG_PROFILE=bogus recursive-rm-guard
comp ran     "empty profile behaves as full"                              SYG_PROFILE= turn-end-shape-gate
comp skipped "disable guards-shell: lossy-pipe-guard skipped"             SYG_DISABLE=guards-shell lossy-pipe-guard
comp ran     "disable guards-shell: publish-gate runs"                    SYG_DISABLE=guards-shell publish-gate
comp skipped "disable one hook: that hook skipped"                        SYG_DISABLE=lossy-pipe-guard lossy-pipe-guard
comp ran     "disable one hook: a sibling in its component runs"          SYG_DISABLE=lossy-pipe-guard recursive-rm-guard
comp ran     "profile none + enable guards-commit: temporal-marker-guard runs"  SYG_PROFILE=none SYG_ENABLE=guards-commit temporal-marker-guard
comp skipped "profile none + enable guards-commit: other components stay off"   SYG_PROFILE=none SYG_ENABLE=guards-commit recursive-rm-guard
comp ran     "profile none + enable one hook name: that hook runs"        SYG_PROFILE=none SYG_ENABLE=lossy-pipe-guard lossy-pipe-guard
comp skipped "enable and disable the same name: disabled"                 SYG_PROFILE=none SYG_ENABLE=lossy-pipe-guard SYG_DISABLE=lossy-pipe-guard lossy-pipe-guard
comp skipped "enable and disable the same component: disabled"            SYG_ENABLE=guards-shell SYG_DISABLE=guards-shell recursive-rm-guard
comp ran     "disable session: session-start still runs"                  SYG_DISABLE=session session-start
comp ran     "profile none + disable session: session-start still runs"   SYG_PROFILE=none SYG_DISABLE=session session-start
comp skipped "sdk-cli + enable turn-shape: turn-end-shape-gate still skipped"  CLAUDE_CODE_ENTRYPOINT=sdk-cli SYG_ENABLE=turn-shape turn-end-shape-gate
comp skipped "sdk-cli + enable the hook by name: still skipped"           CLAUDE_CODE_ENTRYPOINT=sdk-cli SYG_ENABLE=turn-end-shape-gate turn-end-shape-gate
comp skipped "sdk-cli: context-size-reminder skipped (context component)" CLAUDE_CODE_ENTRYPOINT=sdk-cli context-size-reminder
comp ran     "sdk-cli: recursive-rm-guard still runs"                     CLAUDE_CODE_ENTRYPOINT=sdk-cli recursive-rm-guard
comp skipped "SYG_ROLE_HEADLESS=1 + enable context: context-size-reminder still skipped" SYG_ROLE_HEADLESS=1 SYG_ENABLE=context context-size-reminder
comp skipped "SYG_ROLE_HEADLESS=1 + enable turn-shape: turn-end-shape-gate still skipped" SYG_ROLE_HEADLESS=1 SYG_ENABLE=turn-shape turn-end-shape-gate
comp ran     "SYG_ROLE_HEADLESS=1: recursive-rm-guard still runs"                        SYG_ROLE_HEADLESS=1 recursive-rm-guard
comp ran     "SYG_ROLE_HEADLESS=0: context-size-reminder runs (control)"                 SYG_ROLE_HEADLESS=0 context-size-reminder
comp skipped "separators: commas"                                         SYG_DISABLE=lossy-pipe-guard,publish-gate lossy-pipe-guard
comp skipped "separators: commas (second item)"                           SYG_DISABLE=lossy-pipe-guard,publish-gate publish-gate
comp skipped "separators: spaces"                                         "SYG_DISABLE=lossy-pipe-guard publish-gate" publish-gate
comp skipped "separators: comma plus space"                               "SYG_DISABLE=lossy-pipe-guard, publish-gate" publish-gate
comp skipped "separators: tab"                                            "SYG_DISABLE=lossy-pipe-guard	publish-gate" publish-gate
comp ran     "unknown names in the lists are ignored"                     "SYG_DISABLE=nope,still-nope" SYG_ENABLE=nada recursive-rm-guard

# A temp hooks dir with no components.tsv: every hook runs (fail toward guards on).
mkdir -p "$TMP/plugin2/hooks/lib"
cp "$SCRIPT_DIR/run.sh" "$TMP/plugin2/hooks/run.sh"
cp "$SCRIPT_DIR/lib/components.sh" "$TMP/plugin2/hooks/lib/components.sh"
for h in turn-end-shape-gate recursive-rm-guard; do cp "$TMP/plugin/hooks/fake-guard.sh" "$TMP/plugin2/hooks/$h.sh"; done
for set in "" SYG_PROFILE=none "SYG_DISABLE=guards-shell"; do
  printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" env -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE \
    ${set:+"$set"} bash "$TMP/plugin2/hooks/run.sh" recursive-rm-guard >/dev/null 2>&1
  RC=$?
  [ "$RC" = 2 ] && echo "ok   [2]: components.tsv missing (env '${set:-none}'): recursive-rm-guard runs" \
    || { echo "FAIL [$RC]: components.tsv missing (env '${set:-none}'): recursive-rm-guard should run"; fail=1; }
done

# Variants of the plugin dir: run.sh and the lib are the real ones; the registry is
# replaced per case. mkplug NAME → $TMP/NAME/hooks with stubs for three hooks.
mkplug() {
  mkdir -p "$TMP/$1/hooks/lib"
  cp "$SCRIPT_DIR/run.sh" "$TMP/$1/hooks/run.sh"
  cp "$SCRIPT_DIR/lib/components.sh" "$TMP/$1/hooks/lib/components.sh"
  for h in turn-end-shape-gate recursive-rm-guard context-size-reminder; do
    cp "$TMP/plugin/hooks/fake-guard.sh" "$TMP/$1/hooks/$h.sh"
  done
}
variant() { # $1 want (ran|skipped), $2 label, $3 plugin variant, then runsh-style NAME=value ... hook
  local want=$1 label=$2 pl=$3 rc wantrc
  shift 3
  local -a set=()
  while [[ "${1:-}" == *=* ]]; do set+=("$1"); shift; done
  printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS \
    -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE "${set[@]+"${set[@]}"}" bash "$TMP/$pl/hooks/run.sh" "$@" >/dev/null 2>&1
  rc=$?
  if [ "$want" = ran ]; then wantrc=2; else wantrc=0; fi
  if [ "$rc" = "$wantrc" ]; then echo "ok   [$rc]: $label"; else echo "FAIL [rc $rc, want $wantrc ($want)]: $label"; fail=1; fi
}

# Profiles the guards bundle keeps or drops, for the hooks outside the shell guards.
for h in route-check dispatch-posture-gate pr-monitor-reminder; do cp "$TMP/plugin/hooks/fake-guard.sh" "$TMP/plugin/hooks/$h.sh"; done
comp ran     "profile guards: route-check runs"                           SYG_PROFILE=guards route-check
comp ran     "profile guards: dispatch-posture-gate runs"                 SYG_PROFILE=guards dispatch-posture-gate
comp skipped "profile guards: pr-monitor-reminder skipped"                SYG_PROFILE=guards pr-monitor-reminder
comp ran     "default: pr-monitor-reminder runs"                          pr-monitor-reminder
comp ran     "SYG_PROFILE with surrounding whitespace is trimmed (guards)" "SYG_PROFILE=  guards " recursive-rm-guard
comp skipped "SYG_PROFILE with surrounding whitespace is trimmed (skips turn-shape)" "SYG_PROFILE=  guards " turn-end-shape-gate

# A CRLF registry parses like an LF one: the profile still applies.
mkplug plugin-crlf
sed 's/$/\r/' "$SCRIPT_DIR/components.tsv" > "$TMP/plugin-crlf/hooks/components.tsv"
variant ran     "CRLF registry, default profile: recursive-rm-guard runs"      plugin-crlf recursive-rm-guard
variant skipped "CRLF registry, profile guards: turn-end-shape-gate skipped"   plugin-crlf SYG_PROFILE=guards turn-end-shape-gate
variant ran     "CRLF registry, profile guards: recursive-rm-guard runs"       plugin-crlf SYG_PROFILE=guards recursive-rm-guard

# `full` defines the universe: a hook whose component it does not list is enabled.
mkplug plugin-universe
printf 'recursive-rm-guard\tmystery\nturn-end-shape-gate\tturn-shape\n@profile\tfull\tsession turn-shape\n@profile\tnone\tsession\n' \
  > "$TMP/plugin-universe/hooks/components.tsv"
variant ran     "component outside the full profile: hook enabled even under profile none" plugin-universe SYG_PROFILE=none recursive-rm-guard
variant skipped "a listed component under profile none is still off (control)"             plugin-universe SYG_PROFILE=none turn-end-shape-gate

# `@optin` components start off under every profile until SYG_ENABLE names them; SYG_DISABLE still wins.
printf '@profile\tfull\ta b\n@optin\tb\n' > "$TMP/optin-components.tsv"
optin_case() {
  local want=$1 label=$2 q=$3; shift 3
  env -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS "$@" \
    bash -c 'source "$1"; SYG_COMPONENTS_TSV="$2"; syg_enabled $3' _ "$SCRIPT_DIR/lib/components.sh" "$TMP/optin-components.tsv" "$q"
  RC=$?
  if [ "$RC" = "$want" ]; then
    echo "ok   [$RC]: $label"
  else
    echo "FAIL [$RC]: $label (wanted $want)"
    fail=1
  fi
}
optin_case 1 "opt-in component b is off by default"                               b
optin_case 0 "opt-in component b turns on with SYG_ENABLE=b"                      b SYG_ENABLE=b
optin_case 1 "opt-in component b turns off with SYG_DISABLE=b"                    b SYG_ENABLE=b SYG_DISABLE=b
optin_case 0 "non-opt-in component a is unaffected (still on)"                    a
# --ignore-optin skips only the @optin clamp: the profile still decides (#642 review).
printf '@profile\tfull\ta b\n@profile\tguards\ta\n@optin\tb\n' > "$TMP/optin-components.tsv"
optin_case 0 "--ignore-optin: b is on under the default profile"                  "b --ignore-optin"
optin_case 1 "--ignore-optin: b stays off under SYG_PROFILE=guards (lacks b)"     "b --ignore-optin" SYG_PROFILE=guards
optin_case 1 "--ignore-optin: SYG_DISABLE=b still wins"                           "b --ignore-optin" SYG_DISABLE=b
# A registry the resolver cannot use keeps SYG_OPTIN_FALLBACK (security) off (#642 review).
rm -f "$TMP/optin-components.tsv"
optin_case 1 "no registry: opt-in security stays off"                             security
optin_case 0 "no registry: security --ignore-optin is on (legacy trigger path)"   "security --ignore-optin"
optin_case 0 "no registry: an ordinary component is on"                           a

# Registry unusable + headless: the turn-shape and context hooks stay off (as before components existed).
mkplug plugin-notsv
variant skipped "no registry, sdk-cli: turn-end-shape-gate skipped"      plugin-notsv CLAUDE_CODE_ENTRYPOINT=sdk-cli turn-end-shape-gate
variant skipped "no registry, sdk-cli: context-size-reminder skipped"    plugin-notsv CLAUDE_CODE_ENTRYPOINT=sdk-cli context-size-reminder
variant ran     "no registry, sdk-cli: recursive-rm-guard still runs"    plugin-notsv CLAUDE_CODE_ENTRYPOINT=sdk-cli recursive-rm-guard
variant skipped "no registry, SYG_ROLE_HEADLESS=1: context-size-reminder skipped" plugin-notsv SYG_ROLE_HEADLESS=1 context-size-reminder
variant ran     "no registry, SYG_ROLE_HEADLESS=1: recursive-rm-guard still runs" plugin-notsv SYG_ROLE_HEADLESS=1 recursive-rm-guard
variant ran     "no registry, interactive: turn-end-shape-gate runs"     plugin-notsv turn-end-shape-gate
mkplug plugin-nofull
printf 'recursive-rm-guard\tguards-shell\nturn-end-shape-gate\tturn-shape\n@profile\tnone\tsession\n' > "$TMP/plugin-nofull/hooks/components.tsv"
variant skipped "no full line, sdk-cli: turn-end-shape-gate skipped"     plugin-nofull CLAUDE_CODE_ENTRYPOINT=sdk-cli turn-end-shape-gate
variant ran     "no full line: everything else runs"                     plugin-nofull SYG_PROFILE=none recursive-rm-guard

# A broken resolver must not block tools: run.sh treats everything as enabled.
mkdir -p "$TMP/plugin3/hooks/lib"
cp "$SCRIPT_DIR/run.sh" "$TMP/plugin3/hooks/run.sh"
cp "$SCRIPT_DIR/components.tsv" "$TMP/plugin3/hooks/components.tsv"
printf 'syg_enabled() {\nif then fi (\n' > "$TMP/plugin3/hooks/lib/components.sh"
cp "$TMP/plugin/hooks/fake-guard.sh" "$TMP/plugin3/hooks/recursive-rm-guard.sh"
printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" env -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS -u SYG_ENABLE -u SYG_DISABLE SYG_PROFILE=none bash "$TMP/plugin3/hooks/run.sh" recursive-rm-guard >/dev/null 2>&1
RC=$?
[ "$RC" = 2 ] && echo "ok   [2]: resolver with a syntax error fails open (hook runs)" || { echo "FAIL [$RC]: broken resolver should leave every hook enabled"; fail=1; }

# --- 8. event mode: run.sh --event <Event> -------------------------------------
# Stub hooks, all in one component `stubs` that the `none` profile drops. Each
# stub drains stdin unless it reads it itself.
mkdir -p "$TMP/ev-stubs" "$TMP/ev-proj-ovr/.claude/hooks"
evstub() { printf '#!/bin/bash\ncat >/dev/null\n%s\n' "$2" > "$TMP/ev-stubs/$1.sh"; }
evstub quiet-one    'exit 0'
evstub quiet-two    'exit 0'
evstub block-a      'echo BLOCK-A >&2; exit 2'
evstub block-a-slow 'sleep 0.3; echo BLOCK-A >&2; exit 2'
evstub block-b      'echo BLOCK-B >&2; exit 2'
evstub block-edit   'echo BLOCK-EDIT >&2; exit 2'
evstub warn-json    "echo '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"additionalContext\":\"WARN-JSON\"}}'"
evstub warn-json-two "echo '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"additionalContext\":\"WARN-JSON-TWO\"}}'"
evstub warn-plain   'echo WARN-PLAIN'
evstub block-with-out 'echo OUT-IGNORED; echo BLOCK-C >&2; exit 2'
evstub hang         'exec sleep 60'
evstub hang-ign     "trap '' TERM; exec sleep 60"
evstub ask-json     "echo '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"ask\",\"permissionDecisionReason\":\"ASK-WHY\"}}'"
evstub allow-json   "echo '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"allow\"}}'"
evstub approve-json "echo '{\"decision\":\"approve\"}'"
evstub ctx-nonstring "echo '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"additionalContext\":5}}'"
evstub sys-nonstring "echo '{\"systemMessage\":{}}'"
evstub deny-json    "echo '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"DENY-JSON\"}}'"
evstub stop-block   "echo '{\"decision\":\"block\",\"reason\":\"STOP-BLOCK\"}'"
evstub route-shaped "echo '{\"systemMessage\":\"SYS-MSG\",\"hookSpecificOutput\":{\"hookEventName\":\"SessionStart\",\"additionalContext\":\"ROUTE-CTX\"}}'"
evstub sys-only     "echo '{\"systemMessage\":\"SYS-ONLY\"}'"
evstub odd-key      "echo '{\"continue\":false,\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"additionalContext\":\"ODD-CTX\"}}'"
evstub odd-nested   "echo '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"updatedInput\":{}}}'"
# Rewrite candidates: exit 2 with an updatedInput on stdout (run.sh's merge contract).
RW_JSON='{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"updatedInput\":{\"command\":\"NEW\",\"timeout\":5}}}'
evstub rw-a         "echo \"$RW_JSON\"; echo BANNER-RW-A >&2; exit 2"
evstub rw-ctx       "echo \"${RW_JSON/\\\"updatedInput/\\\"additionalContext\\\":\\\"RW-CTX\\\",\\\"updatedInput}\"; echo BANNER-RW-CTX >&2; exit 2"
evstub rw-b         "echo \"$RW_JSON\"; echo BANNER-RW-B >&2; exit 2"
evstub rw-silent    "echo \"$RW_JSON\"; exit 2"
evstub rw-perm      "echo \"${RW_JSON/\\\"updatedInput/\\\"permissionDecision\\\":\\\"allow\\\",\\\"updatedInput}\"; echo BANNER-RW-PERM >&2; exit 2"
evstub rw-decision  "echo \"${RW_JSON/\{/\{\\\"decision\\\":\\\"approve\\\",}\"; echo BANNER-RW-DEC >&2; exit 2"
evstub rw-string    "echo '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"updatedInput\":\"NEW\"}}'; echo BANNER-RW-STR >&2; exit 2"
evstub rw-nocmd     "echo '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"updatedInput\":{\"timeout\":5}}}'; echo BANNER-RW-NOCMD >&2; exit 2"
evstub rw-badcmd    "echo '{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"updatedInput\":{\"command\":5}}}'; echo BANNER-RW-BAD >&2; exit 2"
evstub exit-one     'echo OUT-ONE; echo ERR-ONE >&2; exit 1'
evstub exit-one-quiet 'exit 1'
evstub note-err     'echo NOTE-ERR >&2; exit 0'
evstub echo-to-a    'echo "TOA:${SYG_HOOK_TIMEOUT_SECONDS-unset}" >&2; exit 0'
evstub echo-to-b    'echo "TOB:${SYG_HOOK_TIMEOUT_SECONDS-unset}" >&2; exit 0'
evstub echo-to-c    'echo "TOC:${SYG_HOOK_TIMEOUT_SECONDS-unset}" >&2; exit 0'
evstub echo-to-d    'echo "TOD:${SYG_HOOK_TIMEOUT_SECONDS-unset}" >&2; exit 0'
evstub tmp-echo     'echo "TMP:${TMPDIR-unset}" >&2; exit 0'
evstub cfg-echo     'printf "%s|%s|%s|%s|%s|%s|%s" "${_SYG_CFG_PROJECT_SELECT-UNSET}" "${_SYG_CFG_PROJECT_SELECT_NAMES-UNSET}" "${_SYG_CFG_USER_SYG_ENABLE-UNSET}" "${_SYG_CFG_USER_SYG_DISABLE-UNSET}" "${_SYG_CFG_USER_SYG_PROFILE-UNSET}" "${_SYG_CFG_USER_SYG_SECURITY_SWEEP-UNSET}" "${_SYG_CFG_USER_SYG_SECURITY_SWEEP_REPOS-UNSET}"'
mkdir -p "$TMP/ev-rdv"
evstub sleeper-one  ": > \"$TMP/ev-rdv/one\"; for ((i=0; i<100; i++)); do [ -f \"$TMP/ev-rdv/two\" ] && { echo SLEPT-ONE; exit 0; }; sleep 0.1; done; echo NO-PEER-ONE; exit 0"
evstub sleeper-two  ": > \"$TMP/ev-rdv/two\"; for ((i=0; i<100; i++)); do [ -f \"$TMP/ev-rdv/one\" ] && { echo SLEPT-TWO; exit 0; }; sleep 0.1; done; echo NO-PEER-TWO; exit 0"
printf '#!/bin/bash\nIN=$(cat)\nprintf "PROMPT:%%s\\n" "$(jq -r .prompt <<<"$IN")"\n' > "$TMP/ev-stubs/echo-prompt.sh"
{
  for f in "$TMP"/ev-stubs/*.sh; do printf '%s\tstubs\n' "$(basename "$f" .sh)"; done
  printf '@profile\tfull\tsession stubs\n@profile\tnone\tsession\n'
} > "$TMP/ev-components.tsv"
echo '#!/bin/bash' > "$TMP/ev-proj-ovr/.claude/hooks/block-a.sh"
proj_wires "$TMP/ev-proj-ovr/.claude/settings.json" block-a

# evplug NAME SPEC...: $TMP/NAME/hooks holds the real run.sh and resolver, the stub
# registry, every stub, and a hooks.json built from SPECs "Event;matcher;hook ..."
# (an empty matcher field = an entry with no matcher key).
evplug() {
  local d="$TMP/$1/hooks"
  shift
  mkdir -p "$d/lib"
  cp "$SCRIPT_DIR/run.sh" "$d/run.sh"
  cp "$SCRIPT_DIR/lib/components.sh" "$d/lib/components.sh"
  cp "$TMP/ev-components.tsv" "$d/components.tsv"
  cp "$TMP"/ev-stubs/*.sh "$d/"
  printf '%s\n' "$@" | jq -R -s '
    [split("\n")[] | select(length > 0) | split(";")
     | {ev: .[0], m: .[1], names: (.[2] | split(" "))}]
    | reduce .[] as $e ({hooks: {}};
        .hooks[$e.ev] += [(if $e.m == "" then {} else {matcher: $e.m} end)
          + {hooks: [$e.names[] | {type: "command", command: ("bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" " + .)}]}])' \
    > "$d/hooks.json"
}
# ev_mark_fc PLUGIN HOOK...: add "onFailure": "block" to the named hooks in PLUGIN's hooks.json.
ev_mark_fc() {
  local p=$1 f names_json
  shift
  f="$TMP/$p/hooks/hooks.json"
  names_json=$(printf '%s\n' "$@" | jq -R . | jq -s .)
  jq --argjson ns "$names_json" '
    .hooks |= map_values(map(.hooks |= map(
      . as $h | if any($ns[]; . as $n | ($h.command | endswith(" " + $n)))
      then . + {onFailure: "block"}
      else .
      end
    )))' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
}
pl() { jq -nc --arg t "$1" '{tool_name: $t, tool_input: {command: "x"}, cwd: "/tmp"}'; }
NOTOOL='{"hook_event_name":"Stop","session_id":"probe"}'
STARTUP='{"hook_event_name":"SessionStart","source":"startup","session_id":"probe"}'
PROMPT='{"hook_event_name":"UserPromptSubmit","prompt":"hello","session_id":"probe"}'
# ev PLUGIN EVENT PAYLOAD [NAME=value ...] → EVOUT, EVERR, EVRC. EV_PROJ overrides
# the project dir (default: no project copies).
ev() {
  local p=$1 evn=$2 payload=$3
  shift 3
  # From a file, not a pipe: run.sh may exit before reading stdin, and a pipe's
  # writer would then die of SIGPIPE (rc 141 under pipefail).
  printf '%s' "$payload" > "$TMP/ev-payload"
  EVOUT=$(env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE \
    -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS CLAUDE_PROJECT_DIR="${EV_PROJ:-$TMP/proj-without}" "$@" \
    bash "$TMP/$p/hooks/run.sh" --event "$evn" <"$TMP/ev-payload" 2>"$TMP/ev-err")
  EVRC=$?
  EVERR=$(cat "$TMP/ev-err")
}
ctxjson() { # $1 event, $2 additionalContext (literal \n escapes as JSON wants them)
  printf '{"hookSpecificOutput":{"hookEventName":"%s","additionalContext":"%s"}}' "$1" "$2"
}

evplug ev-one "PreToolUse;Bash;quiet-one quiet-two block-a"
ev ev-one PreToolUse "$(pl Bash)"
check "event: one exit-2 stub among quiet ones blocks with its text" 2 "$EVRC" "" "$EVOUT" "BLOCK-A" "$EVERR"

evplug ev-two "PreToolUse;Bash;block-a-slow block-b"
ev ev-two PreToolUse "$(pl Bash)"
check "event: two blockers, both texts in hooks.json order (the first finishes last)" \
  2 "$EVRC" "" "$EVOUT" $'BLOCK-A\n\nBLOCK-B' "$EVERR"

evplug ev-warn "PreToolUse;Bash;warn-json warn-plain block-a"
ev ev-warn PreToolUse "$(pl Bash)"
check "event: a block keeps the siblings' warnings under 'Also from seyag hooks:'" \
  2 "$EVRC" "" "$EVOUT" $'BLOCK-A\n\nAlso from seyag hooks:\nWARN-JSON\n\nWARN-PLAIN' "$EVERR"

evplug ev-deny "PreToolUse;Bash;warn-json deny-json"
ev ev-deny PreToolUse "$(pl Bash)"
check "event: JSON permissionDecision deny blocks like exit 2" \
  2 "$EVRC" "" "$EVOUT" $'DENY-JSON\n\nAlso from seyag hooks:\nWARN-JSON' "$EVERR"

evplug ev-stop "Stop;;quiet-one stop-block"
ev ev-stop Stop "$NOTOOL"
check "event: JSON decision block on Stop blocks like exit 2" 2 "$EVRC" "" "$EVOUT" "STOP-BLOCK" "$EVERR"

evplug ev-ctx "UserPromptSubmit;;warn-json echo-prompt"
ev ev-ctx UserPromptSubmit "$PROMPT"
check "event: JSON context and plain-text context merge into one object, in order (stdin reached the hook)" \
  0 "$EVRC" "$(ctxjson UserPromptSubmit 'WARN-JSON\n\nPROMPT:hello')" "$EVOUT" "" "$EVERR"

# Event-shape fidelity: plain stdout is context only for SessionStart and
# UserPromptSubmit; additionalContext is never emitted for Stop.
evplug ev-fid "PreToolUse;Bash;warn-json warn-plain"
ev ev-fid PreToolUse "$(pl Bash)"
check "event: plain stdout on PreToolUse goes to stderr, not into the context" \
  0 "$EVRC" "$(ctxjson PreToolUse WARN-JSON)" "$EVOUT" "WARN-PLAIN" "$EVERR"
evplug ev-stopctx "Stop;;warn-json warn-plain sys-only"
ev ev-stopctx Stop "$NOTOOL"
check "event: on Stop, context and plain stdout go to stderr; only systemMessage is emitted" \
  0 "$EVRC" '{"systemMessage":"SYS-ONLY"}' "$EVOUT" $'WARN-JSON\nWARN-PLAIN' "$EVERR"

# permissionDecision "ask" is forwarded when nothing blocks; values the merge
# does not forward are named.
evplug ev-ask "PreToolUse;Bash;ask-json warn-json"
ev ev-ask PreToolUse "$(pl Bash)"
check "event: permissionDecision ask is forwarded with its reason" 0 "$EVRC" \
  '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"WARN-JSON","permissionDecision":"ask","permissionDecisionReason":"ASK-WHY"}}' \
  "$EVOUT" "" "$EVERR"
evplug ev-askblk "PreToolUse;Bash;ask-json block-a"
ev ev-askblk PreToolUse "$(pl Bash)"
check "event: on a block, an ask reason follows under 'Also from seyag hooks:'" \
  2 "$EVRC" "" "$EVOUT" $'BLOCK-A\n\nAlso from seyag hooks:\nASK-WHY' "$EVERR"
evplug ev-vals "PreToolUse;Bash;allow-json approve-json ctx-nonstring sys-nonstring"
ev ev-vals PreToolUse "$(pl Bash)"
check "event: allow, a non-block decision and non-string context or message are named on stderr" \
  0 "$EVRC" "" "$EVOUT" \
  "run.sh: seyag hook 'allow-json' emitted hookSpecificOutput.permissionDecision \"allow\" on PreToolUse, which event mode does not forward
run.sh: seyag hook 'approve-json' emitted decision \"approve\", which event mode does not forward
run.sh: seyag hook 'ctx-nonstring' emitted hookSpecificOutput.additionalContext that is not a string, which event mode does not forward
run.sh: seyag hook 'sys-nonstring' emitted systemMessage that is not a string, which event mode does not forward" "$EVERR"

evplug ev-blkout "PreToolUse;Bash;block-with-out warn-json"
ev ev-blkout PreToolUse "$(pl Bash)"
check "event: an exit-2 hook's stdout is ignored" \
  2 "$EVRC" "" "$EVOUT" $'BLOCK-C\n\nAlso from seyag hooks:\nWARN-JSON' "$EVERR"

evplug ev-skip "PreToolUse;Bash;missing-hook block-a"
ev ev-skip PreToolUse "$(pl Bash)"
check "event: skip notices print after the block text" \
  2 "$EVRC" "" "$EVOUT" $'BLOCK-A\nrun.sh: no such seyag hook \'missing-hook\'' "$EVERR"

mkdir -p "$TMP/ev-tmpdir"
ev ev-one PreToolUse "$(pl Bash)" TMPDIR="$TMP/ev-tmpdir"
if [ "$EVRC" = 2 ] && [ -z "$(ls -A "$TMP/ev-tmpdir")" ]; then
  echo "ok   [2]: event: the temp dir is removed"
else
  echo "FAIL [rc $EVRC, left: $(ls -A "$TMP/ev-tmpdir" | tr '\n' ' ')]: event: the temp dir is removed"
  fail=1
fi

# One hung hook: timed out and ignored; the other block still lands.
evplug ev-hang "PreToolUse;Bash;hang block-a"
mkdir -p "$TMP/ev-tmpdir-hang"
t0=$(date +%s%N)
ev ev-hang PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=1 TMPDIR="$TMP/ev-tmpdir-hang"
ms=$((($(date +%s%N) - t0) / 1000000))
if [ "$EVRC" = 2 ] && [ "$EVERR" = "BLOCK-A" ] && [ "$ms" -lt 30000 ] && [ -z "$(ls -A "$TMP/ev-tmpdir-hang")" ]; then
  echo "ok   [2]: event: a hung hook times out, the other block lands (${ms} ms), temp dir removed"
else
  echo "FAIL [rc $EVRC, ${ms} ms, stderr '$EVERR', want rc 2 BLOCK-A under 30000 ms, temp dir empty]: event: a hung hook times out"
  fail=1
fi

# The merge itself failing (a jq that refuses -rn) keeps the exit-2 blocks.
mkdir -p "$TMP/jqshim"
printf '#!/bin/bash\nfor a; do [ "$a" = -rn ] && exit 5; done\nexec %q "$@"\n' "$(command -v jq)" > "$TMP/jqshim/jq"
chmod +x "$TMP/jqshim/jq"
ev ev-two PreToolUse "$(pl Bash)" PATH="$TMP/jqshim:$PATH"
check "event: a failed merge still blocks, blockers joined by a blank line" \
  2 "$EVRC" "" "$EVOUT" $'BLOCK-A\n\nBLOCK-B' "$EVERR"

# No jq at all: fail open.
mkdir -p "$TMP/nojq-bin"
pl Bash > "$TMP/ev-payload"
OUT=$(env -i PATH="$TMP/nojq-bin" CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  "$BASH" "$TMP/ev-one/hooks/run.sh" --event PreToolUse <"$TMP/ev-payload" 2>"$TMP/ev-err")
RC=$?
check "event: no jq on PATH fails open" 0 "$RC" "" "$OUT" "" "$(cat "$TMP/ev-err")"

# No jq, SessionStart: one fixed line says the hooks are off (Claude and agy).
NOJQ_MSG='seyag: jq is not on PATH, so no seyag hook runs in this session and no tool call is checked. Install jq, then start a new session.'
NOJQ_CLAUDE='{"systemMessage":"'"$NOJQ_MSG"'","hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"'"$NOJQ_MSG"'"}}'
NOJQ_AGY='{"injectSteps":[{"systemMessage":{"systemMessage":"'"$NOJQ_MSG"'"}}]}'
OUT=$(env -i PATH="$TMP/nojq-bin" CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  "$BASH" "$TMP/ev-one/hooks/run.sh" --event SessionStart <"$TMP/ev-payload" 2>"$TMP/ev-err")
RC=$?
check "event: no jq on PATH, SessionStart says the hooks are off (Claude)" 0 "$RC" "$NOJQ_CLAUDE" "$OUT" "" "$(cat "$TMP/ev-err")"
CLAUDE_LINE="$OUT"
OUT=$(env -i PATH="$TMP/nojq-bin" CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  "$BASH" "$TMP/ev-one/hooks/run.sh" --harness agy --event SessionStart <"$TMP/ev-payload" 2>"$TMP/ev-err")
RC=$?
check "event: no jq on PATH, SessionStart says the hooks are off (agy)" 0 "$RC" "$NOJQ_AGY" "$OUT" "" "$(cat "$TMP/ev-err")"
AGY_LINE="$OUT"
# Both lines parse with the probe's own jq, and each carries the message in its fields.
SAME=$(jq -r '(.systemMessage == .hookSpecificOutput.additionalContext) and (.hookSpecificOutput.hookEventName == "SessionStart")' <<<"$CLAUDE_LINE" 2>"$TMP/ev-jq-err")
check "event: the Claude SessionStart JSON parses and its two message fields are equal" 0 0 "true" "$SAME" "" "$(cat "$TMP/ev-jq-err")"
SAME=$(jq -r '.injectSteps[0].systemMessage.systemMessage' <<<"$AGY_LINE" 2>"$TMP/ev-jq-err")
check "event: the agy SessionStart JSON parses and carries the same message" 0 0 "$NOJQ_MSG" "$SAME" "" "$(cat "$TMP/ev-jq-err")"
# Other events stay silent without jq: nothing under Claude, the allow row under agy.
OUT=$(env -i PATH="$TMP/nojq-bin" CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  "$BASH" "$TMP/ev-one/hooks/run.sh" --event UserPromptSubmit <"$TMP/ev-payload" 2>"$TMP/ev-err")
RC=$?
check "event: no jq on PATH, UserPromptSubmit stays silent (Claude)" 0 "$RC" "" "$OUT" "" "$(cat "$TMP/ev-err")"
OUT=$(env -i PATH="$TMP/nojq-bin" CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  "$BASH" "$TMP/ev-one/hooks/run.sh" --harness agy --event PreToolUse <"$TMP/ev-payload" 2>"$TMP/ev-err")
RC=$?
check "event: no jq on PATH, PreToolUse under agy allows" 0 "$RC" '{"decision":"allow"}' "$OUT" "" "$(cat "$TMP/ev-err")"
OUT=$(env -i PATH="$PATH" CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  "$BASH" "$TMP/ev-one/hooks/run.sh" --event PreToolUse <"$TMP/ev-payload" 2>"$TMP/ev-err")
RC=$?
check "event: the same call with jq on PATH blocks (control)" 2 "$RC" "" "$OUT" "BLOCK-A" "$(cat "$TMP/ev-err")"

evplug ev-badjson "PreToolUse;Bash;block-a"
printf '{not json\n' > "$TMP/ev-badjson/hooks/hooks.json"
ev ev-badjson PreToolUse "$(pl Bash)"
check "event: unparsable hooks.json says so and runs nothing" \
  0 "$EVRC" "" "$EVOUT" "run.sh: hooks.json unparsable; event mode ran nothing
jq: Bad JSON in --slurpfile hj $TMP/ev-badjson/hooks/hooks.json: Invalid numeric literal at line 1, column 5" "$EVERR"

evplug ev-badjson-large "PreToolUse;Bash;block-a"
printf '{not json\n' > "$TMP/ev-badjson-large/hooks/hooks.json"
# SIGPIPE ignored (inherited by run.sh): a pipe writer then reports EPIPE on
# stderr instead of dying silently, so the old printf|jq form fails this case
# in any shell, not only when the race lands (TASK-51).
trap '' PIPE
ev ev-badjson-large PreToolUse "$(printf '{"data":"%*s"}' 1000000 " ")"
trap - PIPE
check "event: unparsable hooks.json with large payload says so and runs nothing" \
  0 "$EVRC" "" "$EVOUT" "run.sh: hooks.json unparsable; event mode ran nothing
jq: Bad JSON in --slurpfile hj $TMP/ev-badjson-large/hooks/hooks.json: Invalid numeric literal at line 1, column 5" "$EVERR"

# A jq stub that fails with a fixed line stands in for a real jq open/parse
# failure (an existing-but-unopenable manifest cannot reach the selection call:
# unreadable events.json fails closed earlier, unreadable hooks.json exits 0).
mkdir -p "$TMP/jqfail-bin"
printf '#!/bin/bash\necho "jq: stub failure for the probe" >&2\nexit 1\n' > "$TMP/jqfail-bin/jq"
chmod +x "$TMP/jqfail-bin/jq"
evplug ev-jqfail "PreToolUse;Bash;block-a"
ev ev-jqfail PreToolUse "$(pl Bash)" PATH="$TMP/jqfail-bin:$PATH"
check "event: a failing jq's stderr is surfaced beneath the unparsable message" \
  0 "$EVRC" "" "$EVOUT" \
  $'run.sh: hooks.json unparsable; event mode ran nothing\njq: stub failure for the probe' "$EVERR"

evplug ev-match "PreToolUse;Bash;block-a" "PreToolUse;Edit|Write|MultiEdit;block-edit"
ev ev-match PreToolUse "$(pl Edit)"
check "event: tool_name Edit selects only the Edit|Write|MultiEdit entry" 2 "$EVRC" "" "$EVOUT" "BLOCK-EDIT" "$EVERR"
ev ev-match PreToolUse "$(pl Read)"
check "event: tool_name Read selects nothing" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"

evplug ev-simple "PreToolUse;Bas;block-b" "PreToolUse;mcp__.*;warn-json"
ev ev-simple PreToolUse "$(pl Bash)"
check "event: a simple matcher compares exactly (Bas does not select Bash)" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"
ev ev-simple PreToolUse "$(pl mcp__srv__tool)"
check "event: a regex matcher selects a matching tool" 0 "$EVRC" "$(ctxjson PreToolUse WARN-JSON)" "$EVOUT" "" "$EVERR"

evplug ev-star "PreToolUse;*;warn-json-two" "PreToolUse;;warn-json"
ev ev-star PreToolUse "$(pl Read)"
check "event: matcher * and no matcher select every tool" \
  0 "$EVRC" "$(ctxjson PreToolUse 'WARN-JSON-TWO\n\nWARN-JSON')" "$EVOUT" "" "$EVERR"

evplug ev-notool "Stop;Bash;block-a"
ev ev-notool Stop "$NOTOOL"
check "event: a payload without tool_name selects every entry, matcher or not" 2 "$EVRC" "" "$EVOUT" "BLOCK-A" "$EVERR"

ev ev-one PreToolUse "$(pl Bash)" SYG_PROFILE=none
check "event: SYG_PROFILE=none runs nothing on PreToolUse" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"

evplug ev-ovr "PreToolUse;Bash;block-a block-b"
EV_PROJ="$TMP/ev-proj-ovr" ev ev-ovr PreToolUse "$(pl Bash)"
check "event: a project copy of a hook skips that hook" 2 "$EVRC" "" "$EVOUT" "BLOCK-B" "$EVERR"
mkdir -p "$TMP/ev-proj-stray/.claude/hooks"
echo '#!/bin/bash' > "$TMP/ev-proj-stray/.claude/hooks/block-a.sh"
EV_PROJ="$TMP/ev-proj-stray" ev ev-ovr PreToolUse "$(pl Bash)"
check "event: a project copy the project's settings do not wire leaves the hook on" 2 "$EVRC" "" "$EVOUT" $'BLOCK-A\n\nBLOCK-B' "$EVERR"

evplug ev-exit1 "PreToolUse;Bash;exit-one warn-json"
ev ev-exit1 PreToolUse "$(pl Bash)"
check "event: a hook exiting 1 is ignored, output and all" 0 "$EVRC" "$(ctxjson PreToolUse WARN-JSON)" "$EVOUT" "" "$EVERR"

evplug ev-nojson "PreToolUse;Bash;block-a"
rm "$TMP/ev-nojson/hooks/hooks.json"
ev ev-nojson PreToolUse "$(pl Bash)"
check "event: missing hooks.json exits 0" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"

ev ev-one NoSuchEvent "$(pl Bash)"
check "event: unknown event exits 0" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"
ev ev-one "" "$(pl Bash)"
check "event: empty event name exits 0" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"

# A stale inherited project-select record must not reach the hooks: run.sh
# clears the seven record vars before its first syg_cfg_load, so a fail-open
# loader (this evplug tree ships no lib/config-env.sh) cannot leave a stale
# inherited record for a child hook.
evplug ev-stalecfg "SessionStart;;cfg-echo"
ev ev-stalecfg SessionStart "$STARTUP" \
  _SYG_CFG_PROJECT_SELECT=/stale/.claude/seyag.toml _SYG_CFG_PROJECT_SELECT_NAMES=SYG_DISABLE \
  _SYG_CFG_USER_SYG_ENABLE=security _SYG_CFG_USER_SYG_DISABLE=security _SYG_CFG_USER_SYG_PROFILE=guards \
  _SYG_CFG_USER_SYG_SECURITY_SWEEP=1 _SYG_CFG_USER_SYG_SECURITY_SWEEP_REPOS=org/repo
check "event mode clears stale project-select records before the loader runs" \
  0 "$EVRC" "$(ctxjson SessionStart 'UNSET|UNSET|UNSET|UNSET|UNSET|UNSET|UNSET')" "$EVOUT" "" "$EVERR"

evplug ev-sys "SessionStart;;route-shaped warn-plain"
ev ev-sys SessionStart "$STARTUP"
check "event: systemMessage and additionalContext from a route-check-shaped hook, plus plain text, all kept" \
  0 "$EVRC" '{"systemMessage":"SYS-MSG","hookSpecificOutput":{"hookEventName":"SessionStart","additionalContext":"ROUTE-CTX\n\nWARN-PLAIN"}}' "$EVOUT" "" "$EVERR"
evplug ev-sysonly "SessionStart;;sys-only"
ev ev-sysonly SessionStart "$STARTUP"
check "event: a lone systemMessage is emitted alone" 0 "$EVRC" '{"systemMessage":"SYS-ONLY"}' "$EVOUT" "" "$EVERR"
evplug ev-sysblk "PreToolUse;Bash;route-shaped block-a"
ev ev-sysblk PreToolUse "$(pl Bash)"
check "event: on a block, systemMessage follows the sibling context on stderr" \
  2 "$EVRC" "" "$EVOUT" $'BLOCK-A\n\nAlso from seyag hooks:\nROUTE-CTX\n\nSYS-MSG' "$EVERR"

evplug ev-odd "PreToolUse;Bash;odd-key odd-nested"
ev ev-odd PreToolUse "$(pl Bash)"
check "event: a JSON key event mode does not forward is named on stderr, never dropped silently" \
  0 "$EVRC" "$(ctxjson PreToolUse ODD-CTX)" "$EVOUT" \
  $'run.sh: seyag hook \'odd-key\' emitted continue, which event mode does not forward\nrun.sh: seyag hook \'odd-nested\' emitted hookSpecificOutput.updatedInput, which event mode does not forward' "$EVERR"

evplug ev-note "PreToolUse;Bash;note-err warn-json" "PostToolUse;Bash;note-err block-a"
ev ev-note PreToolUse "$(pl Bash)"
check "event: an exit-0 hook's stderr passes through" 0 "$EVRC" "$(ctxjson PreToolUse WARN-JSON)" "$EVOUT" "NOTE-ERR" "$EVERR"
ev ev-note PostToolUse "$(pl Bash)"
check "event: an exit-0 hook's stderr passes through on a block too" 2 "$EVRC" "" "$EVOUT" $'BLOCK-A\n\nNOTE-ERR' "$EVERR"

# Overlap is proven by the rendezvous, not by a time budget, so machine load
# cannot fail it and a serial run cannot pass it.
evplug ev-par "UserPromptSubmit;;sleeper-one sleeper-two"
t0=$(date +%s%N)
ev ev-par UserPromptSubmit "$PROMPT"
ms=$((($(date +%s%N) - t0) / 1000000))
if [ "$EVRC" = 0 ] && [ "$EVOUT" = "$(ctxjson UserPromptSubmit 'SLEPT-ONE\n\nSLEPT-TWO')" ]; then
  echo "ok   [0]: event: hooks run in parallel (both sleepers saw each other's marker; ${ms} ms)"
else
  echo "FAIL [rc $EVRC, ${ms} ms, stdout '$EVOUT', want rc 0 and both sleepers' rendezvous output (a serial run prints NO-PEER-ONE)]: event: hooks run in parallel"
  fail=1
fi

# --- 8b. fail-closed guards on timeout & crash (TASK-304) ----------------------
# 1. Event mode: onFailure: "block" hook timing out -> rc 2, exit 124 message, temp dir removed;
#    control: unmarked hang alone still exits 0.
evplug ev-fc-hang "PreToolUse;Bash;hang"
ev_mark_fc ev-fc-hang hang
mkdir -p "$TMP/ev-tmpdir-fc-hang"
ev ev-fc-hang PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=1 TMPDIR="$TMP/ev-tmpdir-fc-hang"
if [ "$EVRC" = 2 ] && [ "$EVOUT" = "" ] \
  && [ "$EVERR" = "run.sh: fail-closed hook 'hang' timed out (exit 124); blocked" ] \
  && [ -z "$(ls -A "$TMP/ev-tmpdir-fc-hang")" ]; then
  echo "ok   [2]: event fail-closed: onFailure:block hang times out (exit 124) -> rc 2, temp dir removed"
else
  echo "FAIL [rc $EVRC, out '$EVOUT', err '$EVERR', left '$(ls -A "$TMP/ev-tmpdir-fc-hang" | tr '\n' ' ')']: event fail-closed hang"
  fail=1
fi
evplug ev-unmarked-hang "PreToolUse;Bash;hang"
ev ev-unmarked-hang PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=1
check "event fail-closed control: unmarked hang still exits 0" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"

# 2. Event mode: onFailure: "block" hook ignoring SIGTERM -> SIGKILL (exit 137) -> rc 2.
evplug ev-fc-ign "PreToolUse;Bash;hang-ign"
ev_mark_fc ev-fc-ign hang-ign
ev ev-fc-ign PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=1
check "event fail-closed: SIGTERM-ignoring hook killed (exit 137) -> rc 2" \
  2 "$EVRC" "" "$EVOUT" "run.sh: fail-closed hook 'hang-ign' timed out or was killed (exit 137); blocked" "$EVERR"

# 3. Event mode: onFailure: "block" hook exiting 1 (with stderr, and quiet).
evplug ev-fc-crash "PreToolUse;Bash;exit-one"
ev_mark_fc ev-fc-crash exit-one
ev ev-fc-crash PreToolUse "$(pl Bash)"
check "event fail-closed: onFailure:block hook exiting 1 with stderr -> rc 2 + header + stderr" \
  2 "$EVRC" "" "$EVOUT" $'run.sh: fail-closed hook \'exit-one\' failed (exit 1); blocked\nERR-ONE' "$EVERR"

evplug ev-fc-quiet "PreToolUse;Bash;exit-one-quiet"
ev_mark_fc ev-fc-quiet exit-one-quiet
ev ev-fc-quiet PreToolUse "$(pl Bash)"
check "event fail-closed: onFailure:block hook exiting 1 with empty stderr -> single line" \
  2 "$EVRC" "" "$EVOUT" "run.sh: fail-closed hook 'exit-one-quiet' failed (exit 1); blocked" "$EVERR"

# 4. Event mode: fail-closed crash merges in hooks.json order with exit-2 blocker and warn-json.
evplug ev-fc-merge "PreToolUse;Bash;exit-one warn-json block-b"
ev_mark_fc ev-fc-merge exit-one
ev ev-fc-merge PreToolUse "$(pl Bash)"
check "event fail-closed: crash merges in hooks.json order with exit-2 blocker and warn-json" \
  2 "$EVRC" "" "$EVOUT" $'run.sh: fail-closed hook \'exit-one\' failed (exit 1); blocked\nERR-ONE\n\nBLOCK-B\n\nAlso from seyag hooks:\nWARN-JSON' "$EVERR"

# 5. Event mode: failed jq merge still blocks on a fail-closed hook crash.
ev ev-fc-crash PreToolUse "$(pl Bash)" PATH="$TMP/jqshim:$PATH"
check "event fail-closed: failed jq merge still blocks naming hook and stderr" \
  2 "$EVRC" "" "$EVOUT" $'run.sh: fail-closed hook \'exit-one\' failed (exit 1); blocked\nERR-ONE' "$EVERR"

# 6. SYG_FAIL_CLOSED_HOOKS=none and "" disable fail-closed for an onFailure: "block" hook.
ev ev-fc-crash PreToolUse "$(pl Bash)" SYG_FAIL_CLOSED_HOOKS=none
check "event fail-closed: SYG_FAIL_CLOSED_HOOKS=none disables onFailure:block on crash" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"
ev ev-fc-crash PreToolUse "$(pl Bash)" SYG_FAIL_CLOSED_HOOKS=
check "event fail-closed: SYG_FAIL_CLOSED_HOOKS='' disables onFailure:block on crash" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"
ev ev-fc-hang PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=1 SYG_FAIL_CLOSED_HOOKS=none
check "event fail-closed: SYG_FAIL_CLOSED_HOOKS=none disables onFailure:block on timeout" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"

# 7. SYG_FAIL_CLOSED_HOOKS promotes unmarked hooks and drops unlisted onFailure:block hooks;
#    supports comma/whitespace separators.
evplug ev-fc-ovr "PreToolUse;Bash;exit-one exit-one-quiet"
ev_mark_fc ev-fc-ovr exit-one-quiet
ev ev-fc-ovr PreToolUse "$(pl Bash)" SYG_FAIL_CLOSED_HOOKS=exit-one
check "event fail-closed: SYG_FAIL_CLOSED_HOOKS=exit-one promotes unmarked and drops unlisted onFailure:block" \
  2 "$EVRC" "" "$EVOUT" $'run.sh: fail-closed hook \'exit-one\' failed (exit 1); blocked\nERR-ONE' "$EVERR"
ev ev-fc-ovr PreToolUse "$(pl Bash)" SYG_FAIL_CLOSED_HOOKS="exit-one,exit-one-quiet"
check "event fail-closed: comma-separated SYG_FAIL_CLOSED_HOOKS matches both" \
  2 "$EVRC" "" "$EVOUT" $'run.sh: fail-closed hook \'exit-one\' failed (exit 1); blocked\nERR-ONE\n\nrun.sh: fail-closed hook \'exit-one-quiet\' failed (exit 1); blocked' "$EVERR"
ev ev-fc-ovr PreToolUse "$(pl Bash)" SYG_FAIL_CLOSED_HOOKS="exit-one  exit-one-quiet"
check "event fail-closed: whitespace-separated SYG_FAIL_CLOSED_HOOKS matches both" \
  2 "$EVRC" "" "$EVOUT" $'run.sh: fail-closed hook \'exit-one\' failed (exit 1); blocked\nERR-ONE\n\nrun.sh: fail-closed hook \'exit-one-quiet\' failed (exit 1); blocked' "$EVERR"

# 8. Single-hook mode with SYG_FAIL_CLOSED_HOOKS.
cp "$TMP/ev-stubs/exit-one.sh" "$TMP/plugin/hooks/exit-one.sh"
OUT=$(printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh SYG_FAIL_CLOSED_HOOKS=exit-one exit-one 2>"$TMP/err")
RC=$?
check "single-hook fail-closed: SYG_FAIL_CLOSED_HOOKS=exit-one converts rc 1 to rc 2" \
  2 "$RC" "OUT-ONE" "$OUT" $'ERR-ONE\nrun.sh: fail-closed hook \'exit-one\' failed (exit 1); blocked' "$(cat "$TMP/err")"
OUT=$(printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh SYG_FAIL_CLOSED_HOOKS=none exit-one 2>"$TMP/err")
RC=$?
check "single-hook fail-closed: SYG_FAIL_CLOSED_HOOKS=none converts rc 1 to rc 0" \
  0 "$RC" "OUT-ONE" "$OUT" "ERR-ONE" "$(cat "$TMP/err")"
OUT=$(printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh exit-one 2>"$TMP/err")
RC=$?
check "single-hook fail-closed: SYG_FAIL_CLOSED_HOOKS unset passes rc 1 through directly" \
  1 "$RC" "OUT-ONE" "$OUT" "ERR-ONE" "$(cat "$TMP/err")"

# 8b. Single-hook fail-closed via the events.json manifest mark, SYG_FAIL_CLOSED_HOOKS
#     unset: the consult reads this plugin sandbox's events.json. The fixture rows name
#     these stubs only, so every other single-hook row still consults to no marks and
#     keeps its byte-identical exec passthrough. nm/pymcrash/nmctl stubs are silent
#     exit 0, so a row passes only through the route its label names.
printf '#!/bin/bash\nexit 0\n' > "$TMP/plugin/hooks/nm.sh"
printf '#!/bin/bash\nexit 0\n' > "$TMP/plugin/hooks/nmctl.sh"
printf '#!/bin/bash\nexit 0\n' > "$TMP/plugin/hooks/pymcrash.sh"
cp "$TMP/ev-stubs/exit-one.sh" "$TMP/plugin/hooks/exit-one-fcm.sh"
# The marked python rows exec the real runner, so the sandbox needs it (and the
# crash-report lib it imports) next to components.sh.
cp "$SCRIPT_DIR/lib/cli_runner.py" "$TMP/plugin/hooks/lib/cli_runner.py"
cp "$SCRIPT_DIR/lib/fail_closed.py" "$TMP/plugin/hooks/lib/fail_closed.py"
mkdir -p "$TMP/plugin/hooks/lib/checks"
printf 'def check(payload):\n    raise RuntimeError("boom")\n' > "$TMP/plugin/hooks/lib/checks/pymcrash.py"
jq -n '{hooks: {PreToolUse: [{matcher: "Bash", hooks: [
  {type: "command", command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" nm", runner: "python", onFailure: "block"},
  {type: "command", command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" nmctl", runner: "python"},
  {type: "command", command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" pymcrash", runner: "python", onFailure: "block"},
  {type: "command", command: "bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" exit-one-fcm", onFailure: "block"}
]}]}}' > "$TMP/plugin/hooks/events.json"
OUT=$(printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh nm 2>"$TMP/err")
RC=$?
check "single-hook fail-closed: marked python hook with no check module blocks, naming the missing module" \
  2 "$RC" "" "$OUT" $'run.sh: check \'nm\' raised: ImportError: no check module for \'nm\'\nrun.sh: fail-closed hook \'nm\' failed (exit 1); blocked' "$(cat "$TMP/err")"
OUT=$(printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh exit-one-fcm 2>"$TMP/err")
RC=$?
check "single-hook fail-closed: marked bash hook crashing rc 1 blocks (manifest mark)" \
  2 "$RC" "OUT-ONE" "$OUT" $'ERR-ONE\nrun.sh: fail-closed hook \'exit-one-fcm\' failed (exit 1); blocked' "$(cat "$TMP/err")"
OUT=$(printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh pymcrash 2>"$TMP/err")
RC=$?
check "single-hook fail-closed: marked python hook crashing check() blocks" \
  2 "$RC" "" "$OUT" $'run.sh: check \'pymcrash\' raised: RuntimeError: boom\nrun.sh: fail-closed hook \'pymcrash\' failed (exit 1); blocked' "$(cat "$TMP/err")"
OUT=$(printf 'x' | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh nmctl 2>"$TMP/err")
RC=$?
check "single-hook fail-closed: unmarked python hook with no check module still allows" \
  0 "$RC" "" "$OUT" "" "$(cat "$TMP/err")"

# 9. Disabled or project-overridden fail-closed hook stays skipped (rc 0, never blocks).
ev ev-fc-crash PreToolUse "$(pl Bash)" SYG_DISABLE=exit-one
check "event fail-closed: SYG_DISABLE=exit-one skips fail-closed hook (rc 0)" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"
echo '#!/bin/bash' > "$TMP/ev-proj-ovr/.claude/hooks/exit-one.sh"
proj_wires "$TMP/ev-proj-ovr/.claude/settings.json" block-a exit-one
EV_PROJ="$TMP/ev-proj-ovr" ev ev-fc-crash PreToolUse "$(pl Bash)"
check "event fail-closed: project-overridden fail-closed hook stays skipped (rc 0)" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"

# --- 8c. events.json manifest, per-hook timeouts, fail-closed manifest, agy stderr order ---
# 1. events.json takes precedence over hooks.json when both exist; unparsable or
#    unreadable events.json fails closed on PreToolUse (unless SYG_FAIL_CLOSED_HOOKS
#    disables fail-closed) and fails open on other events.
evplug ev-prec "PreToolUse;Bash;block-b"
cp "$SCRIPT_DIR/lib/agy_adapter.py" "$TMP/ev-prec/hooks/lib/agy_adapter.py"
cat > "$TMP/ev-prec/hooks/events.json" <<'EOF'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" block-a"}]}]}}
EOF
ev ev-prec PreToolUse "$(pl Bash)"
check "event manifest: events.json takes precedence over hooks.json" 2 "$EVRC" "" "$EVOUT" "BLOCK-A" "$EVERR"

printf '{not json\n' > "$TMP/ev-prec/hooks/events.json"
ev ev-prec PreToolUse "$(pl Bash)"
check "event manifest: unparsable events.json fails closed (rc 2) on PreToolUse" \
  2 "$EVRC" "" "$EVOUT" "jq: Bad JSON in --slurpfile hj $TMP/ev-prec/hooks/events.json: Invalid numeric literal at line 1, column 5
run.sh: events.json unparsable; event mode ran nothing" "$EVERR"
ev ev-prec Stop "$NOTOOL"
check "event manifest: unparsable events.json fails open (rc 0) on Stop" \
  0 "$EVRC" "" "$EVOUT" "jq: Bad JSON in --slurpfile hj $TMP/ev-prec/hooks/events.json: Invalid numeric literal at line 1, column 5
run.sh: events.json unparsable; event mode ran nothing" "$EVERR"

AGY_PL='{"hookEventName":"PreToolUse","conversationId":"p1","cwd":"/tmp","toolCall":{"id":"t1","name":"run_command","args":{"CommandLine":"true"}}}'
printf '%s' "$AGY_PL" > "$TMP/ev-agy-payload"
OUT=$(env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE \
  -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  bash "$TMP/ev-prec/hooks/run.sh" --harness agy --event PreToolUse <"$TMP/ev-agy-payload" 2>"$TMP/ev-agy-unparsable.err")
RC=$?
check "event manifest: unparsable events.json denies in agy PreToolUse mode" \
  0 "$RC" '{"decision":"deny","reason":"run.sh: events.json unparsable; event mode ran nothing"}' "$OUT" \
  "jq: Bad JSON in --slurpfile hj $TMP/ev-prec/hooks/events.json: Invalid numeric literal at line 1, column 5
run.sh: events.json unparsable; event mode ran nothing" "$(cat "$TMP/ev-agy-unparsable.err")"

# --- the rewrite upgrade: an exit 2 that offers an updatedInput, alone, passes ---
RW_OUT='{"hookSpecificOutput":{"hookEventName":"PreToolUse","updatedInput":{"command":"NEW","timeout":5}}}'
evplug ev-rw "PreToolUse;Bash;quiet-one rw-a" "PostToolUse;Bash;rw-a"
ev ev-rw PreToolUse "$(pl Bash)"
check "event rewrite: a lone candidate passes with its updatedInput and no banner" 0 "$EVRC" "$RW_OUT" "$EVOUT" "" "$EVERR"
ev ev-rw PostToolUse "$(pl Bash)"
check "event rewrite: the same JSON on PostToolUse blocks" 2 "$EVRC" "" "$EVOUT" "BANNER-RW-A" "$EVERR"
mkdir -p "$TMP/ev-rw/hooks/lib"; cp "$SCRIPT_DIR/lib/agy_adapter.py" "$TMP/ev-rw/hooks/lib/"
OUT=$(env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE \
  -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  bash "$TMP/ev-rw/hooks/run.sh" --harness agy --event PreToolUse <"$TMP/ev-agy-payload" 2>"$TMP/ev-agy-rw.err")
RC=$?
check "event rewrite: under agy the candidate is a deny" 0 "$RC" '{"decision": "deny", "reason": "BANNER-RW-A"}' "$OUT" "" "$(cat "$TMP/ev-agy-rw.err")"
evplug ev-rw-blk "PreToolUse;Bash;rw-a block-a"
ev ev-rw-blk PreToolUse "$(pl Bash)"
check "event rewrite: another blocker keeps the block, both texts" 2 "$EVRC" "" "$EVOUT" $'BANNER-RW-A\n\nBLOCK-A' "$EVERR"
evplug ev-rw-deny "PreToolUse;Bash;deny-json rw-a"
ev ev-rw-deny PreToolUse "$(pl Bash)"
check "event rewrite: a JSON deny keeps the block, both texts" 2 "$EVRC" "" "$EVOUT" $'DENY-JSON\n\nBANNER-RW-A' "$EVERR"
evplug ev-rw-ask "PreToolUse;Bash;rw-a ask-json"
ev ev-rw-ask PreToolUse "$(pl Bash)"
check "event rewrite: a hook that asks keeps the block" 2 "$EVRC" "" "$EVOUT" $'BANNER-RW-A\n\nAlso from seyag hooks:\nASK-WHY' "$EVERR"
evplug ev-rw-two "PreToolUse;Bash;rw-a rw-b"
ev ev-rw-two PreToolUse "$(pl Bash)"
check "event rewrite: two candidates both block" 2 "$EVRC" "" "$EVOUT" $'BANNER-RW-A\n\nBANNER-RW-B' "$EVERR"
evplug ev-rw-quietblk "PreToolUse;Bash;rw-a rw-silent"
ev ev-rw-quietblk PreToolUse "$(pl Bash)"
check "event rewrite: a second candidate with no stderr still counts" 2 "$EVRC" "" "$EVOUT" $'BANNER-RW-A\n\n' "$EVERR"$'\n\n'
evplug ev-rw-ctx "PreToolUse;Bash;warn-json rw-a note-err"
ev ev-rw-ctx PreToolUse "$(pl Bash)"
check "event rewrite: additionalContext and an exit-0 stderr pass beside it" 0 "$EVRC" \
  '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"WARN-JSON","updatedInput":{"command":"NEW","timeout":5}}}' "$EVOUT" "NOTE-ERR" "$EVERR"
evplug ev-rw-cctx-lone "PreToolUse;Bash;rw-ctx"
ev ev-rw-cctx-lone PreToolUse "$(pl Bash)"
check "event rewrite: lone candidate forwards its additionalContext beside updatedInput" 0 "$EVRC" \
  '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"RW-CTX","updatedInput":{"command":"NEW","timeout":5}}}' "$EVOUT" "" "$EVERR"
evplug ev-rw-cctx-merge "PreToolUse;Bash;warn-json rw-ctx note-err"
ev ev-rw-cctx-merge PreToolUse "$(pl Bash)"
check "event rewrite: candidate additionalContext merges after exit-0 additionalContext" 0 "$EVRC" \
  '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"WARN-JSON\n\nRW-CTX","updatedInput":{"command":"NEW","timeout":5}}}' "$EVOUT" "NOTE-ERR" "$EVERR"
evplug ev-rw-cctx-blk "PreToolUse;Bash;rw-ctx block-a"
ev ev-rw-cctx-blk PreToolUse "$(pl Bash)"
check "event rewrite: losing candidate (other blocker) drops its additionalContext" 2 "$EVRC" "" "$EVOUT" $'BANNER-RW-CTX\n\nBLOCK-A' "$EVERR"
evplug ev-rw-cctx-ask "PreToolUse;Bash;rw-ctx ask-json"
ev ev-rw-cctx-ask PreToolUse "$(pl Bash)"
check "event rewrite: losing candidate (ask) drops its additionalContext" 2 "$EVRC" "" "$EVOUT" $'BANNER-RW-CTX\n\nAlso from seyag hooks:\nASK-WHY' "$EVERR"
evplug ev-rw-cctx-two "PreToolUse;Bash;rw-ctx rw-b"
ev ev-rw-cctx-two PreToolUse "$(pl Bash)"
check "event rewrite: losing candidate (second candidate) drops its additionalContext" 2 "$EVRC" "" "$EVOUT" $'BANNER-RW-CTX\n\nBANNER-RW-B' "$EVERR"
mkdir -p "$TMP/ev-rw-cctx-lone/hooks/lib"; cp "$SCRIPT_DIR/lib/agy_adapter.py" "$TMP/ev-rw-cctx-lone/hooks/lib/"
OUT=$(env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE \
  -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  bash "$TMP/ev-rw-cctx-lone/hooks/run.sh" --harness agy --event PreToolUse <"$TMP/ev-agy-payload" 2>"$TMP/ev-agy-rw-ctx.err")
RC=$?
check "event rewrite: under agy candidate with additionalContext is a deny without RW-CTX" 0 "$RC" '{"decision": "deny", "reason": "BANNER-RW-CTX"}' "$OUT" "" "$(cat "$TMP/ev-agy-rw-ctx.err")"
evplug ev-rw-fc "PreToolUse;Bash;rw-a exit-one"
ev_mark_fc ev-rw-fc exit-one
ev ev-rw-fc PreToolUse "$(pl Bash)"
check "event rewrite: a crashed fail-closed hook keeps the block" 2 "$EVRC" "" "$EVOUT" \
  $'BANNER-RW-A\n\nrun.sh: fail-closed hook \'exit-one\' failed (exit 1); blocked\nERR-ONE' "$EVERR"
for row in "rw-perm BANNER-RW-PERM a candidate carrying permissionDecision" "rw-decision BANNER-RW-DEC a candidate carrying a top-level decision" \
  "rw-string BANNER-RW-STR an updatedInput that is a string" "rw-nocmd BANNER-RW-NOCMD an updatedInput without a command" \
  "rw-badcmd BANNER-RW-BAD an updatedInput whose command is not a string"; do
  read -r stub text label <<<"$row"
  evplug "ev-$stub" "PreToolUse;Bash;$stub"
  ev "ev-$stub" PreToolUse "$(pl Bash)"
  check "event rewrite: $label blocks" 2 "$EVRC" "" "$EVOUT" "$text" "$EVERR"
done

# root reads a mode-000 file, so the unreadable case cannot be built there.
if [ "$(id -u)" -ne 0 ]; then
  chmod 000 "$TMP/ev-prec/hooks/events.json"
  ev ev-prec PreToolUse "$(pl Bash)"
  chmod 600 "$TMP/ev-prec/hooks/events.json"
  check "event manifest: unreadable events.json fails closed (rc 2) on PreToolUse" \
    2 "$EVRC" "" "$EVOUT" "run.sh: events.json unreadable; event mode ran nothing" "$EVERR"
else
  echo "skip: event manifest unreadable-events.json case (running as root)"
fi

# 2. Per-hook "timeout": 1 in manifest kills a sleeping stub in <=30s even when
#    SYG_EVENT_HOOK_TIMEOUT=45; when fail-closed, blocks with rc 2 / exit 124.
evplug ev-per-to "PreToolUse;Bash;hang block-a"
cat > "$TMP/ev-per-to/hooks/events.json" <<'EOF'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" hang","timeout":1},
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" block-a"}
]}]}}
EOF
t0=$(date +%s%N)
ev ev-per-to PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=45
ms=$((($(date +%s%N) - t0) / 1000000))
if [ "$EVRC" = 2 ] && [ "$EVERR" = "BLOCK-A" ] && [ "$ms" -le 30000 ]; then
  echo "ok   [2]: event per-hook timeout: manifest timeout=1 overrides SYG_EVENT_HOOK_TIMEOUT=45 (${ms} ms)"
else
  echo "FAIL [rc $EVRC, ${ms} ms, stderr '$EVERR', want rc 2 BLOCK-A <=30000 ms]: event per-hook timeout"
  fail=1
fi

evplug ev-per-to-fc "PreToolUse;Bash;hang"
cat > "$TMP/ev-per-to-fc/hooks/events.json" <<'EOF'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" hang","timeout":1,"onFailure":"block"}
]}]}}
EOF
t0=$(date +%s%N)
ev ev-per-to-fc PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=45
ms=$((($(date +%s%N) - t0) / 1000000))
if [ "$EVRC" = 2 ] && [ "$EVOUT" = "" ] \
  && [ "$EVERR" = "run.sh: fail-closed hook 'hang' timed out (exit 124); blocked" ] \
  && [ "$ms" -le 30000 ]; then
  echo "ok   [2]: event per-hook timeout: fail-closed hang with timeout=1 blocks (exit 124) under SYG_EVENT_HOOK_TIMEOUT=45 (${ms} ms)"
else
  echo "FAIL [rc $EVRC, ${ms} ms, out '$EVOUT', err '$EVERR']: event per-hook timeout fail-closed"
  fail=1
fi

# 3. Two hooks on the same event observe distinct SYG_HOOK_TIMEOUT_SECONDS.
evplug ev-distinct-to "PreToolUse;Bash;echo-to-a echo-to-b"
cat > "$TMP/ev-distinct-to/hooks/events.json" <<'EOF'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-a","timeout":120},
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-b"}
]}]}}
EOF
ev ev-distinct-to PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=45
check "event per-hook timeout: hooks on same event observe distinct SYG_HOOK_TIMEOUT_SECONDS (120 vs 45)" \
  0 "$EVRC" "" "$EVOUT" $'TOA:120\nTOB:45' "$EVERR"
ev ev-distinct-to PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=601
check "event per-hook timeout: SYG_EVENT_HOOK_TIMEOUT above 600 is capped at 600" \
  0 "$EVRC" "" "$EVOUT" $'TOA:120\nTOB:600' "$EVERR"
ev ev-distinct-to PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=99999999999999999999999
check "event per-hook timeout: an overlong SYG_EVENT_HOOK_TIMEOUT is capped at 600 without a test(1) error" \
  0 "$EVRC" "" "$EVOUT" $'TOA:120\nTOB:600' "$EVERR"

# 4. Missing events.json behind a consolidated hooks.json containing --event:
#    fails closed on PreToolUse, fails open on Stop or SYG_FAIL_CLOSED_HOOKS=none,
#    and denies in agy PreToolUse mode.
evplug ev-skip-flag "PreToolUse;Bash;note-err"
cp "$SCRIPT_DIR/lib/agy_adapter.py" "$TMP/ev-skip-flag/hooks/lib/agy_adapter.py"
cat > "$TMP/ev-skip-flag/hooks/hooks.json" <<'EOF'
{"hooks":{
  "PreToolUse":[{"hooks":[{"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" --event PreToolUse","timeout":615,"onFailure":"block"}]}],
  "Stop":[{"hooks":[{"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" --event Stop","timeout":615}]}]
}}
EOF
ev ev-skip-flag PreToolUse "$(pl Bash)"
check "event fallback: missing events.json with consolidated hooks.json fails closed (rc 2) on PreToolUse" \
  2 "$EVRC" "" "$EVOUT" "run.sh: events.json missing while hooks.json uses --event; event mode ran nothing" "$EVERR"
ev ev-skip-flag Stop "$NOTOOL"
check "event fallback: missing events.json with consolidated hooks.json fails open (rc 0) on Stop" \
  0 "$EVRC" "" "$EVOUT" "run.sh: events.json missing while hooks.json uses --event; event mode ran nothing" "$EVERR"
ev ev-skip-flag PreToolUse "$(pl Bash)" SYG_FAIL_CLOSED_HOOKS=none
check "event fallback: SYG_FAIL_CLOSED_HOOKS=none lets missing events.json fail open (rc 0) on PreToolUse" \
  0 "$EVRC" "" "$EVOUT" "run.sh: events.json missing while hooks.json uses --event; event mode ran nothing" "$EVERR"

OUT=$(env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE \
  -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  bash "$TMP/ev-skip-flag/hooks/run.sh" --harness agy --event PreToolUse <"$TMP/ev-agy-payload" 2>"$TMP/ev-agy-missing.err")
RC=$?
check "event fallback: missing events.json with consolidated hooks.json denies in agy PreToolUse mode" \
  0 "$RC" '{"decision":"deny","reason":"run.sh: events.json missing while hooks.json uses --event; event mode ran nothing"}' "$OUT" \
  "run.sh: events.json missing while hooks.json uses --event; event mode ran nothing" "$(cat "$TMP/ev-agy-missing.err")"

# An agy tree is built without hooks.json, so neither manifest means a damaged
# tree: the agy deny on PreToolUse, and the Stop and fail-closed-off paths below.
evplug ev-noman "PreToolUse;Bash;note-err"
rm "$TMP/ev-noman/hooks/hooks.json"
printf '%s' "$NOTOOL" > "$TMP/ev-agy-stop-payload"
OUT=$(env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE \
  -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  bash "$TMP/ev-noman/hooks/run.sh" --harness agy --event PreToolUse <"$TMP/ev-agy-payload" 2>"$TMP/ev-agy-noman.err")
RC=$?
check "event fallback: agy tree with neither events.json nor hooks.json denies in agy PreToolUse mode" \
  0 "$RC" '{"decision":"deny","reason":"run.sh: no events.json or hooks.json; event mode ran nothing"}' "$OUT" \
  "run.sh: no events.json or hooks.json; event mode ran nothing" "$(cat "$TMP/ev-agy-noman.err")"
OUT=$(env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE \
  -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  bash "$TMP/ev-noman/hooks/run.sh" --harness agy --event Stop <"$TMP/ev-agy-stop-payload" 2>"$TMP/ev-agy-noman-stop.err")
RC=$?
check "event fallback: agy tree with neither events.json nor hooks.json allows in agy Stop mode" \
  0 "$RC" '{}' "$OUT" "run.sh: no events.json or hooks.json; event mode ran nothing" "$(cat "$TMP/ev-agy-noman-stop.err")"
OUT=$(env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE \
  -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS CLAUDE_PROJECT_DIR="$TMP/proj-without" SYG_FAIL_CLOSED_HOOKS=none \
  bash "$TMP/ev-noman/hooks/run.sh" --harness agy --event PreToolUse <"$TMP/ev-agy-payload" 2>"$TMP/ev-agy-noman-fc.err")
RC=$?
check "event fallback: SYG_FAIL_CLOSED_HOOKS=none lets an agy tree with no manifest allow in PreToolUse mode" \
  0 "$RC" '{"decision":"allow"}' "$OUT" "run.sh: no events.json or hooks.json; event mode ran nothing" "$(cat "$TMP/ev-agy-noman-fc.err")"

# 5. Non-positive / non-integer / out-of-range / non-numeric "timeout" values fall back to SYG_EVENT_HOOK_TIMEOUT.
evplug ev-bad-to "PreToolUse;Bash;echo-to-a echo-to-b echo-to-c echo-to-d"
cat > "$TMP/ev-bad-to/hooks/events.json" <<'EOF'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-a","timeout":0},
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-b","timeout":-5},
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-c","timeout":"bad"},
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-d","timeout":1.5}
]}]}}
EOF
ev ev-bad-to PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=33
check "event per-hook timeout: 0, -5, string, and float timeouts fall back to SYG_EVENT_HOOK_TIMEOUT" \
  0 "$EVRC" "" "$EVOUT" $'TOA:33\nTOB:33\nTOC:33\nTOD:33' "$EVERR"

evplug ev-bad-to2 "PreToolUse;Bash;echo-to-a echo-to-b echo-to-c"
cat > "$TMP/ev-bad-to2/hooks/events.json" <<'EOF'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-a","timeout":1e300},
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-b","timeout":true},
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-c","timeout":null}
]}]}}
EOF
ev ev-bad-to2 PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=33
check "event per-hook timeout: 1e300, true, and null timeouts fall back to SYG_EVENT_HOOK_TIMEOUT" \
  0 "$EVRC" "" "$EVOUT" $'TOA:33\nTOB:33\nTOC:33' "$EVERR"

# 7. Leading zeros in SYG_EVENT_HOOK_TIMEOUT are stripped before the length
#    bound, so an all-zero value falls to the default instead of the 600 clamp.
evplug ev-zero-to "PreToolUse;Bash;echo-to-a"
ev ev-zero-to PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=00000
check "event per-hook timeout: all-zero 00000 over four digits falls to the default 45, not the 600 clamp" \
  0 "$EVRC" "" "$EVOUT" "TOA:45" "$EVERR"
ev ev-zero-to PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=0070
check "event per-hook timeout: leading zeros are normalized (0070 runs as 70)" \
  0 "$EVRC" "" "$EVOUT" "TOA:70" "$EVERR"

# 8. The consumer caps a manifest timeout above 600 at 600, so no hook's limit
#    outlasts the dispatcher's own 615 s hooks.json ceiling.
evplug ev-cap-to "PreToolUse;Bash;echo-to-a echo-to-b"
cat > "$TMP/ev-cap-to/hooks/events.json" <<'EOF'
{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-a","timeout":601},
  {"type":"command","command":"bash \"${CLAUDE_PLUGIN_ROOT}/hooks/run.sh\" echo-to-b","timeout":86400}
]}]}}
EOF
ev ev-cap-to PreToolUse "$(pl Bash)" SYG_EVENT_HOOK_TIMEOUT=45
check "event per-hook timeout: an events.json timeout above 600 is capped at 600 for the hook (601 and 86400)" \
  0 "$EVRC" "" "$EVOUT" $'TOA:600\nTOB:600' "$EVERR"

# 6. agy mode prints MERGED_ERR before skip notes on exit 0 (matching Claude mode).
evplug ev-agy-err "PreToolUse;Bash;missing-hook note-err"
cp "$SCRIPT_DIR/lib/agy_adapter.py" "$TMP/ev-agy-err/hooks/lib/agy_adapter.py"
OUT=$(env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE \
  -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS CLAUDE_PROJECT_DIR="$TMP/proj-without" \
  bash "$TMP/ev-agy-err/hooks/run.sh" --harness agy --event PreToolUse <"$TMP/ev-agy-payload" 2>"$TMP/ev-agy-err.log")
RC=$?
check "event agy mode: hook stderr prints before skip notes on exit 0" \
  0 "$RC" '{"decision": "allow"}' "$OUT" $'NOTE-ERR\nrun.sh: no such seyag hook \'missing-hook\'' "$(cat "$TMP/ev-agy-err.log")"

# The real hooks: SessionStart in event mode still prints the version line first.
mkdir -p "$TMP/ev-rules" "$TMP/ev-state"
OUT=$(printf '%s' "$STARTUP" | env -u CLAUDE_CODE_ENTRYPOINT -u SYG_ROLE_HEADLESS -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u CLAUDE_PLUGIN_ROOT \
  -u SYG_ROUTE_REQUIRED -u SYG_ROUTE_MARKER_FILE -u SYG_ROUTE_MARKER_FIELD \
  CLAUDE_PROJECT_DIR="$TMP/proj-without" SYG_USER_RULES_DIR="$TMP/ev-rules" SYG_STATE_DIR="$TMP/ev-state" \
  bash "$SCRIPT_DIR/run.sh" --event SessionStart 2>/dev/null)
RC=$?
if [ "$RC" = 0 ] && [[ "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$OUT" 2>/dev/null)" == "seyag plugin "* ]]; then
  echo "ok   [0]: event: real SessionStart context starts with 'seyag plugin '"
else
  echo "FAIL [rc $RC, out '$OUT']: event: real SessionStart context should start with 'seyag plugin '"
  fail=1
fi

# --- 8d. agy Stop: transcript conversion feeds the real transcript-reading gates (TASK-420)
# The real run.sh and real hooks run under `--harness agy --event Stop --only <gate>`; the
# adapter converts agy's step-record transcript to Claude shape (SYG_AGY_TRANSCRIPT_DIR is
# per-probe), so a gate that blocks on a Claude-shape transcript must block on the agy-shape
# one too. Control: a Claude-shape transcript with conversion off (SYG_AGY_TRANSCRIPT_EVENTS=off)
# blocks, which proves the closing text itself trips the gate. Under NO_TOOL_CALL the final agy
# planner has no tool calls by definition, so turn-end-shape-gate has nothing legitimate to block
# on agy; its rows pin that no tool step shadows the closing (no false block).
AG="$TMP/agy-stop"
mkdir -p "$AG/home" "$AG/xdg-state" "$AG/xdg-config" "$AG/proj"
ag_user() { jq -nc --argjson i "$1" --arg t "$2" '{step_index:$i,type:"USER_INPUT",source:"USER_EXPLICIT",content:("<USER_REQUEST>" + $t + "</USER_REQUEST>")}'; }
ag_plan() { # $1 step_index, $2 content ("" for none), $3 tool_calls JSON array (default none)
  jq -nc --argjson i "$1" --arg c "$2" --argjson tc "${3:-[]}" \
    '{step_index:$i,type:"PLANNER_RESPONSE",source:"MODEL"} + (if $c != "" then {content:$c} else {} end) + (if ($tc | length) > 0 then {tool_calls:$tc} else {thinking:"considering"} end)'
}
ag_res() { jq -nc --argjson i "$1" '{step_index:$i,type:"GENERIC",source:"MODEL",content:"done",status:"DONE"}'; }
claude_tx() { # $1 out, $2 closing text
  { jq -nc '{type:"user",message:{role:"user",content:[{type:"text",text:"go"}]}}'
    jq -nc --arg t "$2" '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:$t}]}}'; } >"$1"
}
BQ_TEXT='Should I merge it into main now, or wait for you?'
PL_TEXT="Filed the export nit. I'll add the sync gate later once the schema settles."
# agy_stop GATE SRC JQ-FILTER-OVER-PAYLOAD [ENV=val ...]: sets AGY_RC, AGY_OUT, AGY_ERR.
agy_stop() {
  local gate=$1 src=$2 filt=$3 payload
  shift 3
  rm -rf "$AG/conv"
  payload=$(jq -nc --arg t "$src" --arg c "$AG/proj" \
    '{hookEventName:"Stop",conversationId:"conv-8d",cwd:$c,transcriptPath:$t,terminationReason:"NO_TOOL_CALL",error:"",executionNum:0,continuationActive:false}' | jq -c "$filt")
  # AGY_RUN_CD: directory the hook process starts in (default: the probe's own), so a
  # row can prove config is read from the payload's workspace and not the inherited cwd.
  AGY_OUT=$(cd "${AGY_RUN_CD:-.}" && printf '%s' "$payload" | env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u CLAUDE_PROJECT_DIR \
    -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u SYG_AGY_TRANSCRIPT_EVENTS -u SYG_AGY_TRANSCRIPT_DIR \
    HOME="$AG/home" XDG_CACHE_HOME="$AG/xdg-cache" XDG_STATE_HOME="$AG/xdg-state" XDG_CONFIG_HOME="$AG/xdg-config" \
    SYG_AGY_TRANSCRIPT_DIR="$AG/conv" "$@" \
    bash "$SCRIPT_DIR/run.sh" --harness agy --event Stop --only "$gate" 2>"$AG/err")
  AGY_RC=$?
  AGY_ERR=$(cat "$AG/err")
}
agy_row() { # $1 want (block|pass), $2 stderr want (empty|any|<substring>), $3 label
  local got=pass
  [ "$(jq -r '.decision // ""' <<<"$AGY_OUT" 2>/dev/null)" = continue ] && got=block
  local errok=1
  case "$2" in
    empty) [ -z "$AGY_ERR" ] || errok=0 ;;
    any) ;;
    *) [[ "$AGY_ERR" == *"$2"* ]] || errok=0 ;;
  esac
  if [ "$AGY_RC" = 0 ] && [ "$got" = "$1" ] && [ "$errok" = 1 ]; then
    echo "ok   [$AGY_RC]: agy Stop: $3"
  else
    echo "FAIL [rc $AGY_RC, got $got want $1, stderr '$AGY_ERR' want $2]: agy Stop: $3"
    fail=1
  fi
}

# Blocking rows: Claude-shape control (conversion off) and agy-shape (converted), both gates.
claude_tx "$AG/bq-claude.jsonl" "$BQ_TEXT"
{ ag_user 0 "do it"; ag_plan 1 "$BQ_TEXT"; } >"$AG/bq-agy.jsonl"
claude_tx "$AG/pl-claude.jsonl" "$PL_TEXT"
{ ag_user 0 "do it"; ag_plan 1 "$PL_TEXT"; } >"$AG/pl-agy.jsonl"
agy_stop blocking-question-channel-check "$AG/bq-claude.jsonl" . SYG_AGY_TRANSCRIPT_EVENTS=off
agy_row block empty "blocking-question-channel-check blocks a Claude-shape transcript (control, conversion off)"
agy_stop blocking-question-channel-check "$AG/bq-agy.jsonl" .
agy_row block empty "blocking-question-channel-check blocks the converted agy transcript"
agy_stop promise-ledger-check "$AG/pl-claude.jsonl" . SYG_AGY_TRANSCRIPT_EVENTS=off
agy_row block empty "promise-ledger-check blocks a Claude-shape transcript (control, conversion off)"
agy_stop promise-ledger-check "$AG/pl-agy.jsonl" .
agy_row block empty "promise-ledger-check blocks the converted agy transcript"

# (a) the same turn routed the ask through ask_question (-> AskUserQuestion): passes.
{ ag_user 0 "do it"
  ag_plan 1 "" '[{"name":"ask_question","args":{"questions":[{"question":"Merge now?","options":["yes","no"]}]}}]'
  ag_res 2
  ag_plan 3 "$BQ_TEXT"; } >"$AG/bq-ask.jsonl"
agy_stop blocking-question-channel-check "$AG/bq-ask.jsonl" .
agy_row pass empty "(a) closing question after an ask_question call in the same turn passes"
# (b) a plain statement passes.
{ ag_user 0 "do it"; ag_plan 1 "Merged the branch and the checks are green."; } >"$AG/bq-plain.jsonl"
agy_stop blocking-question-channel-check "$AG/bq-plain.jsonl" .
agy_row pass empty "(b) a plain-statement closing passes"
# (c) conversion off: the raw agy transcript has no genuine user turn, so the gate fails open silently.
agy_stop blocking-question-channel-check "$AG/bq-agy.jsonl" . SYG_AGY_TRANSCRIPT_EVENTS=off
agy_row pass empty "(c) SYG_AGY_TRANSCRIPT_EVENTS=off: the agy-shape question passes again, stderr empty"
# (c2) the same switch set only in the user config file (no env var): run.sh loads the config
# before the adapter runs, so the config value applies.
mkdir -p "$AG/xdg-config/seyag"
printf 'syg_agy_transcript_events = "off"\n' >"$AG/xdg-config/seyag/config.toml"
agy_stop blocking-question-channel-check "$AG/bq-agy.jsonl" .
rm -f "$AG/xdg-config/seyag/config.toml"
agy_row pass empty "(c2) SYG_AGY_TRANSCRIPT_EVENTS=off set only in the user config file: the agy-shape question passes, stderr empty"
# (c3) the same switch set only in the PROJECT file under the agy workspace (payload cwd), the
# hook started from a different directory and no env var: the config must load after the
# adapter's cd + CLAUDE_PROJECT_DIR export, or the project file is never read.
mkdir -p "$AG/proj/.claude"
printf 'syg_agy_transcript_events = "off"\n' >"$AG/proj/.claude/seyag.toml"
AGY_RUN_CD=/ agy_stop blocking-question-channel-check "$AG/bq-agy.jsonl" .
rm -f "$AG/proj/.claude/seyag.toml"
agy_row pass empty "(c3) SYG_AGY_TRANSCRIPT_EVENTS=off set only in the workspace's project file, hook started elsewhere: the agy-shape question passes, stderr empty"
# (c4) a project-file knob other than the transcript one reaches the gate itself: the project
# disables the gate, which would otherwise block the converted agy question.
printf 'syg_disable = "blocking-question-channel-check"\n' >"$AG/proj/.claude/seyag.toml"
AGY_RUN_CD=/ agy_stop blocking-question-channel-check "$AG/bq-agy.jsonl" .
rm -f "$AG/proj/.claude/seyag.toml"
agy_row pass empty "(c4) SYG_DISABLE set only in the workspace's project file, hook started elsewhere: the gate is skipped"
# (d) a conversion failure is reported on stderr and keeps the raw path.
: >"$AG/not-a-dir"
agy_stop blocking-question-channel-check "$AG/bq-agy.jsonl" . SYG_AGY_TRANSCRIPT_DIR="$AG/not-a-dir/sub"
agy_row pass "agy_adapter: transcript conversion failed" "(d) a conversion failure says so on stderr"
# (e) a cancel never re-enters the turn.
agy_stop blocking-question-channel-check "$AG/bq-agy.jsonl" '.terminationReason = "USER_CANCELED"'
agy_row pass empty "(e) terminationReason USER_CANCELED passes, stderr empty"
# (f) a Stop carrying an error never re-enters the turn.
agy_stop blocking-question-channel-check "$AG/bq-agy.jsonl" '.error = "boom"'
agy_row pass empty "(f) NO_TOOL_CALL with error 'boom' passes, stderr empty"
# (g) a child conversation's Stop is not the driver's turn end.
agy_stop blocking-question-channel-check "$AG/bq-agy.jsonl" '.rootConversationId = "root-other"'
agy_row pass empty "(g) rootConversationId different from conversationId passes, stderr empty"
# rootConversationId equal to conversationId is the driver itself: still converts and blocks.
agy_stop blocking-question-channel-check "$AG/bq-agy.jsonl" '.rootConversationId = "conv-8d"'
agy_row block empty "(g2) rootConversationId equal to conversationId still blocks"
# (h) turn-end-shape-gate: a tool step followed by a thinking-only final planner does not shadow.
{ ag_user 0 "do it"
  ag_plan 1 "Checking." '[{"name":"run_command","args":{"CommandLine":"true"}}]'
  ag_res 2
  ag_plan 3 ""; } >"$AG/te-think.jsonl"
agy_stop turn-end-shape-gate "$AG/te-think.jsonl" .
agy_row pass empty "(h) turn-end-shape-gate: tool step then thinking-only final planner passes"
# (i) turn-end-shape-gate: a final planner with content after tool steps passes.
{ ag_user 0 "do it"
  ag_plan 1 "" '[{"name":"run_command","args":{"CommandLine":"true"}}]'
  ag_res 2
  ag_plan 3 "All finished."; } >"$AG/te-content.jsonl"
agy_stop turn-end-shape-gate "$AG/te-content.jsonl" .
agy_row pass empty "(i) turn-end-shape-gate: final planner with content after tool steps passes"
# (j) handoff-pick-check live-task hold on agy: RUNNING run_command holds prose:owed;
# SYSTEM_MESSAGE finished releases it and fires prose:owed on the next Stop (TASK-633).
{ ag_user 0 "do it"
  ag_plan 1 "" '[{"name":"run_command","args":{"CommandLine":"build"}}]'
  jq -nc '{step_index:2,type:"GENERIC",source:"MODEL",status:"RUNNING",content:"Created At: 2026-01-01T00:00:01Z\nTool is running as a background task with task id: conv-8d/task-1\nTask Description: build"}'
  ag_plan 3 "My pick: /compact"; } >"$AG/hp-live.jsonl"
agy_stop handoff-pick-check "$AG/hp-live.jsonl" . SYG_PICK_CMD=session-pick
agy_row pass empty "(j1) handoff-pick-check: live agy background task holds prose-pick"
{ jq -nc '{step_index:4,type:"SYSTEM_MESSAGE",source:"SYSTEM",status:"DONE",content:"[Message] timestamp=2026-01-01T00:01:00Z sender=conv-8d/task-1 priority=MESSAGE_PRIORITY_HIGH content=Task id \"conv-8d/task-1\" finished with result:\nok"}'
  ag_plan 5 "Done."; } >>"$AG/hp-live.jsonl"
agy_stop handoff-pick-check "$AG/hp-live.jsonl" . SYG_PICK_CMD=session-pick
agy_row block empty "(j2) handoff-pick-check: finished agy background task releases prose:owed"

# --- 8d2. agy ask calls: the two ask hooks read the converted transcript (TASK-426)
# PreToolUse on `ask_question`, through `--only <hook>`. Owner recency is judged against the
# real clock, so `created_at` is generated here; the quiet window itself is pinned.
AG_NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
AG_OLD=$(date -u -d '3 hours ago' +%Y-%m-%dT%H:%M:%SZ)
ag_at() { jq -c --arg at "$1" '. + {created_at:$at}'; } # stamp a step read from stdin
# agy_ask HOOK SRC CONV [METADATA-JSON [ENV=val ...]]: sets AGY_RC, AGY_OUT, AGY_ERR.
# AG_ROOT, when set, is sent as the payload's rootConversationId (a child conversation).
agy_ask() {
  local hook=$1 src=$2 conv=$3 meta=${4:-null} payload
  shift $(($# >= 4 ? 4 : $#))
  rm -rf "$AG/conv"
  payload=$(jq -nc --arg t "$src" --arg c "$AG/proj" --arg id "$conv" --arg r "${AG_ROOT:-}" --argjson m "$meta" \
    '{hookEventName:"PreToolUse",conversationId:$id,cwd:$c,transcriptPath:$t,
      toolCall:{name:"ask_question",args:({questions:[{question:"Proceed?",options:["yes","no"]}]}
        + (if $m != null then {metadata:$m} else {} end))}}
      + (if $r != "" then {rootConversationId:$r} else {} end)')
  AGY_OUT=$(printf '%s' "$payload" | env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u CLAUDE_PROJECT_DIR \
    -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u SYG_AGY_TRANSCRIPT_EVENTS -u SYG_AGY_TRANSCRIPT_DIR \
    -u SYG_ASK_QUIET_OWNER_ACTIVE_MIN -u SYG_HARNESS_SHELL_ESCAPE -u SYG_AGY_ASK \
    SYG_ASK_QUIET_WINDOW="00:00-23:59" SYG_ASK_QUIET_NOW="12:00" \
    HOME="$AG/home" XDG_CACHE_HOME="$AG/xdg-cache" XDG_STATE_HOME="$AG/xdg-state" XDG_CONFIG_HOME="$AG/xdg-config" \
    SYG_AGY_TRANSCRIPT_DIR="$AG/conv" "$@" \
    bash "$SCRIPT_DIR/run.sh" --harness agy --event PreToolUse --only "$hook" 2>"$AG/err")
  AGY_RC=$?
  AGY_ERR=$(cat "$AG/err")
}
agy_ask_row() { # $1 want (allow|deny), $2 deny-reason substring ("" for allow), $3 label
  local decision reason
  decision=$(jq -r '.decision // ""' <<<"$AGY_OUT" 2>/dev/null)
  reason=$(jq -r '.reason // ""' <<<"$AGY_OUT" 2>/dev/null)
  if [ "$AGY_RC" = 0 ] && [ "$decision" = "$1" ] && [[ "$reason" == *"$2"* ]] && [ -z "$AGY_ERR" ]; then
    echo "ok   [$AGY_RC]: agy ask: $3"
  else
    echo "FAIL [rc $AGY_RC, got '$decision' want $1, reason '$reason' want '$2', stderr '$AGY_ERR']: agy ask: $3"
    fail=1
  fi
}
ag_user 0 "do it" | ag_at "$AG_NOW" >"$AG/q-now.jsonl"
ag_user 0 "do it" | ag_at "$AG_OLD" >"$AG/q-old.jsonl"
agy_ask ask-quiet-hours "$AG/q-now.jsonl" conv-q1
agy_ask_row allow "" "quiet hours: owner input now allows the ask"
agy_ask ask-quiet-hours "$AG/q-old.jsonl" conv-q2
agy_ask_row deny "QUIET HOURS" "quiet hours: owner input 3 hours old denies the ask"
agy_ask ask-quiet-hours "$AG/q-old.jsonl" conv-q3 '{"source":"urgent: x"}'
agy_ask_row allow "" "quiet hours: old owner input plus metadata.source 'urgent: x' allows the ask"
agy_ask ask-quiet-hours "$AG/q-old.jsonl" conv-q4 null SYG_AGY_TRANSCRIPT_EVENTS=off
agy_ask_row allow "" "quiet hours: SYG_AGY_TRANSCRIPT_EVENTS=off leaves raw records, presence unknown, even with 3-hour-old input"
AG_ROOT=root-other agy_ask ask-quiet-hours "$AG/q-old.jsonl" conv-q8
agy_ask_row deny "QUIET HOURS" "quiet hours: a child conversation's ask is converted and judged on its own records"
{ ag_user 0 "do it" | ag_at "$AG_NOW"
  ag_plan 1 $'Run this first:\n```\nmake check\n```' '[{"name":"run_command","args":{"CommandLine":"true"}}]' | ag_at "$AG_NOW"
  ag_res 2 | ag_at "$AG_NOW"; } >"$AG/q-pre.jsonl"
agy_ask ask-pretext-guard "$AG/q-pre.jsonl" conv-q5
agy_ask_row deny "ASK AFTER HIDDEN CODE" "ask-pretext-guard: a fenced block in an earlier message of the turn denies the ask"
# A denied ask (agy records it with a string `error`) is not the owner answering.
{ ag_user 0 "do it" | ag_at "$AG_OLD"
  ag_plan 1 "" '[{"name":"ask_question","args":{"questions":[{"question":"Proceed?","options":["yes"]}]}}]' | ag_at "$AG_NOW"
  ag_res 2 | ag_at "$AG_NOW" | jq -c '.status="ERROR" | .error="tool call denied by pre-tool hook"'; } >"$AG/q-denied.jsonl"
agy_ask ask-quiet-hours "$AG/q-denied.jsonl" conv-q6
agy_ask_row deny "QUIET HOURS" "quiet hours: a denied ask just now is not owner activity, the retry is denied"
# An ask step created 3 hours ago and answered just now opens the bypass.
{ ag_user 0 "do it" | ag_at "$AG_OLD"
  ag_plan 1 "" '[{"name":"ask_question","args":{"questions":[{"question":"Proceed?","options":["yes"]}]}}]' | ag_at "$AG_OLD"
  ag_res 2 | ag_at "$AG_OLD" | jq -c --arg c "Created At: $AG_OLD"$'\n'"Completed At: $AG_NOW"$'\nA1: yes' '.content=$c'; } >"$AG/q-answered.jsonl"
agy_ask ask-quiet-hours "$AG/q-answered.jsonl" conv-q7
agy_ask_row allow "" "quiet hours: an ask answered just now (old step) allows the next ask"
# Same, with live agy 1.6.5 Duration header line between Completed At and A1 (TASK-633).
{ ag_user 0 "do it" | ag_at "$AG_OLD"
  ag_plan 1 "" '[{"name":"ask_question","args":{"questions":[{"question":"Proceed?","options":["yes"]}]}}]' | ag_at "$AG_OLD"
  ag_res 2 | ag_at "$AG_OLD" | jq -c --arg c "Created At: $AG_OLD"$'\n'"Completed At: $AG_NOW"$'\nDuration: 1m56s\n\nA1: yes' '.content=$c'; } >"$AG/q-answered-dur.jsonl"
agy_ask ask-quiet-hours "$AG/q-answered-dur.jsonl" conv-q9
agy_ask_row allow "" "quiet hours: an ask answered with a Duration header allows the next ask"

# --- 8e. the scratch folder: fallback, refusal, and the way out ----------------
# run.sh keeps a call's files in a private folder under the temp dir. A temp dir
# that is missing, full or read-only must neither switch the hooks off nor
# refuse the commands that would clean it up: the next private folder takes
# over (and becomes the hooks' TMPDIR). Only when no folder works does a call
# with a fail-closed hook get refused, with the cause named.
wk_row() { # $1 label, $2 want-rc, $3.. substrings EVERR must hold ("!x" = must not hold)
  local label=$1 want=$2 s ok=1
  shift 2
  [ "$EVRC" = "$want" ] || ok=0
  for s in "$@"; do
    case "$s" in
      '!'*) [[ $EVERR != *"${s#!}"* ]] || ok=0 ;;
      *) [[ $EVERR == *"$s"* ]] || ok=0 ;;
    esac
  done
  if [ "$ok" = 1 ]; then
    echo "ok   [$EVRC]: $label"
  else
    echo "FAIL [rc $EVRC want $want | stderr '$EVERR' | wants: $*]: $label"
    fail=1
  fi
}
WK_RT="$TMP/wk-runtime"; mkdir -p "$WK_RT" "$TMP/wk-oktmp" "$TMP/wk-bin-ro" "$TMP/wk-bin-none"
WK_REAL_MKTEMP=$(command -v mktemp)
# A temp dir that takes a new folder but no file in it (what a full one does).
cat > "$TMP/wk-bin-ro/mktemp" <<EOF
#!/bin/bash
if [ "\$#" = 1 ] && [ "\$1" = -d ]; then
  d=\$("$WK_REAL_MKTEMP" -d "$TMP/wk-full.XXXXXX") && chmod 500 "\$d" && printf '%s\n' "\$d"
  exit
fi
exec "$WK_REAL_MKTEMP" "\$@"
EOF
printf '#!/bin/bash\nexit 1\n' > "$TMP/wk-bin-none/mktemp"
chmod +x "$TMP/wk-bin-ro/mktemp" "$TMP/wk-bin-none/mktemp"

evplug ev-wk "PreToolUse;Bash;tmp-echo block-b" "PreToolUse;Edit;tmp-echo quiet-one"
ev ev-wk PreToolUse "$(pl Bash)" TMPDIR="$TMP/wk-oktmp"
wk_row "scratch: a working temp dir is used and TMPDIR is left alone" 2 "BLOCK-B" "TMP:$TMP/wk-oktmp"
ev ev-wk PreToolUse "$(pl Bash)" TMPDIR="$TMP/wk-gone" XDG_RUNTIME_DIR="$WK_RT"
wk_row "scratch: temp dir missing -> the next folder takes over, the block holds, hooks get a TMPDIR in it" \
  2 "BLOCK-B" "TMP:$WK_RT/syg-run."
ev ev-wk PreToolUse "$(pl Edit)" TMPDIR="$TMP/wk-gone" XDG_RUNTIME_DIR="$WK_RT"
wk_row "scratch: temp dir missing -> a call no hook blocks still passes" 0 "TMP:$WK_RT/syg-run." "!blocked"
[ -z "$(ls -A "$WK_RT")" ] && echo "ok   : scratch: the fallback folder is removed afterwards" \
  || { echo "FAIL: scratch: the fallback folder is left behind: $(ls -A "$WK_RT")"; fail=1; }
ev ev-wk PreToolUse "$(pl Bash)" TMPDIR="$TMP/wk-gone" XDG_RUNTIME_DIR="$TMP/wk-gone-too" XDG_CACHE_HOME="$TMP/wk-cache"
wk_row "scratch: temp dir and runtime dir missing -> the cache dir takes over" 2 "BLOCK-B" "TMP:$TMP/wk-cache/seyag/syg-run."
if [ "$(id -u)" != 0 ]; then
  ev ev-wk PreToolUse "$(pl Bash)" PATH="$TMP/wk-bin-ro:$PATH" XDG_RUNTIME_DIR="$WK_RT"
  wk_row "scratch: temp dir takes a folder but no file (full) -> the next folder takes over, the block holds" \
    2 "BLOCK-B" "TMP:$WK_RT/syg-run."
  ev ev-wk PreToolUse "$(pl Edit)" PATH="$TMP/wk-bin-ro:$PATH" XDG_RUNTIME_DIR="$WK_RT"
  wk_row "scratch: full temp dir -> a call no hook blocks still passes" 0 "TMP:$WK_RT/syg-run." "!blocked"
  chmod -R u+w "$TMP"/wk-full.* 2>/dev/null
else
  echo "skip : scratch: full-temp-dir rows (root ignores the read-only fixture)"
fi

# No folder at all: nothing can run. Fail-open hooks pass as before (now with a
# note); a fail-closed hook refuses the call and names the cause and the way out.
evplug ev-wk-open "PreToolUse;Bash;block-b"
ev ev-wk-open PreToolUse "$(pl Bash)" PATH="$TMP/wk-bin-none:$PATH"
wk_row "scratch: no folder, only fail-open hooks -> the call passes, with a note" 0 "no scratch folder" "!BLOCK-B" "!Blocked"
evplug ev-wk-fc "PreToolUse;Bash;quiet-one block-b" "PreToolUse;Edit;quiet-two"
ev_mark_fc ev-wk-fc quiet-one
ev ev-wk-fc PreToolUse "$(pl Bash)" PATH="$TMP/wk-bin-none:$PATH"
wk_row "scratch: no folder, a fail-closed hook -> refused, naming the cause, the hook and the way out" \
  2 "no scratch folder" "tried: " "/var/tmp" "fail-closed hook 'quiet-one'" "TMPDIR"
[ -z "$EVOUT" ] || { echo "FAIL: scratch: the refusal prints nothing on stdout, got '$EVOUT'"; fail=1; }
ev ev-wk-fc PreToolUse "$(pl Edit)" PATH="$TMP/wk-bin-none:$PATH"
wk_row "scratch: no folder, the tool's hooks are all fail-open -> passes" 0 "!Blocked"
ev ev-wk-fc PreToolUse "$(pl Read)" PATH="$TMP/wk-bin-none:$PATH"
check "scratch: no folder, no hook selected -> silent pass" 0 "$EVRC" "" "$EVOUT" "" "$EVERR"
ev ev-wk-fc PreToolUse "$(pl Bash)" PATH="$TMP/wk-bin-none:$PATH" SYG_FAIL_CLOSED_HOOKS=none
wk_row "scratch: no folder, SYG_FAIL_CLOSED_HOOKS=none -> passes" 0 "!Blocked"
ev ev-wk-fc PreToolUse "$(pl Bash)" PATH="$TMP/wk-bin-none:$PATH" SYG_PROFILE=none
wk_row "scratch: no folder, the fail-closed hook's component is off -> passes" 0 "!Blocked"
ev ev-wk-open PreToolUse "$(pl Bash)" PATH="$TMP/wk-bin-none:$PATH" SYG_FAIL_CLOSED_HOOKS=block-b
wk_row "scratch: no folder, SYG_FAIL_CLOSED_HOOKS names the hook -> refused" 2 "fail-closed hook 'block-b'"

# The real guards under a full temp dir: the commands that find and free the
# space pass, a recursive delete is still stopped, and its approved form passes.
# The commands are only judged here, never run.
if [ "$(id -u)" != 0 ]; then
  wk_real() { # $1 command -> EVRC, EVERR
    jq -nc --arg c "$1" --arg d "$TMP/proj-without" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d, session_id: "probe"}' > "$TMP/ev-payload"
    EVOUT=$(env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED -u SYG_ROLE_HEADLESS -u SYG_PROFILE \
      -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS -u CLAUDE_JOB_DIR SYG_CONFIG=0 HOME="$TMP/home" \
      CLAUDE_PROJECT_DIR="$TMP/proj-without" PATH="$TMP/wk-bin-ro:$PATH" XDG_RUNTIME_DIR="$WK_RT" \
      bash "$SCRIPT_DIR/run.sh" --event PreToolUse <"$TMP/ev-payload" 2>"$TMP/ev-err")
    EVRC=$?
    EVERR=$(cat "$TMP/ev-err")
  }
  for wk_cmd in 'df -h /tmp' 'du -sh /tmp/build-cache' 'ls -la /tmp/build-cache' \
    'rm -f /tmp/build-cache/big.log' 'SYG_ALLOW_RM=1 rm -rf /tmp/build-cache'; do
    wk_real "$wk_cmd"
    wk_row "scratch: real guards, full temp dir: '$wk_cmd' passes" 0 "!GUARD" "!blocked" "!Blocked"
  done
  wk_real 'rm -rf /tmp/build-cache'
  wk_row "scratch: real guards, full temp dir: an unapproved recursive delete is still stopped" 2 "RECURSIVE-RM GUARD"
  # discard-guard and force-push-guard fail closed: the ordinary forms of the
  # commands they read still pass, with no ask and no block.
  for wk_cmd in 'git status --short' 'git checkout main' 'git switch -c topic' 'git restore --staged notes.txt' \
    'git clean -n' 'git push origin topic' 'git push -u origin topic' 'git fetch origin && git log --oneline -3'; do
    wk_real "$wk_cmd"
    wk_row "fail-closed guards: '$wk_cmd' passes" 0 "!GUARD" "!blocked" "!Blocked" "!raised"
    [[ $EVOUT != *permissionDecision* ]] || { echo "FAIL: fail-closed guards: '$wk_cmd' got a permission decision: $EVOUT"; fail=1; }
  done
  chmod -R u+w "$TMP"/wk-full.* 2>/dev/null
fi

# --- 8f. plain-C locale fallback: cut multibyte text stays valid UTF-8 JSON ---
# Under syg_c_locale's plain-C fallback, bash ${x:0:N} cuts UTF-8 mid-character
# (e.g. 'héllo' -> 'h' + 0xc3). Verify that jq --arg/--rawfile and agy_adapter.py
# replace dangling bytes with U+FFFD so emitted JSON stays strictly valid UTF-8
# and guard decisions are preserved (TASK-377).
PC_HOOKS="$TMP/plain-c/hooks"
mkdir -p "$PC_HOOKS/lib" "$TMP/plain-c/out"
cp "$SCRIPT_DIR/lib/components.sh" "$PC_HOOKS/lib/components.sh"
cp "$SCRIPT_DIR/lib/agy_adapter.py" "$PC_HOOKS/lib/agy_adapter.py"
cp "$SCRIPT_DIR/route-check.sh" "$PC_HOOKS/route-check.sh"
cp "$SCRIPT_DIR/dispatch-spec-ledger-gate.sh" "$PC_HOOKS/dispatch-spec-ledger-gate.sh"
sed 's/for c in C\.UTF-8 C\.utf8;/for c in __syg_no_such_locale__;/' "$SCRIPT_DIR/run.sh" > "$PC_HOOKS/run.sh"
if grep -Fq '__syg_no_such_locale__' "$PC_HOOKS/run.sh"; then
  echo "ok   : plain-C: forced fallback rewrite matched syg_c_locale"
else
  echo "FAIL : plain-C: forced fallback rewrite did not match run.sh"
  fail=1
fi
cat > "$PC_HOOKS/loc-check.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
e=$'\xc3\xa9'
printf 'LC_ALL=%s|LEN=%s\n' "${LC_ALL-unset}" "${#e}"
EOF
cat > "$PC_HOOKS/cut-ask.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
x="héllo"
jq -nc --arg r "ask: ${x:0:2}" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"ask",permissionDecisionReason:$r}}'
EOF
cat > "$PC_HOOKS/cut-stderr.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
x="héllo"
printf 'blocked stderr: %s\n' "${x:0:2}" >&2
exit 2
EOF
cat > "$PC_HOOKS/cut-json.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
x="héllo"
jq -nc --arg r "blocked json: ${x:0:2}" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
EOF
cat > "$PC_HOOKS/cut-raw-json.sh" <<'EOF'
#!/bin/bash
cat >/dev/null
x="héllo"
printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"raw deny: %s"}}\n' "${x:0:2}"
EOF
chmod +x "$PC_HOOKS/run.sh" "$PC_HOOKS/loc-check.sh" "$PC_HOOKS/cut-ask.sh" \
  "$PC_HOOKS/cut-stderr.sh" "$PC_HOOKS/cut-json.sh" "$PC_HOOKS/cut-raw-json.sh" \
  "$PC_HOOKS/route-check.sh" "$PC_HOOKS/dispatch-spec-ledger-gate.sh"
cat > "$PC_HOOKS/components.tsv" <<'EOF'
loc-check	stubs
cut-ask	stubs
cut-stderr	stubs
cut-json	stubs
cut-raw-json	stubs
route-check	stubs
dispatch-spec-ledger-gate	stubs
@profile	full	session stubs
EOF
cat > "$PC_HOOKS/events.json" <<'EOF'
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {"type": "command", "command": "\"hooks/run.sh\" cut-stderr"},
          {"type": "command", "command": "\"hooks/run.sh\" cut-json"},
          {"type": "command", "command": "\"hooks/run.sh\" cut-raw-json"}
        ]
      },
      {
        "matcher": "Agent",
        "hooks": [
          {"type": "command", "command": "\"hooks/run.sh\" dispatch-spec-ledger-gate"}
        ]
      }
    ]
  }
}
EOF

pc_run() { # $1 out-prefix, $2 payload, $3.. env assignments then run.sh args
  local prefix=$1 payload=$2
  shift 2
  local -a set=()
  while [[ "${1:-}" == *=* ]]; do set+=("$1"); shift; done
  printf '%s' "$payload" | env -u CLAUDE_CODE_ENTRYPOINT -u CLAUDE_CODE_SESSION_ATTENDED \
    -u SYG_ROLE_HEADLESS -u SYG_PROFILE -u SYG_ENABLE -u SYG_DISABLE -u SYG_FAIL_CLOSED_HOOKS \
    -u SYG_ROUTE_REQUIRED -u SYG_ROUTE_MARKER_FILE -u SYG_ROUTE_MARKER_FIELD \
    -u SYG_ROUTE_CHECK_CMD -u SYG_ROUTE_CHECK_OK -u SYG_DISPATCH_SPEC_RE -u SYG_DISPATCH_SPEC_INLINE \
    SYG_CONFIG=0 HOME="$TMP/home" CLAUDE_PROJECT_DIR="$TMP/proj-without" \
    "${set[@]+"${set[@]}"}" bash "$PC_HOOKS/run.sh" "$@" \
    >"$TMP/plain-c/out/$prefix.out" 2>"$TMP/plain-c/out/$prefix.err"
  PCRC=$?
}

pc_check_text() { # $1 label, $2 want-rc, $3 got-rc, $4 file, $5.. required substrings
  local label=$1 want=$2 got=$3 file=$4
  shift 4
  if [ "$got" != "$want" ]; then
    echo "FAIL [rc $got want $want]: $label"
    fail=1
    return
  fi
  if python3 -I -B -c '
import sys
b = open(sys.argv[1], "rb").read()
s = b.decode("utf-8")
missing = [w for w in sys.argv[2:] if w not in s]
if missing:
    sys.stderr.write("missing: " + repr(missing) + " in " + repr(s) + "\n")
    sys.exit(1)
' "$file" "$@" 2>"$TMP/plain-c/out/check.err"; then
    echo "ok   [$got]: $label"
  else
    echo "FAIL [utf8/text $(cat "$TMP/plain-c/out/check.err")]: $label"
    fail=1
  fi
}

pc_check_json() { # $1 label, $2 want-rc, $3 got-rc, $4 file, $5 expr-kind, $6.. required substrings
  local label=$1 want=$2 got=$3 file=$4 kind=$5
  shift 5
  if [ "$got" != "$want" ]; then
    echo "FAIL [rc $got want $want]: $label"
    fail=1
    return
  fi
  if python3 -I -B -c '
import json, sys
b = open(sys.argv[1], "rb").read()
s = b.decode("utf-8")
d = json.loads(s)
kind = sys.argv[2]
needles = sys.argv[3:]
if kind == "ask":
    hso = d["hookSpecificOutput"]
    assert hso["permissionDecision"] == "ask", hso
    target = hso["permissionDecisionReason"]
elif kind == "agy-deny":
    assert d["decision"] == "deny", d
    target = d["reason"]
elif kind == "route":
    assert "additionalContext" in d["hookSpecificOutput"], d
    target = d["systemMessage"] + "\n" + d["hookSpecificOutput"]["additionalContext"]
else:
    raise AssertionError("unknown kind: " + kind)
missing = [w for w in needles if w not in target]
if missing:
    sys.stderr.write("missing: " + repr(missing) + " in " + repr(target) + "\n")
    sys.exit(1)
' "$file" "$kind" "$@" 2>"$TMP/plain-c/out/check.err"; then
    echo "ok   [$got]: $label"
  else
    echo "FAIL [utf8/json $(cat "$TMP/plain-c/out/check.err")]: $label"
    fail=1
  fi
}

PC_BASH_PAYLOAD='{"tool_name":"Bash","tool_input":{"command":"echo hi"}}'
PC_AGY_PAYLOAD='{"hookEventName":"PreToolUse","toolCall":{"name":"run_command","args":{"CommandLine":"echo hi"}}}'
PC_UFFFD=$(python3 -I -B -c 'print("\ufffd", end="")')

# Control: prove syg_c_locale actually fell back to plain C (2 bytes for 'é').
pc_run loc "$PC_BASH_PAYLOAD" loc-check
pc_check_text "plain-C: control confirms LC_ALL=C and LEN=2 for multibyte char" 0 "$PCRC" "$TMP/plain-c/out/loc.out" "LC_ALL=C|LEN=2"

# Single-hook cut ask JSON via jq --arg.
pc_run ask "$PC_BASH_PAYLOAD" cut-ask
pc_check_json "plain-C: single-hook cut-ask emits strict UTF-8 JSON with U+FFFD" 0 "$PCRC" "$TMP/plain-c/out/ask.out" ask "ask: h${PC_UFFFD}"

# Event mode Claude PreToolUse: combined cut stderr + cut jq deny + raw invalid-UTF-8 deny JSON.
pc_run ev-claude "$PC_BASH_PAYLOAD" --event PreToolUse
pc_check_text "plain-C: event mode Claude PreToolUse preserves all blocks as strict UTF-8" 2 "$PCRC" "$TMP/plain-c/out/ev-claude.err" \
  "blocked stderr: h${PC_UFFFD}" "blocked json: h${PC_UFFFD}" "raw deny: h${PC_UFFFD}"

# Event mode Claude PreToolUse: raw invalid-UTF-8 deny JSON alone (exit 0) must still block.
pc_run ev-raw "$PC_BASH_PAYLOAD" --event PreToolUse --only cut-raw-json
pc_check_text "plain-C: event mode raw invalid-UTF-8 deny JSON still blocks as strict UTF-8" 2 "$PCRC" "$TMP/plain-c/out/ev-raw.err" \
  "raw deny: h${PC_UFFFD}"

# Event mode agy PreToolUse: combined cut stderr + cut jq deny + raw invalid-UTF-8 deny JSON.
pc_run ev-agy "$PC_AGY_PAYLOAD" --event PreToolUse --harness agy
pc_check_json "plain-C: event mode agy PreToolUse emits strict UTF-8 deny JSON" 0 "$PCRC" "$TMP/plain-c/out/ev-agy.out" agy-deny \
  "blocked stderr: h${PC_UFFFD}" "blocked json: h${PC_UFFFD}" "raw deny: h${PC_UFFFD}"

# Real route-check.sh with cut multibyte SYG_ROUTE_REQUIRED (${RV:0:20}).
PC_RV="aaaaaaaaaaaaaaaaaaaé"
pc_run route '{}' SYG_ROUTE_REQUIRED="$PC_RV" route-check
pc_check_json "plain-C: real route-check.sh emits strict UTF-8 JSON with U+FFFD" 0 "$PCRC" "$TMP/plain-c/out/route.out" route \
  "SYG_ROUTE_REQUIRED=aaaaaaaaaaaaaaaaaaa${PC_UFFFD}"

# Real dispatch-spec-ledger-gate.sh with cut multibyte uncited row (${BAD_ROW:0:160}).
PC_SPEC="$TMP/plain-c/spec.md"
printf '## Premise ledger\n- %sé tail\n' "$(printf 'a%.0s' {1..157})" > "$PC_SPEC"
PC_AGENT_PAYLOAD=$(jq -nc --arg p "Implement $PC_SPEC" '{tool_name:"Agent",tool_input:{prompt:$p}}')
PC_AGY_AGENT_PAYLOAD=$(jq -nc --arg p "Implement $PC_SPEC" '{hookEventName:"PreToolUse",toolCall:{name:"invoke_subagent",args:{Prompt:$p,TypeName:"self",Role:"Worker"}}}')
pc_run spec-claude "$PC_AGENT_PAYLOAD" SYG_DISPATCH_SPEC_RE="$TMP/plain-c/spec\\.md" --event PreToolUse
pc_check_text "plain-C: real dispatch-spec-ledger-gate (Claude) blocks with strict UTF-8" 2 "$PCRC" "$TMP/plain-c/out/spec-claude.err" \
  "DISPATCH SPEC" "$PC_UFFFD"
pc_run spec-agy "$PC_AGY_AGENT_PAYLOAD" SYG_DISPATCH_SPEC_RE="$TMP/plain-c/spec\\.md" --event PreToolUse --harness agy
pc_check_json "plain-C: real dispatch-spec-ledger-gate (agy) emits strict UTF-8 deny JSON" 0 "$PCRC" "$TMP/plain-c/out/spec-agy.out" agy-deny \
  "DISPATCH SPEC" "$PC_UFFFD"

# --- 9. stdin contract: a skipped run.sh still drains the caller's pipe --------
BIG='{"tool_name":"Bash","tool_input":{"command":"true","description":"'
BIG+=$(head -c 190000 /dev/zero | tr '\0' a)
BIG+='"}}'
drain_row() { # $1 want-rc, $2 label, $3 got-rc
  if [ "$3" = "$1" ]; then
    echo "ok   [$3]: $2"
  else
    echo "FAIL [rc $3, want $1]: $2"
    fail=1
  fi
}

printf '%s' "$BIG" | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh SYG_DISABLE=guards-shell lossy-pipe-guard >/dev/null 2>&1
drain_row 0 "stdin >64KB, disabled component skip: caller's pipe is drained (no SIGPIPE)" "$?"

printf '%s' "$BIG" | CLAUDE_PROJECT_DIR="$TMP/proj-with" runsh fake-guard >/dev/null 2>&1
drain_row 0 "stdin >64KB, project copy wins skip: caller's pipe is drained (no SIGPIPE)" "$?"

mkplug plugin-unreadable-hj
: > "$TMP/plugin-unreadable-hj/hooks/hooks.json"
chmod 000 "$TMP/plugin-unreadable-hj/hooks/hooks.json"
printf '%s' "$BIG" | CLAUDE_PROJECT_DIR="$TMP/proj-without" bash "$TMP/plugin-unreadable-hj/hooks/run.sh" --event PreToolUse >/dev/null 2>&1
drain_row 0 "stdin >64KB, event mode unreadable hooks.json skip: caller's pipe is drained (no SIGPIPE)" "$?"
chmod 600 "$TMP/plugin-unreadable-hj/hooks/hooks.json"

mkdir -p "$TMP/stdin-nojq-bin"
ln -s "$(command -v bash)" "$TMP/stdin-nojq-bin/bash"
ln -s "$(command -v dirname)" "$TMP/stdin-nojq-bin/dirname"
printf '%s' "$BIG" | PATH="$TMP/stdin-nojq-bin" CLAUDE_PROJECT_DIR="$TMP/proj-without" bash "$TMP/plugin/hooks/run.sh" --event PreToolUse >/dev/null 2>&1
drain_row 0 "stdin >64KB, event mode missing jq skip: caller's pipe is drained (no SIGPIPE)" "$?"

printf '%s' "$BIG" | CLAUDE_PROJECT_DIR="$TMP/proj-without" runsh fake-guard >/dev/null 2>&1
drain_row 2 "stdin >64KB, exec path control: the hook consumes the payload and blocks with 2" "$?"

exit $fail
