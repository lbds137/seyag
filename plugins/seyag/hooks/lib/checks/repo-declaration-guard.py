"""repo-declaration-guard check module (Bash half only).

`check(payload_text)` reproduces what hooks/repo-declaration-guard.sh does after
its fast path: the field reads (json_fields.s), the declared-repo identity
discovery (one `git rev-parse --path-format=absolute --git-common-dir` per
usable SYG_DECLARED_REPOS entry, realpath'd), the judge import
(lib/live_judge.py running lib/live_checkout.py in its declared-repos mode —
cmd on fd 3, CWD and DECLARED_REPO_IDS in the env, three-line stdout verdict:
repo toplevel, unused, reason) and the block banner. Fail-open like the
wrapper: bad JSON, a non-object tool_input, missing jq/git, any internal
error -> (0, "", "").
"""

import json
import os
import re
import shutil
import subprocess

import json_fields
import live_judge

allow = (0, "", "")


def _fields(payload_text):
    """(tool_name, command, cwd), or None wherever the jq program exited
    non-zero (invalid JSON, top-level non-object, non-null non-object
    tool_input)."""
    try:
        payload = json.loads(payload_text)
    except ValueError:
        return None
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return None
    tool_input = payload.get("tool_input")
    if tool_input is not None and not isinstance(tool_input, dict):
        return None
    if not isinstance(tool_input, dict):
        tool_input = {}
    return (
        json_fields.s(payload.get("tool_name")),
        json_fields.s(tool_input.get("command")),
        json_fields.s(payload.get("cwd")),
    )


def _declared():
    """([usable entry paths in order], [their repo identities, deduped]):
    absolute entries that are directories inside a git repository."""
    entries = []
    ids = []
    for cand in os.environ.get("SYG_DECLARED_REPOS", "").split(":"):
        if not cand.startswith("/") or not os.path.isdir(cand):
            continue
        try:
            r = subprocess.run(
                ["git", "-C", cand, "rev-parse", "--path-format=absolute", "--git-common-dir"],
                capture_output=True,
                timeout=5,
            )
        except (OSError, subprocess.TimeoutExpired):
            continue
        out = r.stdout.decode("utf-8", "replace").strip()
        if r.returncode != 0 or not out.startswith("/"):
            continue
        entries.append(cand)
        ident = os.path.realpath(out)
        if ident not in ids:
            ids.append(ident)
    return entries, ids


def _banner(top, reason, entries):
    return (
        "REPO-DECLARATION GUARD — blocked: " + reason + "\n"
        "Repository: " + top + "\n"
        "Declared repos (SYG_DECLARED_REPOS): " + ", ".join(entries) + "\n"
        "Why: this session works on a declared list of repositories; a commit or push into any other one is outside that list.\n"
        "Fix: add the repository to SYG_DECLARED_REPOS (a colon-separated list of absolute paths), or run the command from a declared repository.\n"
        "Bypass (only for an action the owner approved): SYG_ALLOW_UNDECLARED_REPO=1\n"
    )


def check(payload_text):
    if os.environ.get("SYG_ALLOW_UNDECLARED_REPO") == "1":
        return allow
    if not os.environ.get("SYG_DECLARED_REPOS"):
        return allow
    # jq is never run here (json is parsed in-process); the check mirrors the
    # wrapper, which needs it, so both modes fail open in the same environments.
    if not shutil.which("jq") or not shutil.which("git"):
        return allow
    fields = _fields(payload_text)
    if fields is None:
        return allow
    tool_name, cmd, cwd = fields
    if tool_name != "Bash" or not cmd:
        return allow
    # Cheap prefilter: only a command mentioning `git` (case-insensitive) or
    # ANSI-C / locale quoting that could spell it can ever block.
    if not re.search(r"(^|[^A-Za-z0-9_.-])[Gg][Ii][Tt]([^A-Za-z0-9_-]|$)|\$[\"']", cmd):
        return allow
    entries, ids = _declared()
    if not ids:
        return allow
    lines = live_judge.judge(cmd, {"CWD": cwd, "DECLARED_REPO_IDS": "\n".join(ids)})
    if lines is None:
        return allow
    top = lines[0] if len(lines) > 0 else ""
    reason = lines[2] if len(lines) > 2 else ""
    if not top or not reason:
        return allow
    return (2, "", _banner(top, reason, entries))
