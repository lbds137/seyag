"""Secret-file read detection for env-print-guard (shape 3, TASK-627).

Classifies env files, `.netrc`, and private key files; tracks simple
per-command variable assignments for path expansion; checks Bash file readers
(`cat`, `tac`, `head`, `tail`, `less`, `more`, `nl`, `bat`, `batcat`, `grep`,
`egrep`, `fgrep`, `rg`, `sed`, `gsed`, `awk`, `gawk`, `mawk`, `nawk`) and the
`Read` and `Grep` tool payloads.

Fail-closed contract (TASK-626): core scanning code does not swallow unexpected
exceptions with broad catch-alls; errors propagate to the check runner, which
blocks when `run.sh` names the hook fail-closed (`lib/fail_closed.py`).
Only `_captured_pipelines` keeps a defensive fallback.
"""

import collections
import json
import os
import re
import shlex

from shell_quotes import (
    _WRAPPER_SHELLS,
    command_pipelines,
    strip_backtick_glue,
    strip_redirections as _lib_strip_redirections,
    substitution_spans,
    unwrap_runners,
    wrapped_command_strings,
)

# A name part that marks a secrets file as a placeholder with no real values.
_EXAMPLE_PARTS = frozenset({
    "example", "sample", "template", "tmpl", "dist", "defaults", "schema",
})

_KEY_EXTS = (".pem", ".key", ".p12", ".pfx", ".p8", ".jks", ".keystore", ".ppk")
_PUBLIC_PEM_NAMES = frozenset({
    "public.pem", "pubkey.pem", "cert.pem", "chain.pem", "fullchain.pem",
    "ca.pem", "cacert.pem", "ca-bundle.pem", "ca-certificates.pem",
})
_PUBLIC_KEY_NAMES = frozenset({"public.key", "pubkey.key"})
_SSH_KEY_RE = re.compile(r"^id_(?:rsa|ed25519|ecdsa|dsa)(?:[._-][a-z0-9._-]+)?$")
_SSH_NON_KEY_EXTS = (
    ".pub", ".md", ".txt", ".sh", ".py", ".js", ".ts", ".json", ".yml", ".yaml", ".toml",
)

_MAX_EXPAND = 16
REDIRECT_PARSE_RE = re.compile(
    r"^([0-9]{0,9})(&>>|&>|>>|>\||>&|>|<>|<&|<<<|<<|<)(.*)$"
)
BARE_AMP_REDIRECT_RE = re.compile(r"^\d*[<>]&$")
FD_DUP_TARGET_RE = re.compile(r"^[0-9]+-?$")
_ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)(\+?)=(.*)$", re.S)
_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
NAME_ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
_ALLOWED_SED_REDACT_PATS = frozenset({"=.*", "^[^=]*=.*", r"^\([^=]*\)=.*"})
_SED_AMP_RE = re.compile(r"(?<!\\)(?:\\\\)*&")
_SED_BACKREF_RE = re.compile(r"(?<!\\)(?:\\\\)*\\([0-9])")

_SHELL_WRAPPERS = frozenset(_WRAPPER_SHELLS) | {"ash"}
NON_ENV_RUNNERS = frozenset({
    "sudo", "command", "builtin", "nohup", "setsid",
    "unbuffer", "time", "exec", "nice", "timeout", "stdbuf",
})
ENV_ARG_FLAGS = frozenset({"-u", "--unset", "-C", "--chdir"})
_DECL_BUILTINS = frozenset({"export", "declare", "local", "typeset", "readonly"})

_BAT_VALUE_FLAGS = frozenset({
    "-l", "-r", "-H", "-m", "-t", "--language", "--line-range",
    "--highlight-line", "--map-syntax", "--theme", "--style", "--tabs",
    "--wrap", "--color", "--decorations", "--paging", "--pager", "--file-name",
})
_FILE_PRINTERS = frozenset({"cat", "tac", "head", "tail", "less", "more", "nl", "bat", "batcat"})
_PRINTER_VALUE_FLAGS: dict[str, frozenset[str]] = {
    "head": frozenset({"-n", "-c", "--lines", "--bytes"}),
    "tail": frozenset({
        "-n", "-c", "-s", "--lines", "--bytes",
        "--sleep-interval", "--pid", "--max-unchanged-stats",
    }),
    "nl": frozenset({
        "-b", "-d", "-f", "-h", "-i", "-l", "-n", "-s", "-v", "-w",
        "--body-numbering", "--section-delimiter", "--footer-numbering",
        "--header-numbering", "--line-increment", "--join-blank-lines",
        "--number-format", "--number-separator", "--starting-line-number",
        "--number-width",
    }),
    "bat": _BAT_VALUE_FLAGS,
    "batcat": _BAT_VALUE_FLAGS,
}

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

