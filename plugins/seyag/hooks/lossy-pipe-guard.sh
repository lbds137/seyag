#!/bin/bash
# PreToolUse hook (matcher: Bash): block commands whose output MUST be read
# whole from being piped into something that discards part of it. Ported from
# the source project's .claude/hooks/lossy-pipe-guard.sh. Five rules today, each a
# (target, lossy-stage) pair (rule 5 adds a status-consumed condition):
#
#   1. git commit/push  ×  tail|head|grep|sed|awk
#      The shape that repeatedly swallowed hook rejections (commitlint,
#      pre-push gate) and let dead commits flow into "Everything up-to-date"
#      pushes or empty-branch PRs. ANY filter blocks: the output is short when
#      it works and essential when it doesn't, so there is nothing to select.
#      The target widens: the project-listed state-changing command words in
#      SYG_LOSSY_PIPE_STATE_CMDS (see STATE COMMANDS below) get the same
#      treatment — same ANY-filter lossy set, same reasoning.
#
#   2. gh READ commands  ×  head|tail|sed (any sed, not only -n windowing)
#      `gh pr checks 2000 | tail -30` cut a red `lint` row off the TOP of the
#      list and a failing release PR was reported as green. Only TRUNCATION
#      blocks here — grep/awk/jq stay allowed, and that asymmetry is the whole
#      design (see the two filter sets below).
#
#   3. check-suite commands  ×  head|tail|sed (rule name `suite`, toggle
#      SYG_LOSSY_PIPE_SUITES=0 disables the family; default on)
#      A test or probe suite (`run-probes`, `*.probe.sh`, `pytest`, `vitest`,
#      `jest`, `cargo test`, `go test`) invoked at the start of a stage (or
#      behind an env/runner prefix) and piped into `head`/`tail`/`sed` masks
#      earlier failing rows the same way. Mentions in argument position
#      (`wc -l x.probe.sh | tail`, `cat pytest.ini | head`) stay allowed.
#      Accepted false negatives: a quoted script path (`bash "tests/run-probes.sh"
#      | tail`) collapses to `bash S` under `strip_quoted` before `SUITE_TARGET`
#      runs and is missed; bare-target runners (`npm test`, `yarn test`,
#      `pnpm test`, `make test`) and `nice`/`sudo` prefixes are also not matched.
#      A stage that names a flag-honouring runner (pytest, vitest, jest,
#      run-probes, cargo test, go test) with `--help`, `-h` or `--version` is a
#      flag read, not a run, and stays allowed. A `.probe.sh` script runs in
#      full whatever its arguments, so it is never exempt; a suite carried by
#      a substitution span is not exempt unless the stage itself also names a
#      flag runner with the flag (`pytest --version $(bash a.probe.sh) | head`
#      stays allowed: the span's output becomes arguments, not piped text).
#
#   4. long-job runner run  ×  tail|head|grep|sed|awk (rule name `job`,
#      toggle SYG_LOSSY_PIPE_JOBS=0 disables the family; default on)
#      A long-job runner's `run` verb (`long-job`, or the basename of
#      SYG_LONG_JOB_CMD's first word) prints its refusals BEFORE the job
#      starts; a filter can drop that line, and "no output" reads as
#      "running fine".
#
#   5. gate command  ×  tail|head|grep|sed|awk, status consumed (rule name
#      `gate`, toggle SYG_LOSSY_PIPE_GATES=0 disables the family; default on)
#      A GATE is a command whose exit code is the verdict (a memory, load or
#      usage gate). Without `pipefail`, `<gate> | tail -1 && <launch>` hands
#      `&&` the FILTER's exit code (0), so the launch runs past a gate STOP.
#      Targets: the command words in SYG_LOSSY_PIPE_GATE_CMDS (whitespace
#      separated, matched like the STATE_CMDS tokens above: exact command word,
#      case-insensitive, not preceded or followed by `-` or a word character).
#      UNSET means the plugin's own gate bins, `mem-gate load-gate gate-run
#      claude-usage`; SET-BUT-EMPTY means no gate tokens (family inert).
#      `claude-usage --ok` is its gate form; a non-`--ok` `claude-usage` piped
#      into a filter inside a chain is an ACCEPTED over-block.
#      Blocks ONLY when the pipeline's exit status is consumed: the pipeline
#      is followed by `&&` or `||`, or it is the last pipeline of a bare brace
#      group so followed (`{ <gate> | tail -1; } && cmd`), or it is the
#      condition of `if`/`elif`/`while`/`until` (first word, optionally after
#      `!`; `if { <gate> | grep -q ok; }; then` counts too). A piped
#      gate whose segment ends at `;`, a newline or the end of the command
#      feeds nothing and passes; so does one that is only PRECEDED by `&&`.
#      Exempt when `set -o pipefail` (also `set -euo pipefail`, `set -o errexit
#      -o pipefail`, any `set -<letters>o pipefail`) appears in the command
#      text BEFORE the pipeline; pipefail set after it does not help.
#      Known gaps: a gate pipeline INSIDE a substitution
#      (`x=$(<gate> | tail) && cmd`) is out of scope (the rule reads the outer
#      command only), and shapes that read `$?` after a pipe are not this
#      rule's but pipe-status-guard's, and a brace group with a redirect
#      after the closer (`{ <gate> | tail -1; } > out && cmd`) is not read as
#      consumed, and
#      nested groups or `fi && cmd` after a gate condition are not followed
#      to their consumer. A path-qualified gate (`./bin/mem-gate`) is a
#      target. `<gate> | grep -c x || true` is exempt (a deliberate advisory
#      read), but `|| true && cmd` still consumes the status. A newline right
#      after a pipe joins the next line to the pipeline. A one-character gate
#      token would over-match the quote placeholder `S`, as for STATE_CMDS:
#      never list one.
#
#      Sub-check (rule name `gate-discard`, implemented in
#      `lib/gate_discard.py`; toggle SYG_LOSSY_PIPE_GATE_DISCARDS=0 disables
#      only it, and SYG_LOSSY_PIPE_GATES=0 disables both): a gate whose
#      verdict `;` or a newline throws away before a LAUNCH. `<gate> | tail -1;
#      <launch>` and `<gate>; <launch>` run the launch whatever the gate said.
#      Blocks when a listed gate is the first word of a stage in a segment
#      whose and-or list (segments joined by `&&`/`||`) ends at `;`/newline
#      (not an `if`/`while` condition, at the top level or first in a `then`/
#      `do`/`else` body; not the last statement of a group
#      whose closer feeds `&&`/`||`) and a LATER segment is a launch: a
#      suite or long-job run (the same recognizers as rules 3
#      and 4, used whether or not those families are on), or a command word in
#      SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS (whitespace separated, matched like the
#      gate tokens; UNSET or SET-BUT-EMPTY adds none, so a machine lists its
#      own launchers there; a listed word followed by status, wait, results,
#      list, show, log, logs, help, --help, -h or --version only reads and is no
#      launch; `--help`, `-h` or `--version` in the launch's own pipe stage
#      before `--` also exempts suite flag-runners and long-job run, never
#      `.probe.sh`). `<gate> && echo ok; <launch>` and `<gate> || true;
#      <launch>` block: the verdict guards only the list. Exempt: a `||` in
#      the list followed by `exit`/`return` (`<gate> || exit 1; <launch>`)
#      or by a `{ ...; exit 1; }` group holding one (a `( ... )` subshell
#      does not count: its exit leaves the outer shell running; groups are
#      read one level deep), or a launch right after a `&&` inside the list
#      (`<gate> && <launch>`;
#      a launch after `||` runs on a STOP and blocks; a launch AFTER the
#      list is still checked); a status read between the gate and the launch:
#      `rc=$?`, or `$?` inside `[ ]`, `[[ ]]`, `test` or `(( ))`
#      (`<gate>; rc=$?; [ $rc -eq 0 ] && <launch>`), while `echo $?` only
#      prints it; after a PIPED gate `$?` is the filter's, so only PIPESTATUS
#      counts; `set -e` (`-o errexit`) before a gate that is the WHOLE list
#      and not `!`-negated (errexit does not fire inside `&&`/`||`),
#      unpiped, or piped with `set -o pipefail` too (set text read as for
#      pipefail above, same gap). A wait loop that can run out of tries
#      (bounded `for`, counted `while`/`until`, compound gate condition, or
#      `break` out of the loop body) blocks before a post-loop launch unless
#      the body exits/returns outside the gate's success arm, or the post-loop
#      exits/returns, test-guards the launch (`[ ... ] && <launch>` /
#      `if [ ... ]; then <launch>; fi`), or runs a fresh matching gate.
#      Strictly unbounded `while ! <gate>` / `until <gate>` (single unpiped
#      condition, or piped with `pipefail`, and no `break` out of the loop)
#      passes. A segment's leading `!` and `if`/`elif`/`while`/`until`/`then`/
#      `do` are stripped before it is read, so a launch in a loop body counts
#      and `if [ $? -ne 0 ]` is a test; so is a gate in such a body. A quoted
#      `"$?"` is unquoted first.
#      Known gaps: a launch inside a substitution; textual errexit/pipefail
#      (a later `set +e` is not followed); a launch word not listed; a later
#      re-run of the gate (`gate; gate && launch`) still blocks (over-block);
#      a capture with no later test of it (`rc=$?; <launch>`)
#      counts as honouring; a gate or launch behind `sudo`/`env`/`time`
#      is not recognised; a heredoc-fed gate followed by a newline launch
#      has no segment boundary (the heredoc rejoin glues them); bounded-loop
#      body/post-loop exit and test guards are syntactic (any unparenthesized
#      `exit`/`return` or test command, not symbolically tied to a gate flag).
#
# Background: the seyag rules (rules/core.md § Lossy steps are for known
# output shapes) name grep/head/tail/sed pipes as the lossy steps that turn a
# failure into "no data". A prose rule relies on agent attention across
# sessions; after repeated recurrences the correction moved here, where the
# trigger is deterministic (rules/core.md § Fix recurring failures
# structurally).
#
# gh WRAPPERS. By default rule 2 recognises plain `gh` only. A project that
# routes gh reads through its own wrapper commands opts them in with
#
#   SYG_LOSSY_PIPE_GH_WRAPPERS="gh:pr-info gh:ci-gate"
#
# a whitespace-separated list of wrapper command TOKENS. Each token is matched
# exactly as one command word (case-insensitive, not preceded or followed by
# `-` or a word character), not as a glob: `gh:pr-info` does not also cover
# `gh:pr-edit`. List READ commands only — a write wrapper's output is a
# confirmation line with no rows that could hide a failure, so listing one only
# adds friction. Unset or empty means plain `gh` alone. (The source-project original
# hard-coded six `pnpm ops gh:…` read wrappers: gh:pr-all gh:pr-comments
# gh:pr-conversation gh:pr-info gh:pr-reviews gh:ci-gate.) A wrapper that is
# not listed is simply not a rule-2 target, so its truncated output passes.
#
# STATE COMMANDS. Rule 1's git coverage is fixed; a project whose OTHER
# state-changing CLIs get piped through filters opts them in with
#
#   SYG_LOSSY_PIPE_STATE_CMDS="stamp-cli db:seed"
#
# a whitespace-separated list of command WORDS (separated by spaces, tabs, or
# newlines — the same separators the fast path splits on; any other character,
# a non-breaking space included, joins entries into one dead token that matches
# nothing — pinned by the probe), each matched exactly as one command word
# anywhere in the target's pipeline stage (case-insensitive, not preceded or
# followed by `-` or a word character), like the gh wrapper tokens above.
# A listed word piped into ANY filter (rule 1's lossy set) blocks.
# One word per entry: a two-word entry parses as two tokens and a bare
# subcommand word (`apply`) over-blocks far beyond the tool meant, so a tool
# mixing read and write subcommands cannot be listed whole — list a wholly
# mutating wrapper-style token instead, or leave the tool out. The match is
# textual, not shell parsing: `stamp-cli.log` matches the token `stamp-cli`
# (`.` is not a boundary), a QUOTED `"stamp-cli"` spelling is inert data (the
# quote strip erases it before the scan), and the substitution-span scan is
# command-wide like every rule's.
# List STATE-CHANGING words only: a read-only command is simply not listed and
# its filtered output passes. Unset or empty means the widening is off and only
# `git commit`/`git push` block. Why: a state-changing CLI's usage error or
# refusal piped through a filter reads as success — observed (TASK-328): a
# config-stamping CLI piped through `tail -1` hid an unknown-argument error
# and the caller hand-edited the file the tool owns, the exact drift the tool
# exists to prevent.
#
# Accepted over-block: a listed token in UNQUOTED prose beside a filtered
# pipeline blocks (`echo run db:seed then verify | tail`); a QUOTED mention is
# inert data and passes. The cost is one re-run without the pipe. DRIFT RISK,
# the same one the wrapper list carries: nothing ties the variable to the
# project's actual tool registry, so a new state-changing CLI is unprotected
# until the project lists it.
#
# Never list a ONE-CHARACTER command word: the quote strip collapses every
# quoted argument to the placeholder letter `S`, which a one-letter token then
# matches — `s` listed plus `echo "notes" | tail` would block every quoted
# piped command (pinned as accepted behaviour). Tokens match case-insensitively;
# spell them as invoked — the fast path keys on the literal spelling, so exotic
# case variants of non-ASCII names can slip past it, the same accepted
# fast-path caveat the wrapper list carries.
#
# No bypass token: to run a filtered commit/push, a filtered listed state
# command, or a truncated gh read on purpose, drop the pipe, or select with a
# predicate as the block message says.
#
# Scope is deliberately narrow: only a PIPE attached to the TARGET's own
# pipeline segment or to a loop (`for`/`while`/`until`/`select ... done |
# <filter>`) holding a target in its body blocks; suite and long-job runners
# behind leading compound keywords (`do`/`then`/`else`/`if`/`elif`/`while`/
# `until`/`{`/`(`/ `!`) are matched. `&&` chaining, heredoc -m bodies,
# redirections, and pipes on other segments of a compound command all pass
# through. Remaining group-level gaps not matched at a closer: `{ ...; } |
# <filter>`, `if ...; fi | <filter>`, multi-segment `( ...; ) | <filter>`,
# and `time for ...; done | <filter>`. Accepted over-block: body or
# `while`-condition stages whose output is consumed by an inner pipe
# (`while gh pr view 1 | grep -q open; do ...; done | tail`) still count
# toward a loop-level pipe.
#
# KNOWN GAP, threat-model boundary: an escaped TARGET name defeats the raw
# bash pre-filter before python ever runs. The scanner now unescapes correctly,
# so an escaped FILTER name is caught — but the pre-filter globs raw text for
# `git`...`commit`, and a deliberately obfuscated spelling of the target does
# not contain it. Closing that would mean unescaping before the glob, which is
# precisely the work the pre-filter exists to avoid on every Bash call.
#
# Accepted because the threat model is habitual command shapes — the pipe an
# agent reaches for out of muscle memory — not an adversary. Nobody writes an
# escaped command name by accident.
#
# KNOWN GAP, named rather than hidden: `awk "NR<=5"` truncates a gh read exactly
# as `head -5` does, and is not blocked. See the TRUNCATORS comment for why
# blocking awk is worse than the gap it would close. Nested substitution
# interiors are scanned up to `MAX_WRAPPER_DEPTH` (past the cap they are scanned
# unblanked), and `bash -c` command strings are not parsed.
#
# Subshells and the stage split: an UNQUOTED substitution carrying its own
# pipe (`git commit -m $(echo x | head -1) | cat`) once read as three stages,
# the middle one led by a filter, and false-blocked; the span-interior
# blanking before the split removed that split, and the interior scan in the module
# now assesses the inner pipeline on its own. Heredoc bodies never reach this
# split in any spelling; a quoted subshell is absorbed by the quote strip.
#
# BOTH RULES also scan COMMAND SUBSTITUTIONS for their target, because the quote
# strip erases a `$(…)`/backtick span nested inside a quoted argument while
# bash still runs it. That scan is command-wide rather than per-stage — its
# accepted over-block is spelled out at SPAN_CARRIES_GIT_TARGET in
# lib/checks/lossy-pipe-guard.py.
#
# This guard buys these two classes, NOT the general pattern. A `sed -n '18,40p'`
# on a source file and a grep scoped to two named files both hid information in
# the same session and neither is reachable from here — that class belongs to
# the rule text (rules/core.md § Lossy steps are for known output shapes),
# not to this hook. Do not read a green run as "the class is covered."
#
# THE REWRITE (SYG_LOSSY_PIPE_REWRITE=1, off by default: a permission allowlist
# without `keep-tail` refuses the rewritten command). A block by rule git, gh,
# suite or job still exits 2 with its banner, and ALSO prints on stdout
#   {"hookSpecificOutput":{"hookEventName":"PreToolUse","updatedInput":{…}}}
# the whole tool_input with only the `tail -N`/`head -N` words of one last
# stage changed to `keep-tail N`/`keep-tail --head N` (bin/keep-tail: the same
# lines, and the full output in a private file). Only run.sh's event merge
# turns that into a rewrite, when no other hook blocks, asks or rewrites; run
# directly, by an older run.sh or under agy, the exit 2 blocks as before.
# Still blocked, with stdout empty: rules gate, gate-discard and state; a
# status fed to `&&`, `||` or a condition; `&`, a redirect or a further pipe
# after the stage; any other tail/head form (`-n +5`, `-f`, `-c`) or filter;
# a pipe inside a group, substitution, loop, function or `exec`; two guilty
# pipelines; a clobber `>|`; an unclosed quote or heredoc;
# a command that sets PATH (the helper may not be found); `keep-tail` not on
# the hook's PATH; a NUL or a lone surrogate in the input; more than 8
# candidate stages or 100000 characters. Known limit: a file the command
# sources (`. ./env.sh`) that replaces PATH is not seen.
#
# Fail-open on any internal error (jq or python3 unavailable, the shared lib
# failing to import, malformed input) — a broken gate must not block real work.
# An error while building the rewrite keeps the plain block.
#
# Fixture check: run hooks/lossy-pipe-guard.probe.sh after ANY edit to this
# hook.

