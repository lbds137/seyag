# shellcheck shell=bash
# Sourced by probes with Turkish-locale rows: under tr_TR, bash's ${x,,} lowercases I to a dotless i,
# so a case fold that follows the locale breaks ASCII keyword matches (TASK-374).
# SYG_PROBE_REQUIRE_SANDBOX=1 (the gate flag, set in CI and the cloud env file) turns "this host has no
# tr_TR" from a skip into a failure, so the gate can't pass these rows by skipping them.

# syg_tr_locale DIR: set the array SYG_TR_ENV to the env assignments (LC_ALL=..., plus LOCPATH=DIR when
# the locale had to be built into DIR with localedef) that run a command under tr_TR. Status 1 when the
# host has no usable tr_TR. A candidate counts only if it really folds I to a dotless i (any other
# output, a C fallback's "i" or a failed run's empty string, rejects it), so a broken locale can't let
# these rows pass against an unfixed fold. A listed locale that fails the check falls back to localedef.
syg_tr_locale() {
  local dir=$1 loc
  SYG_TR_ENV=()
  loc=$(locale -a 2>/dev/null | grep -iE '^tr_TR\.utf-?8$' | head -n 1)
  if [ -n "$loc" ]; then
    SYG_TR_ENV=(LC_ALL="$loc")
    _syg_tr_folds && return 0
  fi
  if command -v localedef >/dev/null 2>&1 && [ -r /usr/share/i18n/locales/tr_TR ] \
    && mkdir -p "$dir" && localedef -i tr_TR -f UTF-8 "$dir/tr_TR.UTF-8" >/dev/null 2>&1; then
    SYG_TR_ENV=(LC_ALL=tr_TR.UTF-8 LOCPATH="$dir")
    _syg_tr_folds && return 0
  fi
  SYG_TR_ENV=()
  return 1
}

# _syg_tr_folds: status 0 when SYG_TR_ENV lowercases I to the dotless i (U+0131, compared as bytes).
_syg_tr_folds() {
  # shellcheck disable=SC2016 # expanded by the inner bash, under the Turkish locale
  [ "$(env "${SYG_TR_ENV[@]}" bash -c 'x=I; printf %s "${x,,}"' 2>/dev/null)" = "ı" ]
}

# syg_tr_required: status 0 when a missing tr_TR must fail the probe (the gate flag is set).
syg_tr_required() {
  [ "${SYG_PROBE_REQUIRE_SANDBOX:-}" = 1 ]
}