_FILE_RGS = frozenset({"rg"})
_RG_SILENT_LONG = frozenset({
    "--count", "--count-matches", "--files-with-matches",
    "--files-without-match", "--quiet", "--files", "--version", "--help",
})
_RG_VALUE_SHORT = frozenset("ABCgtTmjMEr")
_RG_VALUE_LONG = frozenset({
    "--max-count", "--max-depth", "--max-filesize", "--after-context",
    "--before-context", "--context", "--glob", "--iglob", "--type",
    "--type-not", "--type-add", "--type-clear", "--encoding", "--replace",
    "--color", "--colors", "--engine", "--field-context-separator",
    "--field-match-separator", "--hostname-bin", "--ignore-file",
    "--path-separator", "--pre", "--pre-glob", "--sort", "--sortr",
    "--threads", "--context-separator", "--max-columns",
})

_FILE_SEDS = frozenset({"sed", "gsed"})
_FILE_AWKS = frozenset({"awk", "gawk", "mawk", "nawk"})
_AWK_VALUE_SHORT = frozenset("FviEW")
# gawk optional-value short flags take a value ONLY when attached (never the next word).
_AWK_OPT_VALUE_SHORT = frozenset("LDop")
_AWK_VALUE_LONG = frozenset({
    "--field-separator", "--assign", "--include", "--load", "--exec",
})

_PASSTHROUGH_FILTERS = frozenset({
    "column", "tr", "rev", "fold", "fmt", "pr", "expand", "unexpand", "strings",
})

_TRANSCRIPT_TARGETS = frozenset({
    "/dev/stdout", "/dev/stderr", "/dev/tty", "/dev/fd/1", "/dev/fd/2",
    "/proc/self/fd/1", "/proc/self/fd/2",
})


def strip_outer_quotes(s: str) -> str:
    if len(s) >= 2 and s[0] == s[-1] and s[0] in ("'", '"'):
        return s[1:-1]
    return s


def strip_redirs(args: list[str]) -> list[str]:
    return _lib_strip_redirections(
        ["&>" if BARE_AMP_REDIRECT_RE.match(w) else w for w in args]
    )


def unwrap_non_env_runners(tokens: list[str], *, stop_at_assign: bool = False) -> list[str]:
    """Skip leading non-`env` runner commands (and, unless `stop_at_assign` is
    set, leading `NAME=value` assignments)."""
    i = 0
    n = len(tokens)
    while i < n:
        tok = tokens[i]
        if NAME_ASSIGN_RE.match(tok):
            if stop_at_assign:
                break
            i += 1
            continue
        base = os.path.basename(tok)
        if base not in NON_ENV_RUNNERS:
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


def _is_example_name(low: str) -> bool:
    return bool(_EXAMPLE_PARTS & set(low.split(".")))


def _is_example_suffix(low: str) -> bool:
    parts = low.split(".")
    return len(parts) >= 2 and parts[-1] in _EXAMPLE_PARTS


def secret_env_file(path: str, *, allow_glob: bool = True) -> str | None:
    """The basename when `path` names an env file that holds real values
    (`.env`, `.env.<x>`, `<x>.env`; a trailing `*` glob counts when allowed),
    else None. Not one: a folder (`.env/`), or a name with an example-like part
    (`.env.example`, `.env.local.sample`, `template.env`)."""
    if allow_glob:
        path = path.rstrip("*")
    elif "*" in path:
        return None
    if not path or path.endswith("/"):
        return None
    base = os.path.basename(path)
    low = base.lower()
    if not (low == ".env" or low.startswith(".env.") or low.endswith(".env")):
        return None
    if _is_example_name(low):
        return None
    return base


def secret_file(path: str, *, allow_glob: bool = True) -> tuple[str, str] | None:
    """(kind, basename) when `path` names a secrets file, else None.
    Kinds: 'env', 'netrc', 'key'."""
    raw = path
    if allow_glob:
        path = path.rstrip("*")
    elif "*" in path:
        return None
    if not path or path.endswith("/"):
        return None
    base = os.path.basename(path)
    low = base.lower()
    if low == ".env" or low.startswith(".env.") or low.endswith(".env"):
        return None if _is_example_name(low) else ("env", base)
    if _is_example_suffix(low):
        return None
    if low in (".netrc", "_netrc") or low.startswith((".netrc.", "_netrc.")):
        return ("netrc", base)
    if low.endswith(_KEY_EXTS):
        if low.endswith(".pem"):
            if low.endswith(".pub.pem") or low in _PUBLIC_PEM_NAMES:
                return None
        elif low.endswith(".key"):
            if low.endswith(".pub.key") or low in _PUBLIC_KEY_NAMES:
                return None
        return ("key", base)
    if _SSH_KEY_RE.match(low) and not low.endswith(_SSH_NON_KEY_EXTS):
        return ("key", base)
    norm = "/" + raw.lower()
    if "/.ssh/" in norm:
        if low == "identity" or (
            low.startswith("id_") and not low.endswith(_SSH_NON_KEY_EXTS)
        ):
            return ("key", base)
    return None


