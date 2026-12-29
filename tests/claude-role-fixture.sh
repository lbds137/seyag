#!/bin/bash
# tests/claude-role-fixture.sh — sourced by the claude-role probes (tests/claude-role.probe.sh,
# tests/claude-role-archive.probe.sh, tests/claude-role-escapes.probe.sh). It sets the shared
# REPO and CR (plugins/seyag/bin/claude-role), checks CR is executable, defines pass/fail/ok/bad,
# unsets the union of the probes' ambient knobs, sets SYG_CONFIG=0, and makes the temp home (trap
# included), the roles dir and SYG_ROLE_DIR. A probe sets CR_TMP_NAME (its mktemp name) before it
# sources this file; the probe prints its own summary line from pass and fail.
# shellcheck shell=bash
# shellcheck disable=SC2034  # a sourced fixture: the probes read these globals by name

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CR="$REPO/plugins/seyag/bin/claude-role"
[ -x "$CR" ] || { echo "FAIL  $CR is not executable (chmod +x it)"; exit 1; }
pass=0; fail=0
ok() { pass=$((pass + 1)); echo "PASS  $1"; }
bad() { fail=$((fail + 1)); echo "FAIL  $1"; }

# No ambient knob or session variable may leak into a case; each case sets what it tests.
unset CLAUDE_PID CLAUDE_ROLE_HEADLESS CLAUDE_ROLE_TASK CLAUDE_ROLE_NOW_EPOCH XDG_DATA_HOME \
      SYG_ROLE_CONTEXT_LINE SYG_ROLE_PREAMBLE_FILE SYG_NEEDS_OWNER_SECTION SYG_IN_PERSON_SECTION \
      SYG_ROLE_CONTEXT_CMD SYG_ROUTE_SHOW_CMD SYG_ROLE_HEADLESS_ROUTES SYG_ROLE_HEADLESS SYG_ROLE_TASK \
      SYG_ROLE_NOW_EPOCH SYG_ROLE_NOTE_MAX_AGE_DAYS SYG_ROLE_SOFT_TARGET SYG_ROLE_WORKER_BRANCHES \
      SYG_CLOCK_STAMP_PATHS_FILE SYG_CLOCK_STAMP_NOW SYG_CLOCK_STAMP_HINT XDG_CONFIG_HOME XDG_STATE_HOME
export SYG_CONFIG=0

home=$(mktemp -d "${TMPDIR:-/tmp}/${CR_TMP_NAME:-claude-role}.XXXXXX")
trap 'rm -rf "$home"' EXIT
roles="$home/roles"
mkdir -p "$roles"
export SYG_ROLE_DIR="$roles"
export XDG_STATE_HOME="$home/state"
