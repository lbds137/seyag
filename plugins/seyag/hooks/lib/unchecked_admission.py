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

VERB = (
    r"(?:check(?:ed)?|verif(?:y|ied)|look(?:ed)?\s+into|look(?:ed)?\s+at|trac(?:e|ed)"
    r"|read|confirm(?:ed)?|test(?:ed)?|inspect(?:ed)?|reproduc(?:e|ed))\b"
)
# run/ran/try/tried stay out: "I haven't run the release resync" says an action
# was not taken, which is not an unchecked claim (replay over one day of
# transcripts showed that shape tripping once they were added).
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
# A condition word before the admission governs it unless punctuation or a
# clause-joining word sits between them ("Tests pass when run locally and I
# haven't checked" is not conditional).
CONDITIONAL_RE = re.compile(
    r"\b(?:if|unless|when|whenever|in\s+case)\b(?:(?!\b(?:and|but|so|then)\b)[^,.;:—])*$",
    re.I,
)
# Where the admission's object ends: a blocker word before this point is part
# of what was not checked ("whether the job is blocked"), not a reason.
# Known limit: a joiner or comma inside the object ends it too ("whether the
# runner and the job are blocked" is excused); the rule errs toward passing.
OBJECT_END_RE = re.compile(
    r"[,;:—(]|\s-\s|\b(?:because|since|as|so|but|and|though|while|until|without)\b",
    re.I,
)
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
    return "\n".join(
        SINGLE_QUOTED_RE.sub(_quote_span, _strip_quotes(ln)) for ln in lines
    )


def _excused(sentence, m):
    """True when the admission match `m` is conditional or has a named blocker
    before it or after its object (never inside the object)."""
    pre = sentence[: m.start()]
    # A blocker before the admission is deliberately not joiner-scoped: "I can't
    # reach the host, so I haven't verified it" is a legitimate excuse.
    if CONDITIONAL_RE.search(pre) or BLOCKER_RE.search(pre):
        return True
    post = sentence[m.end() :]
    cut = OBJECT_END_RE.search(post)
    return bool(cut and BLOCKER_RE.search(post[cut.start() :]))


def admissions(text):
    """Return the sentences of `text` that admit something unchecked."""
    found = []
    for sentence in SENTENCE_SPLIT_RE.split(strip_quoted(text)):
        sentence = sentence.strip()
        if RESOLVED_RE.search(sentence):
            continue
        if any(not _excused(sentence, m) for m in ADMISSION_RE.finditer(sentence)):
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
