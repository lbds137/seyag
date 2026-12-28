#!/bin/bash
# SessionStart hook (seyag plugin) — prints the session's role file.
#
# OPT-IN: the `role-start` component is off under every profile until the user
# enables it (components.tsv @optin). A settings file that already runs
# `claude-role` as its own SessionStart hook must drop that wiring first, or the
# role prints twice.
#
# All behavior is bin/claude-role's hook mode: the event JSON on stdin passes
# straight through, and it alone decides what to print (nothing on resume or
# compact, nothing without a role file). hooks.json runs this as its own command,
# apart from the SessionStart dispatcher: Claude Code cuts one hook's output past
# 10000 characters to a preview, and claude-role measures only its own.
#
# Never blocks: a missing or failing claude-role exits 0.
#
# Fixture check: run hooks/role-start.probe.sh after ANY edit here.

CR="$(dirname "${BASH_SOURCE[0]}")/../bin/claude-role"
[ -x "$CR" ] || exit 0
"$CR" || true
exit 0
