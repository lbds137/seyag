#!/bin/bash
# Stop hook: when the agent ends a turn on a question addressed to the user but
# never routed that ask through the lane's formal decision surface
# (AskUserQuestion or PushNotification; on SYG_BQ_NO_RC_LANES lanes,
# SendMessage to the coordinating session — the RC tools are invisible there),
# block the stop once and remind.
#
# Why it matters: remote control surfaces only formal tool decision points. A
# prose-only question is invisible on the phone, so the session silently stalls
# until the owner happens to open the terminal.
#
# Enforcement geometry mirrors promise-ledger-check.sh: a deterministic scan of
# the ASSISTANT'S OWN output in the current turn, blocking at most once via the
# native `stop_hook_active` flag (deliberately NOT an ack file — the retry
# mechanism is built into the Stop-hook contract). Every external failure — no
# jq, no python3, unreadable or unparseable transcript — exits 0: a missed
# reminder is cheaper than blocking every turn end.
#
# Block-once and the fire/silent table are pinned by
# blocking-question-channel-check.probe.sh.
#
# Known false-negative shapes, accepted under the fail-open cost model (the
# rule in the seyag rules (rules/core.md) is the primary mechanism; this is a
# backstop): a question followed by a trailing fenced code block, a closing
# "?" wrapped in quotes/parentheses, and a "?"-less option list ("Pick one:").
# Known false-positive shapes, accepted the same way (costs one acknowledged
# turn): a closing inline code span whose content ends in "?" ("Run `foo?`"),
# and a quoted mention of a pending marker with one quote of its pair missing,
# or two stray quotes pairing as a false "mention" (inch marks silence a real
# ask) — the marker pass strips only line-local balanced quoted spans.
# The start-it advice ERE relies on GNU grep's `\b` inside -E (the only such
# use under hooks/); on a grep without it the start-it specialization is
# simply missed — the standard banner still shows, the fail-open direction.
#
# With the Stop envelope's last_assistant_message as the closing text: the
# harness truncates long values (they end "… [+N chars]"), and a closing
# question cut by the truncation no longer ends the message — missed, the
# fail-open direction this hook already accepts. With a blank or absent field
# (the older-version path; current Claude Code carries it), the fallback reads
# the current turn only, and only text written after its last tool call
# (TASK-262): a closing recorded only as signed-empty thinking blocks
# (TASK-67) leaves no visible closing, and the turn passes rather than judging
# older prose. Remaining bound: with no turn boundary in an untruncated
# window, the whole window is read (the lenient no-boundary case below), so a
# prior turn's closing can still be judged there.
#
# The seyag rules (rules/core.md): blocking questions go through a formal
# channel.
#
# Lane routing: on lanes whose ANTHROPIC_BASE_URL matches SYG_BQ_NO_RC_LANES
# (an ERE; a broken regex fails open to the default advice, with a note on
# stderr), there is no Remote Control: the RC tools never credit the formal
# channel there (TASK-587), SendMessage to the coordinating session is the
# formal channel (same credit shape as PushNotification), and the banner
# routes the ask through it.
#
# Quiet hours (TASK-583): when SYG_ASK_QUIET_WINDOW is set, valid and `now`
# (local; SYG_ASK_QUIET_NOW overrides for probes only) is inside it, the
# formal channel is AskUserQuestion ONLY — a PushNotification would reach the
# owner's phone at night, and the ask hook's deny text forbids it — a closing
# that says a question is written down until the window's exact end time
# passes before the verdicts. A firing banner appends one quiet-hours block
# (both lane variants) telling the session to write the question down, carry
# on, and end with that closing.
#
# Formal-channel credit (TASK-589): errored and deny-marked asks never credit
# in either window; an errored tool_result covers the owner rejecting the
# dialog too, so after a rejection a fresh prose question is judged instead of
# credited. An answered ask stops crediting once any tool_use follows its
# tool_result; and PushNotification (out-of-window only) credits only when its
# tool_result is not errored (or missing on the turn's last tool_use), it sits
# after the last answered ask's result (or none exists), and either it is the
# turn's last tool_use or its input.message carries the same question
# (casefold + alphanumeric-only substring match in either direction, >= 12
# chars on both sides).
# On no-RC lanes the same credit shape covers SendMessage (the lane's formal
# channel); answered AskUserQuestions set no answered-ask bar there, since the
# owner never saw one.
# Record-keeping after the send (TASK-606, no-RC lanes and SendMessage only):
# a delivered SendMessage also credits, whatever the closing's words, when at
# least one record write follows it and every later tool_use is a record write
# or neutral. Record writes: a Write/Edit/MultiEdit/NotebookEdit of a
# SYG_CONTEXT_BLOCK_PATHS or /backlog/ path (never one holding /../), a single
# claude-role command, a command with a SYG_CONTEXT_BLOCK_CMDS prefix (a literal
# prefix, so a chained one counts whole, as in context-block-gate.sh), and
# "$SYG_PICK_CMD clear|compact|keep". Neutral: Read, Grep, Glob, ToolSearch,
# TaskStop, TaskCreate, TaskUpdate, TaskList, TaskGet, and any call whose
# result is errored or deny-marked. Neutral calls alone grant nothing: a send,
# then a Read, then a different question fires.
# Ask marker (TASK-606): every block writes the tools it asked for (SendMessage
# on a no-RC lane, else AskUserQuestion and PushNotification) to
# context-block-ask-<session> in SYG_STATE_DIR, and context-block-gate.sh lets
# one such call through a full context. Every stop, passing or not, first
# removes this session's marker, so an unused one ends with its turn. No session
# id or an unusable state dir writes nothing; the block itself is unaffected.
# Bounds: a push as the turn's last tool_use credits a
# closing question even when its text differs (the owner ruling's literal
# timing rule), and an answered ask followed only by the closing still credits
# (no-work-after-answer lenient shape: the owner answered seconds ago). A
# missing tool_result on the turn's last formal tool_use also credits
# (transcript-lag bound; missing results on earlier tool_uses stay
# non-crediting). A closing that claims the question is written down
# (in-window) never gets the start-it advice — its fix is the exact end time
# (the verdict header's fourth WD field marks it). The accepted start-it
# residual is a "should/want + start/begin" closing about a gate or spend unit
# — its fallback sentence still routes those to the formal channel, and the
# negative row pins the "let me know" form.
#
# Pending-marker pass: when the closing line does not end in "?", the final
# paragraph of the final assistant text (after stripping fenced ```...``` code
# blocks, line-local inline `...` code spans and line-local balanced quoted
# spans ("..." and “...” — a stripped span becomes " . " only when its text
# holds clause-punctuation characters, else a plain space; an unbalanced
# quote changes nothing, across lines too) is scanned case-insensitively against SYG_BQ_PENDING_MARKERS
# (a Python regex; unset uses the built-in default
# `say the word\b|waiting on you\b|needs? your (yes|go|call|input)\b|for you to (decide|test|check)\b`;
# set to empty disables the pass; a broken regex fails open). A match directly
# preceded in its own clause by a negator (nothing, no, not, none, nobody,
# never, …n't, with only filler words like "is" between, up to three words
# back) is ignored, so "nothing is waiting on you" does not fire; "no" also
# negates through its subject noun ("no questions are waiting on you", "no
# open questions are waiting on you": at most two words between "no" and the
# filler before the marker, TASK-451). The first
# matching line is quoted in the banner. A paragraph left holding only
# whitespace, dots and stripped-span placeholders does not become the scan
# scope (the previous paragraph is scanned, as before); a tripped line quotes
# the cleaned text, with ` . ` where a stripped span held clause-punctuation characters.

