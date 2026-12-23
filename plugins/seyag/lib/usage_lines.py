"""Reads one session-log line's time and usage and feeds it to usage_process.ProcessTracker.

Shared by usage-sweep (the --process report) and the session-start compaction check, so both
read a line the same way. It opens no file: the caller reads the lines and passes each parsed
object in.
"""

import re

from credit_common import is_count
from credit_common import parse_ts as credit_parse_ts

USAGE_FIELDS = ("input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens")
_ISO_TS_RE = re.compile(
    r"\d{4}-\d{2}-\d{2}(?:[Tt ]\d{2}(?::\d{2}(?::\d{2}(?:\.\d+)?)?)?(?:[Zz]|[+-]\d{2}(?::?\d{2}(?::?\d{2}(?:\.\d+)?)?)?)?)?"
)


def parse_ts(s):
    if not isinstance(s, str):
        raise ValueError(f"expected string timestamp, got {type(s).__name__}")
    s = s.strip()
    if not _ISO_TS_RE.fullmatch(s):
        raise ValueError(f"invalid ISO timestamp: {s!r}")
    return credit_parse_ts(s)


def bad_model(model):
    # Truthy and not a string: it cannot key a row or match a prefix. Missing, null or empty reads as "?".
    return bool(model) and not isinstance(model, str)


def cache_creation_1h(d, cache_write_total):
    # The one-hour share of the cache writes (cache_creation.ephemeral_1h_input_tokens),
    # clamped to cache_write_total. A missing or non-dict split, or a value that is not
    # a usable count (a negative one included), counts as 0, so the whole total still
    # weighs at the five-minute rate.
    split = d.get("cache_creation")
    if not isinstance(split, dict):
        return 0
    v = split.get("ephemeral_1h_input_tokens")
    if not is_count(v):
        return 0
    return min(v, cache_write_total)


def extract_usage(d):
    # Maps a usage dict to the counted fields only, plus the derived
    # cache_creation_1h key: None becomes 0, and any value that is not a usable
    # count makes the whole line unparseable (returns None) instead of raising
    # in later comparisons or weighting.
    usage = {}
    for k in USAGE_FIELDS:
        v = d.get(k)
        if v is None:
            v = 0
        elif not is_count(v):
            return None
        usage[k] = v
    usage["cache_creation_1h"] = cache_creation_1h(d, usage["cache_creation_input_tokens"])
    return usage


def is_boundary(e):
    return e.get("type") == "system" and e.get("subtype") == "compact_boundary"


def feed_boundary(tracker, e, since, until):
    # Fed before any window filter, as the calls are: a call before the window can be a predecessor.
    if e.get("timestamp") is None:
        return
    try:
        t = parse_ts(e["timestamp"]).timestamp()
    except ValueError:
        return
    if t >= until:
        return
    cm = e.get("compactMetadata")
    cm = cm if isinstance(cm, dict) else {}
    post = cm.get("postTokens")
    tracker.boundary(e.get("uuid") if isinstance(e.get("uuid"), str) else None, t,
                     cm.get("trigger"), post if is_count(post) else None, since < t < until)


def feed_call(tracker, e, t, since, until):
    # e is an assistant line with a usage dict, t its time in epoch seconds. A subagent's call never feeds.
    msg = e["message"]
    if e.get("isSidechain") or t >= until:
        return
    usage = extract_usage(msg["usage"])
    if (usage is None or isinstance(msg.get("id"), (list, dict))
            or isinstance(e.get("requestId"), (list, dict)) or bad_model(msg.get("model"))):
        return
    key = (msg.get("id"), e.get("requestId")) if msg.get("id") else None
    tracker.call(key, t, msg.get("model") or "?", usage, since < t < until)
