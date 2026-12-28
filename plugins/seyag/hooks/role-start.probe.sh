#!/bin/bash
# Fixture check for role-start.sh — run after ANY edit to the hook or to the
# SessionStart wiring in hooks.json.
#
# hooks.json gives SessionStart two commands: the dispatcher with
# `--exclude role-start`, and `run.sh role-start` on its own. Claude Code cuts
# one hook's output past 10000 characters to a preview, a role file may itself be
# close to that, and claude-role measures only its own output, so the role text
# must not be merged with other SessionStart output.
#
# Usage: hooks/role-start.probe.sh   (from anywhere)

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
PLUGIN=$(cd "$SCRIPT_DIR/.." && pwd)
fail=0
ok() { echo "ok:   $1"; }
bad() { echo "FAIL: $1"; fail=1; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/home" "$T/roles" "$T/project" "$T/Projects/lanternworks"
# The marker is only in the role body: the instruction block prints the role
# name and the file path, so neither of those can stand for the file.
MARK=QUILL-MARKER-7731
printf -- '---\nrole: "Lantern role"\nstatus: "idle"\n---\n\n## Charter\n%s\n' "$MARK" >"$T/roles/lanternworks.md"
PAYLOAD=$(printf '{"source":"startup","cwd":"%s"}' "$T/Projects/lanternworks")

# clean ROOT [VAR=VALUE...] CMD...: CMD with a built-up environment only, so no
# ambient knob, user config or headless/task marker reaches it; payload on stdin.
clean() {
  local root=$1
  shift
  env -i PATH="$PATH" HOME="$T/home" XDG_CACHE_HOME="$T/cache" XDG_CONFIG_HOME="$T/config" \
    XDG_DATA_HOME="$T/data" SYG_CONFIG=0 SYG_ROLE_DIR="$T/roles" CLAUDE_PROJECT_DIR="$T/project" \
    CLAUDE_PLUGIN_ROOT="$root" "$@" <<<"$PAYLOAD"
}
count() { grep -o -- "$MARK" <<<"$1" | wc -l; }

out=$(clean "$PLUGIN" bash "$SCRIPT_DIR/role-start.sh" 2>"$T/err"); rc=$?
[ "$rc" -eq 0 ] && [ "$(count "$out")" -eq 1 ] && grep -qF '[Role] You are the "Lantern role" session.' <<<"$out" \
  && ok "hook prints the role file for a startup payload" \
  || bad "hook: rc=$rc out=[${out:0:200}] err=[$(cat "$T/err")]"

silent() { # silent LABEL [VAR=VALUE...]: run.sh role-start exits 0 and prints nothing
  local label=$1 o r
  shift
  o=$(clean "$PLUGIN" "$@" bash "$PLUGIN/hooks/run.sh" role-start 2>"$T/err"); r=$?
  [ "$r" -eq 0 ] && [ -z "$o" ] && ok "$label" || bad "$label: rc=$r out=[${o:0:200}] err=[$(cat "$T/err")]"
}
silent "run.sh role-start is silent by default"
out=$(clean "$PLUGIN" SYG_ENABLE=role-start bash "$PLUGIN/hooks/run.sh" role-start 2>"$T/err"); rc=$?
[ "$rc" -eq 0 ] && [ "$(count "$out")" -eq 1 ] \
  && ok "run.sh role-start prints with SYG_ENABLE=role-start" \
  || bad "enabled: rc=$rc out=[${out:0:200}] err=[$(cat "$T/err")]"
silent "SYG_DISABLE=role-start wins over SYG_ENABLE" SYG_ENABLE=role-start SYG_DISABLE=role-start

# The real SessionStart commands of hooks.json, run against a copy of the plugin
# in which the other SessionStart hooks are stubs (session-start writes outside
# the probe's concern). Each stub names itself, which shows the dispatcher ran.
W="$T/plugin"
cp -R "$PLUGIN" "$W"
for name in session-start route-check launch-record; do
  printf '#!/bin/bash\necho stub-%s\n' "$name" >"$W/hooks/$name.sh"
done
all=""
while IFS= read -r cmd; do
  o=$(clean "$W" SYG_ENABLE=role-start bash -c "$cmd" 2>"$T/err") || bad "wiring command failed: $cmd: $(cat "$T/err")"
  all+="$o"$'\n'
done < <(jq -r '.hooks.SessionStart[].hooks[].command' "$W/hooks/hooks.json")
n=$(count "$all")
[ "$n" -eq 1 ] && grep -qF stub-session-start <<<"$all" \
  && ok "SessionStart wiring prints the role text exactly once" \
  || bad "SessionStart wiring: role text $n times, out=[${all:0:300}]"

[ "$fail" -eq 0 ]
