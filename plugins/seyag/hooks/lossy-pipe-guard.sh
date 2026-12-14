#!/bin/bash
# PreToolUse hook (matcher: Bash): block commands whose output MUST be read
# whole from being piped into something that discards part of it. Ported from
# Tzurot's .claude/hooks/lossy-pipe-guard.sh. Five rules today, each a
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
#      rule's (TASK-387), and a brace group with a redirect after the closer
#      (`{ <gate> | tail -1; } > out && cmd`) is not read as consumed, and
#      nested groups or `fi && cmd` after a gate condition are not followed
#      to their consumer. A path-qualified gate (`./bin/mem-gate`) is a
#      target. `<gate> | grep -c x || true` is exempt (a deliberate advisory
#      read), but `|| true && cmd` still consumes the status. A newline right
#      after a pipe joins the next line to the pipeline. A one-character gate
#      token would over-match the quote placeholder `S`, as for STATE_CMDS:
#      never list one.
#
#      Sub-check (rule name `gate-discard`; toggle
#      SYG_LOSSY_PIPE_GATE_DISCARDS=0 disables only it, and
#      SYG_LOSSY_PIPE_GATES=0 disables both): a gate whose
#      verdict `;` or a newline throws away before a LAUNCH. `<gate> | tail -1;
#      <launch>` and `<gate>; <launch>` run the launch whatever the gate said.
#      Blocks when a listed gate is the first word of a stage in a segment
#      whose and-or list (segments joined by `&&`/`||`) ends at `;`/newline
#      (not an `if`/`while` condition, not the last statement of a group
#      whose closer feeds `&&`/`||`) and a LATER segment is a launch: a
#      suite or long-job run (the same recognizers as rules 3
#      and 4, used whether or not those families are on), or a command word in
#      SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS (whitespace separated, matched like the
#      gate tokens; UNSET or SET-BUT-EMPTY adds none, so a machine lists its
#      own launchers there). `<gate> && echo ok; <launch>` and `<gate> || true;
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
#      pipefail above, same gap). A segment's leading `!` and `if`/`elif`/
#      `while`/`until`/`then`/`do` are stripped before it is read, so a
#      launch in a loop body counts and `if [ $? -ne 0 ]` is a test; so
#      is a gate in such a body. A quoted `"$?"` is unquoted first.
#      Known gaps: a launch inside a substitution; textual errexit/pipefail
#      (a later `set +e` is not followed); a launch word not listed; a later
#      re-run of the gate (`gate; gate && launch`) still blocks (over-block);
#      a capture with no later test of it (`rc=$?; <launch>`)
#      counts as honouring; a gate or launch behind `sudo`/`env`/`time`
#      is not recognised; a heredoc-fed gate followed by a newline launch
#      has no segment boundary (the heredoc rejoin glues them).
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
# adds friction. Unset or empty means plain `gh` alone. (The Tzurot original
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
# pipeline segment blocks. `&&` chaining, heredoc -m bodies, redirections, and
# pipes on other segments of a compound command all pass through.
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
# blocking awk is worse than the gap it would close.
#
# Subshells and the stage split: an UNQUOTED substitution carrying its own
# pipe (`git commit -m $(echo x | head -1) | cat`) once read as three stages,
# the middle one led by a filter, and false-blocked; the span-interior
# blanking before the split removed that split, and the interior scan below
# now assesses the inner pipeline on its own. Heredoc bodies never reach this
# split in any spelling; a quoted subshell is absorbed by the quote strip.
#
# BOTH RULES also scan COMMAND SUBSTITUTIONS for their target, because the quote
# strip erases a `$(…)`/backtick span nested inside a quoted argument while
# bash still runs it. That scan is command-wide rather than per-stage — its
# accepted over-block is spelled out at SPAN_CARRIES_GIT_TARGET below.
#
# This guard buys these two classes, NOT the general pattern. A `sed -n '18,40p'`
# on a source file and a grep scoped to two named files both hid information in
# the same session and neither is reachable from here — that class belongs to
# the rule text (rules/core.md § Lossy steps are for known output shapes),
# not to this hook. Do not read a green run as "the class is covered."
#
# Fail-open on any internal error (jq or python3 unavailable, the shared lib
# failing to import, malformed input) — a broken gate must not block real work.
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

# Absolute path to the shared hook lib, resolved before the python spawn (and
# before any cd) so the import cannot depend on the caller's cwd.
HOOK_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib"

