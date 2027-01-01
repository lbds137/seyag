#!/usr/bin/env bash
# limitation-disposition-check.sh — Stop hook (OPT-IN): blocks the turn end
# once when the closing message names a capability limitation ("not
# supported", "refuses", "can't do", ...) without a disposition on the same
# line, handing the model a reason to fix it: file the limitation (with the
# task id), rule it out (with the reason), or cite the id it is already
# tracked as. A workaround note is not a disposition.
#
# OPT-IN: the `limitation-disposition` component is off until SYG_ENABLE
# names `limitation-disposition`.
#
# Delivery: decision:"block" once per turn — the only model-reaching Stop
# channel (the plugin's Stop merge routes additionalContext to stderr, which
# an exit-0 Stop hook's model never sees; run.probe.sh pins that). The
# stop_hook_active guard below bounds the block to once per turn.
#
# What counts as a disposition (same line as the marker match): a task-id
# token (TASK-123 or #45), or a "ruled out" line whose ruling is not itself
# negated ("can't be ruled out", "not ruled out" do not count). Bare
# filed/tracked phrases without an id do not count either: the rule requires
# the id for filed and tracked.
#
# Known bounds (accepted):
#   - Same-line proximity: a limitation and its disposition must share a
#     line; a disposition in another paragraph does not cover a limitation
#     there (and such a limitation does not fire either).
#   - A same-line `#<n>` reference counts as disposition evidence by design:
#     a PR/issue ref usually marks where the limitation is handled.
#   - No transcript fallback in v1: only `last_assistant_message` is read;
#     a blank or signed-empty closing passes trivially.
#
# Extending markers: SYG_LIMITATION_MARKERS appends |-separated alternatives
# to the default marker alternation without removing defaults; an invalid
# regex there falls back to the defaults only.
#
# Fails open on missing jq or malformed input (exit 0, no output). The block
# itself is emitted as {"decision":"block","reason":...} and the hook still
# exits 0, leaving the block decision to run.sh. Once per turn:
# `stop_hook_active: true` passes. Pinned by
# limitation-disposition-check.probe.sh.
#
# The seyag rules (rules/core.md) § "Everything not done gets a disposition
# when you decide".

set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0

INPUT=$(cat 2>/dev/null) || exit 0
[ -n "$INPUT" ] || exit 0

ACTIVE=$(jq -r '.stop_hook_active // false' <<<"$INPUT" 2>/dev/null) || exit 0
[ "$ACTIVE" = "true" ] && exit 0

TEXT=$(jq -r '.last_assistant_message | select(type == "string")' <<<"$INPUT" 2>/dev/null) || exit 0
[ -n "$TEXT" ] || exit 0

DEFAULT_MARKERS="not supported|doesn't support|does not support|refuses|refused|no way to|can't do|cannot do"
DEFAULT_RE="\\b(${DEFAULT_MARKERS})\\b"
EXTRA_MARKERS=""
if [ -n "${SYG_LIMITATION_MARKERS:-}" ]; then
  IFS='|' read -r -a _raw_parts <<< "${SYG_LIMITATION_MARKERS}"
  for _part in "${_raw_parts[@]}"; do
    if [ -n "$_part" ]; then
      if [ -n "$EXTRA_MARKERS" ]; then
        EXTRA_MARKERS="${EXTRA_MARKERS}|${_part}"
      else
        EXTRA_MARKERS="$_part"
      fi
    fi
  done
fi
if [ -n "$EXTRA_MARKERS" ]; then
  MARKERS="\\b(${DEFAULT_MARKERS}|${EXTRA_MARKERS})\\b"
else
  MARKERS="$DEFAULT_RE"
fi

# Every reader below either drains its input to EOF (no -q) or exits nonzero
# before reading anything (an invalid regex from SYG_LIMITATION_MARKERS, a
# jq parse error). Pipefail reports the rightmost nonzero status, so the
# writer's fate never decides the branch; the subshell wrapper keeps a dying
# writer's stderr out of the hook output.
MATCHED=$( ( printf '%s\n' "$TEXT" 2>/dev/null; true ) | grep -iE "$MARKERS" 2>/dev/null )
rc=$?
if [ "$rc" -eq 2 ]; then
  MATCHED=$( ( printf '%s\n' "$TEXT" 2>/dev/null; true ) | grep -iE "$DEFAULT_RE" 2>/dev/null )
  rc=$?
elif [ "$rc" -ne 0 ]; then
  exit 0
fi
[ "$rc" -eq 0 ] || exit 0
[ -n "$MATCHED" ] || exit 0

# Disposition evidence on the SAME LINE as a marker match keeps that line
# covered; any uncovered marker line earns the block. An id always covers;
# "ruled out" covers only when the line does not negate the ruling.
DISPOSITION_ID_RE='TASK-[0-9]+|#[0-9]+\b'
RULED_OUT_RE='ruled out'
RULED_OUT_NEG_RE="(can'?t|cannot|not|isn'?t|wasn'?t|aren'?t) +(be +)?ruled out"
UNCOVERED=""
while IFS= read -r line; do
  [ -n "$line" ] || continue
  grep -iqE "$DISPOSITION_ID_RE" <<<"$line" && continue
  if grep -iqE "$RULED_OUT_RE" <<<"$line" && \
     ! grep -iqE "$RULED_OUT_NEG_RE" <<<"$line"; then
    continue
  fi
  UNCOVERED+="$line"$'\n'
done <<<"$MATCHED"
[ -n "$UNCOVERED" ] || exit 0

MSG='LIMITATION DISPOSITION: the closing message names a capability limitation without a disposition. File it (with the task id), rule it out (with the reason), or cite the id it is already tracked as — a workaround note is not a disposition. (rules/core.md § Everything not done gets a disposition when you decide; fires once per turn; component limitation-disposition, enable with SYG_ENABLE.)'

jq -nc --arg reason "$MSG" '{decision:"block",reason:$reason}' 2>/dev/null || true

exit 0
