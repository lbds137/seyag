"""cache-rm-redirect check module (TASK-344 event bundle).

`check(payload_text)` reproduces, byte for byte, what hooks/cache-rm-redirect.sh
printed and exited before its inline python body moved here: the jq payload
reads, the bash prefilters and the block text (the old wrapper's post-python
formatting) all live here now, so the wrapper can delegate to cli_runner and
the event bundle can run this in-process. Fail-open like the old wrapper: no
jq/python3, unparsable input or command, lib import failure -> (0, "", "").
"""

import json
import os
import shutil


def _jq_raw_str(payload, path):
    """The value at `path` as `jq -r '... // empty'` prints it, with the
    trailing newlines bash command substitution strips already removed; None
    when jq would print nothing (null/false) or the payload is unparsable.
    The load normalizes lone-surrogate escapes and a non-string value dumps
    through the shared emitter's DEL escape (lib/json_fields.py, the check
    family's shared home for the jq-parity helpers); None too when the
    shared import fails (fail-open like the caller)."""
    lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    import sys
    try:
        sys.path.insert(0, lib_dir)
        import json_fields
    except Exception:
        return None
    finally:
        # Leave sys.path as found (the bundle runs other members after this):
        # drop the one entry inserted above, if it is still there.
        try:
            sys.path.remove(lib_dir)
        except ValueError:
            pass
    try:
        value = json.loads(payload)
    except Exception:
        return None
    value = json_fields.normalize_surrogates(value)
    for key in path.split("."):
        value = value.get(key) if isinstance(value, dict) else None
        if value is None or value is False:
            return None
    if isinstance(value, str):
        text = value
    else:
        text = json_fields.dumps(value)
    return text.rstrip("\n")


def check(payload_text):
    allow = (0, "", "")
    if shutil.which("jq") is None or shutil.which("python3") is None:
        return allow
    cmd = _jq_raw_str(payload_text, "tool_input.command")
    if not cmd:
        return allow
    if "SYG_ALLOW_CACHE_RM=1" in cmd:
        return allow
    # Cheap prefilter: nothing to do unless a cache name appears at all.
    caches = ("__pycache__", "node_modules", ".pytest_cache", ".ruff_cache",
              ".mypy_cache", ".turbo", "htmlcov", ".coverage")
    if not any(name in cmd for name in caches):
        return allow

    lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    import sys
    try:
        sys.path.insert(0, lib_dir)
        from delete_commands import analyze, cache_lines, worktree_target
        # The analysis is shared with recursive-rm-guard, which defers only on
        # what cache_lines flags.
        hits, _, _ = analyze(cmd)
        joined = "\n".join(cache_lines(hits))
        rc = 11 if worktree_target([h for h in hits if cache_lines([h])]) else 0
    except Exception:
        # An import or analysis failure lets the call through (fail-open).
        return allow
    finally:
        # Leave sys.path as found (the bundle runs other members after this):
        # drop the one entry inserted above, if it is still there.
        try:
            sys.path.remove(lib_dir)
        except ValueError:
            pass

    if rc not in (0, 11) or not joined.rstrip("\n"):
        return allow

    worktree_hint = ""
    if rc == 11:
        worktree_hint = ("\n  agent worktrees: safe-worktree-clean --repo <repo> [--apply] "
                         "(it judges its SAFE criteria first).")
    indented = "".join("  - " + line + "\n" for line in joined.rstrip("\n").split("\n"))
    stderr = (
        "CACHE-RM REDIRECT — use safe-clean for regenerable caches\n"
        "\n"
        "This command deletes cache folders by hand:\n"
        + indented
        + "\n"
        "Use the checked command instead. It refuses symlinks, anything outside a git repo, and any\n"
        "folder holding git-tracked files, and it can't touch gitignored data:\n"
        "  safe-clean <path>...             # e.g. safe-clean node_modules .pytest_cache\n"
        "  safe-clean --find __pycache__ .  # every __pycache__ under a folder\n"
        "  safe-clean --dry-run ...         # show what would go"
        + worktree_hint
        + "\n"
        "If the owner approved this exact rm, prefix the command with SYG_ALLOW_CACHE_RM=1.\n"
    )
    return (2, "", stderr)
