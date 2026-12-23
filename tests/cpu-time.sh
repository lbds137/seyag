# shellcheck shell=bash
# Sourced by probes whose rows bound how long code runs. A wall-clock bound fails on a busy machine
# with no defect in the code, because waiting for the CPU counts as elapsed time; CPU time (user +
# system) does not. syg_cpu_run measures that, so a row fails on extra work and not on load.
#
# syg_cpu_run CMD [ARG...]: runs CMD (a program, or a shell function run in this shell) with stdin
# and both outputs passed through, returns its exit code, and sets SYG_CPU_MS to the user + system
# milliseconds of CMD and of the children it waited for (bash's `time` keyword reads the rusage of
# waited children, so `timeout N cmd` counts cmd). SYG_CPU_MS is -1 when no timing was read, or when
# a timing line is not two numbers. Bash prints the numbers with the locale's decimal point, so `.`
# and `,` are both read as the point (awk runs under C: mawk would cut "1.5" to 1 in a comma locale).
#
# Limits of the measurement:
# - It is not a hang guard. A command that never finishes never returns, so keep a `timeout N` in
#   front of the command as the backstop.
# - Children nobody waits for (a background job, a process that outlives CMD) are not counted.
# - The timing lines go to a temp file, removed before return. CMD's own stderr is not touched.
syg_cpu_run() {
  local rc timing
  timing=$(mktemp) || { SYG_CPU_MS=-1; return 1; }
  {
    local TIMEFORMAT='%3U %3S'
    time "$@" 2>&3 3>&-
  } 3>&2 2>"$timing"
  rc=$?
  # shellcheck disable=SC2034 # read by the probe that sources this file
  SYG_CPU_MS=$(LC_ALL=C awk '{ gsub(",", ".") }
    $0 ~ /^[0-9]+([.][0-9]+)? [0-9]+([.][0-9]+)?$/ { u = $1; s = $2; found = 1; next }
    { bad = 1 }
    END { if (found && !bad) printf "%d", (u + s) * 1000 + 0.5; else print -1 }' "$timing")
  rm -f "$timing"
  return "$rc"
}
