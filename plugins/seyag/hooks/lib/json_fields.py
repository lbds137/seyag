"""The check family's shared jq-parity JSON helpers: the
lone-surrogate payload normalizer, the jq-style compact dumps emitter, and
jq's `s` field read. One home for what used to be duplicated inline across
lib/checks/discard-guard.py (`_jq_dumps`, `_normalize_surrogates`, `_s`) and
lib/checks/cwd-drift-guard.py (`_s`'s dumps branch, `_normalize_surrogates`),
so the two hooks' emitters cannot drift apart again; the sibling check
modules' bare json.loads/json.dumps sites go through it too.

`hooks/lib/` IS on sys.path when a check module runs: both loaders —
lib/cli_runner.py fork mode and lib/event_bundle.py bundle mode — put it
there around the module load and the check() call, and remove it again
afterwards (the one loader; TASK-438). Check modules import json_fields
plainly at module top; a module-load failure is each runner's own
fail-open (fork: cli_runner allows; bundle: the member reports failure and
run.sh merges an allow).

No top-level side effects: importing this module runs nothing.
"""

import json


def dumps(value):
    """Compact json.dumps with the old fork construction's one extra escape:
    the old wrappers emitted ask JSON with `jq -cn --arg r "$R"` (git
    3c4132e2), and jq escapes U+007F (DEL) as \\u007f where the
    python emitter (ensure_ascii=False) emits the raw byte. Every other
    byte matches json.dumps compact with ensure_ascii=False — both escape
    only ", \\ and <0x20, with the same \\b \\f \\n \\r \\t shortcuts and
    \\u00xx lowercase hex for the rest, leaving all other non-ASCII raw
    UTF-8. The raw DEL byte is unambiguous in the dumps output, so a plain
    replace is byte-exact."""
    return json.dumps(value, separators=(",", ":"),
                      ensure_ascii=False).replace("\x7f", "\\u007f")


def normalize_surrogates(value):
    """Normalize lone surrogates to U+FFFD — one per lone surrogate —
    recursively (dict keys and values, list items): json.loads keeps a lone
    \\ud800 escape as a lone surrogate in the str, and any later utf-8
    encode of it raises UnicodeEncodeError — at the judge's fd-3 write, or
    the caller's own output write, a traceback instead of a clean verdict.
    Valid text (a surrogate PAIR is already combined by json.loads)
    round-trips byte-unchanged."""
    if isinstance(value, str):
        if not any("\ud800" <= ch <= "\udfff" for ch in value):
            return value
        return "".join("\ufffd" if "\ud800" <= ch <= "\udfff" else ch
                       for ch in value)
    if isinstance(value, list):
        return [normalize_surrogates(item) for item in value]
    if isinstance(value, dict):
        return {key: normalize_surrogates(item) for key, item in value.items()}
    return value


def s(value):
    """jq's `s` from the old one-jq read: null -> "", string -> every NUL
    char stripped then ALL trailing newlines stripped, bool -> the word,
    integers -> str (jq's number format — integers without decimals; huge
    ints may format differently from jq, a divergence the cwd-drift probe
    pins at verdict-outcome parity only), integral float -> the integer's
    str (the decided unified format, cwd-drift-guard's `_s`: 600.0 renders
    "600", jq 1.6's shape — jq 1.7+ preserves the literal's decimals, the
    same version-dependent class as the huge ints), anything else -> jq's
    tostring: compact
    JSON (separators without spaces, key order preserved) through dumps(),
    i.e. with jq's one extra escape — U+007F (DEL) as \\u007f, where
    json.dumps(ensure_ascii=False) emits the raw byte. The bool/int/float
    branches are cwd-drift-guard's fuller `_s`; discard-guard's `_s` fell
    straight to the dumps branch for every non-string, so an integral float
    rendered 600.0 there — the extraction unifies on the fuller form, which
    is byte-identical on every probe-pinned row (those feed strings or
    None)."""
    if value is None:
        return ""
    if isinstance(value, str):
        return value.replace("\x00", "").rstrip("\n")
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, int):
        return str(value)
    if isinstance(value, float) and value.is_integer():
        return str(int(value))
    return dumps(value)
