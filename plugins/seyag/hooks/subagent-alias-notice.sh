#!/bin/bash
# PreToolUse hook (matcher: Agent): when the model a subagent will take is a
# model alias that this session maps to a non-Claude model id, add context
# naming the alias and the real id. Context only, never a block. Component
# `subagent-alias`; `SYG_DISABLE=subagent-alias` turns it off.
#
# WHAT IT READS, in order:
#   1. The four alias variables (ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU,FABLE}_MODEL)
#      and CLAUDE_CODE_SUBAGENT_MODEL. If none of them names a non-Claude id,
#      it stays silent before reading anything else.
#   2. The payload: tool_name must be Agent. subagent_type (missing or empty
#      means general-purpose; fork stays silent: it runs on its parent's model).
#   3. The model setting that wins: CLAUDE_CODE_SUBAGENT_MODEL when
#      CLAUDE_CODE_SUBAGENT_MODEL_FORCE is 1; else the call's model; else the
#      agent definition's model (frontmatter `model:`, matched on frontmatter
#      `name`, in the project's .claude/agents folders up to the repo root, then
#      ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/agents; a `plugin:name` type reads
#      this plugin's agents folder); else a built-in default (claude-code-guide
#      and web-fetch: haiku; statusline-setup: sonnet); else
#      CLAUDE_CODE_SUBAGENT_MODEL for general-purpose, claude, or a definition
#      with no model. Explore and Plan stay silent: they take the parent's model.
#   4. The value: inherit stays silent. An alias (best reads as opus) warns when
#      its variable names a non-Claude id. A full id warns only when it came
#      from CLAUDE_CODE_SUBAGENT_MODEL: a full id written in a call or a
#      definition was written on purpose.
#   5. Once per caller and alias: a marker under
#      ${XDG_STATE_HOME:-$HOME/.local/state}/seyag/subagent-alias-notice/<session>[.<agent>]/<alias>
#      (or subagent-variable), created with O_EXCL. An existing marker is silent.
#      No marker can be kept (ids missing or invalid, unwritable state): the
#      notice is shown without one. A new caller folder prunes the sibling
#      caller folders whose mtime is over 14 days old (their regular files,
#      then the folder; links are not followed), so a session idle for 14 days
#      can see the notice again.
#
# WHY: a subagent that runs on a remapped alias (a gateway or a third-party
# model behind ANTHROPIC_DEFAULT_*_MODEL) can silently run on a model the
# caller did not choose. The notice says what the alias maps to, once.
#
# KNOWN GAPS (silent, or the text is incomplete):
#   - definitions from managed settings, the --agents flag, other plugins or a
#     mod: not read, so silent;
#   - an availableModels replacement, and a gateway that maps models on the
#     server: not visible to this hook;
#   - Explore under a Fable parent takes the opus alias: silent;
#   - an alias equal to the main model's family runs on the main model's
#     version: the text says what the alias maps to, not what ran;
#   - a full model id written in a definition: silent;
#   - opusplan and default, and an alias variable whose value is itself an
#     alias: silent.
#
# FAIL-OPEN: not Agent, a missing payload field, unreadable definitions, an
# unwritable state folder, malformed JSON, a missing python3, or any internal
# error -> exit 0 with nothing on stdout or stderr. A nested-bracket payload
# that overflows the parser is silent too.
#
# Fixture check: run hooks/subagent-alias-notice.probe.sh after ANY edit.

set -uo pipefail

syg_drain_stdin() { IFS= read -r -d '' _ || true; }

type -P python3 >/dev/null 2>&1 || { syg_drain_stdin; exit 0; }

# Fast path: no alias variable and no subagent variable set: nothing can warn,
# so exit before any fork.
if [ -z "${ANTHROPIC_DEFAULT_OPUS_MODEL:-}" ] \
  && [ -z "${ANTHROPIC_DEFAULT_SONNET_MODEL:-}" ] \
  && [ -z "${ANTHROPIC_DEFAULT_HAIKU_MODEL:-}" ] \
  && [ -z "${ANTHROPIC_DEFAULT_FABLE_MODEL:-}" ] \
  && [ -z "${CLAUDE_CODE_SUBAGENT_MODEL:-}" ]; then
  syg_drain_stdin
  exit 0
fi

INPUT=$(cat 2>/dev/null) || exit 0

# The check reads the payload and holds the rest; this wrapper delegates the
# captured payload and exits with its rc. The same check() runs in-process in
# event-bundle mode (run.sh --event, runner: "python", lib/event_bundle.py).
HOOKS_DIR=$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOKS_DIR/lib/cli_runner.py" checks/subagent-alias-notice <<<"$INPUT"