set -uo pipefail

# The pre-filters below are the fast path, and a case-sensitive one is a hole in
# its own right: `GIT COMMIT … | tail` would exit here before the tokenizer ever
# ran, so making only the python regexes case-insensitive would fix nothing.
# FILE-GLOBAL, and there is no reset below — every `case` and `[[ ]]` in the
# rest of this script inherits case-insensitive matching. The pre-filters rely
# on it on purpose, including the wrapper-token `[[ == ]]` in mentions_target
# (listed wrappers match case-insensitively, as the python side does); the
# verdict checks at the end compare fixed lowercase strings the python side
# prints, so case cannot change them. But a later contributor adding a `case`
# on a filename, branch, or extension would silently get case-insensitive
# behaviour without anything at the new site saying so. If you add one and want
# exact matching, `shopt -u nocasematch` around it — do not assume the default.
shopt -s nocasematch

INPUT=$(cat)

# Raw-payload pre-check, BEFORE the two jq forks: this runs PreToolUse on every
# Bash call, and the jq pair dominates the cost — 22.35ms -> 9.02ms per call
# (measured on the original, 100 runs against a non-git payload) — so the
# decoded short-circuit below was saving the python spawn but not the forks.
#
# It can only OVER-match: JSON escaping leaves ASCII letters alone and `|` is
# not an escaped character, so anything the decoded checks would accept is still
# present in the raw payload. Verified against a REAL Claude Code payload rather
# than only jq-built fixtures — a live `git push … | tail` was blocked through
# this pre-check, which requires both the pipe and the git/push tokens to have
# been literal in the raw stdin.
#
# The `|` pattern is quoted — unquoted it would be read as case-alternation
# rather than a literal pipe, matching everything and silently deleting the
# speedup while leaving every verdict unchanged.
# A pipe-less `;`/newline chain also gets past this check (a newline is the
# two characters backslash-n in the raw JSON): rule 5's gate-discard sub-check
# needs no pipe. mentions_gate below then keeps it from reaching the jq forks
# unless a listed gate word is present.
case "$INPUT" in
  *"|"* | *";"* | *'\n'*) ;;
  *) exit 0 ;;
