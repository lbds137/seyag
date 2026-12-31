# shellcheck shell=bash
# The one reader of a /proc/pressure file, sourced by load-gate and resource-profile.

# psi_avg60 FILE some|full: that line's avg60, or nothing when the file, line or number is missing
# or the number is over 100.
psi_avg60() {
  [ -r "$1" ] && [ ! -d "$1" ] || return 0
  LC_ALL=C awk -v want="$2" '
    $1 == want {
      for (i = 2; i <= NF; i++)
        if ($i ~ /^avg60=[0-9]+(\.[0-9]+)?$/) {
          v = substr($i, 7)
          if (v + 0 <= 100) print v
          exit
        }
    }
  ' "$1" 2>/dev/null || true
}
