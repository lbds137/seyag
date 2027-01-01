#!/bin/bash
# PreToolUse hook (matcher: Bash) — blocks an interpreter script that EDITS a
# file, in favor of the Edit tool or a dispatched worker (the seyag rules,
# rules/core.md). Two script shapes are checked:
#
#   inline — the body is on the command line (a `python3 -c`/heredoc
#   invocation, or `node -e`/`--eval`), caught by checks 1+2+3 below;
#
#   written-then-run — the body lives in a script file that the same command
#   or a later one feeds to an interpreter, caught by the two halves described
#   further down (added for TASK-275: a worker wrote `cat > /tmp/x.mjs <<EOF
#   ... EOF` and then ran `node /tmp/x.mjs`, slipping past check 1).
#
# A fresh rewrite-script pays its whole body as output tokens on every edit
# and bypasses edit tracking, unlike the Edit tool's diff-only cost. Plain
# shell redirects (`echo > file`) are explicitly NOT this hook's business —
# only an interpreter invocation whose own body edits a file blocks.
#
# Three checks must ALL match for a block:
#   1. an interpreter-script invocation shape (python -c/-, a heredoc into
#      python, or node -e/-p/--eval/--print). Interpreter options may sit
#      between the name (`python`, `python3`, `python3.N`) and the marker
#      (`python3 -I -c`, `node --no-warnings -e`); `node -p`/`--print`
#      counts like `-e`.
#   2. a file-write call shape inside the command text (open(...,'w'/'a'),
#      write_text/write_bytes, writeFileSync/appendFileSync)
#   3. some write target is also READ in the script, compared as the
#      whitespace-stripped target expression (`open(p)` … `open(p,'w')`,
#      `f.read_text()` … `f.write_text(`). That read-modify-write shape is
#      what an edit looks like; a script that reads inputs and writes a
#      DIFFERENT output is generation and passes. Measured on this machine's
#      transcripts (2026-09-25): of 944 commands that matched checks 1 and 2,
#      798 were read-modify-write edits and 144 wrote derived output (/tmp
#      dumps, staged copies, generated docs). An edit that reaches the same
#      file through two different expressions is a known accepted miss.
#
# The two written-then-run halves run the same check 2 + check 3 on the body
# or the file's content, and only when the inline checks did not already
# block (an inline PASS falls through to them: an inline script's body is
# part of the command text check 3 inspects, but a script file's content in
# the same command is not):
#
#   A. same command: a heredoc or redirect writes a script file ending in
#      .py/.mjs/.js/.cjs/.pl — the shapes `cat > P <<H`, `cat <<H > P`,
#      `tee P <<H`, or a plain `> P` on a heredoc line — and an interpreter
#      (python/python3/python3.N/node/perl) later in the command runs that
#      same path P. Checks 2+3 run on the heredoc BODY, not the whole
#      command.
#   B. later command: reached on an inline PASS or when check 1 did not
#      match (an inline BLOCK exits before the halves run), the command
#      runs an interpreter whose first non-option argument starts with
#      /tmp or $TMPDIR (the literal, or this process's expanded TMPDIR)
#      and ends in a listed extension. The file is read from disk and
#      checks 2+3 run on its content; the read reaches python on an fd,
#      never through argv or env. Files missing, unreadable, or over
#      262144 bytes are skipped silently (fail-open). The cap bounds the
#      python-side work only; the fd handoff is what keeps the 128 KiB
#      MAX_ARG_STRLEN exec limit documented at the check-3 comment below
#      from ever applying.
#
# Scratch exemption (TASK-360): a block is dropped when EVERY edited target
# resolves, after realpath, strictly inside one of three roots: the job tmp
# dir ($CLAUDE_JOB_DIR/tmp), the session scratch dir ($SYG_SCRATCH_ROOT/<session
# id>, default /tmp/seyag-scratch-<uid>), or a Claude Code session scratchpad
# (<$SYG_HARNESS_SCRATCH_ROOT, default /tmp/claude-<uid>>/<a>/<b>/scratchpad/...).
# A target resolves only as a string literal, Path("<literal>") /
# pathlib.Path("<literal>"), or a bare name bound by exactly one literal
# assignment in the text; absolute literals only: relative, ~, $ and backtick
# paths (a literal $CLAUDE_JOB_DIR included), literals whose source text holds a
# backslash, reassigned names, a bare name in a text that also holds a def,
# lambda, function or => (a parameter may shadow it) and anything outside the
# roots keep the block (a mixed scratch + repo script blocks). The def/lambda/
# function/=> refusal scans the whole text, so those words in a path or comment
# also refuse (fail closed); a bare name resolves only when its every other
# occurrence is a detected read/write argument. Any session
# scratchpad under the per-user harness base qualifies, not only this
# session's: the harness directory name is not the session id, so it cannot
# be pinned.
# Set SYG_SCRATCH_EDIT_EXEMPT=0 to turn the exemption off. It judges the edited
# target, so it applies to the inline check and both halves alike.
#
# Accepted misses: script files under the session scratch dir (only /tmp and
# $TMPDIR are checked); unlisted extensions (.sh, .rb, ...); a write-then-run
# split across two commands where the written file sits outside /tmp/$TMPDIR;
# an interpreter run of the written path before the heredoc writes it; a
# quoted script path in the interpreter run (the path is matched after
# whitespace-stripping only). Half A's producer check takes cat/tee at its
# word: a cat WITH file arguments (cat f > P <<H) never consumes the heredoc,
# yet the body is still what gets judged — a false-block risk in a shape
# nobody writes.
#
# Checks 1 and 2 are `grep -P` (PCRE), so the common case never spawns python;
# check 3 and the halves run python only when their cheap pre-filter greps
# match. Fail-open on any internal error (grep -P or python3 unavailable,
# empty input, etc.) — a broken gate must not block real work. Checks 1 and 3
# are linear-time (a 200 KB command costs milliseconds; before, a long space,
# dotted or other whitespace run stalled it).
#
# Bypass for deliberate bulk generation:
#
#   SYG_ALLOW_HEREDOC_EDIT=1 <command>
#   SYG_ALLOW_HEREDOC_EDIT=1; <command>
#   export SYG_ALLOW_HEREDOC_EDIT=1; <command>
#
# (each in the older legacy TZUROT_ALLOW_HEREDOC_EDIT=1 spelling too, still
# accepted for source-project compatibility — kept literal: the config-reference
# scanner greps this file for each knobs.tsv name). It is checked before
# everything, so it covers the inline shape and both written-then-run halves.
#
# Fixture check: run hooks/python-heredoc-edit-guard.probe.sh after
# ANY edit to this hook.