def _expand_glob_braces(pattern: str) -> list[str]:
    """Expand simple top-level `{a,b}` brace groups (bounded by `_MAX_EXPAND`)."""
    results = [pattern]
    for _ in range(4):
        next_results: list[str] = []
        changed = False
        for item in results:
            start = item.find("{")
            if start < 0:
                next_results.append(item)
                continue
            depth = 0
            end = -1
            parts: list[str] = []
            buf_start = start + 1
            for i in range(start, len(item)):
                ch = item[i]
                if ch == "{":
                    depth += 1
                elif ch == "}":
                    depth -= 1
                    if depth == 0:
                        parts.append(item[buf_start:i])
                        end = i
                        break
                elif ch == "," and depth == 1:
                    parts.append(item[buf_start:i])
                    buf_start = i + 1
            if end < 0 or len(parts) < 2:
                next_results.append(item)
                continue
            changed = True
            prefix, suffix = item[:start], item[end + 1:]
            for part in parts:
                next_results.append(prefix + part + suffix)
                if len(next_results) >= _MAX_EXPAND:
                    break
            if len(next_results) >= _MAX_EXPAND:
                break
        results = next_results[:_MAX_EXPAND]
        if not changed:
            break
    return results


def _glob_candidates(glob_str: str) -> list[str]:
    """Candidate file paths from a glob pattern (skips `!`-negated patterns,
    strips leading `**/`, expands simple `{a,b}` brace groups)."""
    out: list[str] = []
    for pat in _expand_glob_braces(glob_str):
        pat = pat.strip()
        if not pat or pat.startswith("!"):
            continue
        while pat.startswith("**/"):
            pat = pat[3:]
        if pat:
            out.append(pat)
        if len(out) >= _MAX_EXPAND:
            break
    return out


def _cap_combine(prefixes: list[str], choices: list[str]) -> list[str]:
    out: list[str] = []
    for p in prefixes:
        for c in choices:
            out.append(p + c)
            if len(out) >= _MAX_EXPAND:
                return out
    return out


def _find_matching_brace(word: str, open_idx: int) -> int:
    depth = 0
    i = open_idx
    n = len(word)
    while i < n:
        ch = word[i]
        if ch == "\\" and i + 1 < n:
            i += 2
            continue
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def _parse_braced_var(expr: str) -> tuple[str, str | None, str]:
    """Parse contents inside `${...}` into (name, op, default)."""
    i = 0
    n = len(expr)
    while i < n and (expr[i].isalnum() or expr[i] == "_"):
        i += 1
    if i == 0 or not (expr[0].isalpha() or expr[0] == "_"):
        return ("", None, "")
    name = expr[:i]
    if i == n:
        return (name, None, "")
    for op in (":-", ":=", "-", "="):
        if expr.startswith(op, i):
            return (name, op, expr[i + len(op):])
    return ("", None, "")


def expand_word(word: str, var_map: dict[str, set[str]] | None) -> list[str]:
    """Expand `$VAR`, `${VAR}`, and `${VAR:-DEFAULT}`/`-`/`:=`/`=` against
    `var_map`. Unknown bare vars stay literal so `"$APP_DIR/.env"` still hits
    `.env`. Cartesian expansion is capped at `_MAX_EXPAND`."""
    if "$" not in word:
        return [word]
    vmap = var_map or {}
    results = [""]
    i = 0
    n = len(word)
    while i < n:
        ch = word[i]
        if ch != "$":
            nxt = word.find("$", i)
            if nxt < 0:
                nxt = n
            results = _cap_combine(results, [word[i:nxt]])
            i = nxt
            continue
        if i + 1 < n and word[i + 1] == "{":
            close = _find_matching_brace(word, i + 1)
            if close > i + 2:
                raw_tok = word[i:close + 1]
                name, op, default = _parse_braced_var(word[i + 2:close])
                if name:
                    vals = vmap.get(name)
                    choices: list[str] = []
                    if vals is not None:
                        if op in (":-", ":="):
                            for v in sorted(vals):
                                if v:
                                    choices.append(v)
                                else:
                                    choices.extend(expand_word(default, vmap))
                        else:
                            choices.extend(sorted(vals))
                    elif op is not None:
                        choices.extend(expand_word(default, vmap))
                    else:
                        choices.append(raw_tok)
                    dedup: list[str] = []
                    for c in choices:
                        if c not in dedup:
                            dedup.append(c)
                        if len(dedup) >= _MAX_EXPAND:
                            break
                    results = _cap_combine(results, dedup or [raw_tok])
                    i = close + 1
                    continue
            results = _cap_combine(results, [ch])
            i += 1
            continue
        if i + 1 < n and (word[i + 1].isalpha() or word[i + 1] == "_"):
            j = i + 2
            while j < n and (word[j].isalnum() or word[j] == "_"):
                j += 1
            name = word[i + 1:j]
            raw_tok = word[i:j]
            vals = vmap.get(name)
            if vals is not None:
                choices = sorted(vals)[:_MAX_EXPAND]
                results = _cap_combine(results, choices or [raw_tok])
            else:
                results = _cap_combine(results, [raw_tok])
            i = j
            continue
        results = _cap_combine(results, [ch])
        i += 1
    return results


