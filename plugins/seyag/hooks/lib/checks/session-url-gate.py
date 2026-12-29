"""session-url-gate check module (TASK-438 event bundle).

`check(payload_text)` reproduces, byte for byte, what hooks/session-url-gate.sh
printed and exited before its inline python moved here: the jq field reads
(`// empty` semantics: null AND false read as empty), the bash prefilter (a gh
word, the first entry of SYG_GH_WRAPPERS, a git word with commit/tag/notes/
push, a git word with the config-family group under the C fold — reproduced as
ASCII character classes, byte-equal on every ASCII command; the C fold is an
ASCII-only lower, like bash's ${CMD,,} under LC_ALL=C), and then the judgment
itself, moved verbatim: the budget read (lib/private_terms.py), the
git-unanswered arm (lib/git_unanswered.py via its functions — no judge-on-
import contract), the pre-push bypass and outbound scans (lib/outbound.py,
lib/prepush_state.py), the secret match and mask (lib/session_link.py), and
every printed verdict — the bypass block, the no-budget block, the
git-unanswered block and the findings block with its advice lines — returned
as stderr bytes, the old wrapper's `printf '%s\n' "$RESULT" >&2` output.

FAIL-CLOSED: the old wrapper BLOCKED on a lib import failure or any internal
python error (a non-2 python exit under hooks.json onFailure: "block" and
run.sh's fail-closed merge). `check()` maps every internal error other than
`SyntaxError` to `(1, "", "")`, which run.sh merges as "fail-closed hook ...
failed (exit 1); blocked" in BOTH modes (fork: cli_runner exits 1), so direct
wrapper calls fail closed too. A `SyntaxError` stays fail-open per
`lib/fail_closed.py` (one half-saved lib file must not stop every tool call).
All lib imports (json_fields and the five judge libs) sit INSIDE check()'s own
try for that reason; only stdlib imports stay at module top. Malformed JSON
keeps the old wrapper's allow — the jq field reads failed before python ever
started.

MEMBER-STATE: git_unanswered and commit_diff hold state across calls, and
bundle mode runs members in one process. Each member resets the libs it
touches at ENTRY, before use, so member order cannot matter; check() also
resets both on every exit path — this member arms (so does
push-bypass-guard), and its exit reset is belt-and-braces for the arming side
(check() owns the reset; see lib/event_bundle.py).
"""

import json
import os
import re
import sys

_GH_RE = re.compile(r"(^|[^A-Za-z0-9_.-])gh([^A-Za-z0-9_-]|$)")
_GIT_RE = re.compile(r"(^|[^A-Za-z0-9_.-])git([^A-Za-z0-9_-]|$)")
_VERB_RE = re.compile(r"(^|[^A-Za-z0-9_-])(commit|tag|notes|push)([^A-Za-z0-9_-]|$)")
_CFG_RE = re.compile(
    r"hookspath|include|alias|update-ref|send-pack|(^|[^A-Za-z0-9_-])config([^A-Za-z0-9_-]|$)")
_ASCII_LOWER = str.maketrans(
    "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz")


def _bare(value, shared):
    """jq's `// empty` in front of the shared `s` read: null AND false yield
    nothing, everything else reads like `jq -r`."""
    return "" if value is None or value is False else shared.s(value)


def check(payload_text):
    # MEMBER-STATE RESET, at ENTRY (before use): git_unanswered (arm/deadline/
    # notes) and commit_diff (toplevel cache) keep cross-call state, and
    # bundle mode runs members back-to-back in ONE process — the per-member
    # cleanup restores env, sys.path and the cwd, not sys.modules. Resetting
    # at entry means member order cannot matter: a commit_diff member ahead
    # of this one cannot hand its cached toplevels (failed ones included,
    # cached as None) to this member's lookups. fork mode pays no-op resets.
    gu = sys.modules.get("git_unanswered")
    if gu is not None:
        gu.reset()
    cd = sys.modules.get("commit_diff")
    if cd is not None:
        # Never import commit_diff here just to clear it: an allow that
        # never reaches the git work must not pay for the import.
        cd.reset_top()
    try:
        return _check_body(payload_text)
    finally:
        # Belt-and-braces: an arming member also clears both libs on every
        # exit path (the entry reset is what makes member order not matter).
        gu = sys.modules.get("git_unanswered")
        if gu is not None:
            gu.reset()
        cd = sys.modules.get("commit_diff")
        if cd is not None:
            # Never import commit_diff here just to clear it: an allow that
            # never reached the git work must not pay for the import.
            cd.reset_top()


