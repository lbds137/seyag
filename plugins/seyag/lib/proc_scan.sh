# shellcheck shell=bash
# Sourced helper: which processes use a folder. proc_scan OUT MODE CALLER_PID PATH... runs lib/proc_scan.py
# (modes and records: its docstring) and fills the array OUT with the record fields. Returns 0 only for a
# scan that ran to its end; otherwise 1 with PROC_SCAN_ERR saying why, and OUT holds what was read so far.
# Callers must treat 1 as "unknown", never as "no process".
_proc_scan_py=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/proc_scan.py
PROC_SCAN_ERR=""
proc_scan() {
  local -n _ps_out=$1
  shift
  local _ps_rc=""
  PROC_SCAN_ERR=""
  mapfile -d '' _ps_out < <(python3 -I -B "$_proc_scan_py" "$@"; printf '\001rc=%d\0' "$?")
  if [ ${#_ps_out[@]} -gt 0 ] && [[ ${_ps_out[-1]} =~ ^$'\001'rc=([0-9]+)$ ]]; then
    _ps_rc=${BASH_REMATCH[1]}
    unset '_ps_out[-1]'
  fi
  if [ -z "$_ps_rc" ]; then PROC_SCAN_ERR="no exit status"
  elif [ "$_ps_rc" -ne 0 ]; then PROC_SCAN_ERR="exit $_ps_rc"
  elif [ ${#_ps_out[@]} -eq 0 ] || [ "${_ps_out[-1]}" != $'\001end' ]; then PROC_SCAN_ERR="no end marker"
  else unset '_ps_out[-1]'; fi
  [ -z "$PROC_SCAN_ERR" ]
}