set -uo pipefail

INPUT=$(cat)

# One jq for both fields; the session id is folded as context-block-gate.sh
# folds it. A failed jq leaves both empty.
{ IFS= read -r ACTIVE; IFS= read -r SID; } < <(jq -r '(.stop_hook_active // false),
  (.session_id // "" | gsub("[^A-Za-z0-9._-]"; "_"))' <<<"$INPUT" 2>/dev/null)

# Every stop, passing ones included, first removes this session's ask marker:
# one left unused would let a call through a context block armed much later.
STATE_DIR="${SYG_STATE_DIR:-/tmp/claude-$UID}"
ASK_MARKER="$STATE_DIR/context-block-ask-$SID"
if [ -n "$SID" ] && [ ! -L "$STATE_DIR" ] && [ -O "$STATE_DIR" ] \
  && { [ -e "$ASK_MARKER" ] || [ -L "$ASK_MARKER" ]; }; then
  rm -f -- "$ASK_MARKER" 2>/dev/null || true
fi

# Already blocked once this turn-end → allow the stop (no infinite loop).
[ "$ACTIVE" = "true" ] && exit 0

TRANSCRIPT=$(jq -r '.transcript_path // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -z "$TRANSCRIPT" ] || [ ! -f "$TRANSCRIPT" ] && exit 0
# Stop envelope's last_assistant_message: closing text before the async transcript catches up.
LAM=$(jq -r '.last_assistant_message // empty' <<<"$INPUT" 2>/dev/null || echo "")

# Lane routing (TASK-587): detect the no-RC lane BEFORE the verdict python —
# there the RC tools never credit, and SendMessage is the formal channel.
LANE_NO_RC=0
LANE_BAD=0
if [ -n "${SYG_BQ_NO_RC_LANES:-}" ] && [ -n "${ANTHROPIC_BASE_URL:-}" ]; then
  if grep -qE "$SYG_BQ_NO_RC_LANES" < <(printf '%s' "$ANTHROPIC_BASE_URL") 2>/dev/null; then
    LANE_NO_RC=1
  elif [ "$?" -eq 2 ]; then
    LANE_BAD=1  # grep rejected the pattern: invalid ERE, not just no match
  fi
fi

VERDICT=$(TRANSCRIPT="$TRANSCRIPT" LAM="$LAM" NO_RC="$LANE_NO_RC" python3 -I "${SYG_PY_CACHE_ARG:--B}" << 'PYEOF'
import fnmatch, json, os, re, sys
from datetime import datetime

path = os.environ["TRANSCRIPT"]
# Read only the tail: a long session's transcript can be hundreds of MB, and this
# runs at every turn end (a full read measured 9.7 s and ~2.8 GB on a 330 MB file).
TAIL_BYTES = 4_000_000
try:
    with open(path, "rb") as f:
        f.seek(0, os.SEEK_END)
        size = f.tell()
        f.seek(max(0, size - TAIL_BYTES))
        data = f.read()
except OSError:
    print("ok"); sys.exit()
truncated = size > TAIL_BYTES
lines = data.decode("utf-8", "replace").splitlines()
if truncated and lines:
    lines = lines[1:]  # the first line is cut mid-record


# A user turn carrying real text, not a tool_result envelope — that bounds the
# current turn (same delimiter promise-ledger-check.sh uses).
def is_genuine_user(entry):
    if entry.get("type") != "user" or entry.get("isMeta"):
        return False
    content = entry.get("message", {}).get("content")
    if isinstance(content, str):
        return len(content.strip()) > 0
    if isinstance(content, list):
        return any(b.get("type") == "text" for b in content)
    return False


records = []
for ln in lines:
    ln = ln.strip()
    if not ln:
        continue
    try:
        records.append(json.loads(ln))
    except (ValueError, RecursionError):
        continue

turn_start = None
for i in range(len(records) - 1, -1, -1):
    if is_genuine_user(records[i]):
        turn_start = i
        break

# Boundary not found → scan the WHOLE transcript for the formal channel. That is
# the lenient direction (an older formal-channel use can clear the turn), chosen
# deliberately: this hook's cost model is the inverse of the promise ledger's —
# a stale credit costs one missed reminder, while firing on every malformed
# transcript trains reflexive acknowledgement.
# The leniency is about turn boundaries only: inside a turn the TASK-589
# credit rules are near-strict (errored/denied results never credit; work
# after an answered ask voids it).
# A turn longer than the tail window: lenient, like the no-boundary case below.
if turn_start is None and truncated:
    print("ok"); sys.exit()
turn = records[turn_start:] if turn_start is not None else records

# Quiet hours (TASK-583): inline twin of hooks/lib/quiet_window.py — keep the
# two parsers in step (the turn_scan.py / tests-replay precedent). The window
# is SYG_ASK_QUIET_WINDOW ("HH:MM-HH:MM", local; start after end crosses
# midnight; unset/empty/malformed/start==end = off); SYG_ASK_QUIET_NOW
# ("HH:MM") overrides the membership clock for probes only, a malformed
# override falls back to the real clock.
def quiet_window_state():
    """(win_str, end_str) when the window is set, valid and `now` is inside
    it; None when it is unset/empty/malformed or `now` sits outside."""
    raw = os.environ.get("SYG_ASK_QUIET_WINDOW", "")
    if not raw:
        return None
    win = raw.strip()
    m = re.match(r"\A(\d{2}):(\d{2})-(\d{2}):(\d{2})\Z", win)
    if not m:
        return None
    h1, m1, h2, m2 = (int(g) for g in m.groups())
    if h1 > 23 or h2 > 23 or m1 > 59 or m2 > 59:
        return None
    start, end = h1 * 60 + m1, h2 * 60 + m2
    if start == end:
        return None
    override = os.environ.get("SYG_ASK_QUIET_NOW", "").strip()
    nm = re.match(r"\A(\d{2}):(\d{2})\Z", override) if override else None
    if nm and int(nm.group(1)) <= 23 and int(nm.group(2)) <= 59:
        now_min = int(nm.group(1)) * 60 + int(nm.group(2))
    else:
        t = datetime.now()
        now_min = t.hour * 60 + t.minute
    inside = (start <= now_min < end) if start < end else (now_min >= start or now_min < end)
    if not inside:
        return None
    return (win, win[6:])


QUIET = quiet_window_state()

NO_RC = os.environ.get("NO_RC") == "1"
# The lane's formal channel (TASK-587): on a no-RC lane only SendMessage
# credits — the RC tools are invisible to the owner there, and no-RC routing
# wins over quiet hours (SendMessage is not a phone ping). Quiet hours
# otherwise restrict the channel to AskUserQuestion alone.
FORMAL_TOOLS = {"SendMessage"} if NO_RC else (
    {"AskUserQuestion"} if QUIET is not None else {"AskUserQuestion", "PushNotification"}
)

# Formal-channel credit (TASK-589): one pass over `turn` collects every
# assistant tool_use (index, name, id, PushNotification message) and every
# user tool_result (index, is_error, deny-marked). Errored and deny-marked
# asks never credit in either window; an answered ask credits only when no
# tool_use of any name sits after its result; a non-errored PushNotification
# (out-of-window only) or SendMessage (no-RC lanes only, TASK-587) credits
# only after the last answered ask's result and when it is the turn's last
# tool_use or carries the same question. On no-RC lanes an answered
# AskUserQuestion sets no answered-ask bar: the owner never saw it.
def _has_deny_marker(rc):
    if isinstance(rc, str):
        return "QUIET HOURS (ask-quiet-hours" in rc
    if isinstance(rc, list):
        joined = "".join(
            b.get("text", "")
            for b in rc
            if isinstance(b, dict)
            and b.get("type") == "text"
            and isinstance(b.get("text"), str)
        )
        return "QUIET HOURS (ask-quiet-hours" in joined
    return False


tool_uses = []     # (idx, name, id, msg, input)
tool_results = {}  # tool_use_id -> (idx, is_error, deny_marked)
seq = 0
for entry in turn:
    if not isinstance(entry, dict):
        continue
    etype = entry.get("type")
    if etype not in ("assistant", "user"):
        continue
    msg = entry.get("message")
    if not isinstance(msg, dict):
        continue
    content = msg.get("content")
    if not isinstance(content, list):
        continue
    for block in content:
        if not isinstance(block, dict):
            continue
        btype = block.get("type")
        if etype == "assistant" and btype == "tool_use":
            tid = block.get("id")
            tid = tid if isinstance(tid, str) and tid else None
            name = block.get("name")
            msg = None
            inp = block.get("input")
            if not isinstance(inp, dict):
                inp = {}
            if name in ("PushNotification", "SendMessage"):
                if isinstance(inp.get("message"), str) and inp["message"]:
                    msg = inp["message"]
            tool_uses.append((seq, name, tid, msg, inp))
            seq += 1
        elif etype == "user" and btype == "tool_result":
            tid = block.get("tool_use_id")
            if isinstance(tid, str) and tid:
                tool_results[tid] = (
                    seq,
                    block.get("is_error") is True,
                    _has_deny_marker(block.get("content")),
                )
                seq += 1

answered_ask_result_idx = max(
    (
        tool_results[tid][0]
        for _, name, tid, _, _ in tool_uses
        if name == "AskUserQuestion"
        and "AskUserQuestion" in FORMAL_TOOLS  # no-RC lanes: never saw the ask
        and tid is not None
        and tid in tool_results
        and not tool_results[tid][1]
        and not tool_results[tid][2]
    ),
    default=None,
)
last_tool_idx = max((u[0] for u in tool_uses), default=None)


def _norm_question(text):
    return "".join(ch for ch in text.casefold() if ch.isalnum())


def _same_question(msg, closing_q):
    if not msg or not closing_q:
        return False
    np = _norm_question(msg)
    nc = _norm_question(closing_q)
    # Require >= 12 normalized chars on both sides so short closings ("Ready?") cannot falsely match a containing push.
    return len(np) >= 12 and len(nc) >= 12 and (np in nc or nc in np)


def _ok_result(tid):
    """A recorded, non-errored, non-denied result for this tool_use id."""
    return (
        tid is not None
        and tid in tool_results
        and not tool_results[tid][1]
        and not tool_results[tid][2]
    )


def _lag_credit(u_idx, tid):
    """A missing result credits only on the turn's last tool_use (transcript lag)."""
    return tid not in tool_results and u_idx == last_tool_idx


# Record-keeping after a delivered SendMessage (TASK-606; no-RC lanes only).
NEUTRAL_TOOLS = {
    "Read",
    "Grep",
    "Glob",
    "ToolSearch",
    "TaskStop",
    "TaskCreate",
    "TaskUpdate",
    "TaskList",
    "TaskGet",
}
WRITE_TOOLS = {"Write", "Edit", "MultiEdit", "NotebookEdit"}


def _env_list(name):
    return [e for e in os.environ.get(name, "").split(":") if e]


def _record_path(path):
    """A handoff file (SYG_CONTEXT_BLOCK_PATHS) or a backlog/ file."""
    if not isinstance(path, str) or "/../" in path:
        return False
    return "/backlog/" in path or any(
        fnmatch.fnmatchcase(path, pat) for pat in _env_list("SYG_CONTEXT_BLOCK_PATHS")
    )


def _single_claude_role(cmd):
    """One claude-role command: no newline and, outside quotes, no shell
    operator or command substitution; a trailing 2>&1 is allowed."""
    cmd = re.sub(r"\s2>&1\Z", "", cmd)
    if "\n" in cmd or not re.match(r"claude-role(\s|\Z)", cmd):
        return False
    quote, i = "", 0
    while i < len(cmd):
        ch = cmd[i]
        if ch == "\\" and quote != "'":
            i += 1
        elif quote:
            if ch == quote:
                quote = ""
        elif ch in "'\"":
            quote = ch
        elif ch in "|&;<>()`":
            return False
        i += 1
    return not quote


def _record_command(cmd):
    if not isinstance(cmd, str):
        return False
    if any(cmd.startswith(p) for p in _env_list("SYG_CONTEXT_BLOCK_CMDS")):
        return True
    cmd = cmd.strip()
    pick = os.environ.get("SYG_PICK_CMD", "")
    if pick and "\n" not in pick and cmd in {pick + " " + w for w in ("clear", "compact", "keep")}:
        return True
    return _single_claude_role(cmd)


def _neutral(use):
    """A call that changed nothing: it neither grants nor spoils the credit."""
    _, name, tid, _, _ = use
    return name in NEUTRAL_TOOLS or (tid in tool_results and not _ok_result(tid))


def _record_write(use):
    _, name, _, _, inp = use
    if name in WRITE_TOOLS:
        return _record_path(inp.get("file_path") or inp.get("notebook_path"))
    return name == "Bash" and _record_command(inp.get("command"))


def _only_record_keeping_after(u_idx):
    """At least one record write after u_idx, and nothing but those and neutral calls."""
    later = [u for u in tool_uses if u[0] > u_idx and not _neutral(u)]
    return bool(later) and all(_record_write(u) for u in later)


def used_formal_channel(closing_q):
    if "AskUserQuestion" in FORMAL_TOOLS and any(
        (_ok_result(tid) and last_tool_idx < tool_results[tid][0]) or _lag_credit(u_idx, tid)
        for u_idx, name, tid, _, _ in tool_uses
        if name == "AskUserQuestion"
    ):
        return True
    if any(
        name in FORMAL_TOOLS
        and (answered_ask_result_idx is None or u_idx > answered_ask_result_idx)
        and (
            (
                _ok_result(tid)
                and (
                    u_idx == last_tool_idx
                    or _same_question(msg, closing_q)
                    or (name == "SendMessage" and _only_record_keeping_after(u_idx))
                )
            )
            or _lag_credit(u_idx, tid)
        )
        for u_idx, name, tid, msg, _ in tool_uses
        if name in ("PushNotification", "SendMessage")
    ):
        return True
    return False

# Closing text: the Stop envelope's last_assistant_message when present, else
# the turn's last text block after its last tool call (a tool_use resets the
# candidate: earlier text is mid-turn narration). Twin of
# lib/turn_scan.py closing_text; keep the two in step.
lam = os.environ.get("LAM", "")
if lam.strip():
    final_text = lam
else:
    final_text = ""
    for entry in turn:
        if entry.get("type") != "assistant":
            continue
        for block in entry.get("message", {}).get("content", []) or []:
            if not isinstance(block, dict):
                continue
            if block.get("type") == "tool_use":
                final_text = ""
            elif block.get("type") == "text":
                final_text = block.get("text", "")

# Quiet hours: before the verdicts, a closing that says a question is written
# down (or written to) until the window's exact end time passes — the ask
# hook's deny text tells the session to end with exactly this shape. The end
# time must appear verbatim; a wrong time or a missing phrase is not accepted.
# A closing that CLAIMS a write-down (any end time) is never a start-it
# closing (TASK-589): its fix is the exact end time, so the verdict header
# carries a fourth WD field and the banner skips the start-it advice.
wd_claimed = False
if QUIET is not None:
    quiet_low = final_text.lower()
    if "written down" in quiet_low or "written to" in quiet_low:
        if QUIET[1] in final_text:
            print("ok")
            sys.exit()
        wd_claimed = True


def emit_ask(line, closing_q):
    if used_formal_channel(closing_q):
        print("ok")
        sys.exit()
    # The bash banner reads the window from a leading QUIET line, so the
    # multi-line verdict text after it stays parseable. A fourth WD field
    # marks a rejected write-down claim (wrong end time).
    if QUIET is not None:
        print("QUIET\t" + QUIET[0] + "\t" + QUIET[1] + ("\tWD" if wd_claimed else ""))
    print(line)
    sys.exit()


# Question shape: the LAST non-empty line ends with a question mark. Position is
# the discriminator — a `?` mid-message is ordinary prose (a rhetorical aside, a
# quoted error, a heading), while a closing line that ends in one is the shape
# that hands the turn back to the user.
lines_out = [ln for ln in final_text.splitlines() if ln.strip()]
if not lines_out:
    print("ok"); sys.exit()

# Trailing markdown emphasis must not hide the mark: "…right?**" and "…right?`"
# are the same ask as "…right?".
last_line = re.sub(r"[*_`\s]+$", "", lines_out[-1])

if last_line.endswith("?"):
    emit_ask("ask\t" + last_line, last_line)

DEFAULT_PENDING_MARKERS = (
    r"say the word\b|waiting on you\b"
    r"|needs? your (yes|go|call|input)\b|for you to (decide|test|check)\b"
)
NEGATORS = {"nothing", "no", "not", "none", "nobody", "never", "nothing's"}
FILLER = {
    "is", "are", "was", "were", "be", "been", "'s", "currently",
    "else", "either", "right", "now", "anymore", "still", "yet", "really",
}
STOP = {
    "but", "if", "whether", "until", "unless",
    "except", "though", "although", "when",
}
raw_markers = os.environ.get("SYG_BQ_PENDING_MARKERS", DEFAULT_PENDING_MARKERS)
if raw_markers:
    try:
        marker_re = re.compile(raw_markers, re.I)
    except (re.error, TypeError, ValueError, RecursionError, OverflowError):
        marker_re = None
    if marker_re is not None:
        def live_match(text):
            for m in marker_re.finditer(text):
                clause = re.split(r"[\n.;:!?,—–]| - | -- ", text[: m.start()])[-1]
                # Curly apostrophes (isn’t, nothing’s) count like straight ones.
                words = [re.sub(r"^\W+|\W+$", "", w).lower().replace("’", "'") for w in clause.split()]
                words = [w for w in words if w]
                negated = False
                for i in range(len(words) - 1, max(-1, len(words) - 4), -1):
                    w = words[i]
                    if w in FILLER:
                        continue
                    if w in STOP:
                        break
                    if w in NEGATORS or w.endswith("n't"):
                        negated = not (w == "not" and i > 0 and words[i - 1] in STOP)
                    elif any(p == "no" for p in words[max(0, i - 2):i]):
                        # "no questions are waiting on you": the subject noun
                        # (up to two words, "no open questions") is the one
                        # non-filler word allowed between "no" and the verb.
                        negated = True
                    break
                if not negated:
                    return m
            return None

        cleaned = re.sub(r"```.*?```", "", final_text, flags=re.S)

        def span_repl(m):  # " . " only for a span whose text holds clause-punctuation characters
            return " . " if re.search(r"[.;:!?,—–]", m.group(0)[1:-1]) else " "

        cleaned = re.sub(r"`[^`\n]*`", span_repl, cleaned)
        # A quoted mention of a marker ("waiting on you") is the agent quoting
        # alert text, not leaving an ask — strip balanced pairs, straight and
        # curly, each pair line-local (a pair cannot cross a newline, merge
        # paragraphs or reach across the scanned scope); an unbalanced quote
        # changes nothing, in a line or across paragraphs (accepted FP residual).
        # A stripped span whose text holds clause-punctuation characters
        # becomes a clause boundary (" . "), so those characters survive and a
        # negator in an earlier clause cannot reach across the span; a
        # punctuation-free span becomes a plain space (no manufactured boundary).
        cleaned = re.sub(r'"[^"\n]*"', span_repl, cleaned)
        cleaned = re.sub(r"“[^”\n]*”", span_repl, cleaned)
        # A paragraph left holding only stripped-span placeholders (or bare
        # punctuation) does not become the scan scope: filter it, so the scope
        # falls back to the previous paragraph as base did when a span emptied.
        paras = [p for p in re.split(r"\n\s*\n", cleaned) if re.sub(r"[\s.]", "", p)]
        scope = paras[-1] if paras else ""
        if live_match(scope):
            tripped = next(
                (
                    ln.strip()
                    for ln in scope.splitlines()
                    if ln.strip() and live_match(ln)
                ),
                scope.strip(),
            )
            emit_ask("ask\tmarker\t" + tripped, tripped)

print("ok")
PYEOF
) || exit 0

# Quiet hours (TASK-583): when the window is active the verdict python
# prepends one `QUIET<TAB><WIN><TAB><END>` line (a rejected write-down claim
# adds a fourth WD field, TASK-589); strip it and build the banner block both
# lane variants append before the final separator.
QBLOCK=""
QUIET_END=""
WD_CLAIMED=0
if [[ $VERDICT == QUIET$'\t'* ]]; then
  quiet_hdr=${VERDICT%%$'\n'*}
  QUIET_WIN=${quiet_hdr#QUIET$'\t'}
  QUIET_END=${QUIET_WIN#*$'\t'}
  QUIET_WIN=${QUIET_WIN%%$'\t'*}
  WD_TAIL=${QUIET_END#*$'\t'}
  [ "$WD_TAIL" = "WD" ] && WD_CLAIMED=1
  QUIET_END=${QUIET_END%%$'\t'*}
  VERDICT=${VERDICT#*$'\n'}
  [ -n "$VERDICT" ] || exit 0
  QBLOCK=$(printf 'QUIET HOURS (window %s): the ask tool will deny non-urgent questions until %s unless the owner is active.\nWrite the question down now (tracking surface or status file), carry on, and end\nwith a closing line saying it is written down until %s. Do not PushNotification\nthe question: it reaches the owner'"'"'s phone.' "$QUIET_WIN" "$QUIET_END" "$QUIET_END")
fi

LEAD_IN="Your closing message ends with:"
case $VERDICT in
  ask$'\t'marker$'\t'*)
    LEAD_IN="Your closing message leaves an ask pending:"
    TRIPPED=${VERDICT#ask$'\t'marker$'\t'}
    ;;
  ask$'\t'*)
    TRIPPED=${VERDICT#ask$'\t'}
    ;;
  ask)
    TRIPPED=""
    ;;
  *) exit 0 ;;
esac

START_IT=0
# grep matches per line, so [^?.] needs no \n exclusion (a bracket \n would
# exclude the literal letters \ and n — the TASK-589 review found the form
# with \n missing "go on and" gaps). A rejected write-down claim suppresses
# the advice: the session already believed it wrote the question down, and
# its fix is the exact end time, not starting the unit.
if [ "$WD_CLAIMED" = 0 ] && [ -n "$TRIPPED" ] \
  && grep -qiE '\b(want me to|shall i|should i|like me to)\b[^?.]*\b(start|begin)\b' <<<"$TRIPPED" 2>/dev/null; then
  START_IT=1
fi

# write_ask_marker TOOL...: name the tools this block asks for in the ask
# marker, one per line, so context-block-gate.sh lets one such call through.
# The state dir is hardened as that gate does it.
# Every failure returns quietly: the block text below prints whatever happens.
write_ask_marker() {
  [ -n "$SID" ] || return 0
  # shellcheck disable=SC2174 # only the leaf holds state; parents take the default mode
  mkdir -p -m 700 "$STATE_DIR" 2>/dev/null || return 0
  [ ! -L "$STATE_DIR" ] && [ -O "$STATE_DIR" ] || return 0
  chmod 700 "$STATE_DIR" 2>/dev/null || true
  [ ! -L "$ASK_MARKER" ] || return 0
  printf '%s\n' "$@" 2>/dev/null >"$ASK_MARKER" || true
}
if [ "$LANE_NO_RC" = 1 ]; then
  write_ask_marker SendMessage
else
  write_ask_marker AskUserQuestion PushNotification
fi

if [ "$LANE_NO_RC" = 1 ]; then
cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
BLOCKING QUESTION — asked in prose, never through a formal channel
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Your closing message ends on a question, but this turn never went
through this lane's formal channel (SendMessage). On a
no-Remote-Control lane the ask tool and PushNotification are
invisible to the owner, so a prose-only ask stalls until the owner
opens the terminal.
MSG
else
cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
BLOCKING QUESTION — asked in prose, never through a formal channel
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Your closing message ends on a question, but this turn used neither
AskUserQuestion nor PushNotification. Remote control surfaces only
formal tool decision points, so a prose-only ask is invisible on the
phone and the session stalls until the owner opens the terminal.
MSG
fi
[ -n "$TRIPPED" ] && printf >&2 '\n%s\n  %s\n' "$LEAD_IN" "$TRIPPED"
[ "$LANE_BAD" = 1 ] && printf >&2 '\nnote: SYG_BQ_NO_RC_LANES looks like a broken ERE (grep rejected it), so lane routing is OFF this turn.\n'
if [ "$START_IT" = 1 ]; then
  if [ -n "$QBLOCK" ]; then
    if [ "$LANE_NO_RC" = 1 ]; then
cat >&2 << MSG

This closing asks about starting the session's own next unit. The
Momentum rule (rules/core.md) already answers it: finishing a unit
starts the next, no question needed — start the unit now and stop
again. If the unit genuinely needs the owner (a decision, a gate,
spend), write the question down until $QUIET_END (tracking surface
or status file), carry on, and stop again — the ask tool will
deny non-urgent questions until then; SendMessage the question to
your coordinating session (PushNotification is invisible here).
MSG
    else
cat >&2 << MSG

This closing asks about starting the session's own next unit. The
Momentum rule (rules/core.md) already answers it: finishing a unit
starts the next, no question needed — start the unit now and stop
again. If the unit genuinely needs the owner (a decision, a gate,
spend), write the question down until $QUIET_END (tracking surface
or status file), carry on, and stop again — the ask tool will
deny non-urgent questions until then, and PushNotification
would reach the owner's phone.
MSG
    fi
  else
cat >&2 << 'MSG'

This closing asks about starting the session's own next unit. The
Momentum rule (rules/core.md) already answers it: finishing a unit
starts the next, no question needed — start the unit now and stop
again. If the unit genuinely needs the owner (a decision, a gate,
spend), end on that ask through the formal channel instead:
AskUserQuestion, or PushNotification beside it (on a no-Remote-Control
lane, SendMessage your coordinating session).
MSG
  fi
elif [ "$LANE_NO_RC" = 1 ]; then
cat >&2 << 'MSG'

Re-surface the pending ask now, then end the turn normally:
  - This lane has no Remote Control: the owner cannot see
    AskUserQuestion or PushNotification from here.
  - SendMessage the ask to your coordinating session (one
    question, your recommendation, the exact command if there
    is one) so it can reach the owner.

If you already sent the ask, or the question was rhetorical, already
answered, or not actually blocking, say so in one line and stop again
(this gate fires only once per turn — the next stop proceeds).
MSG
else
cat >&2 << 'MSG'

Re-surface the pending ask now, then end the turn normally:
  - AskUserQuestion  — the ask fits structured options (pick one of
    N), or an open question as its prompt with your two likeliest
    answers as options (the rest comes back in Other)
  - PushNotification — accompanies the ask so it also reaches the
    owner away from the terminal; substitutes only where the toolset
    lacks AskUserQuestion

If you already sent the ask, or the question was rhetorical, already
answered, or not actually blocking, say so in one line and stop again
(this gate fires only once per turn — the next stop proceeds).
MSG
fi
# Quiet hours (TASK-583): the write-down guidance is lane-independent, so the
# same block appends on both lane variants, before the final separator. A
# start-it closing skips it: its in-window variant already carries the
# write-down fallback.
[ -n "$QBLOCK" ] && [ "$START_IT" = 0 ] && printf >&2 '\n%s\n' "$QBLOCK"
cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
exit 2
