"""env-print-guard check module (TASK-438 cohort 3).

`check(payload_text)` reproduces, byte for byte, what
hooks/env-print-guard.sh decided after its bash fast path (kept in the
wrapper: the jq/python3 presence guards, the _ADMIT_RE admission regex and
the jq field reads): the structural scanner (`_scan` below, the old inline
heredoc verbatim in shape) returns a deny reason or "", and check() maps a
reason to the rc-2 stderr message the wrapper's `printf '%s\n'` emitted.
Unlike most guards this hook never gated on tool_name — the old wrapper
read only `.tool_input.command` and `.cwd` — and check() keeps that for
commands. A payload with no command is judged only as a Read tool call on a
secrets file (`_read_tool_reason`; the wrapper reads `.tool_input.file_path`
for it), the tool form of the `cat .env` shape the scanner stops.

This file is ALSO run directly, twice, by the wrapper's SYG_EPG_BATCH batch
mode (its own probe infrastructure; production wiring never sets the knob):
the batch scan phase exec's this source per admitted payload and calls
`_batch_entry()`, and the single payload path execs it with no arguments —
both read the command on fd 3 and `SYG_EPG_CWD` from the environment and
print the deny reason (nothing on allow), exactly what the old flat
scanner heredoc did. The lib import below self-bootstraps hooks/lib onto
sys.path when no loader did — guarded, so under the loaders (cli_runner /
event_bundle put hooks/lib first) it is a no-op; the batch driver injects
`__file__` into the exec globals so the bootstrap can resolve it.

Fail-open everywhere the wrapper failed open: bad JSON, an empty command,
a non-admitted command word, or any internal error in _scan (the check
runners catch one) -> (0, "", ""), which is also what the old wrapper's
`|| exit 0` did when the python spawn failed. The scanner's own silent
exit paths (unparsable pipelines) return "" the same way.
"""

import collections
import json
import os
import re
import shlex
import sys

_LIB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _LIB not in sys.path:
    sys.path.append(_LIB)

import json_fields
from shell_quotes import (  # noqa: E402
    command_pipelines,
    strip_backtick_glue,
    strip_redirections as _lib_strip_redirections,
    substitution_spans,
    unwrap_runners,
    wrapped_command_strings,
)

# The wrapper's pure-bash admission regex, applied again here so the module
# called directly in bundle mode skips the scan for the same commands the
# wrapper's fast path skipped the python spawn for (command words lowercase
# only; an env file's name counts in any case).
_ADMIT_RE = re.compile(r"(^|[^A-Za-z0-9_])(env|printenv|set|jq)([^A-Za-z0-9_]|$)|\.[eE][nN][vV]([^A-Za-z0-9_]|$)")

# The read matcher is a token scanner, not a regex: the flag run's regex
# spelling keeps a quantified alternation that static analysis flags as
# ReDoS-prone regardless of the lookahead disambiguation (CodeQL rounds 1-2
# on this line). The scanner is structurally deterministic — one viable
# treatment per flag token, linear iteration-count backtrack — and its
# semantics are differential-pinned against the pre-rewrite regex over the
# corner cases in the unit commit message.
# The arg-taking class drops `a`: bash `read -a` takes a NAME operand, not a
# value — `read -a arr x` fills arr with the whole line and x stays empty
# (verified against bash usage errors: -d -i -n -N -p -t -u each refuse to
# run without their value; -a -r -e -s do not) — so `-a` is a lone flag and
# `arr` belongs in the names.
_READ_HEAD_RE = re.compile(r"read(?=\s)")
_READ_WS_RE = re.compile(r"\s+")
_READ_TOKEN_RE = re.compile(r"-\S+")
_READ_ARG_RE = re.compile(r"\S+")                             # an arg-taking flag's argument: bare \S+
_READ_ARGFLAG_RE = re.compile(r"-(?:[A-Za-z]*[dinNptu])")   # used with .fullmatch(token)
_READ_NAMES_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_ ]*")

# A name part that marks an env file as a placeholder with no real values.
_EXAMPLE_PARTS = frozenset({
    "example", "sample", "template", "tmpl", "dist", "defaults", "schema",
})


def _secret_env_file(path):
    """The basename when `path` names an env file that holds real values
    (`.env`, `.env.<x>`, `<x>.env`; a trailing `*` glob counts), else None.
    Not one: a folder (`.env/`), or a name with an example-like part
    (`.env.example`, `.env.local.sample`, `template.env`)."""
    path = path.rstrip("*")
    if not path or path.endswith("/"):
        return None
    base = os.path.basename(path)
    low = base.lower()
    if not (low == ".env" or low.startswith(".env.") or low.endswith(".env")):
        return None
    if _EXAMPLE_PARTS & set(low.split(".")):
        return None
    return base


def _match_read_at(cmd, start):
    """The read match that begins at a `read` head ending at `start` (the
    regex's leftmost-first path, walked deterministically): the greedy flag
    run, then the names; a failing match drops one run iteration at a time.
    Returns (match_end, names_string) or None."""
    stack = []          # (pos_before_iteration, end_after_iteration) for iteration-count backtrack
    pos = start
    while True:
        ws = _READ_WS_RE.match(cmd, pos)
        if ws is None:
            break                                     # cannot reach names or another token
        tok = _READ_TOKEN_RE.match(cmd, ws.end())
        if tok is None:
            break                                     # run ends; ws is the names' leading whitespace
        consumed_end = tok.end()
        if _READ_ARGFLAG_RE.fullmatch(tok.group()):
            arg_ws = _READ_WS_RE.match(cmd, tok.end())
            if arg_ws is not None:
                arg = _READ_ARG_RE.match(cmd, arg_ws.end())   # bare \S+ — any non-space token is the arg
                if arg is not None:
                    stack.append((pos, arg.end()))
                    pos = arg.end()
                    continue
        stack.append((pos, consumed_end))
        pos = consumed_end
    # names after the greedy run, then iteration-count backtrack (drop last token, retry)
    while True:
        ws = _READ_WS_RE.match(cmd, pos)
        if ws is not None:
            nm = _READ_NAMES_RE.match(cmd, ws.end())
            if nm is not None:
                return (nm.end(), nm.group())
        if not stack:
            return None
        pos = stack.pop()[0]