def _apply_assign(name: str, plus: str, rhs: str, var_map: dict[str, set[str]]) -> None:
    if "$(" in rhs or "`" in rhs:
        var_map.pop(name, None)
        return
    rhs_vals = expand_word(strip_outer_quotes(rhs), var_map)
    if plus:
        base = sorted(var_map.get(name, {""}))
        combined = _cap_combine(base, rhs_vals)
        var_map[name] = set(combined[:_MAX_EXPAND])
    else:
        var_map[name] = set(rhs_vals[:_MAX_EXPAND])


def _unwrap_prefix_to_shell(words: list[str]) -> list[tuple[str, str, str]] | None:
    """When `words` starts with prefix assignments leading (possibly via runners
    or `env`) into a shell wrapper, return those (name, plus, rhs) assignments;
    otherwise None."""
    assigns: list[tuple[str, str, str]] = []
    i = 0
    n = len(words)
    saw_shell_prefix = False
    while i < n:
        tok = words[i]
        m = _ASSIGN_RE.match(tok)
        if m:
            assigns.append((m.group(1), m.group(2), m.group(3)))
            saw_shell_prefix = True
            i += 1
            continue
        base = os.path.basename(tok)
        if base in _SHELL_WRAPPERS:
            return assigns if saw_shell_prefix else None
        if base == "env":
            i += 1
            while i < n:
                ft = words[i]
                if ft == "--":
                    i += 1
                    break
                if ft in ENV_ARG_FLAGS and i + 1 < n:
                    i += 2
                    continue
                if ft.startswith("-"):
                    i += 1
                    continue
                em = _ASSIGN_RE.match(ft)
                if em:
                    assigns.append((em.group(1), em.group(2), em.group(3)))
                    saw_shell_prefix = True
                    i += 1
                    continue
                break
            continue
        if base in NON_ENV_RUNNERS:
            rest = unwrap_non_env_runners(words[i:], stop_at_assign=True)
            i = n - len(rest)
            continue
        return None
    return None


def _read_target_names(args: list[str], arg_flags: str, default_name: str) -> list[str]:
    i = 0
    n = len(args)
    while i < n and args[i].startswith("-") and len(args[i]) > 1:
        opt = args[i]
        i += 1
        if opt == "--":
            break
        for j, ch in enumerate(opt[1:], 1):
            if ch in arg_flags:
                if j == len(opt) - 1:
                    i += 1
                break
    names: list[str] = []
    for w in args[i:]:
        v = w.split("[", 1)[0]
        if _IDENT_RE.match(v):
            names.append(v)
    return names if names else [default_name]


