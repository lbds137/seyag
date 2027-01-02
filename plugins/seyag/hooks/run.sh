#!/bin/bash
# Seyag hook dispatcher.
#   run.sh <hook-name>          run one hook (single-hook wiring in hooks.json)
#   run.sh --event <EventName> [--harness claude|agy] [--only <csv>] [--exclude <csv>]
#                               run every hook events.json (or hooks.json fallback)
#                               wires for that event and merge their results (used
#                               by hooks.json for multi-hook events, by a project
#                               that keeps the plugin disabled, or by another
#                               harness such as Antigravity via --harness agy;
#                               --harness agy callers should pass --event <EventName>
#                               so pre-translation failure paths know whether to emit
#                               {"decision":"allow"} for PreToolUse or {} for other
#                               events; see docs/install.md)
#
# run.sh pins LC_ALL to C.UTF-8 (else C) for itself and every hook it starts (syg_c_locale, TASK-374).
#
# If the project ships its own copy (.claude/hooks/<name>.sh under
# CLAUDE_PROJECT_DIR, else the cwd) and the project's settings wire it
# (syg_project_wires), the hook is skipped silently: the project's copy wins,
# and running both would double-fire. A copy no settings file names does not
# switch the plugin's hook off. Otherwise, in single-hook mode with
# SYG_FAIL_CLOSED_HOOKS unset, exec the plugin's copy with stdin passed through; its exit code, stdout and
# stderr reach Claude Code unchanged (which enforces hooks.json "onFailure":
# "block"). When SYG_FAIL_CLOSED_HOOKS is set, non-0/non-2 exits block with
# exit 2 for listed hooks and fail open with exit 0 for unlisted hooks (empty
# or "none" disables all).

