"""command-rules-guard check module: check(payload_text) judges a Bash command
against the user's own command-rules file.

The file is SYG_COMMAND_RULES_FILE, else ${XDG_CONFIG_HOME:-$HOME/.config}/seyag/command-rules.
Each line is `ask PATTERN` or `deny PATTERN`, optionally followed by a reason: the
reason starts at the first whitespace run followed by `#`, so a PATTERN cannot
hold that. Runs of whitespace count as one space, in the pattern and in the form;
Unicode spaces (a pasted no-break space) are whitespace here, unlike in bash.
PATTERN is a glob over the WHOLE command form: `*` matches any run of characters
(newlines too); every other character, `?` and `[` included, is literal. Matching
is case-sensitive (fnmatch.fnmatchcase after escaping `[` and `?`).

Forms: each simple command bash would run (shell_quotes.simple_commands) is judged
in two spellings. The first is its words with runners unwrapped, redirections
stripped and words[0] reduced to its basename, joined by spaces. For git, the
second drops git's global options (commit_diff.parse_git), so `git -C /x stash pop`
meets `git stash pop*`. Each spelling is matched twice: with its whitespace collapsed, and with
its ends trimmed as well, so a trailing empty argument or a quoted last word that ends in a
space still meets an exact pattern.

Verdict: any deny match anywhere in the command wins over every ask match;
otherwise the first match in command order, then file order. A deny is
(2, "", text) on stderr; an ask is (0, JSON, "") with permissionDecision ask. No
match but a config problem (a set knob naming a missing or unreadable file, bad
lines) is (0, JSON, "") with additionalContext naming the file and the bad lines.
That context-only notice shows once per session (and per subagent) for each
distinct text, kept as a marker under the state folder; a notice on an ask or a
deny always shows. Without a usable session id or state folder it shows every
time. A missing default file is silent. An internal error in the check is
(0, JSON, "") with a notice naming only the exception type. Anything else,
including a tool other than Bash or bad JSON, is a silent allow.
"""

import fnmatch
import hashlib
import json
import os
import re
import time

import commit_diff
import json_fields
import quiet_window
import shell_quotes

allow = (0, "", "")
_VERBS = ("ask", "deny")
_ID = r"[A-Za-z0-9._-]+"
_MARKER_DAYS = 30


def _rules_path():
    """(path, knob_set): the knob when non-empty, else the default location."""
    knob = os.environ.get("SYG_COMMAND_RULES_FILE", "")
    if knob:
        return knob, True
    config = os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config")
    return os.path.join(config, "seyag", "command-rules"), False