def update_vars(seg: list[str], var_map: dict[str, set[str]]) -> None:
    """Update `var_map` from a single pipeline segment."""
    words = strip_redirs(seg)
    if not words:
        return
    matches = [_ASSIGN_RE.match(w) for w in words]
    if all(matches):
        for m in matches:
            assert m is not None
            _apply_assign(m.group(1), m.group(2), m.group(3), var_map)
        return
    if words[0] == "for" and len(words) >= 3 and _IDENT_RE.match(words[1]) and words[2] == "in":
        vals: set[str] = set()
        for item in words[3:]:
            for exp in expand_word(strip_outer_quotes(item), var_map):
                vals.add(exp)
                if len(vals) >= _MAX_EXPAND:
                    break
            if len(vals) >= _MAX_EXPAND:
                break
        if vals:
            var_map[words[1]] = vals
        else:
            var_map.pop(words[1], None)
        return
    first = os.path.basename(words[0])
    args = words[1:]
    if first in _DECL_BUILTINS:
        i = 0
        while i < len(args) and args[i].startswith("-") and len(args[i]) > 1:
            opt = args[i]
            i += 1
            if opt == "--":
                break
            if any(c in opt[1:] for c in ("f", "F", "p")):
                return
        for w in args[i:]:
            m = _ASSIGN_RE.match(w)
            if m:
                _apply_assign(m.group(1), m.group(2), m.group(3), var_map)
        return
    if first == "unset":
        i = 0
        while i < len(args) and args[i].startswith("-") and len(args[i]) > 1:
            opt = args[i]
            i += 1
            if opt == "--":
                break
            if "f" in opt[1:]:
                return
        for w in args[i:]:
            var_map.pop(w.split("[", 1)[0], None)
        return
    if first == "read":
        for name in _read_target_names(args, "dinNptu", "REPLY"):
            var_map.pop(name, None)
        return
    if first in ("mapfile", "readarray"):
        for name in _read_target_names(args, "dnOsuCc", "MAPFILE"):
            var_map.pop(name, None)
        return
    shell_assigns = _unwrap_prefix_to_shell(words)
    if shell_assigns:
        # Deliberately kept in var_map (errs closed for later outer segments)
        # because command_pipelines flattens the wrapper body after this stage.
        for name, plus, rhs in shell_assigns:
            _apply_assign(name, plus, rhs, var_map)


def _printer_files(base: str, args: list[str]) -> list[str]:
    val_flags = _PRINTER_VALUE_FLAGS.get(base, frozenset())
    files: list[str] = []
    opts = True
    i = 0
    while i < len(args):
        a = args[i]
        i += 1
        if opts and a == "--":
            opts = False
        elif opts and a in val_flags:
            i += 1
        elif opts and a.startswith("-") and len(a) > 1:
            continue
        else:
            files.append(a)
    return files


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
            name, sep, eq_val = a.partition("=")
            if name in _GREP_SILENT_LONG:
                silent = True
            if name in ("--regexp", "--file"):
                have_pattern = True
            if name == "--include":
                ival = eq_val if sep else (args[i] if i < len(args) else "")
                files.extend(_glob_candidates(ival))
            if not sep and (name in _GREP_VALUE_LONG or name in ("--regexp", "--file")):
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


def _rg_files(args: list[str]) -> tuple[list[str], bool]:
    """(candidate files including positive -g/--glob values, silent)."""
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
            name, sep, eq_val = a.partition("=")
            if name in _RG_SILENT_LONG:
                silent = True
            if name in ("--regexp", "--file"):
                have_pattern = True
                if not sep:
                    i += 1
            elif name in ("--glob", "--iglob"):
                gval = eq_val if sep else (args[i] if i < len(args) else "")
                if not sep:
                    i += 1
                files.extend(_glob_candidates(gval))
            elif not sep and name in _RG_VALUE_LONG:
                i += 1
        elif opts and a.startswith("-") and len(a) > 1:
            flags = a[1:]
            for k, ch in enumerate(flags):
                if ch in "clqVh":
                    silent = True
                if ch in ("e", "f"):
                    have_pattern = True
                    if k == len(flags) - 1:
                        i += 1
                    break
                if ch == "g":
                    if k < len(flags) - 1:
                        gval = flags[k + 1:]
                    else:
                        gval = args[i] if i < len(args) else ""
                        i += 1
                    files.extend(_glob_candidates(gval))
                    break
                if ch in _RG_VALUE_SHORT:
                    if k == len(flags) - 1:
                        i += 1
                    break
        elif not have_pattern:
            have_pattern = True
        else:
            files.append(a)
    return files, silent


def _sed_parse(args: list[str]) -> tuple[list[str], bool, list[str], bool]:
    """(files, silent, scripts, has_file_script)."""
    files: list[str] = []
    silent = False
    scripts: list[str] = []
    has_file_script = False
    have_script = False
    opts = True
    i = 0
    while i < len(args):
        a = args[i]
        i += 1
        if opts and a == "--":
            opts = False
        elif opts and a.startswith("--"):
            name, sep, eq_val = a.partition("=")
            if name in ("--in-place", "--version", "--help"):
                silent = True
            elif name == "--expression":
                have_script = True
                if sep:
                    scripts.append(eq_val)
                elif i < len(args):
                    scripts.append(args[i])
                    i += 1
            elif name == "--file":
                have_script = True
                has_file_script = True
                if not sep:
                    i += 1
            elif name == "--line-length" and not sep:
                i += 1
        elif opts and a.startswith("-") and len(a) > 1:
            flags = a[1:]
            for k, ch in enumerate(flags):
                if ch == "i":
                    silent = True
                    break  # anything attached after -i is the backup suffix
                if ch == "e":
                    have_script = True
                    if k < len(flags) - 1:
                        scripts.append(flags[k + 1:])
                    elif i < len(args):
                        scripts.append(args[i])
                        i += 1
                    break
                if ch == "f":
                    have_script = True
                    has_file_script = True
                    if k == len(flags) - 1:
                        i += 1
                    break
                if ch == "l":
                    if k == len(flags) - 1:
                        i += 1
                    break
        elif not have_script:
            have_script = True
            scripts.append(a)
        else:
            files.append(a)
    return files, silent, scripts, has_file_script


