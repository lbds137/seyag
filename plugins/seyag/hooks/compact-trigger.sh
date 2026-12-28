#!/usr/bin/env bash
# PreCompact hook (seyag plugin): records what started a compaction.
#
# SessionStart (session-start.sh, compact source) has no trigger field, and the
# transcript's compact_boundary row is not on disk yet when it runs. PreCompact
# does carry `.trigger` (auto or manual), so this hook writes that one word to
# $STATE_DIR/compact-trigger-<session_id> and session-start reads it back. It only
# records: PreCompact can fire with no compaction following, so nothing is
# announced here. Component `compact-notice`.
#
# Always exits 0 with no stdout: a PreCompact hook that exits 2 blocks the
# compaction. Fail-open: no jq, a malformed envelope, or a session_id outside
# [A-Za-z0-9_-] writes nothing.

set -uo pipefail

command -v jq >/dev/null 2>&1 || exit 0

INPUT=$(cat)
TRIGGER=$(jq -r 'if (.trigger | type) == "string" then .trigger else "" end' <<<"$INPUT" 2>/dev/null || echo "")
SESSION=$(jq -r 'if (.session_id | type) == "string" then .session_id else "" end' <<<"$INPUT" 2>/dev/null || echo "")

case $TRIGGER in
  auto | manual) ;;
  *) exit 0 ;;
esac
case $SESSION in
  '' | *[!A-Za-z0-9_-]*) exit 0 ;;
esac

STATE_DIR="${SYG_STATE_DIR:-/tmp/claude-$(id -u)}"
# Mode is set atomically at creation (-m), and a pre-existing directory is
# trusted only if this user owns it (see queued-message-receipt.sh).
# shellcheck disable=SC2174 # only the leaf holds state; parents take the default mode
mkdir -p -m 700 "$STATE_DIR" 2>/dev/null || exit 0
[ ! -L "$STATE_DIR" ] || exit 0
[ -O "$STATE_DIR" ] || exit 0
chmod 700 "$STATE_DIR" 2>/dev/null || true

# Write a temp file in the same directory, then rename over the old one, so a
# reader never sees a partial word. The temp name matches the compact-trigger-*
# age-out glob, so a write interrupted before the rename is still aged out.
TARGET="$STATE_DIR/compact-trigger-$SESSION"
TMP_FILE="$TARGET.tmp.$$"
printf '%s' "$TRIGGER" >"$TMP_FILE" 2>/dev/null && mv -f "$TMP_FILE" "$TARGET" 2>/dev/null
rm -f "$TMP_FILE" 2>/dev/null
exit 0