esac
# The gh alternatives allow anything between `gh` and its subcommand, because
# global flags legitimately sit there (`gh --repo owner/name pr checks`). An
# adjacency-only spelling (`*"gh pr "*`) short-circuited those commands here,
# BEFORE the tokenizer could see them — so tightening the python regex alone
# left the bypass fully open. A pre-filter is a second gate, and it has to be
# widened in the same change.
#
# The cost of the looser globs is a python spawn on prose that happens to
# contain both fragments ("walk through the process") AND a pipe. Rare, and it
# ends in exit 0.
#
# The opted-in gh wrapper tokens (SYG_LOSSY_PIPE_GH_WRAPPERS, see the
# header) are a third gate input: a wrapper need not contain `gh` followed by
# pr/run/api at all, so each listed token is also accepted here and below.
# `read -d ''` takes the whole value, newlines included, rather than its first
# line; it returns 1 at end of input, which is expected, hence `|| true`.
# The raw-payload check sees JSON, so a token containing `"` or `\` would be
# missed there; real wrapper names contain neither.
GH_WRAPPERS=()
read -r -d '' -a GH_WRAPPERS <<<"${SYG_LOSSY_PIPE_GH_WRAPPERS:-}" || true

STATE_CMDS=()
read -r -d '' -a STATE_CMDS <<<"${SYG_LOSSY_PIPE_STATE_CMDS:-}" || true

