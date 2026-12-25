#!/bin/bash
# Stop hook: when the agent ends a turn on a question addressed to the user but
# never routed that ask through a formal decision surface (AskUserQuestion or
# PushNotification), block the stop once and remind.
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
# stderr), there is no Remote Control, so the banner routes the ask through
# SendMessage to the coordinating session instead of the formal channel tools.
#
# Quiet hours (TASK-583): when SYG_ASK_QUIET_WINDOW is set, valid and `now`
# (local; SYG_ASK_QUIET_NOW overrides for probes only) is inside it, the
# formal channel is AskUserQuestion ONLY — a PushNotification would reach the
# owner's phone at night, and the ask hook's deny text forbids it — a closing
# that says a question is written down until the window's exact end time
# passes before the verdicts. In-window, a refused ask (an errored or
# deny-marked `tool_result` for the ask's `tool_use`) does not credit the
# formal channel — the gate judges the closing instead. A firing banner
# appends one quiet-hours block (both lane variants) telling the session to
# write the question down, carry on, and end with that closing. Bound: an ask
# refused just before the window ends credits the formal channel once the turn
# ends out-of-window (QUIET None then) — accepted; the owner is reachable
# again at that point.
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
# back) is ignored, so "nothing is waiting on you" does not fire. The first
# matching line is quoted in the banner. A paragraph left holding only
# whitespace, dots and stripped-span placeholders does not become the scan
# scope (the previous paragraph is scanned, as before); a tripped line quotes
# the cleaned text, with ` . ` where a stripped span held clause-punctuation characters.

set -uo pipefail

INPUT=$(cat)

# Already blocked once this turn-end → allow the stop (no infinite loop).
ACTIVE=$(jq -r '.stop_hook_active // false' <<<"$INPUT" 2>/dev/null || echo "false")
[ "$ACTIVE" = "true" ] && exit 0

