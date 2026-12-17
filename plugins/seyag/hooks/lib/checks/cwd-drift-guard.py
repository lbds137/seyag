"""cwd-drift-guard check module (TASK-344 event bundle).

`check(payload_text)` reproduces, byte for byte, what hooks/cwd-drift-guard.sh
printed and exited before its python scan moved here: the raw-JSON and decoded
prefilters, the field reads (json.loads; byte parity with the old one-jq read
is pinned by hooks/cwd-drift-guard.probe.sh's json-fields rows against a
reference that still runs that jq program), the leading-`cd`
resolution (bash sed/case semantics per line), the repo rev-parse and
linked-worktree detection (git + realpath subprocesses, fail-toward-allow),
the session memo wiring, the quote-stripped segment scan (lib/shell_quotes),
and both block banners. Fail-safe like the old wrapper: no cwd in the payload,
no python3/git, an unreadable command or any internal error -> (0, "", "").
"""

import json
import os
import re
import shutil
import subprocess
import tempfile
import time

_BAR = "━" * 67


def _s(value):
    """jq's `s` from the old one-jq read: null -> "", string -> every NUL char
    stripped then ALL trailing newlines stripped, anything else -> jq's
    tostring (bool word, jq's number format — integers without decimals; huge
    ints may format differently from jq, a divergence the probe pins at
    verdict-outcome parity only — compact JSON for objects/arrays, separators
    without spaces, key order preserved, and jq's one extra escape: U+007F
    (DEL) as \\u007f, where json.dumps(ensure_ascii=False) emits the raw
    byte)."""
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
    return json.dumps(value, separators=(",", ":"),
                      ensure_ascii=False).replace("\x7f", "\\u007f")


def _normalize_surrogates(value):
    """Normalize lone surrogates to U+FFFD — one per lone surrogate —
    recursively (dict keys and values, list items): json.loads keeps a lone
    \\ud800 escape as a lone surrogate in the str, and any later utf-8
    encode of it raises UnicodeEncodeError — at the hook's output write, a
    traceback rc 1 instead of a clean verdict (jq exits non-zero on such a
    payload, so the old one-jq read failed open; this port judges it
    normally instead). Valid text (a surrogate PAIR is already combined by
    json.loads) round-trips byte-unchanged."""
    if isinstance(value, str):
        if not any("\ud800" <= ch <= "\udfff" for ch in value):
            return value
        return "".join("\ufffd" if "\ud800" <= ch <= "\udfff" else ch
                       for ch in value)
    if isinstance(value, list):
        return [_normalize_surrogates(item) for item in value]
    if isinstance(value, dict):
        return {key: _normalize_surrogates(item) for key, item in value.items()}
    return value


def _json_fields(payload_text):
    """The field read without jq: json.loads of the payload text, with the
    exact semantics of the old one-jq read (hooks/cwd-drift-guard.probe.sh
    keeps a reference that invokes jq with that program and compares
    5-tuples). Returns (tool_name, cmd, shell_cwd, raw_session_id,
    raw_agent_id), or None wherever jq exited non-zero — invalid JSON, a
    top-level non-object, or a non-null non-object tool_input — which check()
    fails open on. `// ""` maps null AND false to ""; 0 and "" are truthy and
    survive. A lone-surrogate escape is normalized to U+FFFD right after the
    load (see _normalize_surrogates) — a divergence from the old read, which
    exited non-zero on such a payload and failed open."""
    try:
        payload = json.loads(payload_text)
    except ValueError:
        return None
    payload = _normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return None
    tool_input = payload.get("tool_input")
    if tool_input is not None and not isinstance(tool_input, dict):
        return None
    command = tool_input.get("command") if isinstance(tool_input, dict) else None
    raw_session = payload.get("session_id")
    if raw_session is None or raw_session is False:
        raw_session = ""
    raw_agent = payload.get("agent_id")
    if raw_agent is None or raw_agent is False:
        raw_agent = ""
    return (
        _s(payload.get("tool_name")),
        _s(command),
        _s(payload.get("cwd")),
        _s(raw_session),
        _s(raw_agent),
    )