# Rule 5's gate tokens. `-` (not `:-`) so a SET-BUT-EMPTY knob means "no gate
# tokens" while UNSET falls back to the plugin's own gate bins.
GATE_CMDS=()
read -r -d '' -a GATE_CMDS <<<"${SYG_LOSSY_PIPE_GATE_CMDS-mem-gate load-gate gate-run claude-usage}" || true

mentions_gate() { # <text> — 0 when the text names a listed gate word
  [ "${SYG_LOSSY_PIPE_GATES:-1}" != "0" ] || return 1
  local s
  for s in "${GATE_CMDS[@]}"; do
    [[ "$1" == *"$s"* ]] && return 0
  done
  return 1
}

mentions_target() { # <text> — 0 when the text could carry a rule's target
  case "$1" in
    *git*commit*|*git*push*|*gh*pr*|*gh*run*|*gh*api*) return 0 ;;
  esac
  if [ "${SYG_LOSSY_PIPE_SUITES:-1}" != "0" ]; then
    case "$1" in
      *run-probes*|*.probe.sh*|*pytest*|*vitest*|*jest*|*"cargo test"*|*"go test"*) return 0 ;;
    esac
  fi
  if [ "${SYG_LOSSY_PIPE_JOBS:-1}" != "0" ]; then
    case "$1" in
      *long-job*) return 0 ;;
    esac
    # The runner alias: the FIRST word of SYG_LONG_JOB_CMD, basename only —
    # the same name the python side's runner set builds. Pure parameter
    # expansion, no fork: this is the PreToolUse hot path.
    local lj="${SYG_LONG_JOB_CMD:-}"
    lj="${lj#"${lj%%[![:space:]]*}"}"
    lj="${lj%%[[:space:]]*}"
    lj="${lj##*/}"
    [ -n "$lj" ] && case "$1" in *"$lj"*) return 0 ;; esac
  fi
  local w
  for w in "${GH_WRAPPERS[@]}"; do
    [[ "$1" == *"$w"* ]] && return 0
  done
  local s
  for s in "${STATE_CMDS[@]}"; do
    [[ "$1" == *"$s"* ]] && return 0
  done
  if [ "${SYG_LOSSY_PIPE_GATES:-1}" != "0" ]; then
    for s in "${GATE_CMDS[@]}"; do
      [[ "$1" == *"$s"* ]] && return 0
    done
  fi
  return 1
}