DIR=""
SYG_LIB=""
# syg_dir: sets DIR to this script's directory, absolute, from builtins only (a
# command substitution would fork on every hook call).
syg_dir() {
  case ${BASH_SOURCE[0]} in */*) DIR=${BASH_SOURCE[0]%/*} ;; *) DIR=. ;; esac
  DIR=${DIR:-/}
  [[ $DIR == /* ]] || DIR=$PWD/$DIR
}
# syg_cfg_load: source lib/config-env.sh (fail-open, like the component
# resolver) and load the config files once per run.sh process, before the
# first knob read — the component resolver in syg_hook_ready, or event mode's
# SYG_EVENT_HOOK_TIMEOUT below — so config-set SYG_PROFILE/SYG_ENABLE/
# SYG_DISABLE and the timeout apply to this call. A missing or broken lib
# changes nothing and never blocks; _SYG_CFG_LOADED (a shell variable, never
# exported) makes later calls no-ops.
syg_cfg_load() {
  [ -n "$DIR" ] || syg_dir
  if [ -z "${_SYG_CFG_LOADED:-}" ]; then
    if [ -r "$DIR/lib/config-env.sh" ] && source "$DIR/lib/config-env.sh" 2>/dev/null \
      && declare -F syg_config_env >/dev/null; then
      syg_config_env "$DIR/.."
    fi
    _SYG_CFG_LOADED=1
  fi
}
# syg_py_cache_setup: export PYTHONPYCACHEPREFIX/PYTHONDONTWRITEBYTECODE and
# SYG_PY_CACHE_ARG so python3 -I never writes __pycache__ into the plugin tree.
syg_py_cache_setup() {
  local cache=${XDG_CACHE_HOME:-}
  [[ $cache == /* ]] || cache=${HOME:+$HOME/.cache}
  if [ -z "${PYTHONPYCACHEPREFIX:-}" ]; then
    if [[ $cache == /* ]]; then
      export PYTHONPYCACHEPREFIX="$cache/seyag/pycache"
    else
      export PYTHONDONTWRITEBYTECODE=1
    fi
  fi
  if [ -n "${PYTHONDONTWRITEBYTECODE:-}" ]; then
    export SYG_PY_CACHE_ARG=-B
  elif [[ ${PYTHONPYCACHEPREFIX:-} == /* ]]; then
    export SYG_PY_CACHE_ARG="-Xpycache_prefix=$PYTHONPYCACHEPREFIX"
  else
    export SYG_PY_CACHE_ARG=-B
  fi
}

# syg_project_wires PROJECT NAME: 0 when the project's own settings run its copy
# of the hook, i.e. .claude/settings.json or .claude/settings.local.json names
# `hooks/NAME.sh`. Only a wired copy makes the plugin's hook stand down: a file
# that merely carries a guard's name would otherwise switch the guard off with
# nothing running in its place. A copy wired some other way (through a script of
# the project's own) is not seen here, and then both run. Builtins only.
syg_project_wires() {
  local f text
  for f in "$1/.claude/settings.json" "$1/.claude/settings.local.json"; do
    [ -r "$f" ] || continue
    text=$(<"$f") 2>/dev/null || continue
    [[ $text == *"hooks/$2.sh"* ]] && return 0
  done
  return 1
}

# syg_hook_ready NAME: the per-hook checks both modes share, in this order: name,
# project copy, existence, components, syntax; then the exports every hook gets.
# Returns 0 with SYG_HOOK set when the hook should run, 1 when it is skipped.
syg_hook_ready() {
  local name=$1
  case "$name" in
    '' | */* | .*) echo "run.sh: invalid hook name '$name'" >&2; return 1 ;;
  esac
  if [ -f "${CLAUDE_PROJECT_DIR:-$PWD}/.claude/hooks/$name.sh" ] \
    && syg_project_wires "${CLAUDE_PROJECT_DIR:-$PWD}" "$name"; then
    return 1
  fi
  [ -n "$DIR" ] || syg_dir
  SYG_HOOK="$DIR/$name.sh"
  [ -f "$SYG_HOOK" ] || { echo "run.sh: no such seyag hook '$name'" >&2; return 1; }

  # Components: hooks/components.tsv maps each hook to a component, and SYG_PROFILE,
  # SYG_ENABLE and SYG_DISABLE pick which components run (lib/components.sh).
  # Turn-shape hooks (Stop, UserPromptSubmit) and the context reminder are about
  # talking to a person. Headless runs have nobody attending, and a Stop hook there
  # can replace the script's real output, so the resolver removes those components
  # after applying the env (SYG_ENABLE cannot bring them back): CLAUDE_CODE_ENTRYPOINT
  # starting `sdk-` (`claude -p` reports sdk-cli, SDK scripts sdk-*) or
  # SYG_ROLE_HEADLESS=1. CLAUDE_CODE_SESSION_ATTENDED is not consulted: a
  # background session a person drives live carries 0 too. The shell guards still run.
  # A resolver that will not load leaves every hook enabled, headless included: it
  # must not block tools, and tests/shell-syntax.probe.sh catches a broken lib in CI.
  # A registry the resolver cannot use falls back to its SYG_HEADLESS_OFF_HOOKS list.
  # The lib is sourced once per run.sh process.
  if [ -z "$SYG_LIB" ]; then
    SYG_LIB=0
    if [ -r "$DIR/lib/components.sh" ] && source "$DIR/lib/components.sh" 2>/dev/null \
      && declare -F syg_enabled >/dev/null; then
      SYG_LIB=1
    fi
  fi
  # Config files (lib/config-env.sh) fill in env knobs the environment left
  # unset, before the component resolver below, so config-set
  # SYG_PROFILE/SYG_ENABLE/SYG_DISABLE apply to this call. syg_cfg_load (top
  # of file) is a per-process no-op after its first call — event mode's
  # earlier load included.
  # The project-select record is cleared before that first loader call, not
  # only inside it: a fail-open loader (lib/config-env.sh missing or broken)
  # never runs syg_config_env, whose own clear would then leave a stale
  # inherited _SYG_CFG_PROJECT_SELECT*/_SYG_CFG_USER_* record in the hooks'
  # environment.
  unset _SYG_CFG_PROJECT_SELECT _SYG_CFG_PROJECT_SELECT_NAMES \
    _SYG_CFG_USER_SYG_ENABLE _SYG_CFG_USER_SYG_DISABLE _SYG_CFG_USER_SYG_PROFILE \
    _SYG_CFG_USER_SYG_SECURITY_SWEEP _SYG_CFG_USER_SYG_SECURITY_SWEEP_REPOS
  syg_cfg_load

  if [ "$SYG_LIB" = 1 ]; then
    syg_enabled "$name" || return 1
  fi

  # Cache dir: XDG_CACHE_HOME if absolute, else $HOME/.cache, else none.
  local cache=${XDG_CACHE_HOME:-}
  [[ $cache == /* ]] || cache=${HOME:+$HOME/.cache}

  # A hook with a syntax error would exit 2, and for PreToolUse that blocks the tool:
  # one half-saved edit would stop every Bash call in every session. Fail open instead.
  # bash -n costs a fork per call, so a passing hook gets a stamp at its mirrored path
  # under the cache dir, and the check is skipped while the stamp is newer than the
  # hook. The stamp is created before the check, so an edit landing during it stays
  # newer and is re-checked. Stamp writes are silent and best-effort. Limit: the check
  # is skipped for a hook whose mtime ends up older than its stamp with broken content:
  # mtime set back (cp -p, tar, rsync -t, touch -d), the clock set back, or a symlink
  # re-pointed at older files. git writes fresh mtimes on checkout. A run killed
  # mid-check can leave a `<stamp>.<pid>` file; the cache is safe to delete.
  if [[ $cache == /* && $SYG_HOOK != */../* ]]; then
    local stamp=$cache/seyag/syntax-ok$SYG_HOOK
    if ! [ "$stamp" -nt "$SYG_HOOK" ]; then
      { { [ -d "${stamp%/*}" ] || mkdir -p "${stamp%/*}"; } && : >"$stamp.$$"; } 2>/dev/null
      if bash -n "$SYG_HOOK" 2>/dev/null; then
        mv -f "$stamp.$$" "$stamp" 2>/dev/null
      else
        rm -f "$stamp.$$" 2>/dev/null
        echo "run.sh: seyag hook '$name' has a syntax error; skipped" >&2
        return 1
      fi
    fi
  elif ! bash -n "$SYG_HOOK" 2>/dev/null; then
    echo "run.sh: seyag hook '$name' has a syntax error; skipped" >&2
    return 1
  fi

  # A hook's python keeps its bytecode in a per-user cache, never in the plugin
  # tree: recompiling hooks/lib on every call costs tens of ms. The prefix holds
  # every module the hook imports, stdlib included, so the first call after a
  # cold cache (or a Python update) compiles them once. CPython checks a cached
  # pyc against its source's mtime and size, which suffices for a checkout that
  # changes by git pull. A caller's absolute prefix wins; a relative one never
  # reaches the hooks' `python3 -I` (SYG_PY_CACHE_ARG=-B); the caller's variable
  # is left as set. With no absolute cache dir (no HOME, a relative
  # XDG_CACHE_HOME) bytecode is not written at all.
  # Hooks call `python3 -I "${SYG_PY_CACHE_ARG:--B}"`: -I (cwd off sys.path)
  # ignores PYTHON* env vars, so the cache prefix travels as an explicit -X
  # argument; unset (a direct or probe run) falls back to -B.
  # Hooks run whatever bytecode the prefix holds, so it must be private to the
  # user (the default is under the user's own cache dir). The cache is never pruned
  # and is safe to delete at any time, syntax-ok stamps included.
  syg_py_cache_setup
  # Hooks only read git; a hook killed mid-index-refresh, or one racing the
  # session's own git command, would leave or collide with index.lock.
  export GIT_OPTIONAL_LOCKS=0
  return 0
}

# A caller writes the payload down a pipe; a skip path that exits without
# consuming can SIGPIPE it (deterministic at >64KiB). Builtin read avoids a fork
# on this hot path; JSON payloads carry no NUL byte, so one `read -d ''` drains
# to EOF.
syg_drain_stdin() { IFS= read -r -d '' _SYG_DRAINED_ || true; }

# syg_is_fail_closed NAME [HJ_FLAG]: 0 when NAME should fail closed on timeout
# or crash (non-0, non-2 exit). Unset SYG_FAIL_CLOSED_HOOKS honors events.json's
# (or hooks.json fallback's) "onFailure": "block" (HJ_FLAG=1); set
# SYG_FAIL_CLOSED_HOOKS overrides it (empty or "none" disables all). Builtins
# only (no forks, no globbing).
syg_is_fail_closed() {
  if [ -z "${SYG_FAIL_CLOSED_HOOKS+x}" ]; then
    [ "${2:-0}" = 1 ]
    return
  fi
  local list=" ${SYG_FAIL_CLOSED_HOOKS//[$',\t\r\n']/ } "
  local trimmed=${list#"${list%%[![:space:]]*}"}
  trimmed=${trimmed%"${trimmed##*[![:space:]]}"}
  if [ -z "$trimmed" ] || [ "$trimmed" = none ]; then
    return 1
  fi
  case "$list" in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

syg_fc_msg() {
  case "$2" in
    124) printf "run.sh: fail-closed hook '%s' timed out (exit 124); blocked\n" "$1" ;;
    137) printf "run.sh: fail-closed hook '%s' timed out or was killed (exit 137); blocked\n" "$1" ;;
    *)   printf "run.sh: fail-closed hook '%s' failed (exit %s); blocked\n" "$1" "$2" ;;
  esac
}

# syg_c_locale: pin LC_ALL (exported, so every hook process run.sh starts inherits it) to a C locale, so
# regex ranges such as [A-Za-z] are ASCII-only whatever the caller's locale: under tr_TR they miss i and I,
# and a guard matching an option or keyword with an i failed open (TASK-374). C.UTF-8 keeps multibyte
# strings whole (${#x}, ${x:0:n}, '.'); it is accepted only after a builtin check shows it took, because an
# exported LC_ALL naming a missing locale makes every child bash warn on stderr. Fallback: plain LC_ALL=C
# (not LC_COLLATE=C with caller LC_CTYPE, which leaves tr_TR case-folding broken for nocasematch, ${x,,},
# ${x^^}, and awk tolower). Any cut multibyte byte from ${x:0:N} under plain C is replaced with U+FFFD by
# jq --arg/--rawfile and lib/agy_adapter.py (errors="replace"), so emitted JSON stays valid UTF-8 and guard
# decisions are preserved (pinned by run.probe.sh section 8f, TASK-377).
syg_c_locale() {
  local e=$'\xc3\xa9' c
  for c in C.UTF-8 C.utf8; do
    { LC_ALL=C; LC_ALL=$c; } 2>/dev/null
    # shellcheck disable=SC2050 # constants on purpose: the match tests the locale just set
    if [ "${#e}" = 1 ] && [[ i =~ ^[a-z]$ && I =~ ^[A-Z]$ ]] && ! [[ $e =~ ^[a-z]$ ]]; then
      export LC_ALL; return 0
    fi
  done
  LC_ALL=C; export LC_ALL
}
syg_c_locale

case "${1:-}" in
  --*) ;;
  *)
    syg_hook_ready "${1:-}" || { syg_drain_stdin; exit 0; }
    # runner:python single-hook branch, mirroring event mode's bundle-eligible
    # check: events.json tags the hook runner=python. The flag lives only in
    # events.json (seyag-internal) — single-hook mode parses no manifest, and
    # hooks.json, the manifest Claude Code itself reads, carries no runner key
    # at all (hook-wiring pins that and strips the key from the events.json
    # side when it compares the two manifests' shared rows).
    # SYG_PY_RUNNER is the branch's opt-out (spelled like
    # SYG_EVENT_BUNDLE): 0 or false runs every single-hook dispatch on its
    # bash wrapper, even with the flag present, and skips the consult
    # entirely — that documented fail-open posture is unchanged. Any other
    # doubt — jq missing, events.json missing or unparsable, no flag, no
    # python3 — stays on the wrapper path (fail open to today's
    # byte-identical exec). When the branch is armed, every single-hook
    # dispatch pays the jq fork: the consult does not gate on the check
    # module's existence, because a marked hook's fail-closed flag must not
    # depend on the module being there — a hook with no check module pays the
    # fork, not one [ -f ] test. The module [ -f ] itself still anchors the
    # launch gate below, where it decides python-vs-wrapper; a marked hook
    # with no module goes to the check runner, whose loader raises.
    # jq -n: the query needs no payload, so the hook's stdin reaches the check
    # unread. One divergence from the wrappers' raw exec: a marked hook no
    # longer takes it. The old unset-var exec passed a child rc 1 through as a
    # non-blocking error (a caller does not block on rc 1); a marked hook's
    # crash or load failure now converts to the fail-closed block like event
    # mode's merge does. An unmarked hook keeps the byte-identical exec
    # passthrough in every case (python's own startup rc 2 included; the risk
    # there is small, since syg_py_cache_setup always rewrites that flag).
    # The same jq read fetches the hook's "onFailure": "block" flag, so the
    # check runner learns in SYG_HOOK_FAIL_CLOSED whether a crash inside
    # check() must report a failure (rc 1 plus the cause, lib/fail_closed.py)
    # instead of allowing. The variable is always set here, so an inherited
    # value never reaches the hook.
    runner_on=1
    case "${SYG_PY_RUNNER:-1}" in
      0 | false) runner_on=0 ;;
    esac
    SYG_RUNNER_FLAG="" fc_flag=0
    if [ "$runner_on" = 1 ] \
      && command -v jq >/dev/null 2>&1 \
      && SYG_RSEL=$(jq -nr --slurpfile ej "$DIR/events.json" --arg n "${1:-}" '
           (($ej[0] | type) == "object" and ($ej[0].hooks | type) == "object") as $ok
           | if $ok then
               ([$ej[0].hooks[][].hooks[]?
                   | (((.command // "") | tostring | capture("hooks/run\\.sh\" *(?<n>[A-Za-z0-9._-]+)") | .n) // "") as $cn
                   | select($cn == $n)
                   | {py: (.runner == "python"), fc: (.onFailure == "block")}]
                 | [(if any(.py) then "python" else "" end), (if any(.fc) then "1" else "0" end)])
             else ["", "0"] end
             | @sh "SYG_RUNNER_FLAG=\(.[0]) fc_flag=\(.[1])"' 2>/dev/null) \
      && eval "$SYG_RSEL"; then
      :
    else
      SYG_RUNNER_FLAG="" fc_flag=0
    fi
    if syg_is_fail_closed "${1:-}" "$fc_flag"; then
      export SYG_HOOK_FAIL_CLOSED="${1:-}"
    else
      export SYG_HOOK_FAIL_CLOSED=""
    fi
    if [ "$SYG_RUNNER_FLAG" = python ] \
      && command -v python3 >/dev/null 2>&1 \
      && { [ -f "$DIR/lib/checks/${1:-}.py" ] || [ -n "$SYG_HOOK_FAIL_CLOSED" ]; }; then
      if [ -z "${SYG_FAIL_CLOSED_HOOKS+x}" ] && ! syg_is_fail_closed "${1:-}" "$fc_flag"; then
        exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/cli_runner.py" "checks/${1:-}"
      fi
      rc=0
      python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/cli_runner.py" "checks/${1:-}" || rc=$?
      case "$rc" in
        0 | 2) exit "$rc" ;;
      esac
      if syg_is_fail_closed "${1:-}" "$fc_flag"; then
        syg_fc_msg "${1:-}" "$rc" >&2
        exit 2
      fi
      exit 0
    fi
    if [ -z "${SYG_FAIL_CLOSED_HOOKS+x}" ] && ! syg_is_fail_closed "${1:-}" "$fc_flag"; then
      exec bash "$SYG_HOOK"
    fi
    rc=0
    bash "$SYG_HOOK" || rc=$?
    case "$rc" in
      0 | 2) exit "$rc" ;;
    esac
    if syg_is_fail_closed "${1:-}" "$fc_flag"; then
      syg_fc_msg "${1:-}" "$rc" >&2
      exit 2
    fi
    exit 0
    ;;
esac

# --- Event mode ------------------------------------------------------------------
# Selects every hook under .hooks[EVENT] in events.json (falling back to
# hooks.json when events.json does not exist) whose matcher matches the payload,
# applies syg_hook_ready to each, runs the survivors in parallel (each with the
# payload on stdin, under its manifest "timeout" when set to a positive integer,
# else SYG_EVENT_HOOK_TIMEOUT seconds, default 45, max 600, which each hook sees as
# SYG_HOOK_TIMEOUT_SECONDS) (a missing timeout binary degrades loudly: one stderr
# note, hooks unbounded, that variable unset), and merges in manifest
# order:
# - A hook blocks on exit 2 (text: its stderr), or on exit 0 with JSON holding
#   hookSpecificOutput.permissionDecision "deny" or decision "block" (text: the
#   permissionDecisionReason or reason). Any block: every blocker's text, then the
#   other hooks' context, ask reasons and systemMessage under "Also from seyag
#   hooks:", go to stderr, and the exit is 2 (stderr is what reaches the model).
# - The one exit 2 that may not block is a REWRITE CANDIDATE: on PreToolUse, outside
#   agy, its stdout is JSON with an object hookSpecificOutput.updatedInput holding a
#   string `command`, and no permissionDecision or decision. When no other hook
#   blocks or asks and no second hook offers one, the call goes on (exit 0) with
#   that updatedInput (and its non-empty string hookSpecificOutput.additionalContext,
#   if any) and the candidate's stderr is not printed. In every other
#   case it is an ordinary block. An exit-0 hook's updatedInput is never forwarded.
# - Otherwise each exit-0 hook's additionalContext is joined into one, and so is
#   each systemMessage and each permissionDecision "ask" reason (PreToolUse).
#   Plain stdout counts as context only for SessionStart and UserPromptSubmit,
#   and additionalContext is emitted only for those two and Pre/PostToolUse; for
#   other events each goes to stderr, as a direct hook's would be seen.
# - Every exit-0 hook's stderr passes through to stderr. A JSON key or value this
#   merge does not forward is named on stderr, never dropped silently. Skip
#   notices (missing hook, syntax error) print last, so block text leads.
# - For fail-closed hooks (hooks marked "onFailure": "block" in events.json or
#   hooks.json, or the explicit list in SYG_FAIL_CLOSED_HOOKS; empty or "none"
#   disables), any other exit code (timeout rc 124, kill rc 137, or crash) blocks
#   with exit 2 and a diagnostic line (plus any hook stderr). On PreToolUse, an
#   unreadable/unparsable events.json or a missing events.json behind a
#   consolidated --event hooks.json also fails closed (unless
#   SYG_FAIL_CLOSED_HOOKS is empty or "none"). For other hooks, any other exit
#   code is ignored (fail open), and so is the whole event when jq or hooks.json
#   is missing/unparsable, or the event is unknown. The one exception is
#   SessionStart without jq, which prints one fixed line saying the hooks are
#   off. An unparsable manifest says so on stderr.
# - When SYG_EVENT_CMD is set and the event is not blocked, syg_emit_events hands
#   it a JSON line per session event, in the background (Claude harness only).
EVENT=""
HARNESS="claude"
ONLY_SET=0 ONLY_LIST=""
EXCLUDE_SET=0 EXCLUDE_LIST=""
# Invalid CLI flags or values deliberately exit 2 without JSON (config-typo
# fail-loud, even under --harness agy).
while [ $# -gt 0 ]; do
  case "$1" in
    --event)
      if [ $# -lt 2 ]; then
        echo "run.sh: --event requires a value" >&2
        syg_drain_stdin
        exit 2
      fi
      EVENT=$2
      shift 2
      ;;
    --event=*)
      EVENT=${1#--event=}
      shift
      ;;
    --harness)
      if [ $# -lt 2 ]; then
        echo "run.sh: --harness requires a value" >&2
        syg_drain_stdin
        exit 2
      fi
      HARNESS=$2
      shift 2
      ;;
    --harness=*)
      HARNESS=${1#--harness=}
      shift
      ;;
    --only)
      if [ $# -lt 2 ]; then
        echo "run.sh: --only requires a value" >&2
        syg_drain_stdin
        exit 2
      fi
      ONLY_SET=1
      ONLY_LIST=$2
      shift 2
      ;;
    --only=*)
      ONLY_SET=1
      ONLY_LIST=${1#--only=}
      shift
      ;;
    --exclude)
      if [ $# -lt 2 ]; then
        echo "run.sh: --exclude requires a value" >&2
        syg_drain_stdin
        exit 2
      fi
      EXCLUDE_SET=1
      EXCLUDE_LIST=$2
      shift 2
      ;;
    --exclude=*)
      EXCLUDE_SET=1
      EXCLUDE_LIST=${1#--exclude=}
      shift
      ;;
    *)
      echo "run.sh: unknown option '$1'" >&2
      syg_drain_stdin
      exit 2
      ;;
  esac
done

case "$HARNESS" in
  claude | agy) ;;
  *)
    echo "run.sh: invalid --harness '$HARNESS' (expected claude or agy)" >&2
    syg_drain_stdin
    exit 2
    ;;
esac

syg_agy_allow() {
  if [ "$EVENT" = PreToolUse ]; then
    printf '{"decision":"allow"}\n'
  else
    printf '{}\n'
  fi
}

syg_agy_fallback() {
  if [ "${1:-0}" = 2 ] && [ "$EVENT" = PreToolUse ]; then
    printf '{"decision":"deny","reason":"blocked by seyag hook"}\n'
  else
    syg_agy_allow
  fi
}

# syg_csv_has CSV NAME: 0 when NAME matches an entry in comma-separated CSV
# (whitespace trimmed around each item). Builtins only, no globbing.
syg_csv_has() {
  local csv=$1 target=$2 item
  local -a items=()
  IFS=',' read -r -a items <<<"$csv"
  for item in "${items[@]+"${items[@]}"}"; do
    item=${item#"${item%%[![:space:]]*}"}
    item=${item%"${item##*[![:space:]]}"}
    [ -n "$item" ] && [ "$item" = "$target" ] && return 0
  done
  return 1
}

# syg_emit_events: start the SYG_EVENT_CMD helper (lib/session_events.py) for a
# Stop, or a PreToolUse of AskUserQuestion, that ends unblocked; every such exit
# calls it. Detached: all three streams are redirected and the pid stays out of
# PIDS, so nothing waits for it and the EXIT trap does not kill it. The payload is
# a here-string because that trap removes $WORK. Forks nothing while the knob is
# unset. The config load is a no-op except at the no-hook-selected exit, which
# never printed config warnings and still does not.
syg_emit_events() {
  [ "$HARNESS" = claude ] || return 0
  case "$EVENT" in
    Stop) ;;
    PreToolUse) [ "$HAVE_TOOL" = 1 ] && [ "$TOOL" = AskUserQuestion ] || return 0 ;;
    *) return 0 ;;
  esac
  syg_cfg_load 2>/dev/null
  [[ ${SYG_EVENT_CMD:-} == *[![:space:]]* ]] || return 0
  [ -r "$DIR/lib/session_events.py" ] && command -v python3 >/dev/null 2>&1 || return 0
  syg_py_cache_setup
  python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/session_events.py" "$EVENT" \
    >/dev/null 2>&1 <<<"$PAYLOAD" &
}

# syg_manifest_fail MSG: fail closed on PreToolUse when events.json is
# unreadable/unparsable or missing behind a consolidated hooks.json (or an agy
# tree with no manifest), unless SYG_FAIL_CLOSED_HOOKS explicitly disables
# fail-closed (empty or "none").
syg_manifest_fail() {
  local msg=$1 fc_off=0 list trimmed
  printf '%s\n' "$msg" >&2
  syg_cfg_load
  if [ -n "${SYG_FAIL_CLOSED_HOOKS+x}" ]; then
    list=" ${SYG_FAIL_CLOSED_HOOKS//[$',\t\r\n']/ } "
    trimmed=${list#"${list%%[![:space:]]*}"}
    trimmed=${trimmed%"${trimmed##*[![:space:]]}"}
    if [ -z "$trimmed" ] || [ "$trimmed" = none ]; then
      fc_off=1
    fi
  fi
  if [ "$EVENT" = PreToolUse ] && [ "$fc_off" = 0 ]; then
    if [ "$HARNESS" = agy ]; then
      printf '{"decision":"deny","reason":%s}\n' "$(jq -Rn --arg m "$msg" '$m' 2>/dev/null || echo '"run.sh: manifest failure; blocked"')"
      exit 0
    fi
    exit 2
  fi
  [ "$HARNESS" = agy ] && syg_agy_allow
  exit 0
}

# syg_jq_cause: the selection jq's stderr, bounded to its first 5 lines, so a
# manifest jq cannot open or parse reads as more than a bare "unparsable".
syg_jq_cause() {
  [ -n "$WORK" ] && [ -s "$WORK/jq.err" ] || return 0
  local n=0 line
  while IFS= read -r line && [ "$n" -lt 5 ]; do
    printf '%s\n' "$line" >&2
    n=$((n + 1))
  done < "$WORK/jq.err"
}

if ! command -v jq >/dev/null 2>&1; then
  syg_drain_stdin
  if [ "$EVENT" = SessionStart ]; then
    # Plain text with no double quote or backslash, so the JSON needs no escaping.
    NOJQ_MSG='seyag: jq is not on PATH, so no seyag hook runs in this session and no tool call is checked. Install jq, then start a new session.'
    if [ "$HARNESS" = agy ]; then
      # Same shape as the SessionStart injectSteps in lib/agy_adapter.py; keep the two alike.
      printf '%s\n' "{\"injectSteps\":[{\"systemMessage\":{\"systemMessage\":\"$NOJQ_MSG\"}}]}"
    else
      printf '%s\n' "{\"systemMessage\":\"$NOJQ_MSG\",\"hookSpecificOutput\":{\"hookEventName\":\"SessionStart\",\"additionalContext\":\"$NOJQ_MSG\"}}"
    fi
    exit 0
  fi
  [ "$HARNESS" = agy ] && syg_agy_allow
  exit 0
fi
syg_dir
if [ -e "$DIR/events.json" ]; then
  MANIFEST="$DIR/events.json"
  if [ ! -r "$MANIFEST" ]; then
    syg_drain_stdin
    syg_manifest_fail "run.sh: events.json unreadable; event mode ran nothing"
  fi
else
  MANIFEST="$DIR/hooks.json"
  if [ ! -r "$MANIFEST" ]; then
    syg_drain_stdin
    # An agy tree is built without hooks.json, so no manifest means a damaged tree.
    if [ "$HARNESS" = agy ]; then
      syg_manifest_fail "run.sh: no events.json or hooks.json; event mode ran nothing"
    fi
    exit 0
  fi
fi
PAYLOAD=$(cat)

if [ "$HARNESS" = agy ]; then
  syg_py_cache_setup
  if ! command -v python3 >/dev/null 2>&1 || [ ! -r "$DIR/lib/agy_adapter.py" ]; then
    echo "run.sh: agy adapter unavailable (missing python3 or lib/agy_adapter.py)" >&2
    syg_agy_allow
    exit 0
  fi
  AGY_EV_ARGS=()
  [ -n "$EVENT" ] && AGY_EV_ARGS=(--event "$EVENT")
  AGY_IN="" AGY_RAW=$PAYLOAD
  if ! AGY_IN=$(printf '%s' "$PAYLOAD" | python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/agy_adapter.py" in "${AGY_EV_ARGS[@]+"${AGY_EV_ARGS[@]}"}") || [ -z "$AGY_IN" ]; then
    echo "run.sh: agy adapter failed to translate stdin payload" >&2
    syg_agy_allow
    exit 0
  fi
  AGY_CWD=""
  if ! AGY_PARSED=$(printf '%s' "$AGY_IN" | jq -r '
    if type == "object" and (.event | type) == "string" and (.cwd | type) == "string" and (.payload | type) == "object" then
      @sh "EVENT=\(.event) AGY_CWD=\(.cwd) PAYLOAD=\(.payload | tojson)"
    else
      error("bad adapter output")
    end' 2>/dev/null) || ! eval "$AGY_PARSED"; then
    echo "run.sh: agy adapter returned unusable translation" >&2
    syg_agy_allow
    exit 0
  fi
  if [ -n "$AGY_CWD" ] && [ -d "$AGY_CWD" ] && cd "$AGY_CWD" 2>/dev/null; then
    if [ -z "${CLAUDE_PROJECT_DIR:-}" ]; then
      export CLAUDE_PROJECT_DIR="$AGY_CWD"
    fi
  fi
fi

# syg_work_dir: sets WORK to a private scratch folder that took the payload
# (WORK/payload, what the hooks read on stdin). The temp dir comes first; when
# it gives no folder or the folder takes no file (missing, read-only, full),
# the next per-user folder takes over: the runtime dir, the cache dir, /dev/shm,
# /var/tmp. So a broken temp dir neither switches the hooks off nor refuses the
# commands that would clean it up. A fallback folder also becomes TMPDIR for
# this process and the hooks, whose here-strings and temp files need a writable
# one too. Returns 1 with WORK empty and WORK_TRIED naming what was tried.
syg_work_dir() {
  local cache=${XDG_CACHE_HOME:-} base d n=0
  [[ $cache == /* ]] || cache=${HOME:+$HOME/.cache}
  WORK="" WORK_TRIED=""
  for base in "${TMPDIR:-/tmp}" "${XDG_RUNTIME_DIR:-}" "${cache:+$cache/seyag}" /dev/shm /var/tmp; do
    n=$((n + 1))
    if [ "$n" = 1 ]; then
      d=$(mktemp -d 2>/dev/null) || d=""
    else
      [[ $base == /* ]] || continue
      [ "$n" != 3 ] || mkdir -p "$base" 2>/dev/null
      d=$(mktemp -d "$base/syg-run.XXXXXX" 2>/dev/null) || d=""
    fi
    WORK_TRIED+="${WORK_TRIED:+, }$base"
    [ -n "$d" ] || continue
    if { printf '%s' "$PAYLOAD" >"$d/payload"; } 2>/dev/null; then
      WORK=$d
      if [ "$n" != 1 ] && mkdir "$d/tmp" 2>/dev/null; then
        export TMPDIR="$d/tmp"
      fi
      return 0
    fi
    rm -rf "$d"
  done
  return 1
}

# syg_no_work: there is no scratch folder (or it stopped taking writes), so no
# hook can run. A call that a fail-closed hook would have checked is refused,
# naming the cause and the way out; any other call passes as it did before,
# now with a note. Called once the selection is known.
syg_no_work() {
  local i name fc="" msg
  syg_cfg_load
  for i in "${!SELECTED[@]}"; do
    name=${SELECTED[i]}
    syg_is_fail_closed "$name" "${SELECTED_FC[i]}" || continue
    syg_hook_ready "$name" 2>/dev/null || continue
    fc+="${fc:+, }'$name'"
  done
  msg="run.sh: no scratch folder could be made or written (tried: $WORK_TRIED); no seyag hook ran"
  if [ -z "$fc" ]; then
    printf '%s\n' "$msg" >&2
    [ "$HARNESS" = agy ] && syg_agy_allow
    exit 0
  fi
  msg+=$'\n'"Blocked: fail-closed hook $fc could not check this call. Free space in one of those folders or point TMPDIR at a writable one, then retry."
  printf '%s\n' "$msg" >&2
  if [ "$HARNESS" = agy ]; then
    if [ "$EVENT" = PreToolUse ]; then
      printf '{"decision":"deny","reason":%s}\n' "$(jq -n --arg m "$msg" '$m' 2>/dev/null || echo '"run.sh: no scratch folder; blocked"')"
    else
      syg_agy_allow
    fi
    exit 0
  fi
  exit 2
}

# The scratch dir starts before the selection jq (its stderr lands here), so an
# early exit past this point also cleans it up. With no folder at all the
# selection still runs, and syg_no_work decides once it is known.
syg_work_dir
RUN=() RUN_FC=() PIDS=() BUNDLE_AT=() BUNDLE_NAMES=() BUNDLE_TOS=() BUNDLE_SLOTS=() BUNDLE_PID="" BUNDLE_FC=""
# No hook outlives the dispatcher: on any exit the still-running ones are killed.
trap 'kill "${PIDS[@]}" 2>/dev/null; [ -z "$WORK" ] || rm -rf "$WORK"' EXIT
trap 'exit 143' TERM INT HUP

# The payload goes to jq on stdin from the printf builtin (a Write payload can
# exceed the per-argument limit). The hook name is the word after `hooks/run.sh"`,
# the parse tests/hook-wiring.probe.sh uses; that probe pins that they agree.
HAVE_TOOL=0 TOOL="" HAS_SELF_EVENT=0 MATCHERS=() NAMES=() ONFAIL=() TOS=() RUNNERS=()
jq_err=/dev/null
[ -z "$WORK" ] || jq_err=$WORK/jq.err
if ! SEL=$(jq -rRs --arg ev "$EVENT" --slurpfile hj "$MANIFEST" '
  ((try fromjson catch null) as $p
   | if ($p | type) == "object" and ($p.tool_name | type) == "string"
     then @sh "HAVE_TOOL=1 TOOL=\($p.tool_name)" else "HAVE_TOOL=0" end),
  (if any(($hj[0].hooks[$ev] // [])[] | (.hooks // [])[];
          ((.command // "") | tostring | test("hooks/run\\.sh\" *--")))
   then "HAS_SELF_EVENT=1" else "HAS_SELF_EVENT=0" end),
  (($hj[0].hooks[$ev] // [])[]
   | ((.matcher // "") | tostring) as $m
   | (.hooks // [])[]
   | (((.command // "") | tostring | capture("hooks/run\\.sh\" *(?<n>[A-Za-z0-9._-]+)") | .n) // "") as $n
   | select($n != "" and ($n | startswith("--") | not))
   | (if .onFailure == "block" then "1" else "0" end) as $fc
   | (if (.timeout | type) == "number" and .timeout > 0 and .timeout <= 86400 and (.timeout | floor) == .timeout then (.timeout | floor | tostring) else "0" end) as $to
   | (if .runner == "python" then "python" else "" end) as $rn
   | @sh "MATCHERS+=(\($m)) NAMES+=(\($n)) ONFAIL+=(\($fc)) TOS+=(\($to)) RUNNERS+=(\($rn))")' <<<"$PAYLOAD" 2>"$jq_err"); then
  if [ "$MANIFEST" = "$DIR/events.json" ]; then
    syg_jq_cause
    syg_manifest_fail "run.sh: events.json unparsable; event mode ran nothing"
  fi
  echo "run.sh: ${MANIFEST##*/} unparsable; event mode ran nothing" >&2
  syg_jq_cause
  [ "$HARNESS" = agy ] && syg_agy_allow
  exit 0
fi
if ! eval "$SEL"; then
  echo "run.sh: could not apply the hook selection; event mode ran nothing" >&2
  [ "$HARNESS" = agy ] && syg_agy_allow
  exit 0
fi
if [ "$MANIFEST" = "$DIR/hooks.json" ] && [ "$HAS_SELF_EVENT" = 1 ]; then
  syg_manifest_fail "run.sh: events.json missing while hooks.json uses --event; event mode ran nothing"
fi

# Claude Code's matcher rule, as read from its code: empty or "*" matches
# everything; a matcher of only [A-Za-z0-9_|] is a list of exact tool names; any
# other matcher is a regex. Unverified: Claude Code tests that regex with JS
# RegExp.test (unanchored); bash =~ is unanchored too, but POSIX ERE, not JS. A
# payload without tool_name matches every entry of the event.
syg_matches() {
  local m=$1 alt
  if [ -z "$m" ] || [ "$m" = '*' ] || [ "$HAVE_TOOL" = 0 ]; then return 0; fi
  if [[ $m =~ ^[A-Za-z0-9_|]+$ ]]; then
    local IFS='|'
    for alt in $m; do [ "$alt" = "$TOOL" ] && return 0; done
    return 1
  fi
  [[ $TOOL =~ $m ]]
}

SELECTED=() SELECTED_FC=() SELECTED_TO=() SELECTED_RN=()
for i in "${!NAMES[@]}"; do
  if syg_matches "${MATCHERS[i]}"; then
    SELECTED+=("${NAMES[i]}")
    SELECTED_FC+=("${ONFAIL[i]}")
    SELECTED_TO+=("${TOS[i]}")
    SELECTED_RN+=("${RUNNERS[i]}")
  fi
done
if [ "$ONLY_SET" = 1 ] || [ "$EXCLUDE_SET" = 1 ]; then
  FILTERED=() FILTERED_FC=() FILTERED_TO=() FILTERED_RN=()
  for i in "${!SELECTED[@]}"; do
    name=${SELECTED[i]}
    if [ "$ONLY_SET" = 1 ] && ! syg_csv_has "$ONLY_LIST" "$name"; then
      continue
    fi
    if [ "$EXCLUDE_SET" = 1 ] && syg_csv_has "$EXCLUDE_LIST" "$name"; then
      continue
    fi
    FILTERED+=("$name")
    FILTERED_FC+=("${SELECTED_FC[i]}")
    FILTERED_TO+=("${SELECTED_TO[i]}")
    FILTERED_RN+=("${SELECTED_RN[i]}")
  done
  SELECTED=("${FILTERED[@]+"${FILTERED[@]}"}")
  SELECTED_FC=("${FILTERED_FC[@]+"${FILTERED_FC[@]}"}")
  SELECTED_TO=("${FILTERED_TO[@]+"${FILTERED_TO[@]}"}")
  SELECTED_RN=("${FILTERED_RN[@]+"${FILTERED_RN[@]}"}")
fi
if [ "${#SELECTED[@]}" -eq 0 ]; then
  syg_emit_events
  [ "$HARNESS" = agy ] && syg_agy_allow
  exit 0
fi
[ -n "$WORK" ] || syg_no_work

: >"$WORK/notes"
# Config files load before the first knob read of event mode (the per-hook
# timeout below); syg_hook_ready's own load is then a no-op for this process.
# Under agy this runs after the adapter's cd and CLAUDE_PROJECT_DIR export, so
# the project's .claude/seyag.toml is the workspace's.
syg_cfg_load
# agy transcript conversion (separate adapter step so it sees config-set
# SYG_AGY_TRANSCRIPT_EVENTS). The bash pre-check mirrors the adapter's
# _transcript_events() (unset = Stop, spaces stripped, off/empty disables; a
# PreToolUse payload naming AskUserQuestion passes unless disabled) to skip the
# python spawn; python stays authoritative. Any failure keeps PAYLOAD.
if [ "$HARNESS" = agy ] && [ -n "$EVENT" ]; then
  AGY_TEV=${SYG_AGY_TRANSCRIPT_EVENTS-Stop}
  AGY_TEV=${AGY_TEV//[[:space:]]/}
  if [ -n "$AGY_TEV" ] && [ "${AGY_TEV,,}" != off ] \
    && { [[ ",$AGY_TEV," == *",$EVENT,"* ]] || [[ $EVENT == PreToolUse && $PAYLOAD == *AskUserQuestion* ]]; }; then
    AGY_CONV=""
    if AGY_CONV=$(jq -cn --arg raw "$AGY_RAW" --arg payload "$PAYLOAD" \
      '{raw: ($raw | fromjson), payload: ($payload | fromjson)}' 2>/dev/null \
      | python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/agy_adapter.py" convert --event "$EVENT") \
      && [ -n "$AGY_CONV" ]; then
      PAYLOAD=$AGY_CONV
    fi
  fi
fi
# Written again: the agy conversion above may have replaced the payload. A
# folder that stopped taking writes is no folder.
if ! { printf '%s' "$PAYLOAD" >"$WORK/payload"; } 2>/dev/null; then
  WORK_TRIED=$WORK
  syg_no_work
fi
# One hung hook must not stall the event and lose the other hooks' blocks.
T=${SYG_EVENT_HOOK_TIMEOUT:-45}
case "$T" in '' | *[!0-9]*) T=45 ;; esac
# Strip leading zeros before the length bound (after it the bound has already
# replaced T), so an all-zero value falls to the default like 0 does.
T=${T#"${T%%[!0]*}"}
[ -n "$T" ] || T=0
# Capped at 600 so a large knob value cannot outlast the dispatcher's own
# 615 s hooks.json timeout (length check first: test(1) rejects huge integers).
[ "${#T}" -le 4 ] || T=600
[ "$T" -gt 0 ] || T=45
[ "$T" -le 600 ] || T=600
HAVE_TIMEOUT=0
if command -v timeout >/dev/null 2>&1; then
  HAVE_TIMEOUT=1
else
  echo "run.sh: no timeout binary on PATH; hooks run without a per-hook limit" >&2
  # SYG_HOOK_TIMEOUT_SECONDS's documented semantics are "set only when a
  # timeout binary runs the hooks"; scrub an inherited value so no child (a
  # fork hook or the event bundle) sees a limit nothing enforces
  # (lib/event_bundle.py keys its per-member deadlines on the var's presence).
  unset SYG_HOOK_TIMEOUT_SECONDS
fi
# Each hook learns its effective limit (manifest timeout when positive integer,
# capped at 600, else SYG_EVENT_HOOK_TIMEOUT) from SYG_HOOK_TIMEOUT_SECONDS; set
# only when a timeout binary runs the hooks, otherwise unset.
for i in "${!SELECTED[@]}"; do
  name=${SELECTED[i]}
  syg_hook_ready "$name" 2>>"$WORK/notes" || continue
  n=${#RUN[@]}
  eff_to=${SELECTED_TO[i]}
  case "$eff_to" in '' | *[!0-9]*) eff_to=0 ;; esac
  [ "$eff_to" -gt 0 ] || eff_to=$T
  # Capped at 600 like the knob: no hook's limit outlasts the dispatcher's own
  # 615 s hooks.json timeout.
  [ "$eff_to" -le 600 ] || eff_to=600
  # Bundle-eligible: the manifest tags the hook runner=python, the toggle is
  # not off, python3 exists, and the check module is there. Anything else
  # stays in the fork set (per-hook fail-open to today's byte-identical path).
  bund_ok=0
  case "${SYG_EVENT_BUNDLE:-1}" in
    0 | false) : ;;
    *)
      if [ "${SELECTED_RN[i]:-}" = "python" ] \
        && command -v python3 >/dev/null 2>&1 \
        && [ -f "$DIR/lib/checks/$name.py" ]; then
        bund_ok=1
      fi
      ;;
  esac
  # fc_name reaches the hook as SYG_HOOK_FAIL_CLOSED: a fail-closed hook's own
  # name, else empty. With it the check runner reports a crash inside check()
  # as a failure (rc 1 plus the cause, lib/fail_closed.py) instead of allowing.
  # Always set on the launch, so an inherited value never reaches a hook.
  RUN[n]=$name
  if syg_is_fail_closed "$name" "${SELECTED_FC[i]}"; then
    RUN_FC[n]=1 fc_name=$name
  else
    RUN_FC[n]=0 fc_name=""
  fi
  if [ "$bund_ok" = 1 ]; then
    BUNDLE_FC+="${fc_name:+$fc_name }"
    BUNDLE_AT[n]=1
    BUNDLE_NAMES+=("$name")
    BUNDLE_TOS+=("$eff_to")
    BUNDLE_SLOTS+=("$n")
    : >"$WORK/$n.out"
    : >"$WORK/$n.err"
    continue
  fi
  if [ "$HAVE_TIMEOUT" = 1 ]; then
    SYG_HOOK_FAIL_CLOSED="$fc_name" SYG_HOOK_TIMEOUT_SECONDS="$eff_to" timeout -k 2 "$eff_to" bash "$SYG_HOOK" <"$WORK/payload" >"$WORK/$n.out" 2>"$WORK/$n.err" &
  else
    SYG_HOOK_FAIL_CLOSED="$fc_name" bash "$SYG_HOOK" <"$WORK/payload" >"$WORK/$n.out" 2>"$WORK/$n.err" &
  fi
  PIDS[n]=$!
done
if [ "${#RUN[@]}" -eq 0 ]; then
  cat "$WORK/notes" >&2
  syg_emit_events
  [ "$HARNESS" = agy ] && syg_agy_allow
  exit 0
fi

# The bundle set runs as ONE python process: member names and their effective
# deadlines on argv, the payload on stdin, one JSONL record per finished member
# on stdout. BUDGET is the members' deadline sum, clamped to [10, 600]; each
# member still gets its own SIGALRM deadline inside event_bundle.py. Like fork
# mode, SYG_HOOK_TIMEOUT_SECONDS is exported only when a timeout binary runs
# the bundle. Member stderr (tracebacks) is discarded: per-member stderr
# travels inside the records. The failure split is fork mode's: a member that
# is missing or fails to import is fail-open (rc 0, like cli_runner), and so is
# one whose check() raises, unless SYG_HOOK_FAIL_CLOSED names it: then the
# record carries rc 1 and the cause, and the merge blocks. A member with no
# valid record (the bundle died or was killed before writing it, or its line
# is unparsable) stays fail-closed for fail-closed
# members — infra failure, not a verdict. Members that finished keep theirs.
if [ "${#BUNDLE_NAMES[@]}" -gt 0 ]; then
  BUDGET=0
  for to in "${BUNDLE_TOS[@]}"; do BUDGET=$((BUDGET + to)); done
  [ "$BUDGET" -gt 10 ] || BUDGET=10
  [ "$BUDGET" -le 600 ] || BUDGET=600
  BARGS=()
  for j in "${!BUNDLE_NAMES[@]}"; do BARGS+=("${BUNDLE_NAMES[j]}=${BUNDLE_TOS[j]}"); done
  if [ "$HAVE_TIMEOUT" = 1 ]; then
    SYG_HOOK_FAIL_CLOSED="$BUNDLE_FC" SYG_HOOK_TIMEOUT_SECONDS="$BUDGET" timeout -k 2 "$BUDGET" python3 -I "${SYG_PY_CACHE_ARG:--B}" \
      "$DIR/lib/event_bundle.py" "${BARGS[@]+"${BARGS[@]}"}" \
      <"$WORK/payload" >"$WORK/bundle.json" 2>/dev/null &
  else
    SYG_HOOK_FAIL_CLOSED="$BUNDLE_FC" python3 -I "${SYG_PY_CACHE_ARG:--B}" \
      "$DIR/lib/event_bundle.py" "${BARGS[@]+"${BARGS[@]}"}" \
      <"$WORK/payload" >"$WORK/bundle.json" 2>/dev/null &
  fi
  BUNDLE_PID=$!
  PIDS[${BUNDLE_SLOTS[0]}]=$BUNDLE_PID
fi

RCS=()
ARGS=(--arg ev "$EVENT" --arg count "${#RUN[@]}")
for n in "${!RUN[@]}"; do
  [ -z "${BUNDLE_AT[n]:-}" ] || continue
  wait "${PIDS[n]}" 2>/dev/null
  RCS[n]=$?
  ARGS+=(--arg "n$n" "${RUN[n]}" --arg "r$n" "${RCS[n]}" --arg "fc$n" "${RUN_FC[n]}" --rawfile "o$n" "$WORK/$n.out" --rawfile "e$n" "$WORK/$n.err")
done

# Collect the bundle records: ONE jq pass reads bundle.json line by line and
# emits @sh-quoted array assignments for every valid record — a line that
# parses as a JSON object whose `i` is an integer index of an expected member,
# whose `name` is that member's name, whose `rc` is an integer and whose `out`
# and `err` are strings; the first valid record per index wins. Each member
# with a record splits into the same per-slot .out/.err files and RCS entry the
# merge consumes (member i -> the i-th bundle slot, argv order), whether or not
# the bundle died later. A member with no valid record (the bundle died or was
# killed first, or a member corrupted its line) gets the bundle's rc (rc 1 when
# the bundle exited 0) with its files emptied.
if [ -n "$BUNDLE_PID" ]; then
  wait "$BUNDLE_PID" 2>/dev/null
  BUNDLE_RC=$?
  BREC_RC=() BREC_OUT=() BREC_ERR=()
  if ! BREC_SETS=$(jq -nRr --args '
    reduce (inputs | fromjson? | objects
            | select((.i | type) == "number" and (.i | floor) == .i
                     and .i >= 0 and .i < ($ARGS.positional | length)
                     and .name == $ARGS.positional[.i]
                     and (.rc | type) == "number" and (.rc | floor) == .rc
                     and (.out | type) == "string" and (.err | type) == "string"))
      as $r ({}; ($r.i | floor | tostring) as $k | if has($k) then . else .[$k] = $r end)
    | .[]
    | (.i | floor) as $i
    | @sh "BREC_RC[\($i)]=\(.rc | floor) BREC_OUT[\($i)]=\(.out) BREC_ERR[\($i)]=\(.err)"' \
    "${BUNDLE_NAMES[@]}" <"$WORK/bundle.json" 2>/dev/null) \
    || ! eval "$BREC_SETS"; then
    # A failed pass applies nothing: every member falls to the infra path.
    BREC_RC=() BREC_OUT=() BREC_ERR=()
  fi
  # Infra failure, not a verdict: a missing record with bundle rc 0 takes rc
  # 1, which the merge drops for a fail-open member (allow) and turns into the
  # "failed (exit 1); blocked" message for a fail-closed one, as for a crashed
  # fork hook.
  [ "$BUNDLE_RC" -ne 0 ] || BUNDLE_RC=1
  j=0
  for n in "${BUNDLE_SLOTS[@]}"; do
    if [ -n "${BREC_RC[j]+set}" ]; then
      printf '%s' "${BREC_OUT[j]}" >"$WORK/$n.out"
      printf '%s' "${BREC_ERR[j]}" >"$WORK/$n.err"
      RCS[n]=${BREC_RC[j]}
    else
      : >"$WORK/$n.out"
      : >"$WORK/$n.err"
      RCS[n]=$BUNDLE_RC
    fi
    j=$((j + 1))
  done
  for n in "${BUNDLE_SLOTS[@]}"; do
    ARGS+=(--arg "n$n" "${RUN[n]}" --arg "r$n" "${RCS[n]}" --arg "fc$n" "${RUN_FC[n]}" --rawfile "o$n" "$WORK/$n.out" --rawfile "e$n" "$WORK/$n.err")
  done
fi

ARGS+=(--arg sq "'")
ARGS+=(--arg harness "$HARNESS")
# One jq pass computes the whole result; @sh makes its output safe to eval.
MERGED=$(jq -rn "${ARGS[@]}" '
  def chomp: sub("\n+$"; "");
  def warn($name): "run.sh: seyag hook \($sq)\($name)\($sq) emitted \(.), which event mode does not forward";
  ($ev | IN("SessionStart", "UserPromptSubmit")) as $plain
  | ($ev | IN("SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse")) as $ctxok
  | [range(0; $count | tonumber) as $i
   | {name: $ARGS.named["n\($i)"], rc: $ARGS.named["r\($i)"],
      fc: ($ARGS.named["fc\($i)"] == "1"),
      out: $ARGS.named["o\($i)"], err: $ARGS.named["e\($i)"]}
   | select(.rc == "0" or .rc == "2" or .fc)
   | .name as $name
   | if .rc == "2" then
       ((select($ev == "PreToolUse" and $harness != "agy")
         | .out | try fromjson catch null | objects | select(has("decision") | not)
         | .hookSpecificOutput | objects | select(has("permissionDecision") | not)) // null) as $chso
       | ((select($chso != null) | $chso.updatedInput | objects | select(.command | type == "string")) // null) as $cand
       | {block: (.err | chomp), notes: [],
          cand: $cand,
          cand_ctx: (if $cand != null
                     then (first($chso.additionalContext | strings | select(length > 0)) // null)
                     else null end)}
     elif .rc != "0" then
       ((if .rc == "124" then
           "run.sh: fail-closed hook \($sq)\($name)\($sq) timed out (exit 124); blocked"
         elif .rc == "137" then
           "run.sh: fail-closed hook \($sq)\($name)\($sq) timed out or was killed (exit 137); blocked"
         else
           "run.sh: fail-closed hook \($sq)\($name)\($sq) failed (exit \(.rc)); blocked"
         end) as $hdr
        | (.err | chomp) as $e
        | {block: (if ($e | length) > 0 then $hdr + "\n" + $e else $hdr end), notes: []})
     else
       (.out | try fromjson catch null | if type == "object" then . else null end) as $j
       | ($j.hookSpecificOutput?) as $h
       | (if ($h | type) == "object" then $h else {} end) as $hs
       | ($hs.permissionDecision) as $pd
       | ($pd == "ask" and $ev == "PreToolUse") as $ask
       | {block: (if $j != null and ($pd == "deny" or $j.decision == "block")
                  then (first([$hs.permissionDecisionReason, $j.reason][] | strings)
                        // "run.sh: seyag hook \($sq)\($name)\($sq) blocked without a reason")
                  else null end),
          ask: (if $ask then (first($hs.permissionDecisionReason | strings) // "run.sh: seyag hook \($sq)\($name)\($sq) asked without a reason") else null end),
          ctx: (if $j == null
                then (if $plain then (first(.out | chomp | select(length > 0)) // null) else null end)
                else (first($hs.additionalContext | strings) // null) end),
          sys: (first($j.systemMessage? | strings) // null),
          notes: ([.err | chomp | select(length > 0)]
            + [if $j == null and ($plain | not) then .out | chomp | select(length > 0) else empty end]
            + [($j // {}) | keys_unsorted[]
               | select(IN("hookSpecificOutput", "systemMessage", "decision", "reason") | not) | warn($name)]
            + [if $h != null and ($h | type) != "object" then "hookSpecificOutput" | warn($name) else empty end]
            + [$hs | keys_unsorted[]
               | select(IN("hookEventName", "additionalContext", "permissionDecision", "permissionDecisionReason") | not)
               | "hookSpecificOutput." + . | warn($name)]
            + [if $hs | has("permissionDecision") and ((IN($pd; "deny", "ask") | not) or ($pd == "ask" and ($ask | not)))
               then "hookSpecificOutput.permissionDecision \($pd | tojson) on \($ev)" | warn($name) else empty end]
            + [if ($j // {}) | has("decision") and $j.decision != "block"
               then "decision \($j.decision | tojson)" | warn($name) else empty end]
            + [if $hs | has("additionalContext") and ($hs.additionalContext | type) != "string"
               then "hookSpecificOutput.additionalContext that is not a string" | warn($name) else empty end]
            + [if ($j // {}) | has("systemMessage") and ($j.systemMessage | type) != "string"
               then "systemMessage that is not a string" | warn($name) else empty end])}
     end]
  | ([.[] | .block | strings]) as $all
  | ([.[] | select(.block == null) | .ctx | strings]) as $ctx
  | ([.[] | select(.block == null) | .ask | strings]) as $asks
  | ([.[] | .cand | objects]) as $cands
  | ([.[] | .cand_ctx | strings]) as $cctx
  # A candidate is itself a block, so a count of 1 means no other blocker and no second candidate.
  | (if ($all | length) == 1 and ($asks | length) == 0
     then $cands[0] else null end) as $new
  | (if $new == null then $all else [] end) as $blocks
  | (if $new != null then ($ctx + $cctx) else $ctx end) as $out_ctx
  | ([.[] | .sys | strings]) as $sys
  | ([.[] | .notes[]]) as $notes
  | ([$asks[] | select(length > 0)] | join("\n\n")) as $askr
  | (if ($sys | length) > 0 then [$sys | join("\n")] else [] end) as $sysp
  | if ($blocks | length) > 0 then
      {rc: 2, out: "",
       err: ($blocks
             + (if ($ctx + [$askr | select(length > 0)] + $sysp | length) > 0
                then ["Also from seyag hooks:\n" + ($ctx + [$askr | select(length > 0)] + $sysp | join("\n\n"))]
                else [] end)
             + (if ($notes | length) > 0 then [$notes | join("\n")] else [] end)
             | join("\n\n"))}
    else
      ((if $ctxok and ($out_ctx | length) > 0 then {additionalContext: ($out_ctx | join("\n\n"))} else {} end)
       + (if ($asks | length) > 0 then {permissionDecision: "ask", permissionDecisionReason: $askr} else {} end)
       + (if $new != null then {updatedInput: $new} else {} end)) as $hso
      | {rc: 0,
         err: ((if ($ctxok | not) and ($out_ctx | length) > 0 then [$out_ctx | join("\n\n")] else [] end) + $notes | join("\n")),
         out: ((if ($sys | length) > 0 then {systemMessage: ($sys | join("\n"))} else {} end)
               + (if $hso != {} then {hookSpecificOutput: ({hookEventName: $ev} + $hso)} else {} end)
               | if . == {} then "" else tojson end)}
    end
  | @sh "RC=\(.rc) MERGED_ERR=\(.err) MERGED_OUT=\(.out)"' 2>/dev/null) || MERGED=""

if [ -n "$MERGED" ] && eval "$MERGED"; then
  if [ "$HARNESS" = agy ]; then
    printf '%s' "$MERGED_OUT" >"$WORK/merged.out"
    printf '%s' "$MERGED_ERR" >"$WORK/merged.err"
    [ "$RC" = 0 ] && [ -n "$MERGED_ERR" ] && printf '%s\n' "$MERGED_ERR" >&2
    cat "$WORK/notes" >&2
    if ! python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/agy_adapter.py" out \
      --event "$EVENT" --rc "$RC" --out-file "$WORK/merged.out" --err-file "$WORK/merged.err"; then
      syg_agy_fallback "$RC"
    fi
    exit 0
  fi
  [ -z "$MERGED_ERR" ] || printf '%s\n' "$MERGED_ERR" >&2
  [ -z "$MERGED_OUT" ] || printf '%s\n' "$MERGED_OUT"
  cat "$WORK/notes" >&2
  [ "$RC" != 0 ] || syg_emit_events
  exit "$RC"
fi
# The merge itself failed: keep the exit-2 and fail-closed blocks rather than
# fail open on them, joined by a blank line as the merge would join them.
blocked=0 text=""
for n in "${!RUN[@]}"; do
  if [ "${RCS[n]}" = 2 ]; then
    blocked=1
    t=$(cat "$WORK/$n.err")
    [ -z "$t" ] || text+="${text:+$'\n\n'}$t"
  elif [ "${RUN_FC[n]}" = 1 ] && [ "${RCS[n]}" != 0 ]; then
    blocked=1
    msg=$(syg_fc_msg "${RUN[n]}" "${RCS[n]}")
    t=$(cat "$WORK/$n.err")
    [ -z "$t" ] || msg+=$'\n'"$t"
    text+="${text:+$'\n\n'}$msg"
  fi
done
if [ "$HARNESS" = agy ]; then
  FINAL_RC=0
  [ "$blocked" = 0 ] || FINAL_RC=2
  : >"$WORK/merged.out"
  printf '%s' "$text" >"$WORK/merged.err"
  cat "$WORK/notes" >&2
  if ! python3 -I "${SYG_PY_CACHE_ARG:--B}" "$DIR/lib/agy_adapter.py" out \
    --event "$EVENT" --rc "$FINAL_RC" --out-file "$WORK/merged.out" --err-file "$WORK/merged.err"; then
    syg_agy_fallback "$FINAL_RC"
  fi
  exit 0
fi
[ -z "$text" ] || printf '%s\n' "$text" >&2
cat "$WORK/notes" >&2
[ "$blocked" = 0 ] || exit 2
syg_emit_events
exit 0