def _sed_per_line(text, pattern, repl):
    """sed without -z: apply one regex substitution to every line."""
    return "\n".join(re.sub(pattern, repl, line) for line in text.split("\n"))


def _normalize_path(text):
    # Word-splitting on `/`, dropping `.` and empty segments, `..` popping.
    result = []
    for segment in text.split("/"):
        if segment in ("", "."):
            continue
        if segment == "..":
            if result:
                result.pop()
        else:
            result.append(segment)
    return "/" + "/".join(result) if result else "/"


def _scan(cmd, eff, root, leading_cd, has_prefix, linked_wt, session_id, state_dir):
    """The quote-stripped segment scan, verbatim from the old wrapper's
    inline interpreter code, with its env inputs as parameters. Returns the
    blocked output text or ""."""
    lib_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    import sys
    sys.path.insert(0, lib_dir)
    try:
        from shell_quotes import (
            ESCAPED_BLANK,
            QUOTED_SPAN,
            strip_heredoc_bodies,
            strip_quoted_indexed,
        )
    finally:
        # Leave sys.path as found (the bundle runs other members after this):
        # drop the one entry inserted above, if it is still there. shell_quotes
        # has no function-level imports, so nothing later needs the entry.
        try:
            sys.path.remove(lib_dir)
        except ValueError:
            pass

    stripped = strip_quoted_indexed(strip_heredoc_bodies(cmd))
    if stripped is None:
        # Unterminated quote (a bash syntax error anyway): allow.
        return None
    view = stripped[0]

    segments = [[]]
    word = []

    def end_word():
        if word:
            segments[-1].append("".join(word))
            word.clear()

    n = len(view)
    for i, ch in enumerate(view):
        if ch in " \t":
            end_word()
        elif ch == "&" and (
            (i > 0 and view[i - 1] in "<>") or (i + 1 < n and view[i + 1] == ">")
        ):
            word.append(ch)
        elif ch in ";|&\n()`":
            end_word()
            segments.append([])
        else:
            word.append(ch)
    end_word()
    segments = [s for s in segments if s]

    ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
    KEYWORDS = {"!", "{", "}", "if", "then", "else", "elif", "do", "while", "until"}
    PREFIXES = {"command", "exec", "nohup", "time", "env", "timeout"}
    REDIRECT = re.compile(r"^[0-9]*(&>>|&>|>>|>\||>&|>|<<<|<<-|<<|<&|<>|<)")
    GLOBAL_VALUE_OPTS = {"-c", "--work-tree", "--namespace", "--config-env", "--super-prefix"}
    GLOB_CHARS = set("*?[")

    def is_git(w):
        return w.lower() == "git" or w.endswith("/git")

    def command_start(words):
        k = 0
        while k < len(words):
            w = words[k]
            if ASSIGNMENT.match(w) or w in KEYWORDS:
                k += 1
                continue
            if w in PREFIXES:
                k += 1
                while k < len(words) and (words[k].startswith("-") or ASSIGNMENT.match(words[k])):
                    k += 1
                if w == "timeout" and k < len(words) and re.match(r"^[0-9.]+[smhd]?$", words[k]):
                    k += 1
                continue
            return k
        return k

    _cwd_tracked = []

    def cwd_has_tracked():
        if not _cwd_tracked:
            _cwd_tracked.append(tracked(eff, ".") is True)
        return _cwd_tracked[0]

    def judge(token):
        if QUOTED_SPAN in token or ESCAPED_BLANK in token or "$" in token:
            return False
        if token[:1] in ("/", "~", "-", ":") or token == "":
            return False
        if any(c in GLOB_CHARS for c in token):
            return False
        first = token.split("/", 1)[0]
        if first in ("", ".", ".."):
            return False
        if (not os.path.lexists(os.path.join(eff, first))) and os.path.lexists(os.path.join(root, first)):
            return "exists only from the repo root"
        if os.path.lexists(os.path.join(eff, token)) and os.path.lexists(os.path.join(root, token)):
            if cwd_has_tracked() and tracked(root, token) is True and tracked(eff, token) is False:
                return "an untracked copy here shadows the tracked file at the repo root"
        return False

    def tracked(where, rel):
        """True = tracked, False = untracked, None = could not tell."""
        try:
            r = subprocess.run(
                ["git", "-C", where, "ls-files", "--error-unmatch", "--", rel],
                capture_output=True, timeout=5,
            )
        except (OSError, subprocess.SubprocessError):
            return None
        return True if r.returncode == 0 else (False if r.returncode == 1 else None)

    STATE_CHANGING = {
        "commit", "tag", "notes", "merge", "rebase", "reset", "cherry-pick",
        "revert", "stash", "am", "checkout", "switch", "branch", "push",
    }
    BRANCH_LIST_FLAGS = {
        "-a", "--all", "-r", "--remotes", "-l", "--list",
        "--show-current", "-v", "-vv", "--verbose",
    }

    def wt_read_only(subcmd, rest):
        if subcmd == "branch":
            return all(w in BRANCH_LIST_FLAGS for w in rest)
        if subcmd == "tag":
            return not rest or any(w in ("-l", "--list", "-n") for w in rest)
        if subcmd == "notes":
            return not rest or rest[0] in ("list", "show")
        if subcmd == "stash":
            return bool(rest) and rest[0] in ("list", "show")
        if subcmd == "push":
            return any(w in ("--dry-run", "-n") for w in rest)
        return False

    def warn_once_worktree():
        if not session_id or not state_dir or not re.match(r"^[A-Za-z0-9._-]+$", session_id) \
                or session_id in (".", ".."):
            return False
        state_file = os.path.join(state_dir, session_id)
        stored = None
        try:
            with open(state_file, "r", encoding="utf-8", errors="replace") as f:
                stored = f.readline().rstrip("\r\n")
        except FileNotFoundError:
            pass
        except OSError:
            return False
        if stored == eff:
            return False
        tmp_path = None
        try:
            os.makedirs(state_dir, exist_ok=True)
            cutoff = time.time() - 7 * 86400
            try:
                for entry in os.scandir(state_dir):
                    try:
                        if entry.is_file(follow_symlinks=False) and \
                                entry.stat(follow_symlinks=False).st_mtime < cutoff:
                            os.unlink(entry.path)
                    except OSError:
                        pass
            except OSError:
                pass
            fd, tmp_path = tempfile.mkstemp(prefix=".tmp.", dir=state_dir)
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as f:
                    f.write(eff + "\n")
            except Exception:
                try:
                    os.unlink(tmp_path)
                except OSError:
                    pass
                return False
            os.replace(tmp_path, state_file)
        except OSError:
            if tmp_path:
                try:
                    os.unlink(tmp_path)
                except OSError:
                    pass
            return False
        return True

    blocked = []
    wt_subcmd = ""
    first_segment = True
    for words in segments:
        k = command_start(words)
        was_first = first_segment
        first_segment = False
        if k >= len(words):
            continue
        head = words[k]
        if head in ("cd", "pushd", "popd"):
            if was_first and leading_cd and head == "cd":
                continue
            break
        if not is_git(head):
            continue
        args = words[k + 1:]
        j = 0
        anchored = False
        while j < len(args) and args[j].startswith("-") and args[j] != "--":
            opt = args[j]
            if opt.startswith("-C") or opt == "--git-dir" or opt.startswith("--git-dir="):
                anchored = True
                break
            j += 1
            if opt in GLOBAL_VALUE_OPTS:
                j += 1
        if anchored or j >= len(args) or args[j] == "--":
            continue
        subcmd = args[j].lower()
        if linked_wt and not wt_subcmd and subcmd in STATE_CHANGING \
                and not wt_read_only(subcmd, args[j + 1:]):
            wt_subcmd = subcmd
        if not has_prefix:
            continue
        after_dd = False
        skip_next = False
        for w in args[j + 1:]:
            if skip_next:
                skip_next = False
                continue
            m = REDIRECT.match(w)
            if m:
                if m.end() == len(w):
                    skip_next = True
                continue
            if not after_dd:
                if w == "--":
                    after_dd = True
                    continue
                if w.startswith("-"):
                    if w == "--message" or re.match(r"^-[A-Za-z]*m$", w):
                        skip_next = True
                    continue
            why = judge(w)
            if why:
                blocked.append(f"{w}   ({why})")

    if blocked:
        return "\n".join(blocked)
    if wt_subcmd and warn_once_worktree():
        return f"__WT_BLOCK__:{wt_subcmd}"
    return ""


