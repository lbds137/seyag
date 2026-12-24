"""The time, display and transcript-reading helpers shared by bin/session-log and
lib/session_stats.py: die and warn, the time values, the display helpers, Reader,
user_text, result_text and is_owner_turn, with the constants they read. slug_of is
also shared by bin/context-audit, bin/session-log and lib/agy_discovery.py.
"""
import json
import re
import sys
from datetime import datetime, timedelta, timezone

MINEABLE = ("user", "assistant", "queue-operation")

TYPE_RE = re.compile(r'"type": ?"(user|assistant|queue-operation|bridge-session|custom-title|ai-title|agent-name|queued_command)"')
REMINDER_RE = re.compile(r"<system-reminder>.*?</system-reminder>", re.S)
CSE_RE = re.compile(r"cse_[A-Za-z0-9]{24}")
UUID_RE = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}", re.I)
TIME_FORMS = "today, yesterday, Nd, YYYY-MM-DD, YYYY-MM-DDTHH:MM, YYYY-MM-DDTHH:MM:SS (local; trailing Z = UTC)"
UTC = timezone.utc
FAR_PAST, FAR_FUTURE = datetime(1970, 1, 1, tzinfo=UTC), datetime(9999, 1, 1, tzinfo=UTC)
NOT_OWNER = ("<task-notification>", "<local-command-stdout>", "<local-command-stderr>", "<local-command-caveat>")


# die and warn print session-log's own prefix because only bin/session-log and
# lib/session_stats.py call them.
def die(msg, code=2):
    print(f"session-log: {msg}", file=sys.stderr)
    sys.exit(code)


def warn(msg):
    print(f"session-log: {msg}", file=sys.stderr)


# ---- time values -----------------------------------------------------------------------

def parse_time(s, upper=False):
    """A CLI time value as an aware UTC datetime; upper=True gives the exclusive end of its precision.
    A value that leaves the calendar (a day count past the date range, year 1 west of UTC) is a bad time."""
    now = datetime.now().astimezone()
    try:
        if m := re.fullmatch(r"(\d+)d", s):
            return (now - timedelta(days=int(m.group(1)))).astimezone(UTC)
        utc = False
        if s in ("today", "yesterday"):
            day = now.date() - timedelta(days=int(s == "yesterday"))
            naive, unit = datetime(day.year, day.month, day.day), timedelta(days=1)
        else:
            utc = s.endswith("Z")
            core = s[:-1] if utc else s
            for fmt, unit in (("%Y-%m-%d", timedelta(days=1)), ("%Y-%m-%dT%H:%M", timedelta(minutes=1)),
                              ("%Y-%m-%dT%H:%M:%S", timedelta(seconds=1))):
                try:
                    naive = datetime.strptime(core, fmt)
                    break
                except ValueError:
                    continue
            else:
                die(f"bad time {s!r}; accepted: {TIME_FORMS}")
        if upper:
            naive += unit
        aware = naive.replace(tzinfo=UTC) if utc else naive.astimezone()  # naive.astimezone() = local wall time
        return aware.astimezone(UTC)
    except (OverflowError, ValueError):  # die raises SystemExit, which this does not catch
        die(f"bad time {s!r}: outside the supported date range (years 1 to 9999)")


def log_ts(s):
    """A log timestamp string as an aware UTC datetime, or None (also for a time outside the UTC calendar)."""
    try:
        dt = datetime.fromisoformat(s)
        return (dt if dt.tzinfo else dt.replace(tzinfo=UTC)).astimezone(UTC)
    except (TypeError, ValueError, OverflowError):
        return None


def utc_min(dt):
    return dt.astimezone(UTC).strftime("%Y-%m-%dT%H:%MZ")


def iso_utc(dt):
    return dt.astimezone(UTC).isoformat().replace("+00:00", "Z")


def bounds(a):
    return (parse_time(a.since) if a.since else FAR_PAST, parse_time(a.until, upper=True) if a.until else FAR_FUTURE)


# ---- display ---------------------------------------------------------------------------

def id8(x):
    return x[:8] if x and x != "-" else "-"


def app_short(x):
    return x[:14] if x and x != "-" else "local"


def project(slug):
    if slug == "-":
        return "-"
    return "~" if slug == "-home-deck" else slug.removeprefix("-home-deck-")


def slug_of(path):
    """How Claude Code names a project's folder: every character of the path other than an ASCII letter or digit is "-"."""
    return re.sub(r"[^A-Za-z0-9]", "-", str(path))


def kb(path):
    return f"{(path.stat().st_size + 512) // 1024}K"


def clean(text, raw=False):
    if not raw:
        text = REMINDER_RE.sub("", text)
    return " ".join(text.split())