TRANSCRIPT=$(jq -r '.transcript_path // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -z "$TRANSCRIPT" ] || [ ! -f "$TRANSCRIPT" ] && exit 0
# Stop envelope's last_assistant_message: closing text before the async transcript catches up.
LAM=$(jq -r '.last_assistant_message // empty' <<<"$INPUT" 2>/dev/null || echo "")

VERDICT=$(TRANSCRIPT="$TRANSCRIPT" LAM="$LAM" python3 -I "${SYG_PY_CACHE_ARG:--B}" << 'PYEOF'
import json, os, re, sys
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
# the lenient direction (an older AskUserQuestion can clear the turn), chosen
# deliberately: this hook's cost model is the inverse of the promise ledger's —
# a stale credit costs one missed reminder, while firing on every malformed
# transcript trains reflexive acknowledgement.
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

FORMAL_TOOLS = {"AskUserQuestion"} if QUIET is not None else {"AskUserQuestion", "PushNotification"}

# Quiet hours: a refused ask is not a formal-channel credit (the TASK-587
# "refused != failed" wording's Stop-gate twin). In-window, an
# AskUserQuestion tool_use whose tool_result is an error, or whose content
# carries the ask hook's deny marker, never showed the owner a live dialog,
# so it does not count and the gate judges the closing instead.
# Out-of-window behaviour is unchanged.
denied_ask_ids = set()
if QUIET is not None:
    ask_use_ids = set()
    for entry in turn:
        if entry.get("type") != "assistant":
            continue
        for block in entry.get("message", {}).get("content", []) or []:
            if (
                isinstance(block, dict)
                and block.get("type") == "tool_use"
                and block.get("name") == "AskUserQuestion"
                and isinstance(block.get("id"), str)
                and block["id"]
            ):
                ask_use_ids.add(block["id"])
    for entry in turn:
        if entry.get("type") != "user":
            continue
        for block in entry.get("message", {}).get("content", []) or []:
            if not isinstance(block, dict) or block.get("type") != "tool_result":
                continue
            tid = block.get("tool_use_id")
            if tid not in ask_use_ids:
                continue
            if block.get("is_error") is True:
                denied_ask_ids.add(tid)
                continue
            rc = block.get("content")
            if isinstance(rc, str):
                if "QUIET HOURS (ask-quiet-hours" in rc:
                    denied_ask_ids.add(tid)
            elif isinstance(rc, list):
                joined = "".join(
                    b.get("text", "")
                    for b in rc
                    if isinstance(b, dict)
                    and b.get("type") == "text"
                    and isinstance(b.get("text"), str)
                )
                if "QUIET HOURS (ask-quiet-hours" in joined:
                    denied_ask_ids.add(tid)

used_formal_channel = any(
    block.get("type") == "tool_use"
    and block.get("name") in FORMAL_TOOLS
    and not (
        QUIET is not None
        and block.get("name") == "AskUserQuestion"
        and isinstance(block.get("id"), str)
        and block["id"] in denied_ask_ids
    )
    for entry in turn
    if entry.get("type") == "assistant"
    for block in (entry.get("message", {}).get("content", []) or [])
)

if used_formal_channel:
    print("ok"); sys.exit()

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
if QUIET is not None:
    quiet_low = final_text.lower()
    if ("written down" in quiet_low or "written to" in quiet_low) and QUIET[1] in final_text:
        print("ok")
        sys.exit()


def emit_ask(line):
    # The bash banner reads the window from a leading QUIET line, so the
    # multi-line verdict text after it stays parseable.
    if QUIET is not None:
        print("QUIET\t" + QUIET[0] + "\t" + QUIET[1])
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
    emit_ask("ask\t" + last_line)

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
            emit_ask("ask\tmarker\t" + tripped)

print("ok")
PYEOF
) || exit 0

# Quiet hours (TASK-583): when the window is active the verdict python
# prepends one `QUIET<TAB><WIN><TAB><END>` line; strip it and build the banner
# block both lane variants append before the final separator.
QBLOCK=""
if [[ $VERDICT == QUIET$'\t'* ]]; then
  quiet_hdr=${VERDICT%%$'\n'*}
  QUIET_WIN=${quiet_hdr#QUIET$'\t'}
  QUIET_END=${QUIET_WIN#*$'\t'}
  QUIET_WIN=${QUIET_WIN%%$'\t'*}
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

LANE_NO_RC=0
LANE_BAD=0
if [ -n "${SYG_BQ_NO_RC_LANES:-}" ] && [ -n "${ANTHROPIC_BASE_URL:-}" ]; then
  if grep -qE "$SYG_BQ_NO_RC_LANES" < <(printf '%s' "$ANTHROPIC_BASE_URL") 2>/dev/null; then
    LANE_NO_RC=1
  elif [ "$?" -eq 2 ]; then
    LANE_BAD=1  # grep rejected the pattern: invalid ERE, not just no match
  fi
fi

cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
BLOCKING QUESTION — asked in prose, never through a formal channel
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Your closing message ends on a question, but this turn used neither
AskUserQuestion nor PushNotification. Remote control surfaces only
formal tool decision points, so a prose-only ask is invisible on the
phone and the session stalls until the owner opens the terminal.
MSG
[ -n "$TRIPPED" ] && printf >&2 '\n%s\n  %s\n' "$LEAD_IN" "$TRIPPED"
[ "$LANE_BAD" = 1 ] && printf >&2 '\nnote: SYG_BQ_NO_RC_LANES looks like a broken ERE (grep rejected it), so lane routing is OFF this turn.\n'
if [ "$LANE_NO_RC" = 1 ]; then
cat >&2 << 'MSG'

Re-surface the pending ask now, then end the turn normally:
  - This lane has no Remote Control: the owner cannot see
    AskUserQuestion or PushNotification from here.
  - SendMessage the ask to your coordinating session (one
    question, your recommendation, the exact command if there
    is one) so it can reach the owner.
  - Or end with the prose ask for the owner's return.

If the question was rhetorical, already answered, or not actually
blocking, say so in one line and stop again (this gate fires only
once per turn — the next stop proceeds).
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

If the question was rhetorical, already answered, or not actually
blocking, say so in one line and stop again (this gate fires only
once per turn — the next stop proceeds).
MSG
fi
# Quiet hours (TASK-583): the write-down guidance is lane-independent, so the
# same block appends on both lane variants, before the final separator.
[ -n "$QBLOCK" ] && printf >&2 '\n%s\n' "$QBLOCK"
cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
exit 2
