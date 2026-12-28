#!/usr/bin/env bash
# REPLAY-ARMED-BY: SYG_PRIVATE_TERMS_FILE
# PreToolUse hook (matcher: Bash) — in a repo marked public, blocks outbound
# text that holds a private term the owner listed locally: a name, a private
# project, a personal path, anything that must not reach public history.
#
# THE ADDED LAYER: git-hooks/pre-push (opt-in, `seyag-git-hooks install
# --global`) also scans what a push from a public repo sends (message,
# author, committer, added paths and lines, tags, notes), however bash built
# it. It adds to this hook and replaces nothing: every item below is checked
# as before. Where that pre-push is in force (lib/prepush_state.py's
# `enforcing`), this hook also blocks the ways past it (PRE-PUSH BYPASSES).
#
# TRIGGER: a command the shared splitter (`lib/shell_quotes.py`) finds running
# `git commit|tag|notes|push|config` or any `gh` command, with the terms file
# configured and the target repo marked public. The bash prefilter is
# session-url-gate's: a `gh` word always goes through; a `git` word only with
# a word-bounded `commit`, `tag`, `notes`, `push` or `config`, or `hookspath`,
# `include`, `alias`, `update-ref` or `send-pack` in any case, in the text,
# so `git status` and the like never start python.
#
# CONFIG:
#   - SYG_PRIVATE_TERMS_FILE names a local file, never tracked in this plugin:
#     one Python regex per line, trailing whitespace (and a CR) stripped;
#     blank lines and lines whose first non-space character is `#` are
#     ignored. Terms match case-INSENSITIVELY; wrap a term as `(?-i:...)` to
#     make it case-sensitive. Unset or empty, a missing or unreadable file, or
#     a file with no term lines → the hook is off. A term line that does not
#     compile blocks (only for a command that would be scanned) with its line
#     number, never its text. Reading, matching and masking live in
#     lib/private_terms.py, shared with git-hooks/pre-push.
#   - A repo is public when `git -C <dir> config --type=bool --get
#     seyag.publicRepo` prints `true` (`git config seyag.publicRepo true` in
#     each local clone; the going-public skill says when), or when the value
#     is set but is not a boolean (fail closed, as git-hooks/pre-push reads
#     it; lib/prepush_state.py's `public_flag`). <dir> is each tracked cwd
#     (`cd`/`pushd`/`popd`, `$NAME`/`${NAME}` expanded from the hook process's
#     environment (the session's, as the hook was started, not the live
#     shell's), both paths kept across uncertain/conditional moves, pipelines
#     and compounds up to `MAX_WORLDS = 64`) and git's `-C`, per command, as
#     lib/outbound.py tracks it. A <dir> not inside a git work tree (a path
#     the tracking got wrong, a missing directory) is judged by the event
#     cwd's repo instead, so a tracking miss in a public repo still checks; a
#     state with an unresolvable `cd` (`unknown`) resets to the event cwd
#     (judged as usual for files, git log and diffs) and in addition always
#     scans the command text and counts for pre-push bypasses.
#     Unset or false → that command's text is not checked, and its files, diff
#     and log are not read.
#
# WHAT IS SCANNED: every item `lib/outbound.py` returns (its docstring is the
# list): the command text of a `git commit|tag|notes` or `gh` command, body
# files (`-F`,
# `--body-file`, `@file`, gist files), the messages of pushed commits, and the
# added lines of the commit being made and of pushed commits, in every file.
# For `"the command text"` only, `lib/private_terms.py`'s
# `scrub_home_path_wrappers` replaces the `$HOME` prefix (at a path boundary,
# requiring at least two `/` in `$HOME`) inside the directory argument of
# command-position `cd`/`pushd` and global `git -C` wrappers (outside quotes, heredoc
# bodies, comments, and `$(...)`/backtick substitutions; failing closed on
# unterminated quotes) with `~` before matching, so a private term in `$HOME`
# does not block clean repo navigation while any term after `$HOME/` or in any
# other position (quoted args, body text, non-`cd`/`pushd`/`git -C` paths, push
# refspecs, body files, staged lines, commit messages/diffs) still blocks.
# Read-only gh commands (the read verbs of pr/issue/run/repo/release/gist in
# GH_READ_SUBCOMMANDS, gh api with a GET method) do not publish, so their
# command text is not scanned — under the closed-text rule only: no `VAR=`
# assignment in the command's own prefix, and no `--web`, `--hostname` or
# `-H` flag; any other shape keeps the whole text scanned. A `git
# commit|tag|notes` command also adds no command-text item where the pre-push
# is in force AND the global seyag.privateTermsFile names this hook's terms
# file (lib/prepush_state.py's `text_owner_judge`: a push from a terminal is
# checked with the same terms), so the pre-push owns that text at push time —
# except while the command text holds a pre-push bypass token the owner's
# bypass could waive (a SYG_ALLOW_PRIVATE_TERM=1 push --no-verify beside the
# commit): there the text stays with this hook. Body files, staged lines,
# pushes and bypass blocks are never handed over.
#
# PRE-PUSH BYPASSES: where the pre-push is in force (a public repo with the
# seyag hooks dir as its effective core.hooksPath and no alias that skips
# it), exit 2 naming the token, whatever the terms match: `git push
# --no-verify` (or a prefix git accepts, down to `--no-v`), a push argument
# holding `$` or a backtick, a `HOME=`/`XDG_CONFIG_HOME=`, `env -i` or `env
# -u HOME` prefix on a push; `git -c`/`--config-env` setting core.hooksPath,
# include.path, includeIf.*, seyag.publicRepo, seyag.privateTermsFile or
# alias.*; a `git config` write of one of those keys (`set`, `unset`,
# `--unset`, `--unset-all`, `--replace-all`, `--add`, `<key> <value>`, any
# scope), `git config -e/--edit`, and a remove or rename of the core or seyag
# section (a read passes); `git update-ref refs/remotes/…`; `git send-pack`;
# an assignment or export of GIT_CONFIG_COUNT, GIT_CONFIG_PARAMETERS,
# GIT_CONFIG_GLOBAL or GIT_CONFIG_SYSTEM anywhere in the text (the BYPASS
# waives such an assignment only inside the prefix of the command that
# carries it and runs a program, `SYG_ALLOW_PRIVATE_TERM=1
# GIT_CONFIG_GLOBAL=x git push`; a BYPASS on another command, text that
# only looks like one (quoted, a comment, a heredoc body), an export or a
# `${…:=…}` waives nothing, nor does a command led by a shell keyword or
# grouping (`{`, `if`, `!`, `time`, `for … do`) or one after `env -` (fail
# closed: move the assignment onto a plain command); the
# other tokens are waived per command, as below). Elsewhere (no
# install, a husky repo) they pass. A `git config --global|--system` write
# is judged by whether the global install is present (whatever the cwd), and
# a `--file <f>` write by the repo that owns f. `prepush_bypasses` in
# lib/outbound.py is the list. This hook blocks them only when the terms
# file is set; session-url-gate.sh blocks the same tokens without one. The
# BYPASS is the one described under BYPASS below.
#
# BLOCK: exit 2, stderr names the lowest-numbered matching term (`#N`: its
# 1-based index among the term lines, comments and blanks not counted) and
# where it matched, by kind only, never by user text: `the command text`,
# `a body file` (or `N body files`), `staged lines (see git diff --cached)`,
# `commit <sha> message`, `commit <sha> diff`. Then up to 5 context lines (160
# characters each), one per kind, with every term match replaced by
# `[private term #N]`. The term text and the matched span are never printed.
# Matching that takes over $SYG_PRIVATE_TERMS_MATCH_SECONDS (default 5) s (a
# catastrophic pattern) blocks with a message naming the terms file. The whole
# check (reading the terms, collecting items through git, and matching) is also
# bounded by the hook's own limit less 3 s: the limit is the hooks.json
# `timeout` (600), capped at 600 (lib/private_terms.py reads
# SYG_HOOK_TIMEOUT_SECONDS when run.sh set it — set only when a timeout
# binary runs the hook, fork mode to the per-hook limit, event mode to the
# clamped bundle budget; run.sh unsets an inherited value otherwise). Either
# bound blocks with its message; a limit of 3 s or less leaves no budget and
# always blocks.
#
# BYPASS: `SYG_ALLOW_PRIVATE_TERM=1` as an assignment in the matched command's
# own prefix (`VAR=1 git commit …`, `env VAR=1 gh …`); a mention elsewhere in
# the text does not count. Only on the owner's word.
#
# KNOWN GAPS (accepted): a `gh -R other/repo` target is judged by the flag of
# the local cwd repo, and a gist by the cwd repo's flag (a gist from a public
# repo's directory is checked, one from a private repo's is not);
# `--git-dir`/`--work-tree` and `GIT_DIR` are not followed (covered only by
# the event-cwd fallback above); a merge commit's own changes are not read on
# push (`git log -p` shows none without `-m`), nor pushed diffs past 4 MiB of
# log output; outbound.py's gaps: a body read through a command substitution
# or a dynamic/unset variable, world forking past `MAX_WORLDS = 64`, stdin
# redirects (`-F - < f`, `cat f | gh … --body-file -`), content written
# earlier in the same command, annotated tag messages on push, a push's ref
# names that are not literal refspecs (`-u origin HEAD`, `--tags`: pre-push).
# Where the pre-push is in force, it covers these for what a push sends. Ways
# past the pre-push the bypass list does not see: editing `.git/config` (or a
# file it includes) with a non-git tool; `HOME`, `XDG_CONFIG_HOME` or `PATH`
# changed by an earlier `export` (only a push's own prefix is read); `git
# update-ref --stdin`.
#
# GIT THAT DOES NOT ANSWER: a git call under lib/ that times out, cannot start
# or is killed by a signal is recorded (lib/git_unanswered.py), and this hook
# blocks (exit 2, naming the git subcommand words) instead of reading it as
# "not public", "no items" or "no pre-push": a command with a private term must
# not run unchecked because git was slow. No owner bypass waives it (the
# deadline block has none either). This hook ARMS lib/git_unanswered.py (no
# other consumer of those libs does): each call's limit is then
# SYG_HOOK_GIT_TIMEOUT_SECONDS (positive, at most 600) where set, else its own
# 5-30 s, and in both cases also capped by the time left in the hook's budget
# (the limit less headroom, as above), so a call with no time left is recorded
# and not run; `git log -p` of pushed commits gets a timer of the same limit
# (30 s unset), kills its whole process group, and is killed at once when the
# deadline cuts the read short; and once one call has not answered (a circuit
# breaker) the later git calls are skipped, unrecorded, so hangs do not add up
# and the message names only calls that did not answer. An ordinary error raised while
# collecting or matching, with a git call already on the record, blocks on it
# too. A git that answers with an error (an unset key, not a repo) still reads
# as "not set", as before; `git log -p` stopped at its 4 MiB cap is not
# recorded.
#
# FAIL-OPEN / FAIL-CLOSED: no jq/python3/git or unparsable JSON → exit 0. An
# internal python error (import failure included) exits non-zero (blocking
# under hooks.json onFailure: "block" and run.sh fail-closed). The command goes
# to python on fd 3, never through the environment (Linux caps one env string
# at 128 KiB). Python's stderr is discarded so tracebacks cannot leak terms.
#
# Fixture check: run hooks/private-term-guard.probe.sh after ANY edit here.