def _sed_script_redacts(script: str) -> bool:
    """True when `script` is a single `s` substitution that matches every
    `KEY=value` line and replaces values without echoing them back."""
    s = script.strip()
    if len(s) < 4 or s[0] != "s":
        return False
    delim = s[1]
    if delim.isalnum() or delim.isspace() or delim == "\\":
        return False
    parts: list[str] = []
    start = 2
    i = 2
    n = len(s)
    while i < n and len(parts) < 2:
        if s[i] == "\\":
            if i + 1 < n and s[i + 1] == delim:
                return False
            i += 2
            continue
        if s[i] == delim:
            parts.append(s[start:i])
            start = i + 1
        i += 1
    if len(parts) < 2:
        return False
    # Reject any third delimiter or trailing sed commands (only optional `g`).
    flags = s[i:]
    if flags not in ("", "g"):
        return False
    pat, repl = parts
    if pat not in _ALLOWED_SED_REDACT_PATS:
        return False
    if _SED_AMP_RE.search(repl):
        return False
    for m in _SED_BACKREF_RE.finditer(repl):
        if m.group(1) != "1" or pat != r"^\([^=]*\)=.*":
            return False
    return True


def _sed_is_value_redaction(args: list[str]) -> bool:
    _, _, scripts, has_file_script = _sed_parse(args)
    if has_file_script or not scripts:
        return False
    return all(_sed_script_redacts(s) for s in scripts)


def _awk_files(args: list[str]) -> tuple[list[str], bool]:
    """(file operands excluding VAR=val assignments, silent)."""
    files: list[str] = []
    silent = False
    have_prog = False
    opts = True
    i = 0
    while i < len(args):
        a = args[i]
        i += 1
        if opts and a == "--":
            opts = False
        elif opts and a.startswith("--"):
            name, sep, eq_val = a.partition("=")
            if name in ("--version", "--help"):
                silent = True
            elif name in ("--file", "--source"):
                have_prog = True
                if not sep:
                    i += 1
            elif name == "--include":
                val = eq_val if sep else (args[i] if i < len(args) else "")
                if not sep:
                    i += 1
                if val == "inplace":
                    silent = True
            elif not sep and name in _AWK_VALUE_LONG:
                i += 1
        elif opts and a.startswith("-") and len(a) > 1:
            flags = a[1:]
            for k, ch in enumerate(flags):
                if ch in ("V", "h"):
                    silent = True
                if ch in ("f", "e"):
                    have_prog = True
                    if k == len(flags) - 1:
                        i += 1
                    break
                if ch == "i":
                    if k < len(flags) - 1:
                        val = flags[k + 1:]
                    else:
                        val = args[i] if i < len(args) else ""
                        i += 1
                    if val == "inplace":
                        silent = True
                    break
                if ch in _AWK_OPT_VALUE_SHORT:
                    break
                if ch in _AWK_VALUE_SHORT:
                    if k == len(flags) - 1:
                        i += 1
                    break
        elif not have_prog:
            have_prog = True
        elif NAME_ASSIGN_RE.match(a):
            continue
        else:
            files.append(a)
    return files, silent


def _stdin_files(seg: list[str]) -> list[str]:
    """The targets of the segment's `< file` redirections."""
    found = []
    for i, w in enumerate(seg):
        m = REDIRECT_PARSE_RE.match(w)
        if m is None or m.group(2) != "<" or m.group(1) not in ("", "0"):
            continue
        target = m.group(3) or (seg[i + 1] if i + 1 < len(seg) else "")
        if target:
            found.append(target)
    return found


def _stdout_redirected_away(seg: list[str]) -> bool:
    """True when the segment's last stdout redirection names a file or
    /dev/null; a duplicate (`>&2`, `1>&file`) or a terminal/transcript device
    keeps the output where the session reads it."""
    away = False
    i = 0
    while i < len(seg):
        m = REDIRECT_PARSE_RE.match(seg[i])
        if m is None:
            i += 1
            continue
        digits, op, rem = m.groups()
        target = rem or (seg[i + 1] if i + 1 < len(seg) else "")
        i += 1 if rem else 2
        if op in ("<", "<<", "<<<", "<&", "<>"):
            continue
        if op in ("&>", "&>>") or digits in ("", "1"):
            if op == ">&":
                t = strip_outer_quotes(target)
                if t in ("-", "&-"):
                    away = True
                elif t in ("1", "&1"):
                    pass
                elif digits or not t or FD_DUP_TARGET_RE.match(t) or t.startswith("&"):
                    away = False
                else:
                    away = t not in _TRANSCRIPT_TARGETS
            else:
                away = (
                    bool(target)
                    and strip_outer_quotes(target) not in _TRANSCRIPT_TARGETS
                )
    return away