def _scan(cmd, cwd):
    """The structural scan: returns the deny reason text (the old heredoc's
    print argument; the caller adds the trailing newline) or "" to allow."""
    
    _ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
    _NON_ENV_RUNNERS = frozenset({
        "sudo", "command", "builtin", "nohup", "setsid",
        "unbuffer", "time", "exec", "nice", "timeout", "stdbuf",
    })
    _ENV_ARG_FLAGS = frozenset({
        "-u", "--unset", "-C", "--chdir",
    })
    _INFO_FLAGS = frozenset({
        "--version", "-V", "--help", "-h",
    })
    _JQ_1ARG_FLAGS = frozenset({
        "-L", "--library-path", "-f", "--from-file", "--indent",
    })
    _JQ_2ARG_FLAGS = frozenset({
        "--arg", "--argjson", "--slurpfile", "--rawfile",
    })
    _GREP_LONG_NOARG = frozenset({
        "--count", "--ignore-case", "--no-ignore-case", "--invert-match",
        "--extended-regexp", "--fixed-strings", "--perl-regexp", "--basic-regexp",
        "--word-regexp", "--line-regexp", "--no-messages", "--quiet", "--silent",
        "--text", "--null-data", "--with-filename", "--no-filename",
    })
    _REDIRECT_PARSE_RE = re.compile(
        r"^([0-9]{0,9})(&>>|&>|>>|>\||>&|>|<>|<&|<<<|<<|<)(.*)$"
    )
    _QUOTED_REDIRECT_RE = re.compile(r"""(['"\\])[0-9]*&?>""")
    _BARE_AMP_REDIRECT_RE = re.compile(r"^\d*[<>]&$")
    _FD_DUP_TARGET_RE = re.compile(r"^[0-9]+-?$")
    _VAR_PREFIX_RE = re.compile(r"^\$(?:[A-Za-z_][A-Za-z0-9_]*|\{[A-Za-z_][A-Za-z0-9_]*\})")
    _VALID_VAR_NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
    _FILE_REM_RE = re.compile(r"^[A-Za-z0-9._/+@%,=-]*$")
    _CHDIR_RE = re.compile(r"(^|[;&|(\s])(cd|pushd)(\s|$)")
    _DEFAULT_ASSIGN_EXP_RE = re.compile(r"\$\{[^}]*=")
    _CMD_ASSIGN_RE = re.compile(
        r"(^|[;&|()\s])(?:export\s+|declare\s+(?:-\S+\s+)*|local\s+(?:-\S+\s+)*|typeset\s+(?:-\S+\s+)*|readonly\s+(?:-\S+\s+)*)?([A-Za-z_][A-Za-z0-9_]*)(\[[^]]*\])?\+?="
    )
    _FOR_ASSIGN_RE = re.compile(
        r"(?:for|select)\s+([A-Za-z_][A-Za-z0-9_]*)(?:\s+in\b|\s*;|\s+do\b)"
    )
    _PRINTF_V_RE = re.compile(r"printf\s+-v\s*([A-Za-z_][A-Za-z0-9_]*)")
    _MAPFILE_RE = re.compile(
        r"(?:mapfile|readarray)(?:\s+(?:-[dnosuCc]\s+\S+|-\S+))*(?:\s+([A-Za-z_][A-Za-z0-9_ ]*))?"
    )
    _GETOPTS_RE = re.compile(r"getopts\s+\S+\s+([A-Za-z_][A-Za-z0-9_]*)")
    # Defense-in-depth raw check: matches any `<<` (not `<<<`), including arithmetic shifts.
    _RAW_HEREDOC_RE = re.compile(r"(?<!<)<<(?!<)")
    _JQ_STDERR_BUILTIN_RE = re.compile(
        r"(^|[^A-Za-z0-9_$.])(debug|stderr|input_filename|error|halt_error|halt_error\(|\$__loc__|\$__prog_args)([^A-Za-z0-9_]|$)"
    )
    try:
        _TRUSTED_TARGET_VARS: frozenset[str] = frozenset({
            "HOME", "TMPDIR", "TMP", "TEMP",
            "XDG_CACHE_HOME", "XDG_RUNTIME_DIR", "XDG_STATE_HOME",
            "XDG_DATA_HOME", "XDG_CONFIG_HOME",
            "CLAUDE_JOB_DIR", "CLAUDE_PROJECT_DIR",
        } | {
            v
            for v in os.environ.get("SYG_EPG_TRUSTED_VARS", "").split()
            if _VALID_VAR_NAME_RE.match(v)
        })
    except Exception:
        _TRUSTED_TARGET_VARS = frozenset()
    _RAW_CWD = cwd
    try:
        _CWD = (
            os.path.realpath(_RAW_CWD)
            if _RAW_CWD.startswith("/") and not _RAW_CWD.startswith("//")
            else ""
        )
    except Exception:
        _CWD = ""
    try:
        pipelines = [
            [strip_backtick_glue(seg) for seg in pipeline]
            for pipeline in command_pipelines(cmd)
        ]
    except Exception:
        return ""
    _HAS_PROCSUB = ">(" in cmd or "<(" in cmd
    _HAS_CMDSUB = "$(" in cmd or "`" in cmd
    _HAS_CHDIR = bool(_CHDIR_RE.search(cmd))
    try:
        _assigned: set[str] = {m.group(2) for m in _CMD_ASSIGN_RE.finditer(cmd)}
        _read_pos = 0
        while True:
            _head = _READ_HEAD_RE.search(cmd, _read_pos)
            if _head is None:
                break
            _res = _match_read_at(cmd, _head.end())
            if _res is not None:
                _assigned.update(_res[1].split())
                _read_pos = _res[0]                # finditer semantics: resume at match end
            else:
                _read_pos = _head.start() + 1      # failed start: advance one char
        for _m in _MAPFILE_RE.finditer(cmd):
            _names = (_m.group(1) or "").split()
            _assigned.update(_names if _names else ("MAPFILE",))
        for _rx in (_FOR_ASSIGN_RE, _PRINTF_V_RE, _GETOPTS_RE):
            for _m in _rx.finditer(cmd):
                _assigned.add(_m.group(1))
        _ASSIGNED_VARS: frozenset[str] | str = frozenset(_assigned)
    except Exception:
        _ASSIGNED_VARS = "ALL"
    
    
    def _fail_closed(default: bool):
        def _wrap(fn):
            def _inner(*args, **kwargs):
                try:
                    return fn(*args, **kwargs)
                except Exception:
                    return default
            return _inner
        return _wrap
    
    
    def strip_redirections(args: list[str]) -> list[str]:
        return _lib_strip_redirections(
            ["&>" if _BARE_AMP_REDIRECT_RE.match(w) else w for w in args]
        )
    
    
    def unwrap_non_env_runners(tokens: list[str]) -> list[str]:
        i = 0
        n = len(tokens)
        while i < n:
            tok = tokens[i]
            if _ASSIGN_RE.match(tok):
                i += 1
                continue
            base = os.path.basename(tok)
            if base not in _NON_ENV_RUNNERS:
                break
            i += 1
            while i < n and tokens[i].startswith("-"):
                flag = tokens[i]
                i += 1
                if flag == "--":
                    break
                if base == "sudo" and flag in ("-u", "-g", "-C", "-D", "-R", "-T", "-h", "-p"):
                    if i < n:
                        i += 1
                elif base == "timeout" and flag in ("-k", "-s", "--kill-after", "--signal"):
                    if i < n:
                        i += 1
                elif base == "nice" and flag in ("-n", "--adjustment"):
                    if i < n:
                        i += 1
                elif base == "stdbuf" and flag in ("-i", "-o", "-e"):
                    if i < n:
                        i += 1
            if base == "timeout" and i < n and re.match(r"^[0-9]+(\.[0-9]+)?[smhd]?$", tokens[i]):
                i += 1
        return tokens[i:]
    
    
    @_fail_closed(True)
    def _has_eval_or_source(pls: list[list[list[str]]] = pipelines) -> bool:
        for pipeline in pls:
            for seg in pipeline:
                words = strip_redirections(seg)
                while words:
                    prev = words
                    words = unwrap_non_env_runners(words)
                    words, _ = unwrap_runners(words)
                    if words == prev:
                        break
                if words and os.path.basename(words[0]) in ("eval", "source", "."):
                    return True
        return False
    
    
    try:
        _SINGLE_STATEMENT = (
            len(pipelines) == 1
            and not _has_eval_or_source(pipelines)
            and not _RAW_HEREDOC_RE.search(cmd)
        )
    except Exception:
        _SINGLE_STATEMENT = False
    
    
    def _strip_outer_quotes(s: str) -> str:
        if len(s) >= 2 and s[0] == s[-1] and s[0] in ("'", '"'):
            return s[1:-1]
        return s
    
    
    @_fail_closed(False)
    def is_file_target(t: str) -> bool:
        t = _strip_outer_quotes(t)
        if not t:
            return False
        if t == "/dev/null":
            return True
        has_var = False
        has_tilde = False
        m = _VAR_PREFIX_RE.match(t)
        if m:
            has_var = True
            rem = t[m.end():]
        elif t == "~" or t.startswith("~/"):
            has_tilde = True
            rem = t[1:]
        else:
            rem = t
        if not _FILE_REM_RE.match(rem):
            return False
        if ".." in rem.split("/"):
            return False
        if has_var:
            var_name = m.group(0)[1:].strip("{}")
            if (
                not _SINGLE_STATEMENT
                or var_name not in _TRUSTED_TARGET_VARS
                or _ASSIGNED_VARS == "ALL"
                or var_name in _ASSIGNED_VARS
                or _DEFAULT_ASSIGN_EXP_RE.search(cmd)
            ):
                return False
            if rem and not rem.startswith("/"):
                return False
            if any(p in rem for p in ("/dev/", "/proc/", "/sys/")):
                return False
        elif not has_tilde:
            if t.startswith("/"):
                if t.startswith("//"):
                    return False
                norm = os.path.normpath(t)
            else:
                if not _SINGLE_STATEMENT or _HAS_CHDIR or not _CWD.startswith("/"):
                    return False
                norm = os.path.normpath(os.path.join(_CWD, t))
            if (
                norm.startswith("//")
                or norm in ("/dev", "/proc", "/sys")
                or norm.startswith(("/dev/", "/proc/", "/sys/"))
            ):
                return False
        return True
    
    
    def _stdout_discarded_to_devnull(seg: list[str], require_stderr_sink: bool = False) -> bool:
        """The legacy `> /dev/null` exemption, kept for commands with a substitution:
        true only when stdout goes to /dev/null and every other redirect is stderr to
        /dev/null or a `2>&1` after it; `require_stderr_sink` (jq sinks) also demands
        an explicit fd-2 sink — `2>/dev/null`, a `2>&1` after the null, or `&>`
        (which sinks both fds)."""
        null_ops = (">", ">>", "1>", "1>>", "&>", "&>>")
        seen_null = False
        seen_fd2 = False
        i = 0
        while i < len(seg):
            w = seg[i]
            if w in null_ops and i + 1 < len(seg) and seg[i + 1] == "/dev/null":
                seen_null = True
                if w in ("&>", "&>>"):
                    seen_fd2 = True
                i += 2
                continue
            if w in tuple(op + "/dev/null" for op in null_ops):
                seen_null = True
                if w.startswith("&>"):
                    seen_fd2 = True
            elif w == "2>/dev/null" or (w == "2>&1" and seen_null):
                seen_fd2 = True
            elif w == "2>" and i + 1 < len(seg) and seg[i + 1] == "/dev/null":
                seen_fd2 = True
                i += 1
            elif ">" in w or "<" in w:
                return False
            i += 1
        return seen_null and (seen_fd2 or not require_stderr_sink)
    
    
    @_fail_closed(False)
    def stdout_sent_off_transcript(
        seg: list[str], raw_cmd: str = cmd, *, require_stderr_sink: bool = False
    ) -> bool:
        if _QUOTED_REDIRECT_RE.search(raw_cmd):
            return False
        if _HAS_PROCSUB or _HAS_CMDSUB:
            return _stdout_discarded_to_devnull(seg, require_stderr_sink)   # the legacy `> /dev/null` exemption; nothing to read back
        off_transcript = False
        fd1_target: str | None = None
        fd2_off_transcript = False
        i = 0
        n = len(seg)
        while i < n:
            w = seg[i]
            m = _REDIRECT_PARSE_RE.match(w)
            if m is None:
                if ">" in w or "<" in w:
                    return False
                i += 1
                continue
            digits, op, rem = m.groups()
            if rem:
                target = rem
                i += 1
            else:
                if i + 1 >= n:
                    return False
                target = seg[i + 1]
                i += 2
            if digits:
                if op in ("&>", "&>>"):
                    return False
                fd = int(digits)
            elif op.startswith((">", "&")):
                fd = 1
            else:
                fd = 0
            if op in ("<", "<<", "<<<"):
                continue
            if fd == 2:
                if op in (">", ">>"):
                    fd2_off_transcript = is_file_target(target)
                elif op == ">&" and target and target[0] not in ("$", "`", "'", '"'):
                    t2 = _strip_outer_quotes(target)
                    if t2 in ("1", "&1"):
                        fd2_off_transcript = fd1_target is not None
                    elif t2 not in ("2", "&2"):
                        fd2_off_transcript = False
                else:
                    fd2_off_transcript = False
                continue
            if fd != 1:
                continue
            if op in (">|", "<>", "<&"):
                return False
            if op in ("&>", "&>>"):
                if not is_file_target(target):
                    return False
                off_transcript = True
                fd1_target = _strip_outer_quotes(target)
                fd2_off_transcript = True
                continue
            if op in (">", ">>"):
                off_transcript = is_file_target(target)
                fd1_target = _strip_outer_quotes(target) if off_transcript else None
                continue
            if not target or target[0] in ("$", "`", "'", '"'):
                return False
            target = _strip_outer_quotes(target)
            if not target:
                off_transcript = False
                fd1_target = None
                continue
            if target in ("-", "&-"):
                off_transcript = True
                fd1_target = None
                continue
            if target in ("1", "&1"):
                continue
            if _FD_DUP_TARGET_RE.match(target) or target.startswith("&") or digits:
                off_transcript = False
                fd1_target = None
                continue
            off_transcript = is_file_target(target)
            fd1_target = target if off_transcript else None
            fd2_off_transcript = off_transcript
        if not off_transcript:
            return False
        if require_stderr_sink:
            return fd2_off_transcript   # a stdout-only `> /dev/null` no longer covers a jq sink
        return True
    
    
    def _split_env_s(val: str) -> list[str]:
        try:
            return shlex.split(val)
        except ValueError:
            return val.split()
    
    
    def detect_env_dump_command(seg: list[str]) -> str | None:
        if "SYG_ALLOW_ENV_PRINT=1" in seg:
            return None
        if stdout_sent_off_transcript(seg):
            return None
        words = strip_redirections(seg)
        while words:
            if "SYG_ALLOW_ENV_PRINT=1" in words:
                return None
            words = unwrap_non_env_runners(words)
            if not words:
                return None
            if "SYG_ALLOW_ENV_PRINT=1" in words:
                return None
            base = os.path.basename(words[0])
            rest = words[1:]
            if base == "env":
                # Check if env has a target command or only assignments/flags.
                ignore_env = False
                j = 0
                while j < len(rest):
                    tok = rest[j]
                    if tok == "--":
                        j += 1
                        break
                    if tok in ("-S", "--split-string"):
                        if j + 1 < len(rest):
                            rest = rest[:j] + _split_env_s(rest[j + 1]) + rest[j + 2:]
                            continue
                        j += 1
                        continue
                    if tok.startswith("--split-string="):
                        rest = rest[:j] + _split_env_s(tok.split("=", 1)[1]) + rest[j + 1:]
                        continue
                    if tok.startswith("-S") and len(tok) > 2:
                        rest = rest[:j] + _split_env_s(tok[2:]) + rest[j + 1:]
                        continue
                    if tok in _ENV_ARG_FLAGS and j + 1 < len(rest):
                        j += 2
                        continue
                    if tok in _INFO_FLAGS:
                        return None
                    if tok in ("-i", "--ignore-environment", "-") or (
                        tok.startswith("-")
                        and not tok.startswith(("--", "-u", "-C"))
                        and "i" in tok[1:]
                    ):
                        ignore_env = True
                        j += 1
                        continue
                    if tok.startswith("-") or _ASSIGN_RE.match(tok) or _DEFAULT_ASSIGN_EXP_RE.search(tok):
                        j += 1
                        continue
                    break
                if j >= len(rest):
                    return None if ignore_env else "env"
                # env is executing rest[j:]; inspect that target command.
                words = rest[j:]
                continue
            if base == "printenv":
                if any(t in _INFO_FLAGS for t in rest):
                    return None
                non_flags = [t for t in rest if not t.startswith("-")]
                return "printenv" if len(non_flags) == 0 else None
            if base == "set":
                return "set" if len(rest) == 0 else None
            return None
        return None
    
    
    def is_cut_names_only(args: list[str]) -> bool:
        delim = None
        fields = None
        only_delim = False
        i = 0
        while i < len(args):
            a = args[i]
            if a == "-d" or a == "--delimiter":
                if i + 1 >= len(args):
                    return False
                delim = args[i + 1]
                i += 2
            elif a.startswith("-d") and len(a) > 2:
                delim = a[2:]
                i += 1
            elif a.startswith("--delimiter="):
                delim = a.split("=", 1)[1]
                i += 1
            elif a == "-f" or a == "--fields":
                if i + 1 >= len(args):
                    return False
                fields = args[i + 1]
                i += 2
            elif a.startswith("-f") and len(a) > 2:
                fields = a[2:]
                i += 1
            elif a.startswith("--fields="):
                fields = a.split("=", 1)[1]
                i += 1
            elif a in ("-s", "--only-delimited"):
                only_delim = True
                i += 1
            elif a in ("-z", "--zero-terminated"):
                i += 1
            else:
                return False
        return delim == "=" and fields == "1" and only_delim
    
    
    def parse_jq_invocation(args: list[str]) -> tuple[str | None, list[str]] | None:
        pos = []
        i = 0
        while i < len(args):
            a = args[i]
            if a == "--":
                pos.extend(args[i + 1:])
                break
            if a in ("--args", "--jsonargs"):
                break
            if a in _JQ_1ARG_FLAGS:
                if i + 1 >= len(args):
                    return None
                if a in ("-f", "--from-file"):
                    return None
                i += 2
                continue
            if a in _JQ_2ARG_FLAGS:
                if i + 2 >= len(args):
                    return None
                i += 3
                continue
            if a.startswith("-"):
                i += 1
                continue
            pos.append(a)
            i += 1
        if not pos:
            return ("", [])
        return (pos[0], pos[1:])
    
    
    def is_jq_keys_filter(expr: str) -> bool:
        stages = [p.strip() for p in expr.strip().split("|") if p.strip()]
        if not stages:
            return False
        # All stages except the last may only navigate (e.g. `.` or `.env`),
        # and the final stage must be `keys` or `keys_unsorted` (optionally `[]`).
        last = stages[-1]
        if last not in ("keys", "keys_unsorted", "keys[]", "keys_unsorted[]"):
            return False
        for prev in stages[:-1]:
            if not re.match(r'^(\.([A-Za-z_][A-Za-z0-9_]*)?|\.\["[A-Za-z_][A-Za-z0-9_]*"\])\??$', prev):
                return False
        return True
    
    
    _JQ_SELECTOR_SHORT = frozenset("crSejaMC")
    _JQ_SELECTOR_LONG = frozenset({
        "--compact-output", "--raw-output", "--sort-keys", "--exit-status",
        "--join-output", "--ascii-output", "--monochrome-output", "--color-output",
    })
    _WC_SHORT_FLAGS = frozenset("lwcmL")
    _WC_LONG_FLAGS = frozenset({
        "--lines", "--words", "--bytes", "--chars", "--max-line-length",
    })
    
    
    def _jq_selector_opts_ok(args: list[str]) -> bool:
        for a in args:
            if a == "--":
                break
            if not a.startswith("-"):
                continue
            if a.startswith("--"):
                if a not in _JQ_SELECTOR_LONG:
                    return False
            elif len(a) <= 1 or not set(a[1:]).issubset(_JQ_SELECTOR_SHORT):
                return False
        return True
    
    
    def is_wc_names_only(args: list[str]) -> bool:
        for a in args:
            if a.startswith("--"):
                if a not in _WC_LONG_FLAGS:
                    return False
            elif not a.startswith("-") or len(a) <= 1 or not set(a[1:]).issubset(_WC_SHORT_FLAGS):
                return False
        return True
    
    
    def is_grep_names_only(args: list[str]) -> bool:
        has_c = False
        has_f = False
        patterns: list[str] = []
        pos: list[str] = []
        i = 0
        while i < len(args):
            a = args[i]
            if a == "--":
                pos.extend(args[i + 1:])
                break
            if a in ("-e", "--regexp"):
                if i + 1 >= len(args):
                    return False
                patterns.append(args[i + 1])
                i += 2
                continue
            if a.startswith("--regexp="):
                patterns.append(a.split("=", 1)[1])
                i += 1
                continue
            if a in ("-f", "--file") or a.startswith("--file="):
                has_f = True
                if a in ("-f", "--file"):
                    if i + 1 >= len(args):
                        return False
                    i += 2
                else:
                    i += 1
                continue
            if a.startswith("--"):
                if a not in _GREP_LONG_NOARG:
                    return False
                if a == "--count":
                    has_c = True
                i += 1
                continue
            if a.startswith("-") and len(a) > 1:
                flags = a[1:]
                for idx, ch in enumerate(flags):
                    if ch == "c":
                        has_c = True
                    elif ch in "efABCDdm":
                        rest = flags[idx + 1:]
                        if ch == "f":
                            has_f = True
                        if rest:
                            if ch == "e":
                                patterns.append(rest)
                            i += 1
                        else:
                            if i + 1 >= len(args):
                                return False
                            if ch == "e":
                                patterns.append(args[i + 1])
                            i += 2
                        break
                else:
                    i += 1
                continue
            pos.append(a)
            i += 1
        if not patterns and not has_f:
            if not pos:
                return False
            patterns.append(pos[0])
        if has_c:
            return True
        return False
    
    
    def is_names_only_selector(seg: list[str], *, json_stream: bool = False) -> bool:
        words, info = unwrap_runners(strip_redirections(seg))
        if not words:
            return False
        if {"xargs", "parallel"} & set(info["runners"]):
            return False
        base = os.path.basename(words[0])
        args = words[1:]
        if base == "cut":
            return not json_stream and is_cut_names_only(args)
        if base == "jq":
            if json_stream or not _jq_selector_opts_ok(args):
                return False
            parsed = parse_jq_invocation(args)
            if parsed is None:
                return False
            filt, files = parsed
            return len(files) == 0 and filt is not None and is_jq_keys_filter(filt)
        if base == "wc":
            return is_wc_names_only(args)
        if base == "grep":
            return is_grep_names_only(args)
        return False
    
    
    @_fail_closed(True)
    def is_transcript_tee(seg: list[str]) -> bool:
        words, _ = unwrap_runners(strip_redirections(seg))
        if not words or os.path.basename(words[0]) != "tee":
            return False
        args: list[str] = []
        opts = True
        for a in words[1:]:
            if opts and a == "--":
                opts = False
                continue
            if opts and a.startswith("-") and len(a) > 1:
                continue
            args.append(a)
        return any(not is_file_target(a) for a in args)
    
    
    @_fail_closed(True)
    def _has_fd1_redirect(seg: list[str]) -> bool:
        i = 0
        n = len(seg)
        while i < n:
            w = seg[i]
            m = _REDIRECT_PARSE_RE.match(w)
            if m is None:
                if ">" in w or "<" in w:
                    return True
                i += 1
                continue
            digits, op, rem = m.groups()
            if rem:
                i += 1
            else:
                if i + 1 >= n:
                    return True
                i += 2
            if digits:
                fd = int(digits)
            elif op.startswith((">", "&")):
                fd = 1
            else:
                fd = 0
            if (fd == 1 and op not in ("<", "<<", "<<<")) or op in ("&>", "&>>"):
                return True
        return False
    
    
    _UNIQ_VAL_FLAGS = frozenset({
        "-f", "-s", "-w", "--skip-fields", "--skip-chars", "--check-chars",
    })
    
    
    def _pure_operands(args: list[str], val_flags: frozenset[str] = frozenset()) -> list[str]:
        """Positional operands: non-flag words, plus every word after `--`. A
        word in `val_flags` (uniq's spaced `-f`/`-s`/`-w` and long forms) takes
        the next word as its value; attached forms (`-f1`, `--skip-fields=1`)
        are already flag words."""
        ops: list[str] = []
        i = 0
        while i < len(args):
            if args[i] == "--":
                ops.extend(args[i + 1:])
                break
            if args[i] in val_flags:
                i += 2
                continue
            if args[i].startswith("-") and len(args[i]) > 1:
                i += 1
                continue
            ops.append(args[i])
            i += 1
        return ops
    
    
    _SORT_LONG_FREE = frozenset({
        "--numeric-sort", "--numeric", "--reverse", "--unique", "--stable",
        "--zero-terminated", "--month-sort", "--human-numeric-sort",
        "--general-numeric-sort", "--ignore-case", "--ignore-leading-blanks",
        "--ignore-blanks", "--dictionary-order", "--merge",
    })
    _SORT_LONG_VALUED = frozenset({
        "--key", "--field-separator", "--buffer-size", "--parallel",
    })
    
    
    def _sort_is_pure(args: list[str]) -> bool:
        # Short flags without `o`, `c` and `C` plus an exact long-option allowlist;
        # the four valued knobs pass in `=` or spaced form (a spaced value lands as
        # an inert operand word). Every other `--…` denies: `--output`'s unambiguous
        # abbreviations (`--o`, `--out`, `--outp`) write files, `--compress-program`
        # runs a program, and `--random-source` denies with them.
        for a in args:
            if a == "--":
                return True
            if a.startswith("--"):
                name = a.split("=", 1)[0]
                if name not in _SORT_LONG_FREE and name not in _SORT_LONG_VALUED:
                    return False
            elif a.startswith("-") and len(a) > 1 and any(c in a[1:] for c in ("o", "c", "C")):
                return False
        return True
    
    
    def _no_bytes_flag(args: list[str]) -> bool:
        # No `-c`/`--bytes` in any form (bundled short, `=`, spaced, or a GNU
        # abbreviation like `--b`): a byte offset cuts mid-line, and for values
        # containing `=` the downstream selector prints value slices.
        for a in args:
            if a == "--":
                return True
            if not a.startswith("-") or len(a) <= 1:
                continue
            if a.startswith("--"):
                if "--bytes".startswith(a.split("=", 1)[0]):
                    return False
            elif "c" in a[1:]:
                return False
        return True
    
    
    def _no_tail_byte_operand(args: list[str]) -> bool:
        # GNU tail still takes the traditional `+N[bcl]` first operand ("start
        # at byte 10") — a non-dash word `_no_bytes_flag` never sees. A `c` or
        # `b` after the leading digits is a byte offset (`+10c`, `+10b`,
        # `+5c3`; `k`/`m` suffixes are file operands, coreutils 9.7);
        # `+5`/`+5l` (lines) stay pure.
        for a in args:
            if a == "--":
                return True
            if not a.startswith("+"):
                continue
            rest = a[1:].lstrip("0123456789")
            if "c" in rest or "b" in rest:
                return False
        return True
    
    
    def _no_only_matching_flag(args: list[str]) -> bool:
        # No `-o`/`--only-matching` in any form (bundled short or a GNU
        # abbreviation like `--only`): -o prints each pattern match, so
        # `grep -oP '(?<==).*'` feeds the downstream selector value text.
        for a in args:
            if a == "--":
                return True
            if not a.startswith("-") or len(a) <= 1:
                continue
            if a.startswith("--"):
                if "--only-matching".startswith(a.split("=", 1)[0]):
                    return False
            elif "o" in a[1:]:
                return False
        return True
    
    
    @_fail_closed(False)
    def _is_pure_transform(seg: list[str]) -> bool:
        """The one home of the pure-transform allowlist: the only segments that
        may sit between a dump and a names-only selector. By basename after
        `unwrap_runners(strip_redirections(seg))` (a runner prefix such as
        `timeout 5 sort` is fine when the unwrapped command is pure; `xargs` and
        `parallel` never are — they run the pipe's lines as commands):
        - `cat` — any args; an operand-reading cat never touches the dump (it
          reads its file instead of the pipe)
        - `grep` without `-o`/`--only-matching` in any form
          (`_no_only_matching_flag`): -o prints each pattern match, so
          `grep -oP '(?<==).*'` feeds the selector value text
        - `head`/`tail` without `-c`/`--bytes` in any prefix form
          (`_no_bytes_flag`); `tail` also without the obsolete `+N[bcl]`
          byte-offset operand (`_no_tail_byte_operand`; `+5`/`+5l` are lines)
        - `sort` on short flags without `o`, `c` and `C` plus an exact long-option
          allowlist (`_sort_is_pure`)
        - `uniq` with at most one operand (`uniq IN OUT` writes OUT), with the
          values of its value-taking flags consumed (`uniq -f 1 -` is one
          operand, not two)
        - `busybox` with one of those as its next word, same constraint on the
          applet (`busybox sort -o f` impure); no other applet passes —
          `busybox tee` escapes `is_transcript_tee`'s first-word match, so it
          must not pass here
        - `tee` writing only file targets — not a transform, but the
          intermediate file tee is a file sink by design; a transcript tee has
          already died in the walk's own check
        `tr`, `rev` and `cut` left the set: rev reverses lines (`NAME=VAL` →
        `LAV=EMAN`), a tr set can move the cut's `=` delimiter or a newline
        — literally, or hidden in a tr escape — and `cut -d= -f2-` / `cut -c5-`
        print value text or cut mid-line, so no arg shape proves the selector
        stays names-only (the final-segment cut selector is
        `is_names_only_selector`, outside this set). Everything else — sed/gsed
        and awk in any form, dd, ed/ex, split, cp, jq in any mode (its
        `debug`/`stderr` builtins write values to fd 2), any shell, any
        interpreter — is impure by absence, over-blocking their benign
        near-names (`perldoc`, `nodemon`) too: accepted."""
        words, info = unwrap_runners(strip_redirections(seg))
        if not words:
            return False
        if {"xargs", "parallel"} & set(info["runners"]):
            return False
        base = os.path.basename(words[0])
        if base == "tee":
            return not is_transcript_tee(seg)
        args = words[1:]
        if base == "busybox":
            if not args:
                return False
            base, args = args[0], args[1:]
        if base == "cat":
            return True
        if base == "grep":
            return _no_only_matching_flag(args)
        if base == "head":
            return _no_bytes_flag(args)
        if base == "tail":
            return _no_bytes_flag(args) and _no_tail_byte_operand(args)
        if base == "sort":
            return _sort_is_pure(args)
        if base == "uniq":
            return len(_pure_operands(args, _UNIQ_VAL_FLAGS)) <= 1
        return False
    
    
    def has_downstream_names_only_selector(
        downstream: list[list[str]], *, json_stream: bool = False
    ) -> bool:
        if _HAS_PROCSUB:
            return False
        for s in downstream:
            if is_transcript_tee(s):
                return False
            if is_names_only_selector(s, json_stream=json_stream):
                return True
            if not _is_pure_transform(s):
                return False
            if _has_fd1_redirect(s):
                return False
        return False
    
    
    def is_sensitive_env_file(path: str) -> str | None:
        base = os.path.basename(path)
        if base.startswith("settings") and base.endswith(".json"):
            return base
        if base == ".env" or base.startswith(".env.") or base.endswith(".env"):
            return base
        return None
    
    
    _DOTTED_IDENT_CHAIN_RE = re.compile(r"^(\.[A-Za-z_][A-Za-z0-9_]*\??)+$")
    
    
    def is_bulk_jq_filter(filt: str, file_kind: str = "") -> bool:
        norm = re.sub(r"\s+", "", filt)
        if is_jq_keys_filter(filt):
            return False
        if _DOTTED_IDENT_CHAIN_RE.match(norm) and not re.search(r"\.env\??$", norm):
            return False
        return True
    
    
    def detect_jq_bulk_file_dump(seg: list[str]) -> tuple[str, str] | None:
        if "SYG_ALLOW_ENV_PRINT=1" in seg:
            return None
        words, _ = unwrap_runners(strip_redirections(seg))
        if not words or os.path.basename(words[0]) != "jq":
            return None
        parsed = parse_jq_invocation(words[1:])
        if parsed is None:
            return None
        filt, files = parsed
        if not _JQ_STDERR_BUILTIN_RE.search(filt or "") and stdout_sent_off_transcript(
            seg, require_stderr_sink=True
        ):
            return None
        for fpath in files:
            kind = is_sensitive_env_file(fpath)
            if kind is not None and is_bulk_jq_filter(filt or "", kind):
                return (filt or "", fpath)
        return None
    
    
    # --- Printing a secrets file ------------------------------------------------
    # `cat`/`tac`/`head`/`tail`/`less`/`more`/`nl` and `grep` on an env file
    # (`_secret_env_file`) put its values in the transcript. Judged by a rule of
    # its own, looser than the dump rules above: this shape is a careless read,
    # so anything that plainly does not print passes.
    _FILE_PRINTERS = frozenset({"cat", "tac", "head", "tail", "less", "more", "nl"})
    _FILE_GREPS = frozenset({"grep", "egrep", "fgrep"})
    _GREP_VALUE_LONG = frozenset({
        "--max-count", "--after-context", "--before-context", "--context",
        "--include", "--exclude", "--exclude-dir", "--exclude-from", "--label",
        "--devices", "--directories", "--binary-files",
    })
    _GREP_SILENT_LONG = frozenset({
        "--count", "--quiet", "--silent", "--files-with-matches",
        "--files-without-match",
    })
    _TRANSCRIPT_TARGETS = frozenset({
        "/dev/stdout", "/dev/stderr", "/dev/tty", "/dev/fd/1", "/dev/fd/2",
        "/proc/self/fd/1", "/proc/self/fd/2",
    })


    def _grep_files(args: list[str]) -> tuple[list[str], bool]:
        """(file operands, silent): the pattern operand is not a file, and
        `-c`/`-q`/`-l`/`-L` print no line of the file."""
        files: list[str] = []
        silent = False
        have_pattern = False
        opts = True
        i = 0
        while i < len(args):
            a = args[i]
            i += 1
            if opts and a == "--":
                opts = False
            elif opts and a.startswith("--"):
                name = a.split("=", 1)[0]
                if name in _GREP_SILENT_LONG:
                    silent = True
                if name in ("--regexp", "--file"):
                    have_pattern = True
                if "=" not in a and (name in _GREP_VALUE_LONG or name in ("--regexp", "--file")):
                    i += 1
            elif opts and a.startswith("-") and len(a) > 1:
                for k, ch in enumerate(a[1:]):
                    if ch in "cqlL":
                        silent = True
                    if ch in "efmABCdD":
                        if ch in "ef":
                            have_pattern = True
                        if k == len(a) - 2:
                            i += 1
                        break
            elif not have_pattern:
                have_pattern = True
            else:
                files.append(a)
        return files, silent


    def _stdin_files(seg: list[str]) -> list[str]:
        """The targets of the segment's `< file` redirections."""
        found = []
        for i, w in enumerate(seg):
            m = _REDIRECT_PARSE_RE.match(w)
            if m is None or m.group(2) != "<" or m.group(1) not in ("", "0"):
                continue
            target = m.group(3) or (seg[i + 1] if i + 1 < len(seg) else "")
            if target:
                found.append(target)
        return found


    def _stdout_redirected_away(seg: list[str]) -> bool:
        """True when the segment's last stdout redirection names a file or
        /dev/null; a duplicate (`>&2`) or a terminal/transcript device keeps the
        output where the session reads it."""
        away = False
        i = 0
        while i < len(seg):
            m = _REDIRECT_PARSE_RE.match(seg[i])
            if m is None:
                i += 1
                continue
            digits, op, rem = m.groups()
            target = rem or (seg[i + 1] if i + 1 < len(seg) else "")
            i += 1 if rem else 2
            if op in ("<", "<<", "<<<", "<&", "<>"):
                continue
            if op in ("&>", "&>>") or digits in ("", "1"):
                away = (
                    op != ">&"
                    and bool(target)
                    and _strip_outer_quotes(target) not in _TRANSCRIPT_TARGETS
                )
        return away


    def _grep_is_silent(seg: list[str]) -> bool:
        words, _ = unwrap_runners(strip_redirections(seg))
        return (
            bool(words)
            and os.path.basename(words[0]) in _FILE_GREPS
            and _grep_files(words[1:])[1]
        )


    @_fail_closed(None)
    def detect_secret_file_print(seg: list[str]) -> tuple[str, str] | None:
        """(program, file) when the segment prints a secrets file."""
        if "SYG_ALLOW_ENV_PRINT=1" in seg:
            return None
        words, _ = unwrap_runners(strip_redirections(seg))
        if not words:
            return None
        base = os.path.basename(words[0])
        args = words[1:]
        if base == "busybox" and args:
            base, args = os.path.basename(args[0]), args[1:]
        if base in _FILE_PRINTERS:
            files = [a for a in args if not a.startswith("-")]
        elif base in _FILE_GREPS:
            files, silent = _grep_files(args)
            if silent:
                return None
        else:
            return None
        for f in files + _stdin_files(seg):
            f = _strip_outer_quotes(f)
            if _secret_env_file(f) is not None:
                return (base, f)
        return None


    @_fail_closed(False)
    def secret_print_reaches_transcript(pipeline: list[list[str]], idx: int) -> bool:
        """False when the rest of the pipeline keeps the values out of the
        transcript: a names-only selector, a silent grep, a stage this guard
        does not model (a consumer or a redaction: not judged), or a stdout
        redirection to a file on the printing stage or a pure transform after it."""
        chain = [pipeline[idx]]
        for s in pipeline[idx + 1:]:
            if is_transcript_tee(s):
                return True
            if is_names_only_selector(s) or _grep_is_silent(s):
                return False
            if not _is_pure_transform(s):
                return False
            chain.append(s)
        return not any(_stdout_redirected_away(s) for s in chain)


    def _captured_pipelines() -> collections.Counter:
        """How often each pipeline occurs inside a `$(...)` or backtick span,
        whose output a variable or another command's argument takes."""
        def count(texts) -> collections.Counter:
            found: collections.Counter = collections.Counter()
            for text in texts:
                for span in substitution_spans(text):
                    for p in command_pipelines(span):
                        found[tuple(tuple(strip_backtick_glue(s)) for s in p)] += 1
            return found

        try:
            # A span inside a wrapper string (`bash -c '...'`) can show in both
            # readings: the larger count per pipeline, never the sum.
            return count([cmd]) | count(wrapped_command_strings(cmd))
        except Exception:
            return collections.Counter()


    def secret_file_print_reason() -> str:
        captured = None
        total: collections.Counter = collections.Counter()
        for pipeline in pipelines:
            for idx, seg in enumerate(pipeline):
                hit = detect_secret_file_print(seg)
                if hit is None:
                    continue
                if captured is None:
                    captured = _captured_pipelines()
                    total = collections.Counter(tuple(tuple(s) for s in p) for p in pipelines)
                key = tuple(tuple(s) for s in pipeline)
                if captured[key] >= total[key]:
                    continue   # every occurrence sits inside a substitution
                if secret_print_reaches_transcript(pipeline, idx):
                    prog, fpath = hit
                    shown = fpath if "$" in fpath else shlex.quote(fpath)
                    return (
                        f"ENV-PRINT BLOCKED: '{prog}' on '{fpath}' prints a secrets file's "
                        "values into the transcript. "
                        f"Read only the variable names (`cut -s -d= -f1 {shown}`), "
                        "count or test for a key (`grep -c`, `grep -q`), send the output to a "
                        "file, or prefix with `SYG_ALLOW_ENV_PRINT=1` if intentional."
                    )
        return ""

    for pipeline in pipelines:
        for idx, seg in enumerate(pipeline):
            dump_cmd = detect_env_dump_command(seg)
            if dump_cmd is not None:
                downstream = pipeline[idx + 1:]
                if not has_downstream_names_only_selector(downstream):
                    return (
                        f"ENV-PRINT BLOCKED: bulk environment dump via '{dump_cmd}' without a "
                        "names-only selector exposes secret values in the transcript. "
                        "Use a names-only selector downstream (e.g. `env | cut -s -d= -f1` "
                        "or `env | wc -l`), read a single variable by name (`printenv VAR_NAME`), "
                        "or prefix with `SYG_ALLOW_ENV_PRINT=1` if intentional."
                    )
            jq_hit = detect_jq_bulk_file_dump(seg)
            if jq_hit is not None:
                downstream = pipeline[idx + 1:]
                if not has_downstream_names_only_selector(downstream, json_stream=True):
                    filt, fpath = jq_hit
                    shown_filt = filt if filt else "<empty>"
                    # The "sink both fds" remedy is wrong advice for stderr-builtin
                    # filters: those skip the file-sink allowance even
                    # with both fds sunk, so the clause is shown only outside that
                    # class.
                    sink_clause = (
                        ""
                        if _JQ_STDERR_BUILTIN_RE.search(filt or "")
                        else "or sink both fds (`>/dev/null 2>&1`), "
                    )
                    _base = os.path.basename(fpath)
                    _fields = (
                        ".hooks' %s | jq '.PreToolUse[]"
                        if _base.startswith("settings") and _base.endswith(".json")
                        else ".FIELD' %s | jq '.SUBFIELD[]"
                    ) % shlex.quote(fpath)
                    return (
                        f"ENV-PRINT BLOCKED: bulk jq filter '{shown_filt}' on '{fpath}' "
                        "exposes secret/environment values in the transcript. "
                        "Query only variable names (`jq 'keys'` / `jq '.env | keys'`) or a "
                        "specific field path (e.g. `jq -r '.env.VAR_NAME'`), "
                        "or, for a non-env field, select it with a plain dotted path and filter that "
                        f"output with a second jq on stdin (e.g. `jq '{_fields}'`), "
                        f"{sink_clause}"
                        "or prefix with `SYG_ALLOW_ENV_PRINT=1` if intentional."
                    )
    return secret_file_print_reason()

