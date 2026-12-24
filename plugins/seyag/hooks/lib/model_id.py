"""Model-id helpers, read by subagent-alias-notice.py and launch-record.sh.

`strip_suffix` drops the whitespace and one trailing `[...]` context suffix
(`model-z[1m]`). `names_claude` says whether an id names a Claude model: its
last `/` part has `claude-` at its start or after a `.` (`us.anthropic.claude-x`),
or the id is an opaque ARN (inference profile, provisioned model), which does
not say which model it names. `is_other_model` is the negation for the
subagent-alias notice, with the alias words left out: an opaque id counts as
Claude there, so the notice stays silent.

No side effects on import.
"""

import re

_SUFFIX_RE = re.compile(r"\[[^\[\]]*\]\Z")
_CLAUDE_RE = re.compile(r"(?:^|\.)claude-", re.IGNORECASE)
_ALIAS_WORDS = frozenset("opus sonnet haiku fable best opusplan default inherit".split())


def strip_suffix(value):
    """The id with surrounding whitespace and one trailing `[...]` removed."""
    value = value.strip()
    return _SUFFIX_RE.sub("", value, count=1).strip()


def _names_claude_bare(v):
    """names_claude for an id already passed through strip_suffix."""
    if not v:
        return False
    if _CLAUDE_RE.search(v.rsplit("/", 1)[-1]):
        return True
    return v.lower().startswith("arn:") and (
        "application-inference-profile/" in v or "provisioned-model/" in v
    )


def names_claude(value):
    """True when the id names a Claude model, or is an opaque ARN."""
    return _names_claude_bare(strip_suffix(value))


def is_other_model(value):
    """True when the id names a model that is not a Claude model."""
    v = strip_suffix(value)
    if not v:
        return False
    if _names_claude_bare(v):
        return False
    if v.lower() in _ALIAS_WORDS:
        return False
    return True
