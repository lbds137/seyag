#!/bin/bash
# Stop hook (OPT-IN): when the closing message hands the owner a multi-line or
# heredoc command inside a fenced code block, block the stop once and ask for
# a single one-line command (with any script or payload written to a file).
#
# OPT-IN: the `owner-command-shape` component is off under every profile until
# SYG_ENABLE names `owner-command-shape` (or `owner-command-shape-check`).
# Headless-off: skipped in non-interactive runs (sdk-* or SYG_ROLE_HEADLESS=1).
#
# What triggers (closing message: `last_assistant_message` when non-blank, else
# the transcript fallback; signed-empty thinking closings pass):
#   - Path 1 (`!` handoff): an untagged or shell-tagged (`bash`, `sh`, `zsh`,
#     `shell`, `console`) closed fence whose first command line starts with
#     `! <cmd>` (excluding prose tokens and negation tokens `[`, `[[`, `test`,
#     and a bare `(` — one followed by a space; `! (cmd` bundles `(` into the
#     token and is judged a handoff); OR
#   - Path 2 (run intro + shell language): a closed fence tagged with a shell
#     language whose introducing sentence right before the fence asks the owner
#     to run/paste/execute/type the command.
#   - AND the block contains either more than one non-blank, non-comment line
#     or a live heredoc opener (checked via `lib/shell_quotes.py`).
#
# What passes (errs toward not blocking):
#   - Single-line commands, here-strings (`<<<`), arithmetic shifts (`<<`).
#   - Non-shell fences (`python`, `json`, `diff`, `yaml`, `text`, `log`, ...),
#     and untagged fences without a leading `! `.
#   - Blocks introduced as examples, quoted/log excerpts, outputs, tracebacks,
#     or "do not run" text; blocks right after a blockquote line; unclosed
#     fences; inline backtick or short quoted mentions of marker phrases.
#   - Known bounds: only the last sentence of up to 4 contiguous lines before
#     the fence is read; a multi-line command with no run cue and no `! `
#     passes; an unclosed fence at EOF passes.
#
# Once per turn: `stop_hook_active: true` lets the next stop pass.
# Every external failure (no jq, no python3, unreadable transcript) exits 0.
# Pinned by owner-command-shape-check.probe.sh.
#
# The seyag rules (rules/core.md) § "Command blocks are code".

set -uo pipefail

INPUT=$(cat)

ACTIVE=$(jq -r '.stop_hook_active // false' <<<"$INPUT" 2>/dev/null || echo "false")
[ "$ACTIVE" = "true" ] && exit 0

HOOKS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

FINDINGS=$(python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/owner_command_shape.py" <<<"$INPUT" 2>/dev/null) || exit 0
[ -n "$FINDINGS" ] || exit 0

{
  cat << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
OWNER COMMAND SHAPE — multi-line or heredoc command handed to the owner
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Multi-line pastes and heredocs break on phone/chat clients and `!`
shell escapes. Commands handed to the owner must be one short line,
with any script or payload in a file.

Found:
MSG
  while IFS=$'\t' read -r REASON PREVIEW; do
    [ -n "$REASON" ] || continue
    printf '  %s: %s\n' "$REASON" "$PREVIEW"
  done <<<"$FINDINGS"
  cat << 'MSG'

Write the script or payload to a file (for example a scratch script),
then hand the owner a single one-line command that runs or reads it
(or combine into one short line when there is no payload).
If a block was an example or output, label it plainly and stop again.
The next stop passes; this check fires once per turn.
(the seyag rules, rules/core.md § "Command blocks are code")
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
} >&2
exit 2
