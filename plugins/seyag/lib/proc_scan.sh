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
  local _ps_rc="" _ps_last _ps_pfx
  PROC_SCAN_ERR=""
  mapfile -d '' _ps_out < <(python3 -I -B "$_proc_scan_py" "$@"; printf '\001rc=%d\0' "$?")
  # Trailer parse by string compare, as in z_list (bin/safe-worktree-clean): older bash mishandles a literal \001 byte inside a =~ regex.
  _ps_pfx=$'\001'rc=
  if [ ${#_ps_out[@]} -gt 0 ]; then
    _ps_last=${_ps_out[-1]}
    case $_ps_last in
      "$_ps_pfx"[0-9]*)
        _ps_rc=${_ps_last#"$_ps_pfx"}
        case $_ps_rc in ''|*[!0-9]*) _ps_rc="" ;; esac
        ;;
    esac
    [ -n "$_ps_rc" ] && unset '_ps_out[-1]'
  fi
  if [ -z "$_ps_rc" ]; then PROC_SCAN_ERR="no exit status"
  elif [ "$_ps_rc" -ne 0 ]; then PROC_SCAN_ERR="exit $_ps_rc"
  elif [ ${#_ps_out[@]} -eq 0 ] || [ "${_ps_out[-1]}" != $'\001end' ]; then PROC_SCAN_ERR="no end marker"
  else unset '_ps_out[-1]'; fi
  [ -z "$PROC_SCAN_ERR" ]
}