set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
command -v python3 >/dev/null 2>&1 || exit 0
command -v git >/dev/null 2>&1 || exit 0

INPUT=$(cat)
TERMS_FILE=${SYG_PRIVATE_TERMS_FILE:-}
[ -n "$TERMS_FILE" ] || exit 0

TOOL_NAME=$(jq -r '.tool_name // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ "$TOOL_NAME" = "Bash" ] || exit 0

CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -n "$CMD" ] || exit 0

read -r GH_WRAPPER_FIRST _ <<<"${SYG_GH_WRAPPERS:-}"
GH_WRAPPER_FIRST=${GH_WRAPPER_FIRST##*/}
# Fold in the C locale: under tr_TR, ${CMD,,} turns I into a dotless i, and an
# uppercase INCLUDE or ALIAS key would skip every check below.
fold_cmd() { local LC_ALL=C; CMD_LC=${CMD,,}; }
fold_cmd
if [[ "$CMD" =~ (^|[^[:alnum:]_.-])gh([^[:alnum:]_-]|$) ]]; then
  :
elif [ -n "$GH_WRAPPER_FIRST" ] \
  && [[ "$CMD" =~ (^|[^[:alnum:]_.-])"$GH_WRAPPER_FIRST"([^[:alnum:]_-]|$) ]]; then
  :
elif [[ "$CMD" =~ (^|[^[:alnum:]_.-])git([^[:alnum:]_-]|$) ]] \
  && [[ "$CMD" =~ (^|[^[:alnum:]_-])(commit|tag|notes|push)([^[:alnum:]_-]|$) ]]; then
  :
elif [[ "$CMD" =~ (^|[^[:alnum:]_.-])git([^[:alnum:]_-]|$) ]] \
  && [[ "$CMD_LC" =~ hookspath|include|alias|update-ref|send-pack|(^|[^[:alnum:]_-])config([^[:alnum:]_-]|$) ]]; then
  :
else
  exit 0
fi

[ -f "$TERMS_FILE" ] && [ -r "$TERMS_FILE" ] || exit 0

CWD=$(jq -r '.cwd // empty' <<<"$INPUT" 2>/dev/null) || CWD=""

HOOK_LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib"
PY_RC=0
RESULT=$(CWD="$CWD" HOOK_LIB="$HOOK_LIB" TERMS_FILE="$TERMS_FILE" \
  python3 -I "${SYG_PY_CACHE_ARG:--B}" - 3<<<"$CMD" <<'PYEOF' 2>/dev/null
import os
import signal
import sys
import time

START = time.monotonic()
# An import failure exits non-zero, which propagates out so hooks.json
# onFailure: "block" and run.sh fail-closed block the tool call.
sys.path.insert(0, os.environ["HOOK_LIB"])
import git_unanswered
from outbound import COMMAND_TEXT_LABEL, bypass_block_message, outbound_items, prepush_bypasses
from prepush_state import (enforcing_judge, global_install_present, public_judge,
                           text_owner_judge)
from private_terms import (HOOK_HEADROOM_SECONDS, compile_terms, context_line,
                           hook_budget_seconds, hook_limit_seconds, masked,
                           match_seconds, read_terms, scrub_home_path_wrappers,
                           seconds_text, spans)

cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
payload_cwd = os.environ.get("CWD") or "."
terms_file = os.environ["TERMS_FILE"]

BYPASS = "SYG_ALLOW_PRIVATE_TERM=1"
MAX_CONTEXT = 5
MAX_LINE = 160
MAX_LABELS = 8
MATCH_SECONDS = match_seconds()
# The whole check's limit: the hook's own timeout (hooks.json, or run.sh event
# mode's per-hook timeout) less the headroom. Every bound blocks.
LIMIT = hook_limit_seconds()
BUDGET = hook_budget_seconds(LIMIT)


class MatchTimeout(BaseException):
    """The matching time box fired. BaseException, so no `except Exception` in
    the collection code can swallow it."""


class HookDeadline(BaseException):
    """The check's budget ran out. BaseException, for the same reason."""


ARMED = [HookDeadline]  # what the alarm raises: MatchTimeout while the knob box is the shorter bound
DONE = [False]  # set once the check has left its try body, so a late alarm cannot raise outside the handlers


def on_alarm(_signum, _frame):
    # A late alarm after the check finished must not raise outside the handlers.
    if not DONE[0]:
        raise ARMED[0]()


def done_exit():
    DONE[0] = True
    signal.setitimer(signal.ITIMER_REAL, 0)
    sys.exit(0)


def deadline_block():
    DONE[0] = True
    signal.setitimer(signal.ITIMER_REAL, 0)
    print(f"private-term-guard: checking took longer than its {seconds_text(BUDGET)} s budget "
          f"(the hook's {seconds_text(LIMIT)} s limit less {HOOK_HEADROOM_SECONDS} s); "
          "blocked so the command does not run unchecked. Retry; if it recurs, the staged diff "
          "or body files may be too large to scan in time.")
    done_exit()


def git_unanswered_block(calls):
    DONE[0] = True
    signal.setitimer(signal.ITIMER_REAL, 0)
    what = ", ".join(dict.fromkeys(calls))
    print(f"private-term-guard: git did not answer (a timeout, start failure or signal; {what}); "
          "blocked so the command does not run unchecked. Retry; if git is just slow here, "
          "raise SYG_HOOK_GIT_TIMEOUT_SECONDS (each call is also capped by the hook's own time limit).")
    done_exit()


if BUDGET <= 0:
    print(f"private-term-guard: no time budget to check in (the hook's {seconds_text(LIMIT)} s limit is at most "
          f"the {HOOK_HEADROOM_SECONDS} s headroom); blocked so the command does not run unchecked.")
    sys.exit(0)

# Arm the git record here, once the budget is known (nothing above ran git): the
# knob, the circuit breaker and ONE deadline (the budget left) apply to this hook only.
git_unanswered.arm(BUDGET - (time.monotonic() - START))


def kind_key(it):
    """A name for the item's source that carries no user text."""
    if it.kind == "text":
        return COMMAND_TEXT_LABEL
    if it.kind == "file":
        return "file"
    if it.kind == "staged":
        return "staged lines (see git diff --cached)"
    if it.kind == "commit-message":
        return f"commit {it.sha} message"
    if it.kind == "commit-diff":
        return f"commit {it.sha} diff"
    return "outbound text"


hit_terms = set()
keys = []        # kind keys in order of first hit
body_files = set()
context = []
box = MATCH_SECONDS
signal.signal(signal.SIGALRM, on_alarm)
try:
    first = BUDGET - (time.monotonic() - START)
    if first <= 0:
        raise HookDeadline()
    signal.setitimer(signal.ITIMER_REAL, first)
    terms = read_terms(terms_file)  # [(line number in the file, regex source)]
    if not terms:
        done_exit()

    # The repo flag of a directory; one outside any git work tree is judged by the
    # event cwd's repo (fail closed on a tracking miss).
    is_public = public_judge(payload_cwd)
    in_force = enforcing_judge(payload_cwd)

    # The ways past the pre-push block only where that hook is in force.
    bypass_tokens = prepush_bypasses(cmd, payload_cwd, BYPASS,
                                     dir_filter=in_force,
                                     global_filter=global_install_present)
    if bypass_tokens:
        DONE[0] = True
        print(bypass_block_message(bypass_tokens, BYPASS))
        done_exit()

    # Same-text push shapes (the prepush review's MUST-FIX 1): a bypass token in
    # the text that the owner's bypass waives (SYG_ALLOW_PRIVATE_TERM=1 git push
    # --no-verify beside the commit) leaves what the push sends uncovered, so the
    # commit text stays with this hook: no hand-over while any token would count.
    owner = None if prepush_bypasses(cmd, payload_cwd, None,
                                     dir_filter=in_force,
                                     global_filter=global_install_present) \
        else text_owner_judge(payload_cwd, terms_file)

    items = outbound_items(cmd, payload_cwd, BYPASS, dir_filter=is_public,
                           commit_text_owner=owner)
    # Every git call has run by now (the list is materialized, and the repo-flag
    # and pre-push reads above are in the record too). A git that did not answer
    # says nothing about the repo, so the command is not let through unchecked.
    silent = git_unanswered.unanswered()
    if silent:
        git_unanswered_block(silent)
    if not items:
        done_exit()

    compiled, bad_line = compile_terms(terms)  # [(term number, regex)]
    if compiled is None:
        DONE[0] = True
        print(f"private-term-guard: {terms_file} line {bad_line} is not a valid regex; fix it")
        done_exit()

    # Matching gets the shorter of the knob's box and what the budget has left;
    # the alarm raises the exception of the bound that is shorter.
    left = BUDGET - (time.monotonic() - START)
    if MATCH_SECONDS < left:
        ARMED[0], box = MatchTimeout, MATCH_SECONDS
    else:
        ARMED[0], box = HookDeadline, left
    if box <= 0:
        raise HookDeadline()
    signal.setitimer(signal.ITIMER_REAL, box)
    for it in items:
        text = (scrub_home_path_wrappers(it.text)
                if it.kind == "text" and it.label == COMMAND_TEXT_LABEL and it.text == cmd
                else it.text)
        found = spans(compiled, text)
        if not found:
            continue
        hit_terms.update(n for _s, _e, n in found)
        key = kind_key(it)
        if key == "file":
            body_files.add(it.label)
        if key in keys:
            continue
        keys.append(key)
        if len(context) < MAX_CONTEXT:
            shown_key = "a body file" if key == "file" else key
            context.append(f"  {shown_key}: {context_line(masked(text, found))}"[:MAX_LINE])
    DONE[0] = True
except HookDeadline:
    DONE[0] = True
    deadline_block()
except MatchTimeout:
    DONE[0] = True
    print(f"private-term-guard: matching the terms took over {seconds_text(box)} s; "
          f"simplify the patterns in {terms_file}")
    done_exit()
except Exception:
    # An ordinary error while collecting or matching: with a git call on the
    # record the command is blocked on it; with none, it is re-raised (non-zero
    # exit, blocking under hooks.json onFailure: "block" and run.sh fail-closed).
    DONE[0] = True
    silent = git_unanswered.unanswered()
    if silent:
        git_unanswered_block(silent)
    raise
finally:
    DONE[0] = True
    signal.setitimer(signal.ITIMER_REAL, 0)

if not keys:
    sys.exit(0)


def label_of(key):
    if key != "file":
        return key
    return "a body file" if len(body_files) == 1 else f"{len(body_files)} body files"


shown = [label_of(k) for k in keys[:MAX_LABELS]]
more = f" and {len(keys) - MAX_LABELS} more" if len(keys) > MAX_LABELS else ""
print(f"blocked: a private term (#{min(hit_terms)} in $SYG_PRIVATE_TERMS_FILE) would go out "
      f"to a public repo; matched in: {'; '.join(shown)}{more}.")
for line in context:
    print(line)
print("Retry with the term reworded to a generic description (the masked lines above show where; "
      "for a body file, edit the file first). "
      "Only on the owner's word: prefix the command itself with SYG_ALLOW_PRIVATE_TERM=1.")
PYEOF
) || PY_RC=$?
if [ "$PY_RC" -ne 0 ]; then
  [ "$PY_RC" -eq 2 ] && exit 1
  exit "$PY_RC"
fi

[ -n "$RESULT" ] || exit 0
printf '%s\n' "$RESULT" >&2
exit 2
