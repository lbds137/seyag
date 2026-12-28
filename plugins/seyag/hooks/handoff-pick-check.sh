#!/usr/bin/env bash
# Stop hook: when a turn writes a handoff but the closing assistant message
# names no next-session pick, block the stop once and remind.
#
# Trigger — both conditions must hold in the current turn:
#   (a) A tool_use block in the current turn wrote a handoff: an Edit, Write,
#       MultiEdit or NotebookEdit whose `.input.file_path` (or
#       `.input.notebook_path`) matches SYG_HANDOFF_PATHS (a Python regex) and,
#       on the wired SYG_HANDOFF_PATHS branch, whose `.input` strings or
#       resolved file section matches SYG_HANDOFF_SECTIONS (a multiline Python
#       regex, default `^##[ \t]*Handoff\b` — Handoff only, TASK-151: a
#       `## Next`-only edit queues work, it is not a unit-closing handoff), or a
#       Bash tool_use whose
#       `.input.command` matches SYG_HANDOFF_CMDS (a Python regex, e.g.
#       `myrole --set`): on the wired branch the match runs against each
#       executed simple command's argv joined back with single spaces
#       (`command_argvs`), so a command carrying the pattern only as data (an
#       env-assignment prefix, a heredoc body) is not a handoff write; when the
#       command is too ambiguous to split into argvs, the raw command text is
#       searched, as before (TASK-108).
#   (b) The turn's closing text — the Stop envelope's last_assistant_message
#       when non-blank, else the last assistant text written after the turn's
#       last tool_use ("" when none follows it; `turn_scan.closing_text`) —
#       contains none of the pick tokens: `/clear`, `/compact`, or the
#       standalone word `keep` (case-insensitive, word-bounded). A pick claim
#       in mid-turn narration followed by a later tool call is not a closing
#       claim, and a closing the transcript does not carry yields "" (the same
#       fail-closed block-once as a signed-empty closing).
#
#       Compact fallback: when the `/compact` pick cannot be applied
#       (a live wake cron holds restarts, or a restart-applied compact drops
#       model effort) and the next unit needs nothing from the owner, start
#       that unit instead, record `keep`, and let in-session compaction apply
#       the boundary; owner-needing units still stop and name it.
#
# A file-tool write is checkpoint-only, and not a handoff write, only when every
# non-blank line of every text it adds is a checkpoint line (starts with
# `Checkpoint`, optionally after a list marker or `**`, any case), at least one
# line is one, and none of the added text matches the handoff sections heading.
# Such a write does not count under (a), so a mid-unit checkpoint note does not
# demand a pick. Any other line (a real close beside checkpoint bullets, or a
# path-only write with other content) keeps the write counting. A write that
# adds a section heading always counts. Known consequence: a multi-line
# checkpoint note whose continuation lines are not checkpoint lines now counts
# (a false positive, accepted; start each line of a checkpoint note with
# `Checkpoint` or a list marker plus it). Known residual, not fixed: an Edit
# whose new_string is checkpoint-only replacing a real close is still exempt,
# because only the new text is inspected. The pick is demanded at the unit
# close; an earlier close in the same turn still counts. Bash writes get no
# such exemption.
#
# Toggle: when SYG_HANDOFF_PATHS or SYG_HANDOFF_CMDS is set, matches those
# patterns (replacing the built-in path defaults); when both are unset or empty
# (unwired), falls back to default handoff file paths (HANDOFF.md, handoff.md)
# and appends a one-line setup hint naming SYG_HANDOFF_PATHS and
# SYG_HANDOFF_CMDS (and the built-in pattern to keep the defaults while
# silencing the hint) so an unwired deployment is visible rather than silently
# inert. On the wired SYG_HANDOFF_PATHS branch, SYG_HANDOFF_SECTIONS narrows
# file-tool matches to inputs carrying a matching section heading (unset uses
# the case-sensitive default `^##[ \t]*Handoff\b`, Handoff only, TASK-151: a
# `## Next`-only edit queues work, it is not a unit-closing handoff;
# set-but-empty `""`
# disables narrowing for path-only matching; the built-in default paths, even
# when wired, and SYG_HANDOFF_CMDS Bash writes are not narrowed). SYG_HANDOFF_CMDS
# matches executed argvs joined with single spaces, with a raw-text fallback for
# ambiguous commands (trigger (a), TASK-108).
# SYG_DISABLE=handoff-pick-check turns the component off.
#
# SYG_PICK_CMD (emitter mode): a single-line command the machine names for
# recording the boundary pick (`<cmd> clear|compact|keep`). When set (non-empty,
# no newline or carriage return, and shlex-splittable to at least one word), the
# pick counts only when the turn RAN that command: a Bash tool_use whose
# command's simple-command argv starts with the command's words, followed by
# clear, compact or keep (a path form such as `/opt/bin/<cmd>` matches on its
# basename). The call must sit in the same record as the handoff write or in a
# later one (`<handoff> && <cmd> clear` passes), and its tool_result must not
# carry is_error (a result not yet written counts). Pick words in the closing
# text do not count in this mode; a mention (`grep <cmd>`, `echo <cmd> clear`,
# `<cmd> --help`) is not a call, because argv[0] must be the command. An
# ambiguous Bash command (a backslash, `$'`, a quoted `#`) yields no argvs from
# the strict reader, so its LAST top-level statement is recovered conservatively
# (`turn_scan.tail_command_argvs`, TASK-181) and an emitter call chained after
# the ambiguous part (`sed 's/a\./b/' f; grep -c x f; <cmd> keep`) counts.
# Residual, accepted: a pick inside an unbalanced quote, a heredoc body, a
# wrapper body (`bash -c`, `eval`, `xargs`, `watch`, …) or a command
# substitution in such a command is still not seen and the gate blocks once
# (fail-closed); run the pick as its own call. Unset,
# empty or multi-line keeps the text-match behaviour above, unchanged.
# Reminder, not proof, accepted: like the text mode, this is a block-once
# reminder. A matched argv inside a short-circuited chain (`true || <cmd>
# clear`) counts, `is_error` describes the whole Bash call, the last-call
# position is not checked, and the emitter's own record (not this gate) is
# what a machine acts on. The basename match is deliberate in both directions:
# any directory's `<cmd>` counts, and a bare-name call counts when the value is
# a path. Order inside one record is not checked: `<cmd> keep && <handoff>` and
# an emitter block placed before the handoff block in the same record both
# count. An ASCII-whitespace-only (` \t\n\r\v\f`) value is unset in both
# hooks; any other single-line value turns emitter mode on (an unbalanced quote
# falls back to a whitespace split; an empty first word matches no call).
#
# Stale-pick trigger (component `stale-pick`, on in `full`; `SYG_DISABLE=stale-pick`
# turns it off). Emitter mode only, and only when the turn wrote no handoff. It
# blocks once when all of these hold: (a) the turn starts with a task-notification
# entry, not owner input; (b) the turn runs no pick command; (c) walking back from
# the turn start, the newest pick is an earlier `<cmd> clear` or `<cmd> compact`
# call, with no owner turn, compaction or `keep` call between them (a
# task-notification turn, and a no-origin user entry whose text starts with
# `<command-name>`, `<local-command` or `<bash-input>`, are skipped over; any other
# genuine user entry ends the walk as ok); (d) no background task the
# transcript shows is still running (`handback_tasks.live_task_ids`; any error there
# counts as none live); (e) the fire-once memory: the state file
# ${XDG_STATE_HOME:-~/.local/state}/seyag/handoff-pick-check/<transcript
# basename>.stale holds the turn start's byte offset once it has fired, so the next
# stop of that turn proceeds. The cause: a host that applies a pick only when it is
# newer than the turn start reads an earlier pick as stale on such a turn, and the
# session sits idle. The block asks for the pick to be re-run as the turn's last call.
#
# Prose-pick trigger (component `prose-pick`, on in `full`; `SYG_DISABLE=prose-pick`
# turns it off). Emitter mode only, and only when the turn wrote no handoff; when the
# stale-pick trigger's preconditions (a)-(c) apply, stale-pick takes precedence and
# this trigger does not run. Otherwise, if the turn ran no pick command, it scans
# each sentence (capped at 2000 chars) of the closing text (the same selection as
# the handoff pick: `last_assistant_message` when non-blank, else the last text
# after the turn's last tool_use) for `/clear` or `/compact` named as a present pick — near a
# claim word (`stands`, `queued`, `recorded`, `scheduled`) or `now`, or, in a sentence
# with no future marker, paired with `still`/`already`/`now` and a
# `pick`/`recommend`/`suggest` word or a non-question leading `Pick:`/
# `Next-session pick:`/`Context pick:` label; a non-question `My`/`The`/`Boundary pick:`
# label bound directly to the token (taking exclusive ownership of sentences with that
# heading); or a non-question clause-start direct present-tense declaration bound
# directly to the token (`pick`/`recommendation is|stays <tok>`,
# `I recommend|suggest <tok>`, or `<tok> is my|the pick|recommendation`, excluding
# future, conditional, and boundary-forecast markers outside `;`-bounded `because`/
# `since` rationales) (`SYG_PROSE_PICK_RE` replaces the per-sentence
# case-insensitive Python regex; an invalid regex falls back to the default).
# If a background task is still live
# (`handback_tasks.live_task_ids`), the stop passes and records the turn start's byte
# offset in `<transcript basename>.prose-owed`; a later no-handoff turn without an
# emitter call carries the obligation forward and fires `prose:owed` once live work
# has ended, unless an emitter call, a genuine owner turn, a `compact_boundary` after
# that offset, or aging out of the 4 MB tail cancels `.prose-owed`. Fire-once memory:
# `<transcript basename>.prose` holds the turn start's byte offset once `prose:emitter`
# or `prose:owed` has fired, so the next stop of that turn proceeds. Known residuals,
# accepted: a forecast without a future marker can fire (block-once bounds it), and
# a pick named only as `keep` is not detected.
#
# Next-unit trigger (component `next-unit`, on in `full`; `SYG_DISABLE=next-unit`
# turns it off). Emitter mode only, only when the turn wrote no handoff (the
# handoff trigger owns handoff turns), and checked after stale-pick and
# prose-pick — a closing naming a pick token belongs to prose-pick, and the
# first fire wins (verdicts exit). Accepted residual: a pending `.prose-owed`
# with live background work also exits `ok` before next-unit runs, so that
# turn's next-unit closing is never recorded in `.next-owed`. It blocks once
# when the turn ran no pick
# command and the closing text (the same closing selection as the handoff pick,
# TASK-271) names the next unit without starting it: a line that, after leading
# bullets or markup, starts with `next` or `next up` followed by `:`, `=` or
# ` is` and the named unit ("Next: TASK-95", "Next up: TASK-95", "Next is
# TASK-95"), or a closing-final `<X> is next` / `<X> are next` tail
# ("config2-fix is next", "the sweep and the flip are next")
# (`SYG_NEXT_UNIT_RE` replaces the line-anchored default regex; an invalid
# regex falls back to it; the closing-final tail shape is always the built-in
# one). Vetoed: a `/clear` or `/compact` token anywhere in the closing, or a
# `?` in the matching line. Future-marker phrases are NOT vetoed (a stated
# intention with no work after it is exactly the idle shape this trigger
# exists for), and the naming must sit in the CLOSING, so work started after
# the naming (a later tool call) structurally excludes it; pick-label closings
# ("Next-session pick: /clear") stay prose-pick's — the pick-token veto keeps
# this trigger out of their way. If a background task is still live
# (`handback_tasks.live_task_ids`), the stop passes and records the turn
# start's byte offset in `<transcript basename>.next-owed` (same cancel rules
# as `.prose-owed`: an emitter call, a genuine owner turn, a `compact_boundary`
# past that offset, or aging out of the 4 MB tail); a later no-handoff,
# no-emitter turn carries the obligation and fires `next:owed` once live work
# has ended. Fire-once memory: `<transcript basename>.next` holds the turn
# start's byte offset once `next:emitter` or `next:owed` has fired (the same
# fail-open rules as `.prose`), so the next stop of that turn proceeds.
#
# Known false negative, accepted: a closing using `keep` in an ordinary sense
# (e.g. "I will keep the old flag") counts as a pick under the word-bounded
# match; the convention states the pick explicitly ("Pick: keep"), block-once
# bounds the miss, and a pick-shaped regex was rejected as brittle. In-section
# Edit/MultiEdit writes without heading lines in their input strings are
# resolved from the file on disk (capped at 1 MiB): a `new_string`/`old_string`
# whose first in-file occurrence lies under a different section than the edited
# one (short or repeated strings) can misresolve; a deletion (`new_string`
# absent, empty, or whitespace-only) whose `old_string` is absent from disk
# passes silently (unlocatable post-edit), while other unresolvable edits fire
# (fail-closed); partially-invalid bytes decode with `errors="replace"` and
# resolve normally (only a wholly-unreadable first MiB fails closed); and the
# 1 MiB cap is not detected — strings beyond it simply resolve as not-found
# (deletions pass, other edits fire); and a `#` line inside a fenced code
# block resolves as a section that cannot match (the block machinery is
# disproportionate for a block-once gate).
#
# Known residual, accepted: the envelope's last_assistant_message is truncated
# for long closings (it ends "… [+N chars]"); a pick token cut by the
# truncation still blocks — the fail-closed direction this gate prefers. The
# same fail-closed block-once follows when the envelope field is blank and no
# usable pick token exists in the turn's transcript text (one measured trigger,
# TASK-67: closings recorded only as signed-empty thinking blocks, an
# Anthropic-lane shape); the retry passes on `stop_hook_active` without being
# judged again — every block here is bounded to one.
#
# Enforcement geometry mirrors the sibling Stop hooks: a deterministic scan of
# the current turn in a bounded transcript tail, blocking at most once per
# turn-end via the native `stop_hook_active` flag and at most once per handoff
# write via the fire-once memory below. Every external doubt — no jq, no
# python3, missing or unreadable transcript, no genuine user turn boundary in
# the tail, or a broken regex in SYG_HANDOFF_PATHS / SYG_HANDOFF_CMDS /
# SYG_HANDOFF_SECTIONS (a broken SYG_HANDOFF_SECTIONS disables the file branch
# like a broken SYG_HANDOFF_PATHS, never the SYG_HANDOFF_CMDS gate) — exits 0
# (fail-open).
#
# Fire-once memory: the first reaction to a handoff write is the last.
# Cron/scheduled prompts and stop-hook feedback arrive as isMeta user entries
# and never bound a turn, so poll turn-ends share the last owner turn's
# window; without memory, one write re-arms the gate at every poll stop until
# a closing happens to name a pick. The state file
# ${XDG_STATE_HOME:-~/.local/state}/seyag/handoff-pick-check/<transcript
# basename>.offset holds the byte offset (decimal) of the START of the newest
# matching write record the gate has accounted for — advanced on a fire AND on
# a pick-accompanied pass (a picked write must not re-arm absorbed poll turns
# either). A later evaluation blocks only when a matching write starts PAST
# the stored offset; transcripts append only within a session, so a start
# offset identifies a write. Unreadable, corrupt or unwritable state (the
# directory included) fails open: the gate degrades to firing on every
# evaluation of an unaccounted write, as it did before.
#
# The rules for what counts as a handoff write, a pick token and a pick-command
# call, and the turn boundary, are code in lib/handoff_scan.py, which the
# session-event helper (lib/session_events.py) reads too; the triggers, the
# fire-once memory and the messages are here.
#
# Pinned by handoff-pick-check.probe.sh.
#
# The seyag rules (rules/core.md) § "Sessions and handoffs".