def _grep_is_silent(seg: list[str]) -> bool:
    words, _ = unwrap_runners(strip_redirs(seg))
    return (
        bool(words)
        and os.path.basename(words[0]) in _FILE_GREPS
        and _grep_files(words[1:])[1]
    )


def _rg_is_silent(seg: list[str]) -> bool:
    words, _ = unwrap_runners(strip_redirs(seg))
    return (
        bool(words)
        and os.path.basename(words[0]) in _FILE_RGS
        and _rg_files(words[1:])[1]
    )


def _is_secret_passthrough(seg: list[str], is_pure_transform, *, kind: str = "env") -> bool:
    if is_pure_transform(seg):
        return True
    words, info = unwrap_runners(strip_redirs(seg))
    if not words:
        return False
    if {"xargs", "parallel"} & set(info["runners"]):
        return False
    base = os.path.basename(words[0])
    args = words[1:]
    if base == "busybox" and args:
        base, args = os.path.basename(args[0]), args[1:]
    if base in _FILE_PRINTERS or base in _PASSTHROUGH_FILTERS:
        return True
    if base in _FILE_GREPS:
        return not _grep_files(args)[1]
    if base in _FILE_RGS:
        return not _rg_files(args)[1]
    if base in _FILE_AWKS:
        return not _awk_files(args)[1]
    if base in _FILE_SEDS:
        _, silent, _, _ = _sed_parse(args)
        return (not silent) and not (kind == "env" and _sed_is_value_redaction(args))
    return False


def detect_secret_file_print(
    seg: list[str], var_map: dict[str, set[str]] | None = None
) -> tuple[str, str, str] | None:
    """(program, file, kind) when the segment prints a secrets file."""
    if "SYG_ALLOW_ENV_PRINT=1" in seg:
        return None
    words, _ = unwrap_runners(strip_redirs(seg))
    if not words:
        return None
    base = os.path.basename(words[0])
    args = words[1:]
    if base == "busybox" and args:
        base, args = os.path.basename(args[0]), args[1:]
    sed_redacts = False
    if base in _FILE_PRINTERS:
        files = _printer_files(base, args)
    elif base in _FILE_GREPS:
        files, silent = _grep_files(args)
        if silent:
            return None
    elif base in _FILE_RGS:
        files, silent = _rg_files(args)
        if silent:
            return None
    elif base in _FILE_SEDS:
        files, silent, _, _ = _sed_parse(args)
        if silent:
            return None
        sed_redacts = _sed_is_value_redaction(args)
    elif base in _FILE_AWKS:
        files, silent = _awk_files(args)
        if silent:
            return None
    else:
        return None
    for f in files + _stdin_files(seg):
        raw_f = strip_outer_quotes(f)
        for cand in expand_word(raw_f, var_map):
            hit = secret_file(cand, allow_glob=True)
            if hit is not None:
                if sed_redacts and hit[0] == "env":
                    continue
                return (base, cand, hit[0])
    return None


def secret_print_reaches_transcript(
    pipeline: list[list[str]],
    idx: int,
    *,
    is_transcript_tee,
    is_names_only_selector,
    is_pure_transform,
    kind: str = "env",
) -> bool:
    """False when the rest of the pipeline keeps the values out of the
    transcript: a names-only selector, a silent grep/rg, a stage this guard
    does not model (a consumer or a redaction: not judged), or a stdout
    redirection to a file on the printing stage or a passthrough stage after it."""
    chain = [pipeline[idx]]
    for s in pipeline[idx + 1:]:
        if is_transcript_tee(s):
            return True
        if is_names_only_selector(s) or _grep_is_silent(s) or _rg_is_silent(s):
            return False
        if not _is_secret_passthrough(s, is_pure_transform, kind=kind):
            return False
        chain.append(s)
    return not any(_stdout_redirected_away(s) for s in chain)


def _captured_pipelines(cmd: str) -> collections.Counter:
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