def mask(text):
    """A full bridge id or transcript uuid that appears INSIDE message-derived text (a prompt, a tool
    output path, a title) is shortened the same way ids are shortened everywhere else. Matching runs
    on the unmasked text; this is applied only to what gets printed."""
    text = CSE_RE.sub(lambda m: m.group()[:14] + "…", text)
    return UUID_RE.sub(lambda m: m.group()[:8] + "…", text)


def cut(s, n):
    return s if len(s) <= n else s[: n - 1] + "…"


# ---- transcript reading ---------------------------------------------------------------
def load_json(text):
    """json.loads, except that text nested too deep (RecursionError) raises ValueError, so one
    handler for a bad line also covers it."""
    try:
        return json.loads(text)
    except RecursionError:
        raise ValueError("nested too deep") from None


def message_content(e):
    """The content of an entry's message, or None when the message is not an object."""
    m = e.get("message")
    return m.get("content") if isinstance(m, dict) else None


def block_text(p):
    """The text of a content block, "" when it is not a string."""
    s = p.get("text")
    return s if isinstance(s, str) else ""


class Reader:
    """Raw lines of one transcript; parse() decodes a line and counts failures for one warning."""

    def __init__(self, path):
        self.path, self.bad = path, 0

    def lines(self):
        with open(self.path, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if line.strip():
                    yield line
        if self.bad:
            warn(f"{id8(self.path.stem)}: {self.bad} unparseable lines skipped")

    def parse(self, line):
        try:
            return load_json(line)
        except ValueError:
            self.bad += 1
            return None

    def scan(self, fast=True, ts=None):
        """Yield (type, ts, entry) for every parsed line. With fast=True, a line without any known
        "type":"X" token is skipped unparsed (a known-type entry always carries its own token, whether
        compact like local transcripts' "type":"user" or spaced like the archive's "type": "user" —
        TYPE_RE and this pre-check both allow the optional space); everything else is parsed, and type,
        timestamp and isMeta are read from the parsed entry only (a nested "type":"user" inside a tool
        input can precede the top-level key on the raw line). fast=False (used when a per-line field
        outside TYPE_RE's types is needed, e.g. an archive file's _title, which can sit on any event
        type) parses every line regardless. ts defaults to reading .timestamp only; pass a function for
        a fallback (archive events: .timestamp or ._created_at). Attachment entries are skipped unless
        their nested type is queued_command, and a list-content one comes back as its enqueue form
        (see queued_list_enqueue)."""
        tsfn = ts or (lambda e: log_ts(e.get("timestamp")))
        for line in self.lines():
            if fast and not TYPE_RE.search(line) and '"type":' in line:
                continue  # some other entry type (system, other attachments, ...): skipped unparsed
            e = self.parse(line)  # known type, or no type token at all (counted if unparseable)
            if isinstance(e, dict):
                e = queued_list_enqueue(e)
                yield e.get("type"), tsfn(e), e


def queued_list_enqueue(e):
    """A mid-turn message the owner sent as a list of blocks, in the enqueue form. Such a message has
    an enqueue row with no content, and its text is in an attachment entry (type queued_command,
    origin human, prompt a list). That attachment comes back as a copy typed queue-operation with
    operation enqueue and the joined text blocks as content; its timestamp and uuid stay. Any other
    entry comes back unchanged, and a string prompt is left out on purpose: its enqueue row already
    carries the text, so a copy would show the message twice."""
    a = e.get("attachment") if e.get("type") == "attachment" else None
    if not isinstance(a, dict) or a.get("type") != "queued_command" or e.get("isMeta"):
        return e
    origin, prompt = a.get("origin"), a.get("prompt")
    if not isinstance(origin, dict) or origin.get("kind") != "human" or not isinstance(prompt, list):
        return e
    text = "\n".join(block_text(p) for p in prompt if isinstance(p, dict) and p.get("type") == "text")
    if not text.strip():
        return e
    return {**e, "type": "queue-operation", "operation": "enqueue", "content": text}


def user_text(e):
    m = e.get("message")
    c = m.get("content") if isinstance(m, dict) else None
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return "\n".join(block_text(p) for p in c if isinstance(p, dict) and p.get("type") == "text")
    return ""


def result_text(p):
    """The text of a tool result: its string content, or its text blocks joined; "" for any other content."""
    c = p.get("content")
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return " ".join(block_text(x) for x in c if isinstance(x, dict))
    return ""


def is_owner_turn(t, e, sub=False, enqueue=False):
    if sub or e.get("isMeta"):
        return False
    if t == "user":
        raw = user_text(e)
    elif enqueue and t == "queue-operation" and e.get("operation") == "enqueue" and isinstance(e.get("content"), str):
        raw = e["content"]
    else:
        return False
    text = clean(raw)
    return bool(text and not text.startswith(NOT_OWNER))