def _load(path, knob_set):
    """(rules, notice): rules as (verb, pattern, reason, lineno) in file order;
    notice is the config-problem line, or None when the file is clean."""
    try:
        with open(path, "rb") as handle:
            text = handle.read().decode("utf-8", "replace")
    except FileNotFoundError:
        if not knob_set:
            return [], None
        return [], "command-rules: " + path + " cannot be read; its rules are not enforced."
    except OSError:
        return [], "command-rules: " + path + " cannot be read; its rules are not enforced."
    rules = []
    bad = []
    for lineno, raw in enumerate(text.split("\n"), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        split = re.split(r"\s+#", line, maxsplit=1)
        parts = split[0].strip().split(None, 1)
        if len(parts) != 2 or parts[0] not in _VERBS:
            bad.append(lineno)
            continue
        reason = split[1].strip() if len(split) > 1 else ""
        rules.append((parts[0], " ".join(parts[1].split()), reason, lineno))
    if not bad:
        return rules, None
    numbers = ", ".join(str(n) for n in bad)
    notice = (
        "command-rules: " + path + " has bad line(s) " + numbers + "; those rules are not enforced. "
        "Each line is 'ask PATTERN' or 'deny PATTERN', with an optional ' # reason'. "
        "A pattern cannot hold whitespace followed by '#'; write '*' there."
    )
    return rules, notice


def _glob(pattern):
    """fnmatch pattern with `[` and `?` made literal; `*` keeps its meaning."""
    return pattern.replace("[", "[[]").replace("?", "[?]")


def _forms(argv):
    """The spellings a simple command is matched under (see the module docstring)."""
    words = shell_quotes.strip_redirections(shell_quotes.unwrap_runners(argv)[0])
    if not words:
        return []
    words[0] = os.path.basename(words[0])
    forms = [" ".join(words)]
    if words[0] == "git":
        _dir, sub, rest = commit_diff.parse_git(words[1:], "/")
        if sub is not None:
            forms.append(" ".join(["git", sub] + rest))
    # Both spellings are kept for two reasons. The collapsed one keeps the end space that an
    # empty last argument leaves (`rm -rf ""` ends in a space, which `rm -rf *` must meet); the
    # trimmed twin lets an exact pattern meet a form with a trailing empty argument or a quoted
    # word that ends in a space (`rm -rf / ""` meets `rm -rf /`). No duplicates, and no empty twin.
    out = []
    for form in forms:
        collapsed = re.sub(r"\s+", " ", form)
        if collapsed not in out:
            out.append(collapsed)
        twin = collapsed.strip()
        if twin and twin not in out:
            out.append(twin)
    return out


def _judge(command, rules):
    """The winning (verb, pattern, reason, lineno), or None when nothing matches."""
    hits = []
    for argv in shell_quotes.simple_commands(command):
        forms = _forms(argv)
        if not forms:
            continue
        for rule in rules:
            if any(fnmatch.fnmatchcase(form, _glob(rule[1])) for form in forms):
                hits.append(rule)
    for rule in hits:
        if rule[0] == "deny":
            return rule
    return hits[0] if hits else None


def _valid_id(value):
    return value not in (".", "..") and re.fullmatch(_ID, value) is not None


def _prune(folder):
    """Unlink the regular files in folder older than _MARKER_DAYS; errors ignored."""
    cutoff = time.time() - _MARKER_DAYS * 86400
    try:
        with os.scandir(folder) as entries:
            for entry in entries:
                try:
                    if entry.is_file(follow_symlinks=False) and entry.stat(follow_symlinks=False).st_mtime < cutoff:
                        os.unlink(entry.path)
                except OSError:
                    pass
    except OSError:
        pass


def _show_notice(sid, aid, notice):
    """False only when this session (and agent) already saw this exact notice.
    A missing or invalid id, or a state folder that cannot be used, shows it."""
    if not _valid_id(sid) or (aid and not _valid_id(aid)):
        return True
    base = os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state")
    if not os.path.isabs(base):
        return True
    folder = os.path.join(base, "seyag", "command-rules-guard")
    digest = hashlib.sha256(notice.encode("utf-8", "surrogatepass")).hexdigest()[:16]
    name = sid + ("." + aid if aid else "") + "." + digest
    try:
        os.makedirs(folder, exist_ok=True)
    except OSError:
        return True
    try:
        fd = os.open(os.path.join(folder, name), os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    except FileExistsError:
        return False
    except OSError:
        return True
    os.close(fd)
    _prune(folder)
    return True


def _fields(payload_text):
    """(tool_name, command, session_id, agent_id), or None for bad JSON or a non-object payload."""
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
        json_fields.s(payload.get("session_id")),
        json_fields.s(payload.get("agent_id")),
    )


def _text(rule, path, notice):
    verb, pattern, reason, lineno = rule
    head = "blocked" if verb == "deny" else "asks first"
    lines = [
        "COMMAND-RULES GUARD — " + head + ": the command matches a rule in your command-rules file.",
        "Rule: " + verb + " " + pattern + " (" + path + ":" + str(lineno) + ")",
    ]
    if reason:
        lines.append("Reason: " + reason)
    lines.append("The owner wrote this rule. Do not reword the command to get past it; if it is needed, ask the owner.")
    if notice:
        lines.append(notice)
    return "\n".join(lines) + "\n"


def check(payload_text):
    try:
        path, knob_set = _rules_path()
        rules, notice = _load(path, knob_set)
        if not rules and notice is None:
            return allow
        fields = _fields(payload_text)
        if fields is None:
            return allow
        tool_name, command, sid, aid = fields
        if tool_name != "Bash" or not command:
            return allow
        hit = _judge(command, rules)
        if hit is None:
            if notice is None or not _show_notice(sid, aid, notice):
                return allow
            context = {"hookEventName": "PreToolUse", "additionalContext": notice}
            return (0, json.dumps({"hookSpecificOutput": context}) + "\n", "")
        text = _text(hit, path, notice)
        if hit[0] == "deny":
            return (2, "", text)
        # Quiet hours (TASK-583): an ask during the window warns that the owner
        # prompt it triggers will sit until the window ends (a deny never
        # warns; outside the window or unset/malformed, no line).
        end_str = quiet_window.active_end_str()
        if end_str is not None:
            text += (
                "quiet hours: the owner prompt this ask triggers will sit until "
                + end_str + " local — defer the command if it can wait.\n"
            )
        verdict = {
            "hookEventName": "PreToolUse",
            "permissionDecision": "ask",
            "permissionDecisionReason": text,
        }
        return (0, json.dumps({"hookSpecificOutput": verdict}) + "\n", "")
    except Exception as exc:
        # The type name only: the message can hold command words.
        context = {
            "hookEventName": "PreToolUse",
            "additionalContext": "command-rules: the rule check failed (" + type(exc).__name__
            + "); no rule in your command-rules file was applied to this command.",
        }
        return (0, json.dumps({"hookSpecificOutput": context}) + "\n", "")