def secret_file_print_reason(
    cmd: str,
    pipelines: list[list[list[str]]],
    *,
    is_transcript_tee,
    is_names_only_selector,
    is_pure_transform,
) -> str:
    captured = None
    total: collections.Counter = collections.Counter()
    var_map: dict[str, set[str]] = {}
    for pipeline in pipelines:
        for idx, seg in enumerate(pipeline):
            hit = detect_secret_file_print(seg, var_map)
            if hit is not None:
                if captured is None:
                    captured = _captured_pipelines(cmd)
                    total = collections.Counter(
                        tuple(tuple(s) for s in p) for p in pipelines
                    )
                key = tuple(tuple(s) for s in pipeline)
                if captured[key] < total[key] and secret_print_reaches_transcript(
                    pipeline,
                    idx,
                    is_transcript_tee=is_transcript_tee,
                    is_names_only_selector=is_names_only_selector,
                    is_pure_transform=is_pure_transform,
                    kind=hit[2],
                ):
                    prog, fpath, kind = hit
                    if kind == "env":
                        shown = fpath if "$" in fpath else shlex.quote(fpath)
                        return (
                            f"ENV-PRINT BLOCKED: '{prog}' on '{fpath}' prints a secrets file's "
                            "values into the transcript. "
                            f"Read only the variable names (`cut -s -d= -f1 {shown}`), "
                            "count or test for a key (`grep -c`, `grep -q`), send the output to a "
                            "file, or prefix with `SYG_ALLOW_ENV_PRINT=1` if intentional."
                        )
                    return (
                        f"ENV-PRINT BLOCKED: '{prog}' on '{fpath}' prints a secrets file's "
                        "contents into the transcript. "
                        "Check metadata instead (`ls -l`, `wc -l`, `ssh-keygen -lf` for keys), "
                        "count or test (`grep -c`, `grep -q`), send the output to a file, "
                        "or prefix with `SYG_ALLOW_ENV_PRINT=1` if intentional."
                    )
            update_vars(seg, var_map)
    return ""


def tool_read_or_grep_reason(payload_text: str) -> str:
    """The deny reason for a Read or Grep tool call on a secrets file, else ""."""
    try:
        payload = json.loads(payload_text)
    except ValueError:
        return ""
    if not isinstance(payload, dict):
        return ""
    tool_name = payload.get("tool_name")
    tool_input = payload.get("tool_input")
    if not isinstance(tool_input, dict):
        return ""
    if tool_name == "Read":
        path = tool_input.get("file_path")
        if not isinstance(path, str):
            return ""
        hit = secret_file(path, allow_glob=False)
        if hit is None:
            return ""
        kind, _ = hit
        shown = shlex.quote(path)
        if kind == "env":
            return (
                f"ENV-PRINT BLOCKED: the Read tool on '{path}' puts a secrets file's values "
                "into the transcript. Read only the variable names in a shell command "
                f"(`cut -s -d= -f1 {shown}`), or, when the owner approved seeing the values, "
                f"print the file there with the override (`SYG_ALLOW_ENV_PRINT=1 cat {shown}`)."
            )
        return (
            f"ENV-PRINT BLOCKED: the Read tool on '{path}' puts a secrets file's contents "
            "into the transcript. Check metadata in a shell command (`ls -l`, `wc -l`), "
            "or, when the owner approved seeing the contents, "
            f"print the file there with the override (`SYG_ALLOW_ENV_PRINT=1 cat {shown}`)."
        )
    if tool_name == "Grep":
        if tool_input.get("output_mode") in (None, "", "files_with_matches", "count"):
            return ""
        path = tool_input.get("path")
        if isinstance(path, str):
            hit = secret_file(path, allow_glob=True)
            if hit is not None:
                noun = "values" if hit[0] == "env" else "contents"
                return (
                    f"ENV-PRINT BLOCKED: the Grep tool on '{path}' puts a secrets file's {noun} "
                    'into the transcript. Use `output_mode: "files_with_matches"` or `"count"` '
                    f"instead, or, when the owner approved seeing the {noun}, run in a shell "
                    "command with `SYG_ALLOW_ENV_PRINT=1`."
                )
        glob_str = tool_input.get("glob")
        if isinstance(glob_str, str):
            for cand in _glob_candidates(glob_str):
                checks = [cand]
                if isinstance(path, str) and path:
                    checks.append(os.path.join(path, cand))
                for target in checks:
                    hit = secret_file(target, allow_glob=True)
                    if hit is not None:
                        noun = "values" if hit[0] == "env" else "contents"
                        return (
                            f"ENV-PRINT BLOCKED: the Grep tool on '{glob_str}' puts a secrets file's {noun} "
                            'into the transcript. Use `output_mode: "files_with_matches"` or `"count"` '
                            f"instead, or, when the owner approved seeing the {noun}, run in a shell "
                            "command with `SYG_ALLOW_ENV_PRINT=1`."
                        )
    return ""