# Bytecode: python3 -I ignores PYTHONPYCACHEPREFIX, so run.sh hands the per-user
# cache prefix over as SYG_PY_CACHE_ARG (-Xpycache_prefix=...), and this import
# writes nothing into hooks/lib; a direct manual run falls back to -B (cache
# caveats: see run.sh).
# The command goes to python on fd 3, never through the environment: Linux caps
# one env string at 128 KiB (MAX_ARG_STRLEN), and python failing to exec would
# fail open.
VERDICT=$(HOOK_LIB="$HOOK_LIB" python3 -I "${SYG_PY_CACHE_ARG:--B}" 3<<<"$GUARD_CMD" << 'PYEOF'
import os
import re
import sys

# The quote scanner is shared with grep-escaped-dollar-guard.sh; see the
# module docstring for why it is one implementation rather than per-hook
# copies. An import failure exits
# non-zero, which the caller treats as allow (fail-open) — the probe is
# what catches a missing lib, not runtime.
sys.path.insert(0, os.environ["HOOK_LIB"])
from shell_quotes import (
    MAX_WRAPPER_DEPTH,
    heredoc_openers,
    span_overruns_quotes,
    strip_heredoc_bodies,
    strip_quoted,
    substitution_span_offsets,
    substitution_spans_matching,
)

cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
if not cmd:
    print("ok")
    raise SystemExit

# Kept before the substitutions below: one gh arm has to be decided from the
# UNSTRIPPED text (see GH_READ_TARGET).
raw_cmd = cmd

# A heredoc BODY is inert DATA, so it comes off the WHOLE command FIRST —
# before the quote strip and before the stage split, the same order
# substitution_spans_matching cleans a span in. The shared stripper is used
# rather than a local regex because it recognizes the BARE redirect form
# (`cat <<'TAG' | tail`) as well as the `$(cat <<'EOF' … EOF)` commit-message
# spelling. A local regex matching only the $(...) form left the bare form
# untouched, so each body line stayed its own pipeline segment and a line
# merely QUOTING an example command — a target token, a pipe and a filter
# together, exactly what an incident-documenting commit message contains
# — false-blocked. Pinned in both directions by the "prose inside a bare
# heredoc" and "the same text as a REAL command" cases in the probe.
cmd = strip_heredoc_bodies(cmd)

# The stripper preserves the opener line and the newlines around the removed
# body, so a heredoc-fed command stays a MULTI-LINE command and its trailing
# `) | tail` lands in a later chain segment than the target. Collapse the
# emptied heredoc back onto its opener line so the target and the truncator
# stay in one segment — pinned by the "heredoc message + real trailing tail"
# cases in the probe, which block only if this join happens. `include_spans=True`
# also returns openers inside backtick substitutions (`git push `: <<EOF …` | tail`),
# whose bodies `strip_heredoc_bodies` stripped inside the span.
#
# The opener half is the SHARED pattern rather than a second spelling of it.
# Re-typing it here dropped the `(?<!<)` here-string lookbehind the shared one
# carries, and a here-string followed on the next line by a piped command then
# joined into one segment and false-blocked — pinned by the "here-string is not
# a heredoc opener to rejoin" case in the probe, which exits 0 only while the
# lookbehind is inherited. Composing by string keeps ONE opener definition; the
# replacement keeps the WHOLE matched opener text (`group(0)`) plus a space,
# rather than rebuilding it from the pattern's groups: a rebuild from groups
# 1–3 dropped the rest of a partly quoted delimiter (`<<E"OF"` became `<<E`,
# `<<'E'OF` became `<<'E'`). Pinned by the `<<E"OF"` rejoin case in the probe.
#
# ACCEPTED OVER-BLOCK, and its boundary is wider than the two-heredoc shape that
# first surfaced it. The trailing `\n+\s*` matches whatever follows the emptied
# opener line, with no check that the text CONTINUES the same statement — so ANY
# heredoc whose opener line carries a target is glued onto the next line, and if
# that next line holds a lossy stage the two read as one pipeline and block,
# where bash runs them as separate statements and pipes the target into nothing.
# A single heredoc-fed commit followed by an unrelated filtered command is the
# base case; two SEQUENTIAL heredocs are one instance of the same class rather
# than its boundary, because the substitution is global and carries no state
# tying it to the heredoc just emptied. Pinned by BOTH the "single heredoc
# rejoins onto an unrelated following statement" and "back-to-back heredocs
# merge onto one scan line" cases in the probe. Left as-is: it fails toward
# over-blocking, the direction this file already accepts elsewhere (the
# `[a-z]*grep` family and the command-wide substitution span both over-match by
# design), and the cost is one re-run without the pipe against a bypass on the
# other side. Not free, though: commit-then-check is an ordinary command shape,
# so the narrowing that would remove the class — fire the rejoin only when the
# following text continues the statement, which for the `$(cat <<EOF … EOF) |
# tail` form means a remainder beginning with `)` — is real work with its own
# canary set, not a nicety.
_REJOIN_TAIL = re.compile(r"\n+\s*")
_rejoin_parts = []
_cursor = 0
for _m in heredoc_openers(cmd, bodies_stripped=True, include_spans=True):
    _tail = _REJOIN_TAIL.match(cmd, _m.end())
    if _tail:
        _rejoin_parts.append(cmd[_cursor : _m.end()])
        _rejoin_parts.append(" ")
        _cursor = _tail.end()
if _rejoin_parts:
    _rejoin_parts.append(cmd[_cursor:])
    cmd = "".join(_rejoin_parts)


# Blank terminated substitution-span interiors that sit outside single quotes
# (keep the `$( )`/backtick delimiters, replace interiors with a character
# that cannot be `|`, `&`, `;`, or a newline) so an inner newline or operator
# cannot invent a chain segment or stage boundary. Spans flagged inside single
# quotes (extracted only on `substitution_spans`'s fail-closed fallback path)
# or left unterminated stay in place so a `'use $(' … | tail # )` shape never
# erases a real outer pipe. The same protection covers the late-end arms of
# the quote-desync check: a quoted `(` can end a span late (the fallback
# re-extracts it terminated at the subshell `)`, outside single quotes), and
# an unbalanced interior quote means bash's parse continues past it — either
# way the span may overrun a real pipeline. The `#`/case desync arms are NOT
# gated on: they fire on a span that ended EARLY, and an early end leaves the
# remainder unblanked and visible to the stage scan. (A word-start `#` inside
# a span can no longer end it early at all — the lib's span walk skips
# comments — but a `case` pattern's `)` still can; that residual is the
# remaining early-end class.)
def _blank_spans(text):
    """(text with blankable span interiors replaced by `X`, those interiors).

    Interiors are returned for EVERY offset-located span outside single
    quotes, including the ones the gates below leave unblanked (unterminated,
    overlapping, quote-overrunning): the interior scan reads those as
    captured, which can only over-block."""
    parts = []
    interiors = []
    cursor = 0
    for start, end, in_single in substitution_span_offsets(text):
        if in_single or end is None or start < cursor:
            continue
        interiors.append(text[start:end])
        if span_overruns_quotes(text[start:end]):
            continue
        parts.append(text[cursor:start])
        parts.append("X")
        cursor = end
    if parts:
        parts.append(text[cursor:])
        return "".join(parts), interiors
    return text, interiors


cmd, _span_interiors = _blank_spans(cmd)

# Quote stripping is a single left-to-right SCAN, not a pair of regex passes:
# the two-pass version failed on ordinary English (an apostrophe in one
# argument pairing with one in a later argument, erasing the real pipe
# between them). Rationale, the measured repros, and the unterminated-quote
# failure direction all live in hooks/lib/shell_quotes.py.
# A quoted `"$?"` is a status read the quote strip would erase to the
# placeholder; unquote that one token first (gate-discard reads it).
cmd = re.sub(r'"(\$\?|\$\{\?\})"', r"\1", cmd)
scanned = strip_quoted(cmd)
if scanned is not None:
    cmd = scanned

# Normalize bash's `|&` shorthand (2>&1 |) so the splitter sees a plain pipe.
cmd = cmd.replace("|&", "|")
# A newline right after a pipe continues the pipeline (`git push |\n  tail`):
# join it, or the chain split below reads the filter as a separate command.
cmd = re.sub(r"\|[ \t]*\n", "| ", cmd)

# Split into chain segments (&&, ||, ;, newlines), then each segment into
# pipeline stages. A target stage with a lossy stage ANYWHERE downstream in
# the same pipeline blocks — `| cat | tail` must not defeat the guard, while
# pure pass-throughs (cat/tee) on their own stay allowed.

# Rule 1's lossy set: ANY filter. git commit/push output is short when it works
# and essential when it doesn't, so there is no legitimate reason to select
# from it.
# `[a-z]*grep` catches the family — egrep, fgrep, zgrep — which were slipping
# through as the same tool under another name. It also matches `pgrep`/`rgrep`,
# which do not filter piped stdin at all, so those over-block. Named here so a
# future reader debugging that false positive finds the reasoning rather than
# assuming a bug: over-blocking is the recoverable direction, and enumerating
# the real family exactly would drift as new spellings appear.
FILTERS = re.compile(r"(?i)^\s*(tail|head|[a-z]*grep|sed|awk)\b")

# Rule 2's lossy set: TRUNCATORS ONLY — and the difference from FILTERS is the
# entire design of this rule, not an oversight.
#
# head/tail discard by POSITION and cannot report what they dropped: the
# incident was a red `lint` row sitting at the TOP of a check list that
# `| tail -30` silently removed. grep/awk/jq select by PREDICATE, so their
# emptiness is itself an answer — and the CORRECT query for the same command,
# `gh pr checks N | awk -F'\t' '$2 != "pass"'`, is a filter whose whole purpose
# is to surface failures. A guard that fires on the correct query gets routed
# around, and a routed-around guard is worse than none.
#
# `sed` is blocked OUTRIGHT here, not only in its `-n` forms. The narrower rule
# rested on a claim that is simply false: "without -n, sed prints every line".
# `sed "5q"` quits after line 5 and is exactly `head -5`, with no -n anywhere.
#
# It cannot be distinguished by inspection either — the script is QUOTED, so by
# the time this regex runs the stage reads `sed S` and the program is gone. The
# choice is therefore block-all-sed or miss the truncating forms, and a
# substitution piped off a gh read is rare enough that over-blocking it costs
# one re-run.
#
# `awk` is NOT blocked, and that asymmetry is deliberate rather than an
# oversight. `awk "NR<=5"` truncates identically and is equally invisible — but
# blocking awk would block `awk -F'\t' '$2 != "pass"'`, the query this rule's
# own message RECOMMENDS. A guard that fires on the query it tells you to use
# is a guard people route around, which costs more than the gap. Named in the
# scope-honesty note in the header rather than papered over.
#
# The -n arm is deliberately loose about WHERE and HOW the flag is written.
# Requiring a standalone `-n` as the first token after `sed` missed every
# ordinary variant — `sed -ne '5,20p'` and `sed -rn ...` (a `\b` cannot fire
# mid-token, so the combined forms did not match at all) and `sed --posix -n`
# (the flag was not first). Those truncate identically, so matching only the
# tidiest spelling is a gap dressed as a rule.
#
# KNOWN OVER-BLOCK, accepted: `tail -n +5` prints from line 5 to the END and is
# not a positional cut, but TRUNCATORS matches on the command name and does not
# read arguments. Blocking it costs one re-run; teaching the guard to parse
# arguments to permit some `tail` invocations adds a bypass surface to buy back
# a rare convenience. Over-blocking is the recoverable direction.
TRUNCATORS = re.compile(r"(?i)^\s*(head|tail|sed)\b")
# Tolerate git global flags between `git` and the subcommand:
# -C <path>, -c k=v, --no-pager, --git-dir=..., etc.
# The trailing (?![-\w]) sits OUTSIDE the alternation so it guards both
# branches: a plain \b would also match the plumbing subcommands
# `git commit-tree` / `git commit-graph`, because `-` is a non-word
# character and so a word boundary exists right before it. Piping those
# through a filter swallows nothing this guard cares about. Guarding the
# push branch also kills a `git push-all` false positive.
#
# Python's \w is Unicode-aware, so an ASCII-only ([^-a-zA-Z0-9_]|$) boundary
# would agree with it on every real git invocation but not on a non-ASCII
# suffix (`git commit日本語`). Deliberately NOT re.ASCII: that
# flag narrows \s in the same pattern too, so a non-breaking space between
# `git` and `commit` would stop matching and the guard would MISS a real
# commit — failing open on a pasteable input to close a hypothetical one.
GIT_TARGET = re.compile(r"(?i)\bgit(?:\s+-+[^-\s]\S*(?:\s+[^-\s]\S*)?)*\s+(commit|push)(?![-\w])")

# BOTH RULES: the target hiding inside a command SUBSTITUTION. A `$(…)` or
# backtick span nested in a QUOTED argument is erased whole by the quote strip
# above while bash still executes it, so `echo "$(git commit -m x)" | tail`
# reached the stage scan as `echo S | tail` and matched no target. The same
# shape hides a gh READ from rule 2 — `echo "$(gh pr checks 2000)" | tail` — so
# BOTH targets get the scan, not just git (the gh flag is built with
# GH_READ_TARGET below, once it exists). The shared helper cleans each span
# exactly as the top-level scan cleans the command (heredoc bodies off the whole
# raw command first, then strip_quoted per span), so a quoted argument that
# merely MENTIONS a target — `$(gh pr comment --body "git push …") | tail` — is
# inert prose, not a false block. See substitution_spans_matching in
# lib/shell_quotes.py for the boundaries.
#
# COMMAND-WIDE, NOT PER-STAGE, and that is an accepted OVER-BLOCK rather than an
# oversight: substitution-span interiors are blanked before `strip_quoted` and
# the chain/stage split (and quoted spans collapse to `S`), while
# `substitution_spans_matching` scans `raw_cmd` as a whole without tying each
# span back to the segment or stage that carried it. The consequence is that a
# command holding BOTH a target-bearing substitution and any filtered pipeline
# blocks, even when the two are in different segments. Over-blocking costs one
# re-run without the pipe; the under-arm it replaces is a swallowed commit/push
# failure or a truncated gh read, which is the whole reason this hook exists.
# Pinned by the "quoted substitution hides the commit/target from the pipe scan"
# cases in lossy-pipe-guard.probe.sh.
#
# Because offset-located, non-single-quoted span interiors are blanked before
# segmentation, such a substitution is only ever read for a rule's target and
# never fed to the chain or pipe splitters — a newline, `;`, `&&`, `||` or
# `|` inside it belongs to that subshell, not to the outer command, and
# treating it as a segment or stage boundary would invent boundaries bash
# never runs. Spans that are unterminated or not locatable outside single
# quotes remain in place.
SPAN_CARRIES_GIT_TARGET = substitution_spans_matching(
    raw_cmd, lambda span: GIT_TARGET.search(span) is not None
)

# Rule 2's targets: gh READ commands whose output has to be seen whole.
# Global flags may sit between `gh` and its subcommand, exactly as GIT_TARGET
# already tolerates for git. Without this, `gh --repo owner/name pr checks |
# tail` slipped past the whole rule — and `--repo`/`-R` is gh's standard way to
# target another repo, not an exotic spelling.
# `-+[^-\s]\S*` — any run of dashes followed by a MANDATORY non-dash — is what
# keeps this pattern from backtracking catastrophically.
#
# The blowup came from `-{1,2}`: `--flag` reads as `--`+`flag` or `-`+`-flag`,
# so a FAILING match re-partitioned every flag in the run, 2^n ways. Measured on
# `git` plus N double-dash flags that never reach a subcommand: 20 flags 2.7s,
# 60 flags did not finish inside 20 seconds. On a PreToolUse hook that is a
# session hang, not a slow command. Requiring a non-dash after the dashes forces
# the dash count, so there is nothing left to re-partition: 200 flags in 0.24ms,
# 1000 in 1.3ms, every verdict unchanged.
#
# It was NOT the optional VALUE, checked by measuring the shapes separately:
# single-dash flags WITH values run 0.6ms at 60. The earlier "a value may not
# start with `-`" restriction was never the fix it was documented as.
#
# WHY NOT AN ATOMIC GROUP `(?>...)`, which is the obvious fix and was written
# first: it needs Python 3.11. On anything older `re.compile` raises, python
# exits non-zero, and the caller's `|| exit 0` silently ALLOWS the command —
# a blocking guard disabled by interpreter version, which is this hook's own
# bug class wearing a different hat. Ubuntu 22.04 still ships 3.10, and CI
# (3.12) would never have caught it. The deterministic spelling needs no
# version floor.
#
# A negative lookahead forbidding the flag VALUE from being the subcommand sat
# here too and was REMOVED, because it was inert: it was required only to keep
# the ATOMIC version from swallowing `commit` as `--no-pager`'s value, and with
# ordinary backtracking restored it changed no verdict (including
# `git --x commit`, the shape it literally described) and no timing at any size
# from 60 to 1000 flags. It survived the atomic group's deletion by inertia and
# kept a comment claiming a job it no longer did.
#
# KNOWN NARROWING, accepted: a bare `--` is no longer read as a flag, so
# `git -- commit` stops matching. That is not a commit — git answers `unknown
# option: --` and exits 129 (verified, not assumed) — so the old behaviour was
# over-detecting a non-command.
#
# WHY THIS WENT UNMEASURED for a whole PR, since this comment once claimed the
# opposite: the timing probe built its flags as `-x0 -x1 …` — SINGLE dash, so
# `-{1,2}` has exactly one parse and the ambiguity is never reached — and on the
# gh side placed them after the subcommand, where this group cannot consume them
# at all. It measured a shape with no ambiguity in it and reported the pattern
# safe. Both probes now use double-dash flags with values, positioned to reach
# the group, and each is canaried by reverting the fix.
GH_FLAGS = r"(?:\s+-+[^-\s]\S*(?:\s+[^-\s]\S*)?)*"
GH_READ_PARTS = [
    r"\bgh" + GH_FLAGS + r"\s+pr\s+(checks|view)(?![-\w])",
    r"\bgh" + GH_FLAGS + r"\s+run\s+list(?![-\w])",
]
# A project's READ wrappers, opted in through SYG_LOSSY_PIPE_GH_WRAPPERS
# (see the header), each matched as an exact command token rather than a glob.
# A `gh:[a-z-]+`-style glob was tried in the original and is too wide: it swept
# in `gh:pr-edit`, a WRITE command whose output is a confirmation line, not a
# list anyone must read whole, and blocked `gh:pr-edit --help | tail` for no
# benefit. Rule 2 exists for reads whose rows can hide a failure; a write
# command has no rows to lose.
# DRIFT RISK, named rather than hidden: nothing ties the variable to the
# project's actual wrapper registry, so a new READ wrapper is unprotected by
# rule 2 until the project adds it to the list.
# The boundaries are lookarounds rather than `\b` so a token that starts or
# ends with a non-word character still anchors on the whole token.
for _wrapper in os.environ.get("SYG_LOSSY_PIPE_GH_WRAPPERS", "").split():
    GH_READ_PARTS.append(r"(?<![-\w])" + re.escape(_wrapper) + r"(?![-\w])")
# `gh api` is conditional, and the condition is not squeamishness: an api URL
# is quoted, so the path segment naming comments/reviews has ALREADY been
# replaced by the quote-stripping above and cannot be matched here. Deciding
# this one arm from raw_cmd is what keeps the rule at the approved scope
# (comment/review fetches) instead of every `gh api` call. It can only
# over-match — a `--body` mentioning "reviews" alongside a piped `gh api` would
# block — and over-matching here costs one re-run without the pipe.
if re.search(r"(?i)\bcomments?\b|\breviews?\b", raw_cmd):
    GH_READ_PARTS.append(r"\bgh" + GH_FLAGS + r"\s+api(?![-\w])")
GH_READ_TARGET = re.compile("(?i)" + "|".join(GH_READ_PARTS))

# Rule 1's widened targets: the project's state-changing command words
# (SYG_LOSSY_PIPE_STATE_CMDS, see the header). Same token-boundary shape as
# the wrapper arms above — lookarounds rather than \b so a token that starts
# or ends with a non-word character still anchors on the whole token — and
# compiled only when the list is non-empty: an empty alternation would match
# everything and block every piped command. The split is restricted to
# space/tab/newline because the bash pre-filter's `read -a` parses the same
# value on IFS — python's `.split()` would also divide on Unicode whitespace
# (NBSP and friends), and a list separated that way would disagree between the
# layers: python sees two tokens, the fast path sees one dead blob.
_state_parts = [
    r"(?<![-\w])" + re.escape(_tok) + r"(?![-\w])"
    for _tok in re.split(r"[ \t\n]+", os.environ.get("SYG_LOSSY_PIPE_STATE_CMDS", ""))
    if _tok
]
STATE_TARGET = re.compile("(?i)" + "|".join(_state_parts)) if _state_parts else None

# Rule 3's targets: project check/probe suites and test runners, anchored at an
# invocation position in the stage (stage start, after [;&|\n(] + whitespace, or
# after an env/runner prefix) so a token mentioned in argument position (after
# cat, wc, ls, grep, git log --) never matches. Disabled when
# SYG_LOSSY_PIPE_SUITES=0 (default on).
SUITE_RUNNER = (
    r"(?:[A-Za-z_][A-Za-z0-9_]*=\S*"
    r"|env(?![-\w=])(?:\s+-+[^-\s]\S*)*"
    r"|timeout(?![-\w=])\s+\S+"
    r"|time(?![-\w=])"
    r"|(?:bash|sh|python3?|uv|uvx|npx|pnpm|npm|yarn)(?![-\w=])(?:\s+-+[^-\s]\S*)*(?:\s+(?:run|exec)(?![-\w=]))?"
    r")"
)
# Runners that answer --help/-h/--version without running tests. A `.probe.sh`
# script mostly ignores its arguments, so it is a suite target but not one of these.
# A runner or probe script may sit under a home prefix (`~/`, `$HOME/`, `${HOME}/`)
# followed by any path, and it is judged the same as a bare runner.
_SUITE_FLAG_RUNNERS = (
    r"(?:(?:~|\$HOME|\$\{HOME\})/)?(?:[A-Za-z0-9._/-]+/)?(?:run-probes(?:\.sh)?|pytest|vitest|jest)"
    r"|cargo\s+test"
    r"|go\s+test"
)
_SUITE_PREFIX = r"(?i)(?:^|[;&|\n(])\s*(?:" + SUITE_RUNNER + r"\s+)*(?<![-\w])(?:"
SUITE_TARGET = re.compile(
    _SUITE_PREFIX + _SUITE_FLAG_RUNNERS + r"|(?:(?:~|\$HOME|\$\{HOME\})/)?[A-Za-z0-9._/-]*\.probe\.sh" + r")(?![-\w])"
)
SUITE_FLAG_RUNNER = re.compile(_SUITE_PREFIX + _SUITE_FLAG_RUNNERS + r")(?![-\w])")
PROBE_SCRIPT = re.compile(r"(?i)(?<![-\w])[A-Za-z0-9._/-]*\.probe\.sh(?![-\w])")
SUITES_ENABLED = os.environ.get("SYG_LOSSY_PIPE_SUITES", "1") != "0"

# A help or version read of a suite runs no tests (TASK-103). It counts only
# when the stage itself names a flag-honouring runner and no probe script: a
# probe script runs in full whatever its arguments, and a suite carried in by a
# substitution span is not this stage's read.
SUITE_INFO_READ = re.compile(r"(?<![-\w])(?:--help|-h|--version)(?![-\w=])")


def suite_info_read(stage):
    """True when the stage is a help or version read of a flag-honouring runner."""
    return (
        SUITE_INFO_READ.search(stage) is not None
        and SUITE_FLAG_RUNNER.search(stage) is not None
        and PROBE_SCRIPT.search(stage) is None
    )

# Rule 4's targets: a long-job runner's `run` verb (`run NAME [options] --
# CMD`), anchored at an invocation position like the suite rule so a token in
# argument position (`echo long-job run | grep run`) never matches. Runner
# names are exactly the set long-job-chain-check's runner_names() builds:
# `long-job` plus the basename of the FIRST word of SYG_LONG_JOB_CMD, so a
# machine that renames the runner keeps its refusals protected under the new
# name. Disabled when SYG_LOSSY_PIPE_JOBS=0 (default on); the lossy set is
# FILTERS (any filter), like the git rule — the runner's output is short when
# it works and essential when it doesn't.
_job_names = {"long-job"}
_job_words = os.environ.get("SYG_LONG_JOB_CMD", "").split()
if _job_words:
    _job_alias = _job_words[0].rsplit("/", 1)[-1]
    if _job_alias:
        _job_names.add(_job_alias)
JOB_TARGET = re.compile(
    r"(?i)(?:^|[;&|\n(])\s*(?:" + SUITE_RUNNER + r"\s+)*"
    r"(?<![-\w])(?:(?:~|\$HOME|\$\{HOME\})/)?(?:[A-Za-z0-9._/-]+/)?(?:"
    + "|".join(re.escape(n) for n in sorted(_job_names))
    + r")\s+run(?![-\w])"
)
JOBS_ENABLED = os.environ.get("SYG_LOSSY_PIPE_JOBS", "1") != "0"

# The gh and suite halves of the substitution scan (see SPAN_CARRIES_GIT_TARGET
# above for the full reasoning and the accepted command-wide over-block).
# Symmetric with git: `echo "$(gh pr checks 2000)" | tail` truncates a gh read
# exactly as the direct pipe would, and without this the captured read hides
# from the stage scan. Pinned by "quoted substitution hides the gh read from the
# pipe scan" in lossy-pipe-guard.probe.sh.
SPAN_CARRIES_GH_TARGET = substitution_spans_matching(
    raw_cmd, lambda span: GH_READ_TARGET.search(span) is not None
)
SPAN_CARRIES_SUITE_TARGET = (
    substitution_spans_matching(
        raw_cmd, lambda span: SUITE_TARGET.search(span) is not None
    )
    if SUITES_ENABLED
    else False
)
SPAN_CARRIES_JOB_TARGET = (
    substitution_spans_matching(
        raw_cmd, lambda span: JOB_TARGET.search(span) is not None
    )
    if JOBS_ENABLED
    else False
)
SPAN_CARRIES_STATE_TARGET = (
    substitution_spans_matching(
        raw_cmd, lambda span: STATE_TARGET.search(span) is not None
    )
    if STATE_TARGET is not None
    else False
)
SPAN_TARGET_HITS = {
    "git": SPAN_CARRIES_GIT_TARGET,
    "gh": SPAN_CARRIES_GH_TARGET,
    "suite": SPAN_CARRIES_SUITE_TARGET,
    "job": SPAN_CARRIES_JOB_TARGET,
    "state": SPAN_CARRIES_STATE_TARGET,
}

# (target, lossy-stage, rule-name). Different lossy sets and banners are why
# this is a list of triples rather than one target regex: rule 1 blocks any
# filter, rules 2 and 3 block only truncation with family-specific remedies.
RULES = [(GIT_TARGET, FILTERS, "git"), (GH_READ_TARGET, TRUNCATORS, "gh")]
if SUITES_ENABLED:
    RULES.append((SUITE_TARGET, TRUNCATORS, "suite"))
if JOBS_ENABLED:
    RULES.append((JOB_TARGET, FILTERS, "job"))
if STATE_TARGET is not None:
    RULES.append((STATE_TARGET, FILTERS, "state"))

# A leading REDIRECT does not stop a stage from being a filter. `git push |
# 2>&1 tail -20` is valid bash and identical in effect to putting the redirect
# before the pipe, but the stage text then starts with `2>&1` and the anchored
# FILTERS/TRUNCATORS patterns miss it entirely — a bypass of rule 1's "any
# filter blocks" guarantee. Stripping is the safe direction: it can only make a
# stage MORE likely to match.
REDIRECT_PREFIX = re.compile(r"^\s*(?:\d*[<>]{1,2}&?\d*\s*)+")


def stage_head(stage):
    """The stage with any leading redirections removed, for command matching."""
    return REDIRECT_PREFIX.sub("", stage, count=1)


def pipeline_block(text, outer=False):
    """The rule name a target→lossy-stage pairing in text blocks under, else None.

    outer=True additionally credits the command-wide span targets
    (SPAN_TARGET_HITS); an interior scan must not, because a span holding
    another span is that inner subshell's own text.
    """
    # The `|&` shorthand is normalized on the outer command before its split;
    # interior scans need the same treatment or a `|&` stage escapes the lossy
    # match (stage_head strips only < / > redirects).
    text = text.replace("|&", "|")
    for segment in re.split(r"&&|\|\||;|\n", text):
        stages = segment.split("|")
        for i, stage in enumerate(stages[:-1]):
            for target, lossy, name in RULES:
                hit = target.search(stage) or (outer and SPAN_TARGET_HITS.get(name, False))
                if hit and name == "suite" and suite_info_read(stage):
                    continue
                if hit and any(lossy.match(stage_head(later)) for later in stages[i + 1 :]):
                    return name
    return None


# Rule 5: gate status piped away. Needs the chain operators KEPT (pipeline_block
# discards them), so it walks its own split. Outer command only.
GATES_ENABLED = os.environ.get("SYG_LOSSY_PIPE_GATES", "1") != "0"
_gate_parts = [
    r"(?<![-\w])" + re.escape(_tok) + r"(?![-\w])"
    for _tok in re.split(
        r"[ \t\n]+",
        os.environ.get("SYG_LOSSY_PIPE_GATE_CMDS", "mem-gate load-gate gate-run claude-usage"),
    )
    if _tok
]
GATE_TARGET = re.compile("(?i)" + "|".join(_gate_parts)) if (GATES_ENABLED and _gate_parts) else None
# `set` flags ending in `o pipefail` (`set -o pipefail`, `set -euo pipefail`,
# `set -o errexit -o pipefail`).
PIPEFAIL_SET = re.compile(r"(?<![-\w])set(?:\s+[^\s;&|]+)*?\s+-[A-Za-z]*o\s+pipefail(?![-\w])")
# A segment whose first word (after an optional `!`) makes the pipeline a condition.
COND_LEAD = re.compile(r"(?i)^\s*(?:if|elif|while|until)(?![-\w])")
# A segment that is only a closing brace: `{ gate | tail -1; } && cmd`.
BARE_CLOSE_BRACE = re.compile(r"^\s*[})]\s*$")
# `|| true` / `|| :` right after a gate pipeline swallows its status on
# purpose (the read is advisory); it is not a consumer.
NOOP_SEGMENT = re.compile(r"^\s*(?:true|:)\s*$")


def gate_block(text):
    """True when a listed gate is piped into a filter whose status is consumed."""
    if GATE_TARGET is None:
        return False
    text = text.replace("|&", "|")
    parts = re.split(r"(&&|\|\||;|\n)", text)
    before = ""
    for idx in range(0, len(parts), 2):
        segment = parts[idx]
        nxt = parts[idx + 1] if idx + 1 < len(parts) else ""
        stages = segment.split("|")
        lead = segment.lstrip()
        if lead.startswith("!"):
            lead = lead[1:]
        by_operator = nxt in ("&&", "||")
        if nxt == "||" and idx + 2 < len(parts) and NOOP_SEGMENT.match(parts[idx + 2]):
            # `gate | grep -c x || true`: not consumed unless the status then
            # flows on into another `&&`/`||` (`|| true && go`).
            after_noop = parts[idx + 3] if idx + 3 < len(parts) else ""
            by_operator = after_noop in ("&&", "||")
        consumed = by_operator or COND_LEAD.match(lead) is not None
        # `{ gate | tail; } && cmd`: the brace group's closing `}` is its own
        # segment, and the chain operator after it consumes the status.
        if not consumed and nxt in (";", "\n") and idx + 3 < len(parts):
            consumed = BARE_CLOSE_BRACE.match(parts[idx + 2]) is not None and parts[idx + 3] in ("&&", "||")
        if consumed and not PIPEFAIL_SET.search(before):
            for i, stage in enumerate(stages[:-1]):
                if GATE_TARGET.search(stage) and any(
                    FILTERS.match(stage_head(later)) for later in stages[i + 1 :]
                ):
                    return True
        before += segment + nxt
    return False


# Rule 5 sub-check (TASK-439): a gate whose verdict a `;` or newline throws
# away before a launch. `<gate> | tail -1; <launch>` and `<gate>; <launch>`
# run the launch whatever the gate said.
GATE_DISCARDS_ENABLED = os.environ.get("SYG_LOSSY_PIPE_GATE_DISCARDS", "1") != "0"
# A launch is a suite or long-job target (compiled above, used here whether or
# not their own family toggles are on), or a command word the machine lists in
# SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS (unset and set-but-empty both: no extras).
_launch_parts = [
    re.escape(_tok)
    for _tok in re.split(r"[ \t\n]+", os.environ.get("SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS", ""))
    if _tok
]
LAUNCH_EXTRA = (
    re.compile(
        r"(?i)(?:^|[;&|\n(])\s*(?:" + SUITE_RUNNER + r"\s+)*(?:[A-Za-z0-9._/-]+/)?(?<![-\w])(?:"
        + "|".join(_launch_parts)
        + r")(?![-\w])"
    )
    if _launch_parts
    else None
)
# A stage whose FIRST word is a gate: after optional `!`, group openers and
# env assignments, with an optional path prefix (`./bin/mem-gate`).
GATE_FIRST_WORD_PREFIX = re.compile(r"^\s*(?:!\s*)?(?:[{(]\s*)*(?:[A-Za-z_]\w*=\S*\s+)*(?:\S*/)?")
# `set` flags that turn errexit on: `-e`, `-eu`, `-euo pipefail`, `-o errexit`.
ERREXIT_SET = re.compile(
    r"(?<![-\w])set(?:\s+[^\s;&|]+)*?\s+(?:-[A-Za-z]*e[A-Za-z]*|-o\s+errexit)(?![-\w])"
)
# A read that captures or tests the gate's status: an assignment (`rc=$?`),
# or `$?` inside `[ ]`, `[[ ]]`, `test` or `(( ))`. `echo $?` only prints it.
STATUS_CAPTURE = re.compile(
    r"^\s*(?:(?:(?:local|declare|typeset|export|readonly)\s+(?:-\w+\s+)*)?"
    r"[A-Za-z_]\w*=\$(?:\?|\{\?\})"
    r"|!?\s*(?:\[\[?|test(?![-\w])|\(\()[^;&|]*\$(?:\?|\{\?\}))"
)
# PIPESTATUS is the only status read that sees a piped gate's own exit code.
STATUS_PIPESTATUS = re.compile(r"PIPESTATUS")
# A segment led by `exit` or `return`: what a `|| exit 1` guard runs.
EXIT_LEAD = re.compile(r"^\s*(?:exit|return)(?![-\w])")
# Keywords (and a `!`) that lead a segment but are not its command: the
# condition or body of an `if`/`while`/`for` block. Stripped before a segment
# is read for a launch or a status test.
BLOCK_LEAD = re.compile(r"(?i)^\s*(?:!\s*)?(?:(?:if|elif|while|until|then|do)(?![-\w])\s*)*")


def _block_body(segment):
    """The segment without its leading `!` and block keywords."""
    return segment[BLOCK_LEAD.match(segment).end() :]


BRACE_OPEN = re.compile(r"^\s*\{(?=\s)")


def _group_exits(segs, start):
    """True when segs[start] opens a bare `{ ...; }` group holding an exit or
    return. A `( ... )` subshell never counts: its exit leaves the outer shell
    running. One level only: the walk ends at the first closing brace."""
    if not BRACE_OPEN.match(segs[start][0]):
        return False
    for idx in range(start, len(segs)):
        text = segs[idx][0]
        if idx == start:
            text = BRACE_OPEN.sub("", text, count=1)
        if EXIT_LEAD.match(_block_body(text)):
            return True
        # A group's `}` starts its own statement; `${x}` is not a closer.
        if BARE_CLOSE_BRACE.match(text):
            return False
    return False


def _reads_status(segment, piped):
    """True when segment captures or tests the gate's status. After a piped
    gate `$?` is the last stage's status, so only PIPESTATUS counts."""
    if STATUS_PIPESTATUS.search(segment):
        return True
    return not piped and STATUS_CAPTURE.match(segment) is not None


def _launch_start(segment):
    """Offset of the launch word in segment, or None when it is not a launch."""
    hits = []
    m = SUITE_TARGET.search(segment)
    if m and not suite_info_read(segment):
        hits.append(m.start())
    m = JOB_TARGET.search(segment)
    if m:
        hits.append(m.start())
    if LAUNCH_EXTRA is not None:
        m = LAUNCH_EXTRA.search(segment)
        if m:
            hits.append(m.start())
    return min(hits) if hits else None


def _gate_stage_piped(segment):
    """None when no stage of segment starts with a gate word, else whether the
    first such stage feeds a later stage (a piped gate)."""
    stages = segment.split("|")
    for i, stage in enumerate(stages):
        pre = GATE_FIRST_WORD_PREFIX.match(stage)
        if pre and GATE_TARGET.match(stage, pre.end()):
            return i < len(stages) - 1
    return None


def gate_discard_block(text):
    """True when a listed gate's verdict is discarded by `;`/newline before a launch."""
    if GATE_TARGET is None or not GATE_DISCARDS_ENABLED:
        return False
    text = text.replace("|&", "|")
    parts = re.split(r"(&&|\|\||;|\n)", text)
    segs = [(parts[k], parts[k + 1] if k + 1 < len(parts) else "") for k in range(0, len(parts), 2)]
    before = ""
    for i, (segment, term) in enumerate(segs):
        prior = before
        before += segment + term
        # Walk the and-or list the gate heads (segments joined by `&&`/`||`) to
        # its `;`/newline end: that end is where the verdict is dropped.
        end = i
        while segs[end][1] in ("&&", "||") and end + 1 < len(segs):
            end += 1
        if segs[end][1] not in (";", "\n"):
            continue
        lead = segment.lstrip()
        if lead.startswith("!"):
            lead = lead[1:]
        if COND_LEAD.match(lead):
            continue
        # A gate in a `then`/`do` body is read like any other statement.
        piped = _gate_stage_piped(_block_body(segment))
        if piped is None:
            continue
        # The last statement of a bare group whose closer feeds `&&`/`||` is
        # rule 5's consumed case, not a discard.
        if end + 1 < len(segs) and BARE_CLOSE_BRACE.match(segs[end + 1][0]) and segs[end + 1][1] in ("&&", "||"):
            continue
        # errexit does not fire on a failure inside an and-or list (bar its
        # last command), so it covers only a gate that is the whole list.
        # A `!`-negated gate flips the status errexit sees: no exemption.
        negated = segment.lstrip().startswith("!")
        errexit_on = ERREXIT_SET.search(prior) and (not piped or PIPEFAIL_SET.search(prior))
        if end == i and not negated and errexit_on:
            continue
        # The list honours the verdict when a `||` is followed by `exit` or
        # `return`, or when a status read sits inside it. A launch right
        # after a `&&` inside it is guarded too, but launches AFTER the list
        # are still scanned; a launch after `||` runs exactly on a STOP.
        honoured = False
        for k in range(i, end + 1):
            if k > i:
                body = _block_body(segs[k][0])
                is_launch = _launch_start(body) is not None
                if is_launch and segs[k - 1][1] == "||":
                    return True
                if not is_launch and _reads_status(body, piped):
                    honoured = True
                    break
            if segs[k][1] == "||" and (
                EXIT_LEAD.match(segs[k + 1][0]) or _group_exits(segs, k + 1)
            ):
                honoured = True
                break
        if honoured:
            continue
        for j in range(end + 1, len(segs)):
            later = _block_body(segs[j][0])
            start = _launch_start(later)
            if start is not None:
                if not _reads_status(later[:start], piped):
                    return True
                break
            if _reads_status(later, piped):
                break
    return False


# A substitution interior is a pipeline bash actually runs, and blanking hides
# it from the stage split below (`x=$(git push 2>&1 | tail -5)` used to block
# because the inner pipe stayed visible). Scan every captured interior with the
# same rules BEFORE the outer verdict; this also closes the older quoted-form
# gap (`echo "$(git push | tail)"`), which strip_quoted erased on main too.
# Each interior is blanked AGAIN before its scan: a span nested inside it
# carries its own newlines and operators, and pipeline_block's textual chain
# split would otherwise invent a boundary inside the interior exactly as it
# once did at the top level (`x=$(git push $(echo a NEWLINE echo b) | tail -5)`).
# The interiors the blanking removes are queued and scanned in their own
# right — blanking `$(cat $(git push | tail -5))` down to `cat $(X)` would
# otherwise erase the pairing it exists to catch. Overrun-skipped interiors
# are scanned as captured: an over-long interior can only over-block (one
# re-run without the pipe), never under-block. Quoted text inside an interior
# is data, not code — strip it exactly like the outer scan does, so a commit
# message quoting a push pipe stays prose.
# The queue is DEPTH-CAPPED at the lib's MAX_WRAPPER_DEPTH: every
# queued interior re-blanks and re-scans its own full text, so `$(`×N nesting
# was quadratic — N=20000 did not finish inside 120 s, and a hook timeout
# fails open. Past the cap the interior is scanned UNBLANKED instead, one
# linear pass over the whole remaining text:
# blanking there erased the nested spans with no queue left to surface them,
# which made DEPTH alone decide whether the innermost pipeline is seen. Now
# it is seen at any depth; only the per-level re-blanking stops.
# Known residual of that unblanked pass: a nested span inside the
# past-cap interior keeps its raw newlines, so a multi-line span there can
# still invent a chain boundary and split a pipeline again —
# `x=$(a $(b $(c $(d $(e $(git push $(echo a\necho b) | tail -5))))))`
# separates the push from its tail. Exotic (needs nesting past the cap), and
# still stronger than no nested scan at all.
_pending = [(interior, 0) for interior in _span_interiors]
_i = 0  # index pointer: pop(0) is O(n) per interior on span-dense inputs
while _i < len(_pending):
    _interior, _depth = _pending[_i]
    _i += 1
    if _depth < MAX_WRAPPER_DEPTH:
        _blanked, _nested_interiors = _blank_spans(_interior)
        _pending.extend((s, _depth + 1) for s in _nested_interiors)
    else:
        _blanked = _interior
    _body = strip_quoted(_blanked)
    if _body is None:
        _body = _blanked
    _inner = pipeline_block(_body)
    if _inner:
        print("block:" + _inner)
        raise SystemExit

name = pipeline_block(cmd, outer=True)
if not name and gate_block(cmd):
    name = "gate"
elif not name and gate_discard_block(cmd):
    name = "gate-discard"
if name:
    print("block:" + name)
    raise SystemExit
print("ok")
PYEOF
) || exit 0

