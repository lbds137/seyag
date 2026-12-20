"""The judge behind hooks/unchecked-admission-gate.sh: first-person admissions
of not having checked something.

Run as a script (`python3 -I unchecked_admission.py stop|pretool`, hook JSON on
stdin): prints the first matched sentence when the call should block, else
nothing. `stop` judges the closing text; `pretool` judges the outbound fields
and records each blocked sentence set so that an identical retry passes.
"""

import hashlib
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ask_detect import ask_fields  # noqa: E402
from turn_scan import closing_text, current_turn, load_records, strip_code  # noqa: E402

VERB = r"(?:check(?:ed)?|verif(?:y|ied)|look(?:ed)?\s+into|trac(?:e|ed)|read|confirm(?:ed)?)\b"
ADVERBS = r"(?:(?:yet|actually|fully|personally|independently)\s+)*"
NEGATION = r"(?:haven['’]?t|have\s+not|didn['’]?t|did\s+not)"

ADMISSION_RE = re.compile(
    r"\bI(?:\s+" + NEGATION + r"|['’]ve\s+not)\s+" + ADVERBS + VERB
    + r"|\bI\s+have\s+yet\s+to\s+" + VERB
    # Elided subject, only where a sentence or clause opens.
    + r"|(?:^\s*(?:(?:[-*+]|\d+[.)])\s+)?|[;:(—]\s*)(?:\*\*)?"
    + r"(?:" + NEGATION + r"\s+" + ADVERBS + VERB
    + r"|not\s+(?:checked|verified)(?:\*\*)?\s*:)"
    + r"|\bnot\s+(?:yet\s+)?(?:checked|verified)\b.{0,80}?\bby\s+me\b"
    + r"|\bI(?:\s+am|['’]m)\s+not\s+sure\s+(?:whether|if)\b",
    re.I,
)

BLOCKER_RE = re.compile(
    r"\bno\s+access\b"
    r"|\b(?:don['’]?t|doesn['’]?t|do\s+not|does\s+not)\s+have\s+access\b"
    r"|\b(?:can['’]?t|cannot|can\s+not)\s+(?:access|reach|read|check\s+it\s+from)\b"
    r"|\bpermission\s+denied\b|\brefused\b|\bblocked\b"
    r"|\b(?:needs?|waiting\s+for|without)\s+(?:your|the\s+owner['’]?s)\s+(?:yes|approval|ok|go-ahead)\b"
    r"|\bwould\s+cost\b|\bcosts\s+money\b"
    r"|\bstill\s+running\b|\bin\s+progress\b|\buntil\b.*?\bfinishes\b",
    re.I,
)
# A condition opened before the admission, in the same clause.
CONDITIONAL_RE = re.compile(r"\b(?:if|unless|when|whenever|in\s+case)\b[^,.]*$", re.I)
RESOLVED_RE = re.compile(
    r"\bnow\s+(?:checked|verified|read|confirmed)\b"
    r"|\b(?:checked|verified|read|confirmed)\s+it\s+now\b",
    re.I,
)
# A single-quoted span opens and closes at non-word boundaries, so the
# apostrophe in "haven't" neither opens one nor ends one.
SINGLE_QUOTED_RE = re.compile(r"(?<!\w)['‘](?:[^'’\n]|['’](?=\w))*['’](?!\w)")
SENTENCE_SPLIT_RE = re.compile(r"(?<=[.!?])\s+|\n+")


def _quote_span(m):
    s = m.group(0)
    return "" if len(s) <= 120 and not re.search(r"[.!?]\s", s) else s


# A line with an odd count of ASCII `"` has an unpaired quote: nothing is
# stripped from it.
def _strip_quotes(line):
    if line.count('"') % 2:
        return line
    return re.sub(r'"[^"\n]*"|“[^”\n]*”', _quote_span, line)


def strip_quoted(text):
    """Drop code, blockquote lines and quoted spans: text that is only mentioned."""
    lines = [
        ln for ln in strip_code(text).split("\n") if not ln.lstrip().startswith(">")
    ]
    return "\n".join(SINGLE_QUOTED_RE.sub("", _strip_quotes(ln)) for ln in lines)


def admissions(text):
    """Return the sentences of `text` that admit something unchecked."""
    found = []
    for sentence in SENTENCE_SPLIT_RE.split(strip_quoted(text)):
        sentence = sentence.strip()
        if BLOCKER_RE.search(sentence) or RESOLVED_RE.search(sentence):
            continue
        if any(
            not CONDITIONAL_RE.search(sentence[: m.start()])
            for m in ADMISSION_RE.finditer(sentence)
        ):
            found.append(sentence)
    return found


def judge_stop(data):
    path = data.get("transcript_path")
    if not isinstance(path, str) or not os.path.isfile(path):
        return []
    records = load_records(path)
    if records is None:
        return []
    lam = data.get("last_assistant_message")
    text = closing_text(
        current_turn(records) or records, lam if isinstance(lam, str) else ""
    )
    return admissions(text)


def outbound_fields(data):
    tool = data.get("tool_name")
    inp = data.get("tool_input")
    if not isinstance(inp, dict):
        return []
    if tool == "AskUserQuestion":
        return list(ask_fields(inp, include_header=True))
    if tool == "SendMessage":
        fields = [inp.get("message"), inp.get("summary")]
    elif tool == "PushNotification":
        fields = [inp.get("message")]
    else:
        return []
    return [f for f in fields if isinstance(f, str)]


def first_time(session_id, matched):
    """Record this sentence set for the session. False when it was recorded
    before, or when it cannot be recorded (never block without state)."""
    name = re.sub(r"[^A-Za-z0-9._-]", "_", session_id)
    if not name.strip("."):
        name = "_" * len(name)
    root = os.environ.get("XDG_STATE_HOME") or os.path.join(
        os.path.expanduser("~"), ".local", "state"
    )
    directory = os.path.join(root, "seyag", "unchecked-admission-gate")
    key = hashlib.sha1(
        "\n".join(sorted(set(matched))).encode("utf-8", "replace")
    ).hexdigest()
    try:
        os.makedirs(directory, exist_ok=True)
        with open(os.path.join(directory, name), "a+", encoding="utf-8") as state:
            state.seek(0)
            if key in state.read().split():
                return False
            state.write(key + "\n")
    except (OSError, UnicodeError):
        return False
    return True


def main(mode):
    data = json.load(sys.stdin)
    if not isinstance(data, dict):
        return
    if mode == "stop":
        matched = judge_stop(data)
    else:
        matched = [s for field in outbound_fields(data) for s in admissions(field)]
        session_id = data.get("session_id")
        if not (matched and isinstance(session_id, str) and session_id):
            return
        if not first_time(session_id, matched):
            return
    if matched:
        sys.stdout.buffer.write(matched[0][:200].encode("utf-8", "replace"))


if __name__ == "__main__":
    main(sys.argv[1])