case "$INPUT" in
  *"|"*) mentions_target "$INPUT" || exit 0 ;;
  *) [ "${SYG_LOSSY_PIPE_GATE_DISCARDS:-1}" != "0" ] && mentions_gate "$INPUT" || exit 0 ;;
esac

TOOL_NAME=$(jq -r '.tool_name // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ "$TOOL_NAME" != "Bash" ] && exit 0

GUARD_CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -z "$GUARD_CMD" ] && exit 0

# Cheap bash-native short-circuit: the expensive structural scan only runs for
# commands that could possibly be guilty (a pipe AND a rule's target). Every
# other Bash call — the overwhelming majority — exits here without spawning
# python (sibling hooks set the same do-cheap-checks-first precedent).
case "$GUARD_CMD" in
  *\|*) mentions_target "$GUARD_CMD" || exit 0 ;;
  # No pipe: only the gate-discard check (rule 5 sub-check) can fire, and only
  # on a gate word in a `;`/newline chain.
  *\;* | *$'\n'*)
    [ "${SYG_LOSSY_PIPE_GATE_DISCARDS:-1}" != "0" ] && mentions_gate "$GUARD_CMD" || exit 0
    ;;
  *) exit 0 ;;
esac


# TASK-438 port: everything past the bash fast-path prefilters above — the
# structural scan and the seven block banners — lives in
# lib/checks/lossy-pipe-guard.py. This wrapper execs it (via
# lib/cli_runner.py) with the raw payload; the module reads its own fields
# with the jq-parity helpers in lib/json_fields.py and re-reads the
# SYG_LOSSY_PIPE_* / SYG_LONG_JOB_CMD knobs from the environment per call,
# the way the old fork re-read them per spawn.

HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Fail open like the other migrated wrappers (pr-monitor-reminder.sh,
# upstream-submission-guard.sh): no python3 on PATH exits 0 with the empty
# allow verdict the old inline heredoc produced, instead of the exec's 127.
command -v python3 >/dev/null 2>&1 || exit 0
exec python3 -I "${SYG_PY_CACHE_ARG:--B}" "$HOOK_DIR/lib/cli_runner.py" checks/lossy-pipe-guard <<<"$INPUT"
