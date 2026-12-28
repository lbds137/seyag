#!/usr/bin/env bash
# PreToolUse hook (matcher: Bash): block a `$?` read that gets a filter's
# status while its label names the command upstream of the pipe.
# Component `pipe-status`, on by default; `SYG_DISABLE=pipe-status` turns it off.
#
# WHY:
#   With pipefail off (the tool shell's default), `$?` after `cmd | filter` is
#   the FILTER's status. `build | tail -3; echo build-exit=$?` prints 0 for a
#   failed build.
#
# THE RULE (judged by `hooks/lib/checks/pipe-status-guard.py`). Blocks (exit 2,
# stderr) when all of these hold:
#   1. A pipeline's LAST stage is one of the grep family (`[a-z]*grep`), head,
#      tail, sed, awk, sort, wc, tee, cut, uniq, jq, keep-tail. Redirections and
#      `|&` are fine.
#   2. `;` or a newline follows it, and the IMMEDIATELY next statement reads
#      `$?` or `${?}`: echo, printf, `var=$?` (also local/declare/typeset/
#      export/readonly), `[`, `[[`, `test`, `((`. Blank and comment lines are
#      not statements, and a line holding only `then`, `do`, `else`, `{`, `if`,
#      `elif`, `while` or `until` is read past. `&&`/`||` consumers are
#      lossy-pipe-guard's.
#   3. pipefail is not set: no statement-leading `set -o pipefail` (or `set
#      -euo pipefail` and the like) before the pipeline. A later `set`, a
#      `set +o pipefail` after it, one inside a subshell or a function body
#      (`f() {`, `function f {`), or a mention in quotes, echo arguments or a
#      comment does not count. A case pattern's `)` closes no subshell.
#
# PASSES: a final grep with -c or -q (bundled too, and --count/--quiet/
# --silent; the value of another option is not a flag); any command that reads
# PIPESTATUS; pipes inside `$( )`, backticks
# or `<( )`; a statement between the pipeline and the read; a single-quoted or
# escaped `$?`; heredoc bodies, comments and quoted pipes; a substitution
# expanded before the `$?` in the same statement (it replaces the status).
#
# KNOWN GAPS (shapes that pass although `$?` may be a filter's status):
#   - a group as the pipeline: `(a | tail); echo $?`, `{ a | tail; }; echo $?`;
#   - a closer between the two: `done`, `fi`, `esac`, `}`, `)`;
#   - a filter behind a runner or wrapper: `command tail`, `env`, `sudo tee`,
#     `xargs grep`, a quoted command name;
#   - other reads: `exit $?`, `return $?`, `case $? in`, `$?` as an argument of
#     any other command, in an array assignment, or only inside a substitution;
#   - a subshell as the next statement: `a | tail; (echo $?)`;
#   - pipelines inside a substitution, or inside a string run by `bash -c`,
#     `eval` or `ssh`;
#   - a function body that is not `{ }` or `( )` (`f() if ...; fi`): a `set`
#     inside it counts;
#   - an abbreviated grep long option (`--regex -c`): its value reads as a flag.
#
# KNOWN OVER-BLOCKS:
#   - a quoted `set -o "pipefail"` is not read as set;
#   - a `set -o pipefail` in a function that is then called does not count;
#   - `else` after a pipeline that ends a `then` branch: the `else` branch's
#     `$?` is not that pipeline's status, yet `a | tail; else echo $?` blocks.
#
# FAIL-OPEN:
#   Malformed JSON, a missing python3 or any internal error -> exit 0 with
#   nothing on stdout or stderr.
#
# Fixture check: run hooks/pipe-status-guard.probe.sh after ANY edit.

set -uo pipefail

INPUT=''
IFS= read -r -d '' INPUT || true

# Fast path on the raw payload: an ordinary call never spawns python.
case "$INPUT" in
  *'|'*) ;;
  *) exit 0 ;;
esac
case "$INPUT" in
  *'$?'* | *'${?}'*) ;;
  *) exit 0 ;;
esac

command -v python3 >/dev/null 2>&1 || exit 0
HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/pipe-status-guard <<<"$INPUT"