set -uo pipefail

INPUT=$(cat)

# Already blocked once this turn-end → allow the stop (no infinite loop).
ACTIVE=$(jq -r '.stop_hook_active // false' <<<"$INPUT" 2>/dev/null || echo "false")
[ "$ACTIVE" = "true" ] && exit 0

TRANSCRIPT=$(jq -r '.transcript_path // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -z "$TRANSCRIPT" ] || [ ! -f "$TRANSCRIPT" ] && exit 0
# Stop envelope's last_assistant_message: closing text before the async transcript catches up.
LAM=$(jq -r '.last_assistant_message // empty' <<<"$INPUT" 2>/dev/null || echo "")

# SYG_PICK_CMD (emitter mode, see the header): passed on only when non-empty and
# free of newlines and carriage returns; otherwise empty, and the text match runs.
PICK_CMD="${SYG_PICK_CMD:-}"
case "$PICK_CMD" in *$'\n'* | *$'\r'*) PICK_CMD="" ;; esac

HOOKS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK_LIB="$HOOKS_DIR/lib"

# The stale-pick, prose-pick and next-unit triggers (see the header) are their own
# components; the same guarded source as context-size-reminder.sh. Unreadable
# components.sh leaves them on.
STALE_ON=1
PROSE_ON=1
NEXT_ON=1
if [ -r "$HOOKS_DIR/lib/components.sh" ] && source "$HOOKS_DIR/lib/components.sh" 2>/dev/null \
    && declare -F syg_enabled >/dev/null; then
    syg_enabled stale-pick || STALE_ON=0
    syg_enabled prose-pick || PROSE_ON=0
    syg_enabled next-unit || NEXT_ON=0
