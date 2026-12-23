# shellcheck shell=bash
# shellcheck disable=SC2034  # a sourced fixture: the safe-worktree-clean probes read these globals by name
# Shared fixture and helpers for tests/safe-worktree-clean.probe.sh and
# tests/safe-worktree-clean-{apply-hold,hold-refs,blast-radius,eligible,keep,roots}.probe.sh, sourced at their top
# (EXIT trap, hermetic env, cd into $T).
set -uo pipefail
# Hooks run here directly, not via run.sh: keep bytecode out of hooks/lib.
export PYTHONDONTWRITEBYTECODE=1
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOL="$ROOT/plugins/seyag/bin/safe-worktree-clean"
HOOKS="$ROOT/plugins/seyag/hooks"
T=$(mktemp -d)
TPL=$(mktemp -d)
PIDS=()
cleanup() { [ ${#PIDS[@]} -eq 0 ] || kill "${PIDS[@]}" 2>/dev/null; rm -rf "$T" "$TPL"; }
trap cleanup EXIT
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

# Hermetic: no ambient SYG_* knob, no user or system git config.
while read -r v; do unset "$v"; done < <(compgen -v SYG_)
export SYG_WORKTREE_BACKUP_ALLOW_VOLATILE=1
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export XDG_CONFIG_HOME="$T/xdg-config" HOME="$T/home" CLAUDE_PROJECT_DIR="$T/judge"
mkdir -p "$XDG_CONFIG_HOME" "$T/home"
cd "$T" || exit 1

_TPL_C1=""
# The first mk_repo call builds the shared template in the parent shell (capturing GIT_* env at
# first call) and populates _TPL_C1, so the first call must not run inside a subshell.
# A repo with origin/main = c2; c1 is its parent. c1: a.txt=v1. c2: a.txt=v2, b.txt=b.
mk_repo() { # $1 name
  if [ -z "$_TPL_C1" ]; then
    local tr="$TPL/repo"
    git init -q --bare -b main "$TPL/origin.git"
    git clone -q "$TPL/origin.git" "$tr" 2>/dev/null
    printf '*.log\n__pycache__/\n' > "$tr/.gitignore"
    echo v1 > "$tr/a.txt"
    git -C "$tr" add . && git -C "$tr" commit -qm first
    echo v2 > "$tr/a.txt"; echo b > "$tr/b.txt"
    git -C "$tr" add . && git -C "$tr" commit -qm second
    git -C "$tr" push -q origin main 2>/dev/null
    git -C "$tr" remote set-head origin main
    echo .claude/ >> "$tr/.git/info/exclude"
    _TPL_C1=$(git -C "$tr" rev-parse HEAD~1)
  fi
  local r="$T/$1" cfg
  if [[ "$1" == */* ]]; then
    mkdir -p "$(dirname "$r")"
  fi
  cp -a "$TPL/origin.git" "$T/$1-origin.git"
  cp -a "$TPL/repo" "$r"
  cfg=$(<"$r/.git/config")
  printf '%s\n' "${cfg//"$TPL/origin.git"/"$T/$1-origin.git"}" > "$r/.git/config"
  C1=$_TPL_C1
}
add_tree() { # $1 repo, $2 tree name, $3 start point (default origin/main), $4 branch (default worktree-agent-<name>)
  git -C "$T/$1" worktree add -q -b "${4:-worktree-agent-$2}" "$T/$1/.claude/worktrees/$2" "${3:-origin/main}" 2>/dev/null
}
dead_pid() { sleep 0 & local p=$!; wait "$p"; echo "$p"; }
# wait_exec PID...: each pid has exec'd its own program (its cmdline differs from this shell's), at most 5 s each;
# a `( cd X && exec CMD ) &` child carries this shell's cmdline until the exec.
wait_exec() {
  local p i cur="" mine
  mine=$(tr '\0' '\n' < "/proc/$$/cmdline" 2>/dev/null)
  for p in "$@"; do
    cur=""
    for ((i = 0; i < 250; i++)); do
      cur=$(tr '\0' '\n' < "/proc/$p/cmdline" 2>/dev/null)
      if [ -n "$cur" ] && [ "$cur" != "$mine" ]; then break; fi
      [ -d "/proc/$p" ] || break
      sleep 0.02
    done
    if [ -z "$cur" ] || [ "$cur" = "$mine" ]; then bad "wait_exec: pid $p never started its program"; return 1; fi
  done
}
_SWC_CACHED_JSON_SET=0
_SWC_CACHED_JSON=""
_SWC_HOLD_PLAN=""
_SWC_SWEEP_PLAN=""
_SWC_PATHS=()
_SWC_VERDICTS=()
_SWC_DETAILS=()
_SWC_APPROVABLE=()
# Single-jq parse per distinct JSON string; NUL-delimited fields avoid subshell NUL stripping.
_swc_load_json() { # $1 json
  local json=$1
  [ -n "$json" ] || return 1
  if [ "$_SWC_CACHED_JSON_SET" -eq 1 ] && [ "$_SWC_CACHED_JSON" = "$json" ]; then
    return 0
  fi
  _SWC_CACHED_JSON_SET=0
  _SWC_CACHED_JSON=""
  _SWC_HOLD_PLAN=""
  _SWC_SWEEP_PLAN=""
  _SWC_PATHS=()
  _SWC_VERDICTS=()
  _SWC_DETAILS=()
  _SWC_APPROVABLE=()

  # In-band \001rc=%d\0 sentinel replaces process-substitution fd + wait-on-PID to eliminate
  # bash 5.2's racy wait-on-process-substitution return under parallel load.
  local _rows=() _k _end
  mapfile -d '' -t _rows < <(
    jq -j '
      if type != "object" or ((has("repos") | not) and (.worktrees | type) != "array") then error("bad shape") else
        (.hold_plan // ""), "\u0000",
        (.sweep_plan // ""), "\u0000",
        (.worktrees[]? |
          (.path // ""), "\u0000",
          (if .verdict == "SAFE" then "SAFE" else "HOLD:" + ([.reasons[]?.code] | join(",")) end), "\u0000",
          (.reasons[0].detail // ""), "\u0000",
          (if .approvable == true then "True" elif .approvable == false then "False" else "None" end), "\u0000"
        )
      end
    ' <<<"$json"
    printf '\001rc=%d\0' "$?"
  )
  [ "${#_rows[@]}" -ge 3 ] || return 1
  [ "${_rows[-1]}" = $'\001rc=0' ] || return 1
  [ "$(( (${#_rows[@]} - 3) % 4 ))" -eq 0 ] || return 1

  _SWC_HOLD_PLAN=${_rows[0]}
  _SWC_SWEEP_PLAN=${_rows[1]}
  _end=$(( ${#_rows[@]} - 1 ))
  for (( _k = 2; _k < _end; _k += 4 )); do
    _SWC_PATHS+=("${_rows[_k]}")
    _SWC_VERDICTS+=("${_rows[_k + 1]}")
    _SWC_DETAILS+=("${_rows[_k + 2]}")
    _SWC_APPROVABLE+=("${_rows[_k + 3]}")
  done

  _SWC_CACHED_JSON="$json"
  _SWC_CACHED_JSON_SET=1
}
_swc_field_into() { # $1 out_var, $2 array_name, $3 json, $4 tree name
  local _out_var=$1 _suf="/$4" _acc="" _i
  local -n _vals=$2
  _swc_load_json "$3" || { printf -v "$_out_var" '%s' ""; return 1; }
  for _i in "${!_SWC_PATHS[@]}"; do
    if [[ "${_SWC_PATHS[$_i]}" == *"$_suf" ]]; then
      if [ -n "$_acc" ]; then
        _acc+=$'\n'"${_vals[$_i]}"
      else
        _acc="${_vals[$_i]}"
      fi
    fi
  done
  printf -v "$_out_var" '%s' "$_acc"
}
_swc_verdict_into() { # $1 out_var, $2 json, $3 tree name
  _swc_field_into "$1" _SWC_VERDICTS "$2" "$3"
}
_swc_approvable_into() { # $1 out_var, $2 json, $3 tree name
  _swc_field_into "$1" _SWC_APPROVABLE "$2" "$3"
}
verdict() { # $1 json, $2 tree name -> "SAFE" or "HOLD:code,code"
  _swc_load_json "$1" || return 1
  local suf="/$2" i
  for i in "${!_SWC_PATHS[@]}"; do
    if [[ "${_SWC_PATHS[$i]}" == *"$suf" ]]; then
      printf '%s\n' "${_SWC_VERDICTS[$i]}"
    fi
  done
}
expect() { # $1 json, $2 tree, $3 want, $4 label
  local got; _swc_verdict_into got "$1" "$2" || true
  if [ "$got" = "$3" ]; then ok "$2: $3 ($4)"; else bad "$2: got '$got', want '$3' ($4)"; fi
}
reason_msg() { # $1 json, $2 tree name -> first reason detail
  _swc_load_json "$1" || return 1
  local suf="/$2" i
  for i in "${!_SWC_PATHS[@]}"; do
    if [[ "${_SWC_PATHS[$i]}" == *"$suf" ]]; then
      printf '%s\n' "${_SWC_DETAILS[$i]}"
    fi
  done
}
plant_repo() { # $1=dir $2=hook
  mkdir -p "$1/objects" "$1/refs/heads"
  printf 'ref: refs/heads/main\n' > "$1/HEAD"
  : > "$1/objects/.keep"
  : > "$1/refs/heads/.keep"
  printf '[core]\n\trepositoryformatversion = 0\n\tbare = false\n\tworktree = ..\n\tfsmonitor = %s\n' "$2" > "$1/config"
}
approvable_of() { # $1 json, $2 tree name -> "True", "False", or "None"
  _swc_load_json "$1" || return 1
  local suf="/$2" i
  for i in "${!_SWC_PATHS[@]}"; do
    if [[ "${_SWC_PATHS[$i]}" == *"$suf" ]]; then
      printf '%s\n' "${_SWC_APPROVABLE[$i]}"
    fi
  done
}
hold_plan_of() { # $1 json -> hold_plan string or empty
  _swc_load_json "$1" || return 1
  printf '%s\n' "$_SWC_HOLD_PLAN"
}