def check(payload_text):
    allow = (0, "", "")
    if not shutil.which("git"):
        return allow
    payload = payload_text
    # Raw-JSON prefilter before any decode: a call that never spells git (in
    # any case) or a JSON \u escape cannot block.
    if not re.search(r"[Gg][Ii][Tt]|\\u", payload):
        return allow
    stripped_input = None
    try:
        stripped_input = re.sub(r'"(cwd|transcript_path)"[\s]*:[\s]*"([^"\\]|\\.)*"', "",
                                payload, flags=re.ASCII)
    except Exception:
        stripped_input = None
    if stripped_input is not None and not re.search(r"[Gg][Ii][Tt]|\\u", stripped_input):
        return allow
    del stripped_input

    fields = _json_fields(payload)
    if fields is None:
        return allow
    tool_name, cmd, shell_cwd, raw_session_id, raw_agent_id = fields
    if tool_name != "Bash":
        return allow
    if not cmd:
        return allow
    if not shell_cwd:
        return allow

    if not re.search(r"(^|[\s&|;(`/])[Gg][Ii][Tt]\s", cmd, flags=re.ASCII):
        return allow

    # Leading `cd` resolution, with sed's per-line semantics.
    cmd_head = _sed_per_line(cmd, r"^[\s]+", "")
    leading_cd = 0
    effective_cwd = shell_cwd
    if any(re.match(r"^cd[\s]", line, flags=re.ASCII) for line in cmd_head.split("\n")):
        cd_target = _sed_per_line(cmd_head, r"^cd[\s]+", "")
        cd_target = _sed_per_line(cd_target, r"[\s]*[|&;].*$", "")
        cd_target = _sed_per_line(cd_target, r"[\s]+$", "")
        if (cd_target == "" or cd_target.startswith("-")
                or any(ch in cd_target for ch in ("$", "`", "*", "?", "[", "~", '"', "'", "\\", " "))):

            return allow
        if cd_target.startswith("/"):
            effective_cwd = _normalize_path(cd_target)
        else:
            base = shell_cwd[:-1] if shell_cwd.endswith("/") else shell_cwd
            effective_cwd = _normalize_path(base + "/" + cd_target)
        leading_cd = 1

    try:
        info = subprocess.run(
            ["git", "-C", effective_cwd, "rev-parse", "--show-toplevel", "--show-prefix",
             "--git-dir", "--git-common-dir"],
            capture_output=True)
    except OSError:
        return allow
    if info.returncode != 0:
        return allow
    lines = info.stdout.decode("utf-8", "replace").split("\n")
    root = lines[0] if len(lines) > 0 else ""
    prefix = lines[1] if len(lines) > 1 else ""
    wt_git_dir = lines[2] if len(lines) > 2 else ""
    wt_common_dir = lines[3] if len(lines) > 3 else ""
    if not root:
        return allow

    linked_wt = 0
    main_tree = ""
    if wt_git_dir and wt_common_dir and wt_git_dir != wt_common_dir:
        if not wt_git_dir.startswith("/"):
            wt_git_dir = effective_cwd + "/" + wt_git_dir
        if not wt_common_dir.startswith("/"):
            wt_common_dir = effective_cwd + "/" + wt_common_dir
        try:
            real = subprocess.run(["realpath", "--", wt_git_dir, wt_common_dir],
                                  capture_output=True)
        except OSError:
            real = None
        # The old shell read the pipe's lines without checking realpath's rc;
        # a failed argument drops its line.
        real_lines = (real.stdout.decode("utf-8", "replace").rstrip("\n").split("\n")
                      if real is not None else [])
        real_git = real_lines[0] if len(real_lines) > 0 else ""
        real_common = real_lines[1] if len(real_lines) > 1 else ""
        if real_git and real_common and real_git != real_common:
            linked_wt = 1
            main_tree = os.path.dirname(real_common) if os.path.dirname(real_common) else ""
    if os.environ.get("SYG_CWD_DRIFT_WORKTREE", "") == "0":
        linked_wt = 0
    if not prefix and linked_wt != 1:
        return allow

    session_id = ""
    state_dir = ""
    if linked_wt == 1:
        session_id = raw_session_id
        agent_id = raw_agent_id
        if not re.match(r"^[A-Za-z0-9._-]+$", session_id) or session_id in (".", ".."):
            session_id = ""
        elif agent_id:
            if not re.match(r"^[A-Za-z0-9._-]+$", agent_id) or agent_id in (".", ".."):
                session_id = ""
            else:
                session_id = session_id + "." + agent_id
        state_base = os.environ.get("XDG_STATE_HOME") or (
            (os.environ.get("HOME") or "") + "/.local/state")
        state_dir = state_base + "/seyag/cwd-drift-guard"

    try:
        blocked = _scan(cmd, effective_cwd, root, leading_cd == 1, bool(prefix),
                        linked_wt == 1, session_id, state_dir)
    except Exception:
        return allow
    if not blocked:
        return allow

    if blocked.startswith("__WT_BLOCK__:"):
        wt_subcmd = blocked[len("__WT_BLOCK__:"):]
        try:
            branch = subprocess.run(["git", "-C", effective_cwd, "branch", "--show-current"],
                                    capture_output=True)
            wt_branch = branch.stdout.decode("utf-8", "replace").rstrip("\n") \
                if branch.returncode == 0 else ""
        except OSError:
            wt_branch = ""
        if not wt_branch:
            wt_branch = "(detached HEAD)"
        stderr = (
            _BAR + "\n"
            "CWD-DRIFT GUARD — linked-worktree command blocked (warn-once)\n"
            + _BAR + "\n"
            "The effective cwd belongs to a linked worktree rather than the main\n"
            "working tree, and this command runs a bare 'git " + wt_subcmd + "':\n"
            "    effective cwd:     " + effective_cwd + " (branch '" + wt_branch + "')\n"
            "    main working tree: " + main_tree + "\n"
            "    payload cwd:       " + shell_cwd + "\n"
            "\n"
            "If you meant the main working tree:\n"
            "  - anchor the git step: git -C \"" + main_tree + "\" " + wt_subcmd + " ..., or\n"
            "  - cd \"" + main_tree + "\" first.\n"
            "If you meant the linked worktree, re-running the same command from the\n"
            "same cwd will pass (warn-once per session and effective cwd).\n"
            + _BAR + "\n"
        )
        return (2, "", stderr)

    rel = prefix[:-1] if prefix.endswith("/") else prefix
    tokens = "".join("    " + line + "\n" for line in blocked.split("\n"))
    stderr = (
        _BAR + "\n"
        "CWD-DRIFT GUARD — command blocked\n"
        + _BAR + "\n"
        "The shell is in a subdirectory of the repo ('" + rel + "'), but this git\n"
        "command names a path that only makes sense from the repo root:\n"
        + tokens +
        "It will resolve against the subdir ('" + rel + "/...'): it fails with \"did not\n"
        "match any files\", or, where a stray copy exists here, quietly acts on the\n"
        "stray instead of the tracked file.\n"
        "\n"
        "Use either:\n"
        "  - git -C \"$(git rev-parse --show-toplevel)\" <subcommand> <paths>\n"
        "    (root-anchored), or\n"
        "  - run the git step in its own call from the repo root.\n"
        "For a path marked \"an untracked copy here shadows...\", decide which file\n"
        "you mean FIRST: if the copy under '" + rel + "/' is a new file on purpose, name it\n"
        "from the root ('" + rel + "/<path>') with git -C; if it's a leftover, move its\n"
        "content into the root file and delete the copy. Root-anchoring alone would\n"
        "act on the root file and leave the copy behind.\n"
        "See rules/core.md § Lossy steps are for known output shapes: suspect\n"
        "the invocation, and check you are in the checkout you mean.\n"
        + _BAR + "\n"
    )
    return (2, "", stderr)