fi

VERDICT=$(PICK_CMD="$PICK_CMD" STALE_ON="$STALE_ON" PROSE_ON="$PROSE_ON" NEXT_ON="$NEXT_ON" PROSE_RE="${SYG_PROSE_PICK_RE:-}" NEXT_RE="${SYG_NEXT_UNIT_RE:-}" HOOK_LIB="$HOOK_LIB" TRANSCRIPT="$TRANSCRIPT" LAM="$LAM" python3 -I "${SYG_PY_CACHE_ARG:--B}" << 'PYEOF'
import os, re, sys

# Shared lib: what counts as a handoff write and as a pick (lib/handoff_scan.py,
# also read by lib/session_events.py) and the closing selection (TASK-271). A
# failed import dies into the hook's `|| exit 0` fail-open.
sys.path.insert(0, os.environ["HOOK_LIB"])
import handoff_scan  # noqa: E402
from handoff_scan import is_genuine_user, text_pick  # noqa: E402
from turn_scan import closing_text  # noqa: E402

handoff_cfg = handoff_scan.load_config(os.environ)
wired = handoff_cfg.wired
if handoff_cfg.paths_re is None and handoff_cfg.cmds_re is None:
    print("ok"); sys.exit()

path = os.environ["TRANSCRIPT"]
records = handoff_scan.load_offset_records(path)
if records is None:
    print("ok"); sys.exit()
turn_start = handoff_scan.turn_start_index(records)
if turn_start is None:
    print("ok"); sys.exit()
turn = records[turn_start:]

# Emitter mode (SYG_PICK_CMD): the pick is the recorded call, not a text token.
# Parsed here so both triggers (the handoff pick and the stale pick) share it.
emitter_words = handoff_scan.parse_emitter(os.environ.get("PICK_CMD", ""))
if emitter_words is not None:
    # tool_use id -> whether its tool_result carries is_error: true (all records).
    tool_errors = handoff_scan.tool_error_map(records)

    def emitter_calls(entries):
        return handoff_scan.emitter_calls(entries, emitter_words, tool_errors)


newest_write = handoff_scan.newest_handoff_write(turn, handoff_cfg)
newest_write_off = None if newest_write is None else newest_write[0]

state_home = os.environ.get("XDG_STATE_HOME") or "~/.local/state"
state_dir = os.path.join(os.path.expanduser(state_home), "seyag", "handoff-pick-check")


def origin_kind(entry):
    origin = entry.get("origin")
    return origin.get("kind") if isinstance(origin, dict) else None


def genuine_text(entry):
    # The same text is_genuine_user reads: a string, or the first text block.
    content = entry.get("message", {}).get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        for block in content:
            if isinstance(block, dict) and block.get("type") == "text":
                text = block.get("text")
                return text if isinstance(text, str) else ""
    return ""


COMMAND_PREFIXES = ("<command-name>", "<local-command", "<bash-input>")


def is_owner_turn(entry):
    if not is_genuine_user(entry):
        return False
    kind = origin_kind(entry)
    if kind == "human":
        return True
    return kind != "task-notification" and not genuine_text(entry).lstrip().startswith(COMMAND_PREFIXES)


def earlier_pick_is_latest():
    """True when the newest pick before this turn is an earlier clear or compact,
    with no owner turn, compaction or keep call between them."""
    for i in range(turn_start - 1, -1, -1):
        entry = records[i][1]
        if entry.get("type") == "system" and entry.get("subtype") == "compact_boundary":
            return False
        if is_genuine_user(entry):
            if is_owner_turn(entry):
                return False
            continue
        if entry.get("type") == "assistant":
            calls = list(emitter_calls([records[i]]))
            if calls:
                word = calls[-1][1]
                if word in ("clear", "compact"):
                    return True
                if word == "keep":
                    return False
    return False


def live_tasks():
    # Live background tasks: the module reads HT_TRANSCRIPT when set, so pop it.
    os.environ.pop("HT_TRANSCRIPT", None)
    try:
        import handback_tasks  # noqa: E402
        return handback_tasks.live_task_ids(e for _, e in records)
    except Exception:
        return []


def stale_pick_verdict():
    """When the stale-pick preconditions (a)-(c) hold, print the stale-pick
    verdict and exit; otherwise return. See the hook header, trigger (a) to (e)."""
    origin = records[turn_start][1].get("origin")
    if not (isinstance(origin, dict) and origin.get("kind") == "task-notification"):
        return
    if any(True for _ in emitter_calls(turn)):
        return
    if not earlier_pick_is_latest():
        return
    if live_tasks():
        print("ok"); sys.exit()
    stale_file = os.path.join(state_dir, os.path.basename(path) + ".stale")
    marker = str(records[turn_start][0])
    try:
        with open(stale_file) as f:
            if f.read().strip() == marker:
                print("ok"); sys.exit()  # this turn start already fired
    except OSError:
        pass
    try:
        os.makedirs(state_dir, exist_ok=True)
        with open(stale_file, "w") as f:
            f.write(marker)
    except OSError:
        pass  # fail-open: no memory → the next stop of this turn fires again
    print("stale:emitter"); sys.exit()


_TOK = r"(?<![\w/])/(?:clear|compact)(?![\w/-])"
_CLAIM = r"(?:stands|queued|recorded|scheduled)"
_FUT = r"(?:\b(?:once|after|when|then|there|will|later|until|before)\b|'ll\b)"
_BOUND_FUT = r"(?:\bat\s+(?:that|either)\s+(?:point|boundary)\b|\bnext\s+clean\s+boundary\b)"
_COND = r"(?:\b(?:if|would|could|might|whether|unless)\b)"
_VETO = r"(?:" + _FUT + r"|" + _BOUND_FUT + r"|" + _COND + r")"
_WRAP = r"[*_` \t:]*"
_NEW_LABEL_HEAD = r"[\s*_>-]*(?:my|the|boundary)\s+pick[*_]*[ \t]*:"
_NEW_LABEL = _NEW_LABEL_HEAD + _WRAP + _TOK
_CLAUSE = r"(?:\A[\s*_>-]*|(?:[,;—–]|--|\b(?:so|and|but))\s+[*_`]*)"
_SUBJ = r"(?:(?:my|the|next(?:-session)?|context|boundary)\s+)?"
_DECL = (
    _CLAUSE + r"(?:" + _SUBJ + r"(?:pick|recommendation)[*_]*\s+(?:is|stays)\b" + _WRAP + _TOK
    + r"|i\s+(?:recommend|suggest)\b" + _WRAP + _TOK
    + r"|" + _TOK + r"[*_` \t]+is\s+(?:my|the)\s+(?:pick|recommendation)\b)"
)
_GAP4 = r"[^\w/]+(?:\w+[^\w/]+){0,4}?"
_GAP2 = r"[^\w/]+(?:\w+[^\w/]+){0,2}?"
_GAP6 = r"[^\w/]+(?:\w+[^\w/]+){0,6}?"
_NON_NEW_LABEL = (
    r"\A(?!" + _NEW_LABEL_HEAD + r")(?:"
    + r"[^\n]*(?:"
    + r"\b" + _CLAIM + r"\b" + _GAP4 + _TOK
    + r"|" + _TOK + _GAP4 + _CLAIM + r"\b"
    + r"|" + _TOK + _GAP2 + r"now\b"
    + r"|\bnow\b" + _GAP4 + _TOK
    + r")"
    + r"|[\s*_>-]*now\b" + _GAP6 + _TOK  # sentence-initial "Now is a good time to /compact"
    + r"|(?=[^\n]*" + _TOK + r")(?![^\n]*" + _FUT + r")"
    r"(?:(?=[^\n]*\b(?:still|already|now)\b)(?=[^\n]*\b(?:pick|picks|picked|recommend\w*|suggest\w*)\b)"
    r"|(?![^\n]*\?)[\s*_>-]*(?:next-session\s+|context\s+)?pick\s*\**\s*:)"
    + r"|(?![^\n]*\?)(?=[^\n]*" + _DECL + r")"
    r"(?:(?!" + _VETO + r")[^\n])*?" + _DECL
    + r"(?:(?!" + _VETO + r"|\b(?:because|since)\b)[^\n])*"
    r"(?:\b(?:because|since)\b[^;\n]*(?:;\s*(?:(?!" + _VETO + r")[^\n])*)?)?(?:\n|\Z)"
    + r")"
)
DEFAULT_PROSE_RE = (
    r"\A(?![^\n]*\?)(?![^\n]*" + _FUT + r")" + _NEW_LABEL
    + r"|" + _NON_NEW_LABEL
)
SENT = re.compile(r"[^.!?\n]*(?:[.!?]+|\n|$)")


def unlink_quiet(p):
    try:
        os.unlink(p)
    except OSError:
        pass


def fire_once_prose(marker):
    prose_file = os.path.join(state_dir, os.path.basename(path) + ".prose")
    try:
        with open(prose_file) as f:
            if f.read().strip() == marker:
                return False
    except OSError:
        pass
    try:
        os.makedirs(state_dir, exist_ok=True)
        with open(prose_file, "w") as f:
            f.write(marker)
    except OSError:
        pass
    return True


def prose_pick_verdict():
    """Print the prose-pick verdict and exit; RETURNS (falling through to the
    next-unit trigger) when the turn ran a pick command or the closing names
    no prose pick. See the hook header."""
    owed_file = os.path.join(state_dir, os.path.basename(path) + ".prose-owed")
    if any(True for _ in emitter_calls(turn)):
        unlink_quiet(owed_file)
        return
    marker = str(records[turn_start][0])
    owed_off = None
    try:
        with open(owed_file) as f:
            owed_off = int(f.read().strip())
    except (OSError, ValueError):
        owed_off = None
    if owed_off is not None:
        has_owed = any(off == owed_off for off, _ in records)
        cancelled = not has_owed or any(
            off > owed_off
            and (
                is_owner_turn(e)
                or (e.get("type") == "system" and e.get("subtype") == "compact_boundary")
            )
            for off, e in records
        )
        if cancelled:
            unlink_quiet(owed_file)
        elif live_tasks():
            print("ok"); sys.exit()
        else:
            if fire_once_prose(marker):
                unlink_quiet(owed_file)
                print("prose:owed"); sys.exit()
            print("ok"); sys.exit()
    prose_re = re.compile(DEFAULT_PROSE_RE, re.I)
    override = os.environ.get("PROSE_RE", "")
    if override:
        try:
            prose_re = re.compile(override, re.I)
        except (re.error, TypeError, ValueError, RecursionError, OverflowError):
            pass
    # TASK-271: the closing-derived value only — mid-turn narration is not a
    # closing claim.
    scan_text = final_text
    if not any(prose_re.search(s[:2000]) for s in SENT.findall(scan_text)):
        return
    if live_tasks():
        try:
            os.makedirs(state_dir, exist_ok=True)
            with open(owed_file, "w") as f:
                f.write(marker)
        except OSError:
            pass
        print("ok"); sys.exit()
    if not fire_once_prose(marker):
        print("ok"); sys.exit()
    print("prose:emitter"); sys.exit()


# TASK-121: the next-unit trigger's patterns. Line form: after leading bullets or
# markup, `next` or `next up` followed by `:`, `=` or ` is` and the named unit.
# Tail form: a closing-final `<X> is/are next` line.
_NEXT_TOK_RE = re.compile(r"(?<![\w/])/(?:clear|compact)(?![\w/-])")
DEFAULT_NEXT_RE = (
    r"^[ \t]*[-*>~]*[ \t]*next(?:[ \t]+up)?[ \t]*[:=][ \t]*\S+"
    r"|^[ \t]*[-*>~]*[ \t]*next(?:[ \t]+up)?[ \t]+is[ \t]+\S+"
)
_NEXT_TAIL_RE = re.compile(r"\S[^\n]*\b(?:is|are)[ \t]+next\b[ \t]*[.!]*[ \t]*$")


def fire_once_next(marker):
    next_file = os.path.join(state_dir, os.path.basename(path) + ".next")
    try:
        with open(next_file) as f:
            if f.read().strip() == marker:
                return False
    except OSError:
        pass
    try:
        os.makedirs(state_dir, exist_ok=True)
        with open(next_file, "w") as f:
            f.write(marker)
    except OSError:
        pass
    return True


def next_unit_line(closing, line_re):
    """The matching line when the closing names the next unit, else None.
    Vetoed by a /clear or /compact token anywhere in the closing (that closing
    belongs to prose-pick) or a `?` in the matching line (the owner is being
    asked, not told)."""
    if _NEXT_TOK_RE.search(closing):
        return None
    for ln in closing.splitlines():
        if line_re.search(ln) and "?" not in ln:
            return ln
    stripped = closing.rstrip()
    last = stripped.rsplit("\n", 1)[-1] if stripped else ""
    if _NEXT_TAIL_RE.search(last) and "?" not in last:
        return last
    return None


def next_unit_verdict():
    """Print the next-unit verdict and exit; return (pass) otherwise. See the
    hook header: emitter mode, no handoff write, after stale-pick and
    prose-pick."""
    owed_file = os.path.join(state_dir, os.path.basename(path) + ".next-owed")
    if any(True for _ in emitter_calls(turn)):
        unlink_quiet(owed_file)
        return
    marker = str(records[turn_start][0])
    owed_off = None
    try:
        with open(owed_file) as f:
            owed_off = int(f.read().strip())
    except (OSError, ValueError):
        owed_off = None
    if owed_off is not None:
        has_owed = any(off == owed_off for off, _ in records)
        cancelled = not has_owed or any(
            off > owed_off
            and (
                is_owner_turn(e)
                or (e.get("type") == "system" and e.get("subtype") == "compact_boundary")
            )
            for off, e in records
        )
        if cancelled:
            unlink_quiet(owed_file)
        elif live_tasks():
            return
        else:
            if fire_once_next(marker):
                unlink_quiet(owed_file)
                print("next:owed"); sys.exit()
            return
    next_re = re.compile(DEFAULT_NEXT_RE, re.I | re.M)
    override = os.environ.get("NEXT_RE", "")
    if override:
        try:
            next_re = re.compile(override, re.I | re.M)
        except (re.error, TypeError, ValueError, RecursionError, OverflowError):
            pass
    if next_unit_line(final_text, next_re) is None:
        return
    if live_tasks():
        try:
            os.makedirs(state_dir, exist_ok=True)
            with open(owed_file, "w") as f:
                f.write(marker)
        except OSError:
            pass
        return
    if not fire_once_next(marker):
        return
    print("next:emitter"); sys.exit()


# Closing text (TASK-271): turn_scan.closing_text — the Stop envelope's
# last_assistant_message when non-blank, else the last assistant text written
# after the turn's last tool_use ("" when none follows it). A pick claim in
# mid-turn narration followed by a later tool call is not a closing claim; a
# signed-empty closing yields "", which names no text_pick — the same fail-closed
# block-once the header pins.
lam = os.environ.get("LAM", "")
final_text = closing_text([entry for _, entry in turn], lam)

if newest_write_off is None:
    if emitter_words is not None:
        if os.environ.get("STALE_ON") == "1":
            stale_pick_verdict()
        if os.environ.get("PROSE_ON") == "1":
            prose_pick_verdict()
        if os.environ.get("NEXT_ON") == "1":
            next_unit_verdict()
    print("ok"); sys.exit()

state_file = os.path.join(state_dir, os.path.basename(path) + ".offset")

stored = None
try:
    with open(state_file) as f:
        stored = int(f.read().strip())
except (OSError, ValueError):
    stored = None

if stored is not None and newest_write_off <= stored:
    print("ok"); sys.exit()  # this write already fired (or was picked for)

try:
    os.makedirs(state_dir, exist_ok=True)
    with open(state_file, "w") as f:
        f.write(str(newest_write_off))
except OSError:
    pass  # fail-open: no memory → every turn-end re-fires, as before

if emitter_words is not None:
    def emitter_recorded():
        return any(off >= newest_write_off for off, _ in emitter_calls(turn))

    print("ok" if emitter_recorded() else "missing:emitter")
elif text_pick(final_text) is not None:
    print("ok")
elif wired:
    print("missing")
else:
    print("missing:unwired")
PYEOF
) || exit 0

