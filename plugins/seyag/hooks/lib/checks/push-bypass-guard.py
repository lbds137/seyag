"""push-bypass-guard check module (event bundle).

`check(payload_text)` holds the whole judgment of hooks/push-bypass-guard.sh,
whose header is the rule: the payload reads, the prefilter the wrapper also
runs (a git word, and `push`, `send-pack`, `git_config_`, `--no-v`, `home=`,
`env` or a config-family word in any case), and the hook-skipping tokens and the direct-push check's own
variables, as lib/outbound.py's `prepush_bypasses` finds them, judged by
lib/prepush_state.py's `direct_push_judge` and `direct_push_global`.
A block is returned as stderr text with rc 2.

FAIL-CLOSED: any Exception (other than SyntaxError, which stays fail-open
per lib/fail_closed.py) at import time or inside the judgment returns
(1, "", ""), so run.sh blocks on an rc outside {0, 2} in both modes
(events.json "onFailure": "block") and direct wrapper calls exit 1 too.
Malformed JSON allows.

MEMBER-STATE: git_unanswered (arm/deadline/notes) and commit_diff (toplevel
cache) hold state across calls, and bundle mode runs members in one process.
check() resets both at ENTRY and on every exit path, so its arming never
reaches a later member. prepush_state's per-directory answers stay cached
across members; the only other member that asks it, session-url-gate, itself
blocks when a git call behind such an answer did not come back.
"""

import json
import re
import sys

_GIT_RE = re.compile(r"(^|[^A-Za-z0-9_.-])git([^A-Za-z0-9_-]|$)")
_WORD_RE = re.compile(
    r"push|send-pack|hookspath|include|alias|git_config_|--no-v|home="
    r"|(^|[^A-Za-z0-9_-])(config|env)([^A-Za-z0-9_-]|$)")
_ASCII_LOWER = str.maketrans(
    "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz")

BYPASS = "SYG_ALLOW_DIRECT_PUSH=1"


def _bare(value, shared):
    """jq's `// empty` in front of the shared `s` read: null AND false yield
    nothing, everything else reads like `jq -r`."""
    return "" if value is None or value is False else shared.s(value)


def _reset_libs():
    # Never import either lib just to clear it: an allow that never reaches
    # the git work must not pay for the import.
    gu = sys.modules.get("git_unanswered")
    if gu is not None:
        gu.reset()
    cd = sys.modules.get("commit_diff")
    if cd is not None:
        cd.reset_top()


def _block(text):
    return (2, "", text + "\n")


def _git_unanswered_block(calls):
    return _block("push-bypass-guard: git did not answer (a timeout, start failure or signal; "
                  + ", ".join(dict.fromkeys(calls))
                  + "); blocked so the command does not run unchecked. Retry; if git is just "
                  "slow here, raise SYG_HOOK_GIT_TIMEOUT_SECONDS (each call is also capped by "
                  "the hook's own time limit).")


def check(payload_text):
    _reset_libs()
    try:
        return _check_body(payload_text)
    finally:
        _reset_libs()


def _check_body(payload_text):
    internal_block = (1, "", "")
    allow = (0, "", "")
    try:
        import json_fields
    except SyntaxError:
        return allow
    except Exception:
        return internal_block
    try:
        payload = json.loads(payload_text)
    except ValueError:
        return allow
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return allow
    tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    if _bare(payload.get("tool_name"), json_fields) != "Bash":
        return allow
    cmd = _bare(tool_input.get("command"), json_fields)
    if not _GIT_RE.search(cmd) or not _WORD_RE.search(cmd.translate(_ASCII_LOWER)):
        return allow
    payload_cwd = _bare(payload.get("cwd"), json_fields) or "."

    try:
        import git_unanswered
        from outbound import prepush_bypasses
        from prepush_state import direct_push_global, direct_push_judge, direct_push_on
        from private_terms import (HOOK_HEADROOM_SECONDS, hook_budget_seconds,
                                   hook_limit_seconds, seconds_text)
    except SyntaxError:
        return allow
    except Exception:
        return internal_block

    try:
        # Asked here too, not only by the judges: prepush_bypasses counts a
        # command behind an unresolvable `cd` without asking them.
        if not direct_push_on():
            return allow
        # ONE DEADLINE for the git work: the hook has no alarm of its own, so
        # the git calls get the hook's limit less headroom, and a clean block
        # comes ahead of the outer timeout.
        limit = hook_limit_seconds()
        budget = hook_budget_seconds(limit)
        if budget <= 0:
            return _block(
                "push-bypass-guard: no time budget to check in (the hook's " + seconds_text(limit)
                + " s limit is at most the " + str(HOOK_HEADROOM_SECONDS)
                + " s headroom); blocked so the command does not run unchecked.")
        git_unanswered.reset()
        git_unanswered.arm(budget)  # the knob, the breaker and the deadline apply to this member only

        tokens = prepush_bypasses(cmd, payload_cwd, BYPASS,
                                  dir_filter=direct_push_judge(payload_cwd),
                                  global_filter=direct_push_global,
                                  hook_skipping_only=True)
        if tokens:
            return _block(
                f"blocked: {', '.join(tokens)} would get a push past the seyag pre-push "
                "direct-push check, which is in force for this repo.\n"
                "Drop it. Only on the owner's word: prefix the command itself with "
                f"{BYPASS}.")
        # A git that did not answer says nothing about the repo, so the
        # command is not let through unchecked.
        silent = git_unanswered.unanswered()
        if silent:
            return _git_unanswered_block(silent)
    except SyntaxError:
        return allow
    except Exception:
        # With a git call on the record the block names it; with none, the
        # fail-closed result.
        silent = git_unanswered.unanswered()
        if silent:
            return _git_unanswered_block(silent)
        return internal_block
    return allow