set -uo pipefail

INPUT=$(cat)

# One jq for both fields (no extra spawn on the common path); the session id
# only feeds the scratch-dir exemption in the check module.
{ IFS= read -r TOOL_NAME; IFS= read -r SID; } < <(jq -r '(.tool_name // ""), (.session_id // "")' <<<"$INPUT" 2>/dev/null) || true
TOOL_NAME=${TOOL_NAME:-}
SID=${SID:-}
[ "$TOOL_NAME" != "Bash" ] && exit 0

GUARD_CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -z "$GUARD_CMD" ] && exit 0

# Anchored to a statement position (start of string, or after whitespace,
# `;`, `&`, `|`; an `export ` prefix is covered by that anchor, matching the
# space after `export`), and followed by whitespace, `;`, `&`, `|` or end of
# string — a quote- or punctuation-adjacent
# mention of the literal cannot bypass. (TASK-330: the statement forms a shell
# session naturally writes — `VAR=1;` / `export VAR=1;` — were still blocked.)
# A prose mention with whitespace on both sides still can, as does a string
# quoting the full `export VAR=1;` statement (the space after `export `
# anchors the name). ERE could close these by anchoring the whole statement
# prefix (leading context plus any VAR=value words before the name), but
# that false-blocks deliberate bypasses carrying other prefixes (env, then,
# subshells, bare multi-line statements) — a trade this gate declines; it
# narrows rather than closes.
BYPASS_RE='(^|[[:space:];&|])(SYG|TZUROT)_ALLOW_HEREDOC_EDIT=1($|[[:space:];&|])'
if [[ "$GUARD_CMD" =~ $BYPASS_RE ]]; then
  exit 0
fi

