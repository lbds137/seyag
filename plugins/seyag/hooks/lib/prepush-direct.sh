#!/bin/bash
# Shell wrapper for sibling hooks/lib/prepush_direct.py (plus _syg_load_config).
# Sourced by plugins/seyag/git-hooks/pre-push and plugins/seyag/bin/seyag-git-hooks
# so both entry points enforce the exact same direct-push contract.

# Resolve verified project dir into _syg_pdir (NOT local: callers such as
# git-hooks/pre-push read $_syg_pdir after calling this) and load optional
# config.toml files. Call ONLY inside a subshell so nothing the loader exports
# leaks into a chained repo hook.
_syg_load_config() {
  local _syg_root _syg_gitdir _syg_top
  _syg_root=$1
  # Project scope only where the toplevel verifiably resolves to this git
  # dir. A foreign `git --git-dir=<repo>/.git push` run inside another
  # (non-bare) checkout makes git report that foreign directory as the
  # toplevel — the implicit work-tree — while the git dir stays in <repo>:
  # trusting the toplevel at face value would load the foreign cwd's
  # .claude/seyag.toml. So the claimed toplevel and git dir must repeat
  # themselves exactly when re-run from the toplevel with GIT_DIR,
  # GIT_WORK_TREE and GIT_COMMON_DIR cleared; a directory whose .git file
  # points at this git dir passes that check too — git treats it as a
  # work-tree of the repo, so its own seyag.toml loads (the pointer is
  # one-way, but the association is git's own). Anything else — a bare
  # push, a foreign --git-dir push on a non-bare repo, a failed rev-parse —
  # gets CLAUDE_PROJECT_DIR=/dev/null: that disables the project file and
  # the loader's $PWD fallback with it, while the user config.toml still
  # loads.
  _syg_gitdir=$(git rev-parse --absolute-git-dir 2>/dev/null || true)
  _syg_top=$(git rev-parse --show-toplevel 2>/dev/null || true)
  _syg_pdir=/dev/null
  if [ -n "$_syg_top" ] && [ -n "$_syg_gitdir" ] \
    && [ "$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR git -C "$_syg_top" rev-parse --show-toplevel --absolute-git-dir 2>/dev/null || true)" = "$(printf '%s\n%s' "$_syg_top" "$_syg_gitdir")" ]; then
    _syg_pdir=$_syg_top
  fi
  if [[ $_syg_root == /* ]] && [ -r "$_syg_root/hooks/lib/config-env.sh" ] \
    && source "$_syg_root/hooks/lib/config-env.sh" 2>/dev/null \
    && declare -F syg_config_env >/dev/null; then
    CLAUDE_PROJECT_DIR=$_syg_pdir syg_config_env "$_syg_root"
  fi
}

# Pure-bash fallback scanner when python3 is absent. Drains all of stdin
# (draining stdin avoids SIGPIPE in git) using shell builtins only. Returns 0 when any
# pushed ref updates refs/heads/main or refs/heads/master with a non-zero sha.
_syg_direct_push_scan_default() {
  local _l _ls _rr _rs _hit=1
  while IFS=' ' read -r _l _ls _rr _rs || [ -n "${_l:-}" ]; do
    _ls=${_ls%$'\r'}
    _rr=${_rr%$'\r'}
    _rs=${_rs%$'\r'}
    if [ -n "${_l:-}" ] && [ -n "${_rs:-}" ] \
      && [[ ${_ls:-} =~ ^[0-9a-fA-F]*[1-9a-fA-F][0-9a-fA-F]*$ ]] \
      && { [ "$_rr" = "refs/heads/main" ] || [ "$_rr" = "refs/heads/master" ]; }; then
      _hit=0
    fi
  done
  return "$_hit"
}

# Run the direct-push guard for one push.
# Args: <plugin_root> <buf_or_dash> <remote> <url>
_syg_run_direct_push() {
  local _syg_plugin_root _syg_buf _syg_remote _syg_arg_url _syg_url _syg_bypass _syg_hit
  _syg_plugin_root=$1
  _syg_buf=$2
  _syg_remote=$3
  _syg_arg_url=$4
  _syg_url=${SYG_DIRECT_PUSH_URL_OVERRIDE:-$_syg_arg_url}
  if [ "${SYG_DIRECT_PUSH:-1}" = "0" ] || [[ ${_syg_url,,} != *github.com* ]]; then
    return 0
  fi
  # Capture bypass from environment BEFORE any config load so a config file
  # does not set SYG_ALLOW_DIRECT_PUSH.
  _syg_bypass=${SYG_ALLOW_DIRECT_PUSH:-}
  if command -v python3 >/dev/null 2>&1; then
    (
      if [ "$_syg_buf" = "-" ]; then
        if ! _syg_buf=$(mktemp); then
          printf 'seyag pre-push: mktemp failed; refusing the push (set SYG_DIRECT_PUSH=0 to bypass this check).\n' >&2
          exit 1
        fi
        trap 'rm -f "$_syg_buf"' EXIT
        if ! cat >"$_syg_buf"; then
          printf 'seyag pre-push: reading the pushed refs failed; refusing the push (set SYG_DIRECT_PUSH=0 to bypass this check).\n' >&2
          exit 1
        fi
      fi
      _syg_load_config "$_syg_plugin_root"
      [ "${SYG_DIRECT_PUSH:-1}" != "0" ] || exit 0
      unset SYG_ALLOW_DIRECT_PUSH
      [ -z "$_syg_bypass" ] || export SYG_ALLOW_DIRECT_PUSH=$_syg_bypass
      python3 -I -B "$_syg_plugin_root/hooks/lib/prepush_direct.py" "$_syg_buf" "$_syg_remote" "$_syg_arg_url" "$_syg_plugin_root/bin/change-class"
    )
    return $?
  fi
  if [ "$_syg_buf" = "-" ]; then
    _syg_direct_push_scan_default
    _syg_hit=$?
  else
    _syg_direct_push_scan_default <"$_syg_buf"
    _syg_hit=$?
  fi
  if [ "$_syg_bypass" != "1" ] && [ "$_syg_hit" -eq 0 ]; then
    printf 'seyag pre-push: blocked: python3 not found, so the direct-push check cannot read the repo rules, and this push updates main or master. Install python3, or (the owner'\''s word only) set SYG_ALLOW_DIRECT_PUSH=1 for this push.\n' >&2
    return 1
  fi
  printf 'seyag pre-push: note: python3 not found; the direct-push check did not run.\n' >&2
  return 0
}