def _batch_entry():
    """The old flat scanner's top level, for the wrapper's direct runs: the
    command on fd 3, the cwd from SYG_EPG_CWD, the deny reason on stdout
    (nothing on allow), always exit 0 — the batch driver and the single
    payload path both treat any rc as advisory and read only the stdout."""
    cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
    reason = _scan(cmd, os.environ.get("SYG_EPG_CWD", ""))
    if reason:
        sys.stdout.write(reason + "\n")
    sys.stdout.flush()
    sys.exit(0)


def _fields(payload_text):
    """(command, cwd), or None wherever the old jq reads exited non-zero
    (invalid JSON, a top-level non-object, a non-null non-object
    tool_input) — check() fails open on None. `// empty` maps null and
    false to "". There is deliberately NO tool_name gate here: the old
    wrapper never read one."""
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
    command = tool_input.get("command") if isinstance(tool_input, dict) else None
    if command is None or command is False:
        command = ""
    cwd = payload.get("cwd")
    if cwd is None or cwd is False:
        cwd = ""
    return json_fields.s(command), json_fields.s(cwd)


def _read_tool_reason(payload_text):
    """The deny reason for a Read tool call on a secrets file (the same names
    the command scan stops `cat` on), else "". The Read tool has no command to
    prefix, so the reason names the shell routes instead."""
    try:
        payload = json.loads(payload_text)
    except ValueError:
        return ""
    if not isinstance(payload, dict) or payload.get("tool_name") != "Read":
        return ""
    tool_input = payload.get("tool_input")
    path = tool_input.get("file_path") if isinstance(tool_input, dict) else None
    if not isinstance(path, str) or "*" in path or _secret_env_file(path) is None:
        return ""
    shown = shlex.quote(path)
    return (
        f"ENV-PRINT BLOCKED: the Read tool on '{path}' puts a secrets file's values "
        "into the transcript. Read only the variable names in a shell command "
        f"(`cut -s -d= -f1 {shown}`), or, when the owner approved seeing the values, "
        f"print the file there with the override (`SYG_ALLOW_ENV_PRINT=1 cat {shown}`)."
    )


def check(payload_text):
    allow = (0, "", "")
    fields = _fields(payload_text)
    if fields is None:
        return allow
    cmd, cwd = fields
    if not cmd:
        reason = _read_tool_reason(payload_text)
        return (2, "", reason + "\n") if reason else allow
    if not _ADMIT_RE.search(cmd):
        return allow
    reason = _scan(cmd, cwd)
    if not reason:
        return allow
    return (2, "", reason + "\n")


if __name__ == "__main__":
    _batch_entry()