# `grep -P` failing for a reason OTHER than "no match" (e.g. PCRE support
# missing) must not be mistaken for "no match" — capture the exit status
# rather than relying on `&&`/`||` short-circuiting alone.
# Interpreter options may sit between the name and the inline-script marker
# (`python3 -I -c`, `python3 -X utf8 - <<E`, `node --no-warnings -e`). Each is
# consumed possessively and must end at whitespace (or `<<`), so `-Ic` still
# reaches the `-c` branch. At most 16 options are taken: that keeps a chain of
# interpreter names linear (grep retries from every `python`/`node`, and a
# value-taking option can swallow the next name). `-m` is deliberately not an
# option. Accepted misses: an inline marker after `--` or after more than 16
# options, and a node option outside the listed value-takers whose value is a
# non-number separated by a space.
PY_OPTS='python(?:3(?:\.\d+t?)?)?(?:\s++(?:-[bBdEiIOPqRsSuvx]++(?=\s|<<)|-[XW]\s*+(?:(?!<<)\S)*+|--check-hash-based-pycs\s++\S++)){0,16}+'
NODE_NOT_EVAL='(?!-pe\b|-e\b|--eval\b|-p\b|--print\b)'
NODE_OPTS="node(?:\s++(?:(?:-r|--require|--import|--loader|--experimental-loader|-C|--conditions|--input-type|--env-file)\s++\S++|${NODE_NOT_EVAL}--?[\w-]++(?:=\S++|\s++\d++)?(?=\s))){0,16}+"
INTERP_RE="${PY_OPTS}\s++(?:-[bBdEiIOPqRsSuvx]*c\b|-(?:\s|$))|${PY_OPTS}\s*+(?:-\s*+)?<<|${NODE_OPTS}\s++(?:-pe|-e|--eval|-p|--print)\b"

# Interpreter names and script extensions for the written-then-run halves
# (word-boundary name match, never part of a longer word).
SCRIPT_NAME_RE='(?<![\w.])(python3(?:\.\d+t?)?|python|node|perl)(?![\w.])'
SCRIPT_EXT_RE='\.(py|mjs|js|cjs|pl)\b'

# TASK-438 cohort 3: checks 2+3, the scratch exemption and both written-then-
# run halves moved to lib/checks/python-heredoc-edit-guard.py, behind the
# shared cli_runner — one check() there folds the old inline interpreter and
# the TWOSTEP_HELPER. The wrapper keeps the jq reads, the bypass and the
# cheap prefilters below; the common command still pays no python, and only
# a command one of the prefilters fires on execs the module (which re-checks
# everything itself, so event bundles judge the same shapes).
grep -Pq "$INTERP_RE" <<<"$GUARD_CMD" 2>/dev/null
INTERP_RC=$?

HOOK_DIR="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")" >/dev/null && pwd)"
exec_module() {
  # The captured INPUT is re-fed on stdin (the read above consumed the
  # payload); the herestring appends one newline, which the JSON parser
  # ignores. Bytecode: SYG_PY_CACHE_ARG per run.sh, -B on a direct run.
  exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/python-heredoc-edit-guard <<<"$INPUT"
}
if [ "$INTERP_RC" -eq 0 ]; then
  # An inline BLOCK ends the check; an inline PASS falls through to the
  # module too, where the two written-then-run halves still run (its script
  # file's content is not part of the command text).
  exec_module
fi

# Half A pre-filter: a heredoc/redirect writing a script file with a listed
# extension, and an interpreter later in the command.
if grep -qF -- '<<' <<<"$GUARD_CMD" 2>/dev/null \
   && grep -Pq "$SCRIPT_NAME_RE" <<<"$GUARD_CMD" 2>/dev/null \
   && grep -Pq "$SCRIPT_EXT_RE" <<<"$GUARD_CMD" 2>/dev/null; then
  exec_module
fi

# Half B pre-filter: an interpreter argument pointing at a /tmp, $TMPDIR or
# ${TMPDIR} (or the process's expanded TMPDIR) script file.
if grep -Pq "$SCRIPT_NAME_RE" <<<"$GUARD_CMD" 2>/dev/null \
   && grep -qF -e '/tmp' -e '$TMPDIR' -e '${TMPDIR}' ${TMPDIR:+-e "$TMPDIR"} <<<"$GUARD_CMD" 2>/dev/null \
   && grep -Pq "$SCRIPT_EXT_RE" <<<"$GUARD_CMD" 2>/dev/null; then
  exec_module
fi

exit 0
