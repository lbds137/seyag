# shellcheck shell=bash
# Linux /proc helper sourced by probes that verify a single known probe-owned PID has exited
# (not a process group). Polls up to 2 s and treats an unreaped zombie (State: Z) as gone.
pid_gone() {
  local p=${1:-} w st
  [[ $p =~ ^[1-9][0-9]*$ ]] || return 1
  for ((w = 0; w <= 40; w++)); do
    kill -0 "$p" 2>/dev/null || return 0
    st=$(awk '/^State:/{print $2; exit}' "/proc/$p/status" 2>/dev/null || true)
    [ "$st" = Z ] && return 0
    [ "$w" -lt 40 ] && sleep 0.05
  done
  return 1
}
