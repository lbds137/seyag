"""Model-id helpers for the subagent-alias notice (subagent-alias-notice.py).

`strip_suffix` drops the whitespace and one trailing `[...]` context suffix
(`model-z[1m]`). `is_other_model` says whether an id names a model that is not
Claude. Opaque ids (an inference-profile or provisioned-model ARN) do not say
which model they name, so they count as Claude here: the notice stays silent.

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


def is_other_model(value):
    """True when the id names a model that is not a Claude model."""
    v = strip_suffix(value)
    if not v:
        return False
    if _CLAUDE_RE.search(v.rsplit("/", 1)[-1]):
        return False
    if v.lower().startswith("arn:") and (
        "application-inference-profile/" in v or "provisioned-model/" in v
    ):
        return False
    if v.lower() in _ALIAS_WORDS:
        return False
    return True