case "$VERDICT" in
  block:git | block:gh | block:suite | block:job | block:state | block:gate | block:gate-discard) ;;
  *) exit 0 ;;
esac

if [ "$VERDICT" = "block:git" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — commit/push output filtered
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This command pipes `git commit` or `git push` output through a filter
(tail/head/grep/sed/awk). That shape has repeatedly swallowed hook
rejections (commitlint subject-case, pre-push gates) — the failure
scrolls away, a chained push lands nothing ("Everything up-to-date")
or an empty branch.

Per the seyag rules (rules/core.md § Lossy steps are for known
output shapes):
  - Run `git commit` / `git push` with UNFILTERED output. It is short
    when things work and essential when they don't.

This block stopped the WHOLE command: nothing in its && chain ran,
including any `git add` or test step before the commit. Re-run the
full chain with no pipe after any commit/push step.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
elif [ "$VERDICT" = "block:suite" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — check-suite output truncated
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This pipes a check/probe or test suite into head/tail/sed — a
positional cut, which drops earlier failing rows and cannot tell you
what it discarded.

Truncation is blocked; SELECTION is not. Pipe into a predicate, or
redirect to a file and read it whole:

  pytest -q | grep -E '^(FAILED|ERROR)'
  pytest -q > "${CLAUDE_JOB_DIR:-/tmp}/suite-$$.out" 2>&1; rc=$?; cat "${CLAUDE_JOB_DIR:-/tmp}/suite-$$.out"; echo "rc=$rc"

Or run the suite unfiltered. A project that does not want this family
sets syg_lossy_pipe_suites = 0 in .claude/seyag.toml
(or SYG_LOSSY_PIPE_SUITES=0 in settings.json env).
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
elif [ "$VERDICT" = "block:job" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — long-job runner output filtered
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This pipes a long-job runner's `run` verb (long-job, or the runner
SYG_LONG_JOB_CMD names) through a filter (tail/head/grep/sed/awk).
The runner prints its refusals (a memory gate, a lock, a bad name)
before the job starts; a filter can drop that line, and "no output"
then reads as "running fine".

  - Run it UNFILTERED. Its output is short when it works and
    essential when it doesn't.
  - To filter the job's own output, filter inside the job
    (`... run NAME -- bash -c 'CMD | grep X'`) or filter its log
    afterwards.

This block stopped the WHOLE command: nothing in its && chain ran.
A project that does not want this family sets
syg_lossy_pipe_jobs = 0 in .claude/seyag.toml
(or SYG_LOSSY_PIPE_JOBS=0 in settings.json env).
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
elif [ "$VERDICT" = "block:gate" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — gate status piped away
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This pipes a LISTED gate (SYG_LOSSY_PIPE_GATE_CMDS) into a filter
(tail/head/grep/sed/awk) whose exit status then feeds `&&`, `||` or an
`if`/`while` condition. Without `pipefail` the `&&` reads the FILTER's
exit code (0), not the gate's, so the next command runs past a gate STOP.

Safe shapes:
  - Run the gate unpiped:   <gate> && <cmd>
  - Capture, then filter:
      out=$(<gate>); rc=$?; printf '%s\n' "$out" | tail -1; [ $rc -eq 0 ] && <cmd>
  - Or run `set -o pipefail;` first in the same command.

A project that does not want this family sets
syg_lossy_pipe_gates = 0 in .claude/seyag.toml
(or SYG_LOSSY_PIPE_GATES=0 in settings.json env); the gate word list is
SYG_LOSSY_PIPE_GATE_CMDS.
This block stopped the WHOLE command: nothing in its && chain ran.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
elif [ "$VERDICT" = "block:gate-discard" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — gate verdict discarded before a launch
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
A LISTED gate (SYG_LOSSY_PIPE_GATE_CMDS) is followed by `;` or a
newline and then a launch (a suite, a long-job run, or a word in
SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS). `;` throws the gate's exit code
away, so the launch runs past a gate STOP. A pipe into a filter
(`<gate> | tail -1; <launch>`) discards it the same way.

Safe shapes:
  - Chain on the verdict:   <gate> && <launch>
  - Stop on a STOP:         <gate> || exit 1; <launch>
  - Capture and test it:    <gate>; rc=$?; [ $rc -eq 0 ] && <launch>
      piped: <gate> | tail -1; [ ${PIPESTATUS[0]} -eq 0 ] && <launch>
  - Or run `set -e;` first (plus `set -o pipefail;` when the gate is
    piped) in the same command.

A project that does not want this check sets
syg_lossy_pipe_gate_discards = 0 in .claude/seyag.toml
(or SYG_LOSSY_PIPE_GATE_DISCARDS=0 in settings.json env); extra launch
words go in SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS.
This block stopped the WHOLE command: nothing in it ran.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
elif [ "$VERDICT" = "block:state" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — state-changing command output filtered
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This pipes a LISTED state-changing command (SYG_LOSSY_PIPE_STATE_CMDS)
through a filter (tail/head/grep/sed/awk). A state-changing CLI prints
its refusals — a usage error, a gate, a dry-run verdict — into output
that is short when it works and essential when it doesn't; a filter can
turn that failure into "no output", which reads as success.

  - Run it UNFILTERED and read the whole output.
  - A command that is not state-changing does not belong in the list;
    remove its token from SYG_LOSSY_PIPE_STATE_CMDS instead of piping.
  - A token that is only prose here (`echo run db:seed | tail`) is inert
    once quoted: `echo "run db:seed" | tail` passes.

This block stopped the WHOLE command: nothing in its && chain ran.
Re-run the full chain with no pipe after the state-changing step.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
else
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
LOSSY PIPE GUARD — gh read output truncated
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This pipes a `gh` READ command into head/tail/sed — a positional
cut, which cannot tell you what it dropped. `gh pr checks N | tail -30`
cut a red `lint` row off the TOP of the list and a FAILING release PR
was reported as green.

Truncation is blocked; SELECTION is not. Use a predicate, whose
emptiness is itself an answer:

  gh pr checks N | awk -F'\t' '$2 != "pass"'     # only non-passing rows
  gh pr checks N | grep -v pass                   # same idea, cruder
  gh api ... --jq '...'                           # select server-side

Or just run it unfiltered and read the whole thing.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
fi
exit 2