case "$VERDICT" in
  missing | missing:unwired | missing:emitter | stale:emitter | prose:emitter | prose:owed | next:emitter | next:owed) ;;
  *) exit 0 ;;
esac

if [ "$VERDICT" = "prose:emitter" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
HANDOFF PICK — pick named in prose, not run
The closing message names /clear or /compact as the boundary pick,
but this turn ran no pick command. A host that acts on the command's
record never sees a pick named only in prose, and the session sits
idle. Run it as the turn's last Bash call:
MSG
  printf '  %s clear|compact|keep\n' "$PICK_CMD" >&2
  cat >&2 << 'MSG2'
If that sentence was a forecast or a mention, not a pick, say so in one
line and stop again (this gate fires only once per turn — the next stop
proceeds). Off switch: SYG_DISABLE=prose-pick.
(the seyag rules, rules/core.md § "Sessions and handoffs")
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG2
  exit 2
fi

if [ "$VERDICT" = "prose:owed" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
HANDOFF PICK — a prose pick is still owed
An earlier turn named a pick in prose while background work was still
running; that work has ended, and no pick command has run since. A host
that acts on the command's record never sees a pick named only in prose,
and the session sits idle. Run it as the turn's last Bash call:
MSG
  printf '  %s clear|compact|keep\n' "$PICK_CMD" >&2
  cat >&2 << 'MSG2'
If that sentence was a forecast or a mention, not a pick, say so in one
line and stop again (this gate fires only once per turn — the next stop
proceeds). Off switch: SYG_DISABLE=prose-pick.
(the seyag rules, rules/core.md § "Sessions and handoffs")
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG2
  exit 2
fi

if [ "$VERDICT" = "stale:emitter" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
HANDOFF PICK — the pick went stale on a notification turn
This turn began with a background-task notification, not owner input,
and ended without running the pick command. A host that applies a pick
only when it is newer than the turn's start now reads the earlier pick
as stale, and the session sits idle. Re-run it as the turn's last Bash
call:
MSG
  printf '  %s clear|compact|keep\n' "$PICK_CMD" >&2
  cat >&2 << 'MSG2'
If more work is still pending (a background agent or job that will
notify again), say so in one line and stop again (this gate fires only
once per turn — the next stop proceeds). Off switch: SYG_DISABLE=stale-pick.
(the seyag rules, rules/core.md § "Sessions and handoffs")
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG2
  exit 2
fi

if [ "$VERDICT" = "next:emitter" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
HANDOFF PICK — the next unit is named, not started
The closing message names the next unit and the turn stops there:
no pick command ran and no work started after the naming, so the
session sits idle until the next prompt. Start the unit now, or
record the boundary pick as the turn's last Bash call:
MSG
  printf '  %s clear|compact|keep\n' "$PICK_CMD" >&2
  cat >&2 << 'MSG2'
If you are waiting on owner input or the unit is finished, say so in
one line and stop again (this gate fires only once per turn — the
next stop proceeds). Off switch: SYG_DISABLE=next-unit.
(the seyag rules, rules/core.md § "Sessions and handoffs")
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG2
  exit 2
fi

if [ "$VERDICT" = "next:owed" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
HANDOFF PICK — a named next unit is still owed
An earlier turn named the next unit while background work was still
running; that work has ended, and no pick command or new work has
started since. Start the unit now, or record the boundary pick as
the turn's last Bash call:
MSG
  printf '  %s clear|compact|keep\n' "$PICK_CMD" >&2
  cat >&2 << 'MSG2'
If you are waiting on owner input or the unit is finished, say so in
one line and stop again (this gate fires only once per turn — the
next stop proceeds). Off switch: SYG_DISABLE=next-unit.
(the seyag rules, rules/core.md § "Sessions and handoffs")
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG2
  exit 2
fi

if [ "$VERDICT" = "missing:emitter" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
HANDOFF PICK — handoff written without running the pick command
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This turn wrote a handoff, but no call to the pick command was found
after it (or its only call returned an error). Run it as the turn's
last Bash call, with one of the three picks:
MSG
  printf '  %s clear|compact|keep\n' "$PICK_CMD" >&2
  cat >&2 << 'MSG2'
  - clear (unrelated next unit)
  - compact (same thread)
  - keep (reply due within the hour; warm cache)
Leave the pick out of the reply; mention it only if the command fails
or is missing.

If this write was not a unit-closing handoff, say so in one line and
stop again (this gate fires only once per turn — the next stop
proceeds).
(the seyag rules, rules/core.md § "Sessions and handoffs")
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG2
  exit 2
fi

cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
HANDOFF PICK — handoff written without a next-session pick
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
This turn wrote a handoff, but your closing message named no
next-session pick. Name one pick:
  - /clear (unrelated next unit)
  - /compact (same thread)
  - keep (reply due within the hour; warm cache)
The owner runs it — never schedule wakeups to keep the cache warm —
and is every owner directive from this session on disk?

If this write was not a unit-closing handoff, say so in one line and
stop again (this gate fires only once per turn — the next stop
proceeds).
(the seyag rules, rules/core.md § "Sessions and handoffs")
MSG
if [ "$VERDICT" = "missing:unwired" ]; then
  cat >&2 << 'HINT'
Setup hint: SYG_HANDOFF_PATHS and SYG_HANDOFF_CMDS are unset; set them in .claude/seyag.toml (syg_handoff_paths, syg_handoff_cmds; or in settings.json env) to wire your project's handoff paths and commands (to keep the built-in defaults and silence this hint, set SYG_HANDOFF_PATHS to the built-in pattern `(^|/)(?:HANDOFF\.md|handoff\.md)$`).
HINT
fi
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" >&2
exit 2