def _check_body(payload_text):
    # rc 1 is the fail-closed mapping: run.sh blocks a fail-closed member on
    # an rc outside {0, 2} in BOTH modes; the old wrapper exited non-2 for the
    # same errors. Mapped here so direct wrapper calls fail closed too; a
    # SyntaxError stays fail-open per lib/fail_closed.py.
    internal_block = (1, "", "")
    allow = (0, "", "")
    try:
        import json_fields
    except SyntaxError:
        return allow
    except Exception:
        return internal_block
    try:
        import git_unanswered
        from outbound import bypass_block_message, outbound_items, prepush_bypasses
        from prepush_state import enforcing_judge, global_install_present
        from private_terms import (HOOK_HEADROOM_SECONDS, hook_budget_seconds,
                                   hook_limit_seconds, seconds_text)
        from session_link import SECRET, mask, tokens
    except SyntaxError:
        return allow
    except Exception:
        return internal_block

    def _verdict(lines):
        # `printf '%s\n' "$RESULT" >&2`: the collected print output plus one
        # trailing newline.
        return (2, "", "\n".join(lines) + "\n")

    def _git_unanswered_block(calls):
        return ("session-url-gate: git did not answer (a timeout, start failure or signal; "
                + ", ".join(dict.fromkeys(calls))
                + "); blocked so the command does not run unchecked. Retry; if git is just "
                "slow here, raise SYG_HOOK_GIT_TIMEOUT_SECONDS (each call is also capped by "
                "the hook's own time limit).")

    try:
        payload = json.loads(payload_text)
    except ValueError:
        return allow  # the old jq field reads failed -> exit 0, before the interpreter
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return allow
    tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    if _bare(payload.get("tool_name"), json_fields) != "Bash":
        return allow
    cmd = _bare(tool_input.get("command"), json_fields)
    if not cmd:
        return allow

    # The bash prefilter: a gh word always goes through; a git word only with
    # a commit/tag/notes/push word or the config-family group (C-folded).
    gh_wrappers = os.environ.get("SYG_GH_WRAPPERS") or ""
    gh_wrapper_first = ""
    words = gh_wrappers.split()
    if words:
        gh_wrapper_first = words[0].rsplit("/", 1)[-1]
    cmd_lc = cmd.translate(_ASCII_LOWER)
    if _GH_RE.search(cmd):
        pass
    elif gh_wrapper_first and re.search(
            r"(^|[^A-Za-z0-9_.-])" + re.escape(gh_wrapper_first) + r"([^A-Za-z0-9_-]|$)", cmd):
        pass
    elif _GIT_RE.search(cmd) and _VERB_RE.search(cmd):
        pass
    elif _GIT_RE.search(cmd) and _CFG_RE.search(cmd_lc):
        pass
    else:
        return allow

    payload_cwd = _bare(payload.get("cwd"), json_fields) or "."

    BYPASS = "SYG_ALLOW_SESSION_URL=1"
    try:
        # ONE DEADLINE for the git work: the hook has no alarm of its own, so
        # the git calls get the hook's limit less headroom to produce a clean
        # diagnostic block ahead of the outer timeout. run.sh sets
        # SYG_HOOK_TIMEOUT_SECONDS per member in both modes (fork and bundle
        # alike), so a member sees the same limit it always saw.
        limit = hook_limit_seconds()
        budget = hook_budget_seconds(limit)
        if budget <= 0:
            return _verdict([
                "session-url-gate: no time budget to check in (the hook's " + seconds_text(limit)
                + " s limit is at most the " + str(HOOK_HEADROOM_SECONDS)
                + " s headroom); blocked so the command does not run unchecked."])
        # The arming member owns its reset: notes recorded by earlier,
        # unarmed members would otherwise read as this member's unanswered
        # git calls.
        git_unanswered.reset()
        git_unanswered.arm(budget)  # the knob, the breaker and the deadline apply to this member only

        # The pre-push bypass shapes, where that hook is in force (this hook
        # needs no private-terms file, so they block with or without one).
        bypass_tokens = prepush_bypasses(cmd, payload_cwd, BYPASS,
                                         dir_filter=enforcing_judge(payload_cwd),
                                         global_filter=global_install_present)
        if bypass_tokens:
            return _verdict([bypass_block_message(bypass_tokens, BYPASS)])

        items = outbound_items(cmd, payload_cwd, BYPASS, net_tokens=tokens)

        # Every git call has run by now (the list is materialized, and the
        # pre-push reads above are in the record too). A git that did not
        # answer says nothing about the repo, so the command is not let
        # through unchecked.
        silent = git_unanswered.unanswered()
        if silent:
            return _verdict([_git_unanswered_block(silent)])

        hits = [item for item in items if SECRET.search(item.text)]
        findings = [mask(item.label) for item in hits]
    except SyntaxError:
        return allow
    except Exception:
        # An ordinary error while collecting or matching: with a git call on
        # the record the command is blocked on it; with none, it maps to the
        # fail-closed result (the old non-zero exit, blocked under hooks.json
        # onFailure: "block" and run.sh fail-closed; SyntaxError above stays
        # fail-open per lib/fail_closed.py).
        silent = git_unanswered.unanswered()
        if silent:
            return _verdict([_git_unanswered_block(silent)])
        return internal_block

    if findings:
        uniq = list(dict.fromkeys(findings))
        lines = ["blocked: a Claude session link (claude.ai/code/session_…) would go out; matched in: "
                 + "; ".join(uniq) + "."]
        # A commit hit is advised to amend the commit; a `push refspec` hit
        # names a ref, so its advice is to push under another ref name. Both
        # kinds get both.
        ref_hit = any(item.label == "push refspec" for item in hits)
        commit_hit = any(item.label != "push refspec" for item in hits)
        advice = ("Session links are secrets in shared history. Remove the link (relay session links "
                  "in chat only).")
        if commit_hit:
            advice += (" For a commit already made, `git commit --amend` (or reword it "
                       "without an interactive editor) before pushing.")
        if ref_hit:
            advice += (" For a ref name, push under a destination name without the link."
                       if commit_hit else
                       " Push under a destination ref name without the link.")
        lines.append(advice)
        lines.append("Only on the owner's word: prefix the command itself with SYG_ALLOW_SESSION_URL=1.")
        return _verdict(lines)
    return allow
