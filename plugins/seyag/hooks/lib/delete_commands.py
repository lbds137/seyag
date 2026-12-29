"""What a Bash command deletes: the one analysis behind the two rm guards.

cache-rm-redirect.sh blocks a delete of a regenerable cache and points at
`safe-clean`; recursive-rm-guard.sh blocks every other recursive or mass
delete, and DEFERS to cache-rm-redirect when every delete in the command is a
cache delete, so the more specific message wins. Both read `analyze` and the
predicates below, so "rm-guard defers only when cache-rm-redirect blocks" holds
by construction: `cache_only(hit)` implies `cache_lines([hit])` is non-empty.
recursive-rm-guard.probe.sh checks it anyway, case by case.

cache-rm-redirect.sh's bash prefilter spells the CACHES names out once more (it
runs before python); its probe checks every name here gets past that prefilter.

Commands come from `command_pipelines` (lib/shell_quotes.py): newlines, chains,
subshells, wrapper strings (`bash -c`, `eval`, also behind `sudo`/`timeout`),
here-strings and heredocs fed to a shell. Runner prefixes (`sudo`, `env`,
`xargs -n 1`, `timeout 60`, `parallel … :::`, `distrobox enter X --`, …) come
off through `unwrap_runners`.

Known parser limits are documented in recursive-rm-guard.sh (header section
"Known parser limits": `IFS=` prefix, `VAR+=`/`VAR[0]=` prefix assignments
hiding `cd`/`rm` from runner unwrapping, abbreviated runner flags, and
`parallel rm` combined with the cache-dir heuristic).
"""

import os
import re

from shell_quotes import command_pipelines, strip_redirections, unwrap_runners

CACHES = frozenset(
    {
        "__pycache__",
        ".pytest_cache",
        ".ruff_cache",
        ".mypy_cache",
        "node_modules",
        ".turbo",
        "htmlcov",
        ".coverage",
    }
)

STDIN = "(paths from stdin)"
_DIR_CHANGERS = ("cd", "pushd", "popd")
# Commands that can make a path under the job dir point somewhere else.
_RELINKERS = ("ln", "mv", "install")
_EXEMPT_NAMES = ("CLAUDE_JOB_DIR", "SYG_SCRATCH_ROOT")
_IDENT = r"[A-Za-z_][A-Za-z0-9_]*"
_PLAIN_CHARS = r"[A-Za-z0-9_./*?+,:=@%^\[\]-]*"
_PLAIN_WORD = re.compile(r"[A-Za-z0-9_./*?+,:=@%^\[\]-]+")
_SAFE_REDIRECTS = ("2>/dev/null", ">/dev/null", "1>/dev/null", "2>&1")
_TOKEN_BOUNDARY = frozenset(" \t\n;|&")
_BARE_VAR_WORD = re.compile(
    r"^\$(?:(" + _IDENT + r")(?![A-Za-z0-9_])|\{(" + _IDENT + r")\})(" + _PLAIN_CHARS + r")$"
)
_DQ_VAR_WORD = re.compile(
    r'^"\$(?:(' + _IDENT + r')(?![A-Za-z0-9_])|\{(' + _IDENT + r')\})('
    + _PLAIN_CHARS + r')"(' + _PLAIN_CHARS + r')$'
)
_LEADING_VAR = re.compile(r"^\$(?:(" + _IDENT + r")(?![A-Za-z0-9_])|\{(" + _IDENT + r")\})")
_STRICT_ASSIGN = re.compile(r"^(" + _IDENT + r")=(.+)$")
_POISON_ASSIGN = re.compile(r"^(" + _IDENT + r")(?:\[[^\]]*\])?\+?=")
_SAFE_VAR_VALUE = re.compile(
    r"^(?:\$(?:CLAUDE_JOB_DIR|\{CLAUDE_JOB_DIR\})(?:/[A-Za-z0-9_./+-]*)?|[A-Za-z0-9_./+-]+)$"
)
_FORBIDDEN_VARS = frozenset(
    {
        "CLAUDE_JOB_DIR", "SYG_SCRATCH_ROOT", "IFS", "PATH", "CDPATH",
        "GLOBIGNORE", "HOME", "PWD", "OLDPWD", "TMPDIR", "ENV", "BASH_ENV",
        "SHELLOPTS", "BASHOPTS",
        # Bash owns these: the expansion is not the assigned value (dynamic) or the
        # assignment is refused (readonly), so a bound literal cannot be trusted.
        "_", "RANDOM", "SRANDOM", "SECONDS", "LINENO", "BASHPID", "EPOCHSECONDS",
        "EPOCHREALTIME", "HISTCMD", "BASH_ARGV0", "BASH_ARGC", "BASH_ARGV",
        "BASH_SUBSHELL", "BASH_COMMAND", "BASH_LINENO", "BASH_SOURCE",
        "BASH_REMATCH", "DIRSTACK", "PIPESTATUS",
        "UID", "EUID", "PPID", "BASH_VERSINFO", "BASH_VERSION", "HOSTTYPE",
        "OSTYPE", "MACHTYPE", "FUNCNAME", "GROUPS",
        # Builtins write these without the name in argv (getopts, read, mapfile,
        # coproc, hash -p, alias, checkwinsize), so argv-based poisoning misses them.
        "OPTARG", "OPTIND", "OPTERR", "REPLY", "MAPFILE", "COPROC",
        "BASH_CMDS", "BASH_ALIASES", "COLUMNS", "LINES",
    }
)
_VAR_DISABLE_CMDS = frozenset(
    {
        "for", "while", "until", "select", "if", "then", "elif", "else", "fi",
        "case", "esac", "do", "done", "function", "eval", "source", ".",
        "watch", "trap", "coproc", "bash", "sh", "zsh", "dash",
    }
)
_VAR_MUTATORS = frozenset(
    {
        "unset", "read", "declare", "typeset", "local", "export", "readonly",
        "mapfile", "readarray", "getopts", "let", "wait",
    }
)
# Per-mutator short option specs: (name_opts, val_opts).
# `name_opts` take a variable name as their optarg (attached or next token);
# `val_opts` take a non-name optarg (attached or next token) and must not poison
# or let their attached text be scanned as further option letters (e.g. `read -paD`).
# Other `_VAR_MUTATORS` entries (unset, declare, typeset, local, export, readonly,
# getopts, let) have no value-taking short options. `declare -n` namerefs are
# handled apart, by the `vars_disabled` check in `_prescan_plain`.
_MUTATOR_OPT_SPECS = {
    "wait": (frozenset({"p"}), frozenset()),
    "read": (frozenset({"a"}), frozenset({"d", "i", "n", "N", "p", "t", "u"})),
    "mapfile": (frozenset(), frozenset({"d", "n", "O", "s", "u", "c", "C"})),
    "readarray": (frozenset(), frozenset({"d", "n", "O", "s", "u", "c", "C"})),
}
# Options whose value bash runs as code (mapfile/readarray -C callback is
# evaluated with the index and line appended), so no variable can be trusted.
_CODE_OPTS = {"mapfile": frozenset({"C"}), "readarray": frozenset({"C"})}
_IDENT_PREFIX = re.compile(r"^(" + _IDENT + r")(?:$|[\[+=])")


def _tokenize_plain(text):
    """Split `text` into `(kind, raw_token)` tuples for the plain-word gate, or
    return None when `text` contains non-plain syntax (backslashes other than
    standalone `\\;`, unterminated double quotes, `;;`, `;&`, `|&`, or bare `&`).
    Splits unquoted `;`, `&&`, `||`, `|`, and `\\n` even without spaces, and
    recognizes unquoted standalone `2>/dev/null`, `>/dev/null`, `1>/dev/null`,
    `2>&1` before quote handling."""
    tokens = []
    i, n = 0, len(text)
    while i < n:
        ch = text[i]
        if ch in " \t":
            i += 1
            continue
        if ch == "\n":
            tokens.append(("sep", "\n"))
            i += 1
            continue
        if ch == ";":
            if i + 1 < n and text[i + 1] in ";&":
                return None
            tokens.append(("sep", ";"))
            i += 1
            continue
        if ch == "&":
            if i + 1 < n and text[i + 1] == "&":
                tokens.append(("sep", "&&"))
                i += 2
                continue
            return None
        if ch == "|":
            if i + 1 < n and text[i + 1] == "|":
                tokens.append(("sep", "||"))
                i += 2
                continue
            if i + 1 < n and text[i + 1] == "&":
                return None
            tokens.append(("sep", "|"))
            i += 1
            continue
        if text.startswith("\\;", i) and (i + 2 == n or text[i + 2] in _TOKEN_BOUNDARY):
            tokens.append(("word", "\\;"))
            i += 2
            continue
        matched_redir = None
        for redir in _SAFE_REDIRECTS:
            end = i + len(redir)
            if text.startswith(redir, i) and (end == n or text[end] in _TOKEN_BOUNDARY):
                matched_redir = redir
                break
        if matched_redir is not None:
            tokens.append(("redir", matched_redir))
            i += len(matched_redir)
            continue
        start = i
        in_dq = False
        while i < n:
            c = text[i]
            if c == "\\":
                return None
            if c == '"':
                in_dq = not in_dq
                i += 1
                continue
            if not in_dq and c in _TOKEN_BOUNDARY:
                break
            i += 1
        if in_dq:
            return None
        tokens.append(("word", text[start:i]))
    return tokens


def _structure_plain(tokens):
    """Group `_tokenize_plain` tokens into `;`/`\\n`-separated AND-OR lists of
    `(connector, pipeline)` entries, or return None on syntax anomalies."""
    lists = []
    and_or = []
    pipeline = []
    stage = []
    connector = None
    prev_sep = None

    def flush_stage():
        nonlocal stage
        if not stage:
            return False
        pipeline.append(stage)
        stage = []
        return True

    def flush_pipeline():
        nonlocal pipeline
        if not flush_stage():
            return False
        and_or.append((connector, pipeline))
        pipeline = []
        return True

    for kind, tok in tokens:
        if kind != "sep":
            stage.append((kind, tok))
            prev_sep = None
            continue
        if tok == "\n":
            if not stage and prev_sep in ("&&", "||", "|"):
                continue
            if stage:
                flush_pipeline()
            if and_or:
                lists.append(and_or)
                and_or = []
            connector = None
            prev_sep = "\n"
        elif tok == ";":
            if not stage:
                return None
            flush_pipeline()
            lists.append(and_or)
            and_or = []
            connector = None
            prev_sep = ";"
        elif tok in ("&&", "||"):
            if not flush_pipeline():
                return None
            connector = tok
            prev_sep = tok
        elif tok == "|":
            if not flush_stage():
                return None
            prev_sep = "|"
    if prev_sep in ("&&", "||", "|"):
        return None
    if stage:
        flush_pipeline()
    if and_or:
        lists.append(and_or)
    return lists


def _is_standalone_assign(pipeline):
    """True when `pipeline` is a single, non-redirection stage of nothing but
    `NAME=value` assignment words."""
    return (
        len(pipeline) == 1
        and not any(kind == "redir" for kind, _ in pipeline[0])
        and bool(pipeline[0])
        and all(_STRICT_ASSIGN.match(tok) for _, tok in pipeline[0])
    )


def _poison_from_mutator(base, argv, poisoned):
    """Add to `poisoned` every variable name mutated by a `_VAR_MUTATORS` builtin,
    including names attached to name-taking options (`wait -pD`, `read -aD`,
    `read -raD`) while skipping attached or separate values of non-name options
    (`read -pD`, `-d`, `-n`, `-u`, `mapfile -dD`, ...). Returns True when the
    option walk meets a `_CODE_OPTS` option (a `mapfile`/`readarray` callback,
    attached, separate or clustered), which bash runs as code; else False."""
    if base == "let":
        for a in argv[1:]:
            poisoned.update(re.findall(_IDENT, a))
        return False
    name_opts, val_opts = _MUTATOR_OPT_SPECS.get(base, (frozenset(), frozenset()))
    code_opts = _CODE_OPTS.get(base, frozenset())
    runs_code = False
    options_done = False
    j = 1
    while j < len(argv):
        a = argv[j]
        if not options_done and a == "--":
            options_done = True
            j += 1
            continue
        if not options_done and len(a) > 1 and a[0] == "-":
            if name_opts or val_opts:
                for idx in range(1, len(a)):
                    ch = a[idx]
                    if ch in name_opts:
                        val = a[idx + 1:]
                        if val:
                            m = _IDENT_PREFIX.match(val)
                            if m:
                                poisoned.add(m.group(1))
                        elif j + 1 < len(argv):
                            m = _IDENT_PREFIX.match(argv[j + 1])
                            if m:
                                poisoned.add(m.group(1))
                            j += 1
                        break
                    if ch in val_opts:
                        if ch in code_opts:
                            runs_code = True
                        if idx + 1 == len(a) and j + 1 < len(argv):
                            j += 1
                        break
            j += 1
            continue
        options_done = True
        m = _IDENT_PREFIX.match(a)
        if m:
            poisoned.add(m.group(1))
        j += 1
    return runs_code


def _poison_from_printf(argv, poisoned):
    """Add to `poisoned` the names `printf -v` (both spellings) writes."""
    j = 1
    while j < len(argv):
        a = argv[j]
        if a == "-v" and j + 1 < len(argv):
            m = _IDENT_PREFIX.match(argv[j + 1])
            if m:
                poisoned.add(m.group(1))
            j += 2
            continue
        if a.startswith("-v") and len(a) > 2:
            m = _IDENT_PREFIX.match(a[2:])
            if m:
                poisoned.add(m.group(1))
        j += 1


def _poison_from_env(deq_words, poisoned):
    """Add to `poisoned` the names `env` assigns into or `-u`/`--unset` clears."""
    j = 0
    while j < len(deq_words):
        w = deq_words[j]
        m = _POISON_ASSIGN.match(w)
        if m:
            poisoned.add(m.group(1))
        elif (w == "--unset" or re.match(r"^-[A-Za-z]*u$", w)) and j + 1 < len(deq_words):
            m = _IDENT_PREFIX.match(deq_words[j + 1])
            if m:
                poisoned.add(m.group(1))
            j += 2
            continue
        elif w.startswith("--unset="):
            m = _IDENT_PREFIX.match(w[8:])
            if m:
                poisoned.add(m.group(1))
        else:
            mu = re.match(r"^-[A-Za-z]*u(.+)$", w)
            if mu:
                m = _IDENT_PREFIX.match(mu.group(1))
                if m:
                    poisoned.add(m.group(1))
        j += 1


def _prescan_plain(lists):
    """Return `(vars_disabled, poisoned)` across all stages in `lists`."""
    vars_disabled = False
    assign_counts = {}
    poisoned = set(_FORBIDDEN_VARS)
    for and_or in lists:
        for _conn, pipeline in and_or:
            for stage in pipeline:
                raw_words = [tok for kind, tok in stage if kind == "word"]
                if not raw_words:
                    continue
                if _is_standalone_assign(pipeline):
                    for w in raw_words:
                        name = _STRICT_ASSIGN.match(w).group(1)
                        assign_counts[name] = assign_counts.get(name, 0) + 1
                    continue
                deq_words = [";" if w == "\\;" else w.replace('"', "") for w in raw_words]
                k = 0
                while k < len(deq_words):
                    m = _POISON_ASSIGN.match(deq_words[k])
                    if not m:
                        break
                    name = m.group(1)
                    poisoned.add(name)
                    assign_counts[name] = assign_counts.get(name, 0) + 1
                    k += 1
                if k >= len(deq_words):
                    continue
                cmd_argv = deq_words[k:]
                unwrapped, info = unwrap_runners(deq_words)
                if any(r in _VAR_DISABLE_CMDS for r in info["runners"]):
                    vars_disabled = True
                candidates = [cmd_argv]
                if unwrapped and unwrapped != cmd_argv:
                    candidates.append(unwrapped)
                for argv in candidates:
                    base = os.path.basename(argv[0])
                    if base in _VAR_DISABLE_CMDS:
                        vars_disabled = True
                    if base in ("declare", "typeset", "local"):
                        for a in argv[1:]:
                            if a == "--":
                                break
                            if re.match(r"^-[A-Za-z]*n", a):
                                vars_disabled = True
                    if base in _VAR_MUTATORS:
                        if _poison_from_mutator(base, argv, poisoned):
                            vars_disabled = True
                    if base == "printf":
                        _poison_from_printf(argv, poisoned)
                if os.path.basename(cmd_argv[0]) == "env" or "env" in info["runners"]:
                    _poison_from_env(deq_words, poisoned)
    for name, count in assign_counts.items():
        if count > 1:
            poisoned.add(name)
    return vars_disabled, poisoned


def _parse_leading_var(tok, bound_vars):
    """Parse a leading-var word (`$NAME...`, `${NAME}...`, `"$NAME..."...`,
    `"${NAME}..."...`) when `NAME` is `CLAUDE_JOB_DIR` or in `bound_vars`.
    Returns `(name, dequoted, rest)` or None."""
    m = _BARE_VAR_WORD.match(tok)
    if m:
        name = m.group(1) or m.group(2)
        if name == "CLAUDE_JOB_DIR" or name in bound_vars:
            return name, tok, m.group(3)
        return None
    m = _DQ_VAR_WORD.match(tok)
    if m:
        unbraced, braced, qrest, brest = m.group(1), m.group(2), m.group(3), m.group(4)
        # Reject `"$D"foo` (unbraced var abutting identifier char after `"`), whose
        # dequoted form `$Dfoo` would collide with a different variable name.
        if unbraced is not None and not qrest and brest and (brest[0].isalnum() or brest[0] == "_"):
            return None
        name = unbraced or braced
        if name == "CLAUDE_JOB_DIR" or name in bound_vars:
            prefix = f"${name}" if unbraced is not None else f"${{{name}}}"
            rest = qrest + brest
            return name, prefix + rest, rest
    return None


def _validate_assign_word(tok, bound_vars):
    """Validate a `NAME=RHS` assignment word. Returns `(name, dequoted_tok, safe_val)`
    or None if `tok` is not a valid plain assignment word. `safe_val` is None when
    the expanded RHS is not a safe literal path (e.g. contains globs)."""
    m = _STRICT_ASSIGN.match(tok)
    if not m:
        return None
    name, rhs = m.group(1), m.group(2)
    if _PLAIN_WORD.fullmatch(rhs):
        deq_rhs = expanded = rhs
    elif len(rhs) >= 2 and rhs[0] == rhs[-1] == '"' and _PLAIN_WORD.fullmatch(rhs[1:-1]):
        deq_rhs = expanded = rhs[1:-1]
    else:
        lv = _parse_leading_var(rhs, bound_vars)
        if lv is None:
            return None
        ref_name, deq_rhs, rest = lv
        expanded = deq_rhs if ref_name == "CLAUDE_JOB_DIR" else bound_vars[ref_name] + rest
    safe_val = expanded if _SAFE_VAR_VALUE.fullmatch(expanded) else None
    return name, f"{name}={deq_rhs}", safe_val


def _validate_plain_token(tok, bound_vars):
    """Validate one non-redirection token and return its dequoted value, or None."""
    if tok == "{}":
        return "{}"
    if tok == "\\;":
        return ";"
    if _PLAIN_WORD.fullmatch(tok):
        return tok
    if len(tok) >= 2 and tok[0] == tok[-1] == '"' and _PLAIN_WORD.fullmatch(tok[1:-1]):
        return tok[1:-1]
    lv = _parse_leading_var(tok, bound_vars)
    if lv is not None:
        return lv[1]
    parsed = _validate_assign_word(tok, bound_vars)
    if parsed is not None:
        return parsed[1]
    return None


def _analyze_plain(text):
    """Validate `text` under the plain-word gate and resolve single-assignment
    literal variables in execution order. Returns a list of pipelines, each a
    list of `(dequoted_argv, bound_vars)` tuples, or None when `text` is not plain."""
    tokens = _tokenize_plain(text)
    if tokens is None:
        return None
    lists = _structure_plain(tokens)
    if lists is None:
        return None
    vars_disabled, poisoned = _prescan_plain(lists)
    uncond_vars = {}
    result_pipelines = []
    for and_or in lists:
        chain_vars = dict(uncond_vars)
        or_seen = False
        for connector, pipeline in and_or:
            if connector == "||":
                or_seen = True
                chain_vars = dict(uncond_vars)
            is_standalone = _is_standalone_assign(pipeline)
            if is_standalone:
                stage_vars = dict(chain_vars)
                deq = []
                for _, tok in pipeline[0]:
                    parsed = _validate_assign_word(tok, chain_vars)
                    if parsed is None:
                        return None
                    name, deq_tok, safe_val = parsed
                    deq.append(deq_tok)
                    if not vars_disabled and not or_seen and name not in poisoned and safe_val is not None:
                        chain_vars[name] = safe_val
                        if connector is None:
                            uncond_vars[name] = safe_val
                result_pipelines.append([(deq, stage_vars)])
            else:
                stage_vars = dict(chain_vars)
                deq_pipeline = []
                for stage in pipeline:
                    deq = []
                    for kind, tok in stage:
                        if kind == "redir":
                            deq.append(tok)
                        else:
                            deq_tok = _validate_plain_token(tok, chain_vars)
                            if deq_tok is None:
                                return None
                            deq.append(deq_tok)
                    deq_pipeline.append((deq, stage_vars))
                result_pipelines.append(deq_pipeline)
    return result_pipelines


def plain_command(text):
    """True when every token of the whole command is one the exemption can judge
    from its text alone: a bare word of `A-Za-z0-9_./*?+,:=@%^-` (and `[]` for a
    glob class), a leading `$CLAUDE_JOB_DIR` / `${CLAUDE_JOB_DIR}` or bound
    single-assignment variable word (bare, double-quoted, or `"$VAR..."suffix`),
    a `NAME=RHS` literal assignment, an unquoted safe redirection (`2>/dev/null`,
    `>/dev/null`, `1>/dev/null`, `2>&1`), a `&&` `||` `;` `|` `\\n` separator
    (spaced or unspaced), or find's `{}` / `\\;`. Anything else (single quotes,
    `$(`, other redirections, `~`, a backtick, a brace list, parameter operators,
    an unbound variable) means the splitter's words may not be the shell's, so
    the command gets no exemption."""
    return _analyze_plain(text) is not None


def tampers_with_exempt_vars(text):
    """True when CLAUDE_JOB_DIR or SYG_SCRATCH_ROOT appears in `text` other than as
    `$NAME` or `${NAME}` (assignment, subscript, `declare -n`, read, printf -v, unset,
    export, an env argument)."""
    for name in _EXEMPT_NAMES:
        if name in re.sub(r"\$(?:\{%s\}|%s(?![A-Za-z0-9_]))" % (name, name), "", text):
            return True
    return False


_ENV_OPT_TAMPER = re.compile(r"^(?:-[A-Za-z]*[SC]|--(?:c|s)[a-z-]*(?:=.*)?$)")  # `-iC<dir>` glues its value


def raw_tampers(raw):
    """True when this command's raw words can change what a scratch path means: env
    -S/-C (split-string, chdir), parallel :::: / --workdir, ln/mv/install, cp -s,
    shopt, `set -o`/`set +o`, `bash -O`/`+O`; found at any word position, so also
    inside a find -exec."""
    for i, w in enumerate(raw):
        base, rest = os.path.basename(w), raw[i + 1:]
        if base in _RELINKERS or base == "shopt":
            return True
        if base == "cp" and any(a == "--symbolic-link" or re.match(r"^-[A-Za-z]*s", a)
                                for a in rest):
            return True
        if w == "set" and any(re.match(r"^[-+][A-Za-z]*o", a) for a in rest):
            return True
        if base in ("bash", "sh", "zsh", "dash") and any(re.match(r"^[-+][A-Za-z]*O", a)
                                                         for a in rest):
            return True
        if base == "parallel" and any(a == "::::" or a.startswith(("--workdir", "--wd"))
                                      for a in rest):
            return True
        if base == "env":
            j = 0
            while j < len(rest) and (rest[j].startswith("-") or "=" in rest[j]):
                if _ENV_OPT_TAMPER.match(rest[j]):
                    return True
                j += 2 if rest[j] in ("-u", "--unset") else 1
    return False
_JOB_DIR_WORD =re.compile(r"^(?:\$CLAUDE_JOB_DIR|\$\{CLAUDE_JOB_DIR\})(?=/|$)")


def is_cache(path):
    return path != STDIN and os.path.basename(path.rstrip("/")) in CACHES


def rm_args(args):
    """(recursive, targets) for rm's arguments. Options stop at `--`; `rm -- -r`
    deletes a file named -r. GNU accepts any unambiguous prefix of a long
    option, and every `--r…` prefix of --recursive is unambiguous for rm."""
    recursive, targets, options_done = False, [], False
    for a in strip_redirections(args):
        if options_done or a == "-" or not a.startswith("-"):
            targets.append(a)
        elif a == "--":
            options_done = True
        elif a.startswith("--"):
            key = a.split("=", 1)[0]
            recursive = recursive or (len(key) >= 3 and "--recursive".startswith(key))
        elif "r" in a or "R" in a:
            recursive = True
    return recursive, targets


def find_args(args):
    """(roots, -name values, deletes) for find's arguments. A find deletes with
    -delete, or with -exec/-execdir/-ok/-okdir running rm (any flags, also
    behind a runner: `-exec env rm -rf {} +`). Detection only: whether a delete
    may be exempt is find_scratch_shape's call."""
    i = 0
    while i < len(args) and args[i] in ("-H", "-L", "-P"):
        i += 1
    roots = []
    while i < len(args) and not args[i].startswith(("-", "(", "!")):
        roots.append(args[i])
        i += 1
    names = [args[j + 1] for j in range(len(args) - 1) if args[j] in ("-name", "-iname")]
    deletes = "-delete" in args
    for j, a in enumerate(args):
        if a in ("-exec", "-execdir", "-ok", "-okdir"):
            inner = []
            for w in args[j + 1 :]:
                if w in (";", "+"):
                    break
                inner.append(w)
            inner, _ = unwrap_runners(inner)
            if inner and os.path.basename(inner[0]) == "rm":
                deletes = True
    return roots or ["."], names, deletes


_FIND_VALUE_TESTS = {
    "-name": r".*", "-iname": r".*", "-path": r".*", "-ipath": r".*", "-type": r"[bcdflps]",
    "-mindepth": r"[0-9]+", "-maxdepth": r"[0-9]+", "-mtime": r"[+-]?[0-9]+",
    "-mmin": r"[+-]?[0-9]+", "-newer": r".*",
}
_FIND_FLAG_TESTS = ("-empty", "-print")
_RM_WORD = re.compile(r"^(?:rm|.*/rm)$")
_RM_OPT = re.compile(r"^(?:-[rRfvdI]+|--recursive|--force|--verbose|--dir)$")


def find_scratch_shape(args):
    """The paths a find must keep inside the scratch dir, or None when its
    arguments (everything after `find`) are not EXACTLY the one shape that may
    be exempt: start paths (none starting with `-`, `!`, `(`, `)` or being `,`),
    then tests from -name/-iname/-path/-ipath/-type/-mindepth/-maxdepth/-mtime/
    -mmin/-newer/-empty/-print, then one action: -delete, `-exec rm [-rRfvdI
    opts] {} +` or `{} ;`. No other option, operator, runner or action."""
    args = strip_redirections(args)
    i, paths = 0, []
    while i < len(args) and args[i] and args[i][0] not in "-!()" and args[i] != ",":
        paths.append(args[i])
        i += 1
    if not paths:
        return None
    while i < len(args):
        a = args[i]
        if a in _FIND_FLAG_TESTS:
            i += 1
        elif a in _FIND_VALUE_TESTS and i + 1 < len(args) \
                and re.fullmatch(_FIND_VALUE_TESTS[a], args[i + 1]):
            if a == "-newer":
                paths.append(args[i + 1])
            i += 2
        else:
            break
    rest = args[i:]
    if rest == ["-delete"]:
        return paths
    if len(rest) >= 4 and rest[0] == "-exec" and _RM_WORD.match(rest[1]) \
            and rest[-2] == "{}" and rest[-1] in (";", "\\;", "+") \
            and all(_RM_OPT.match(w) for w in rest[2:-2]):
        return paths
    return None


def analyze(text):
    """Return `(hits, dir_changed, relinked)` for a raw Bash command.

    Each hit is a dict: `kind` ("rm" or "find"), `line` (the unwrapped argv,
    for messages), `pipeline` (the raw argv lists of the pipeline it is a stage
    of: what an approval token in front of it is matched on,
    lib/approval_token.py), `pipeline_index` (its occurrence index in
    `command_pipelines(text)`), and
    - rm: `recursive`, `targets`, `stdin` (targets also come from stdin or an
      arg file: xargs/parallel), `stdin_cache` (that stdin is the output of the
      find DIRECTLY upstream in the same pipeline, which selects only cache
      names and deletes nothing);
    - find: `names` (its -name/-iname values), `roots` (its start paths),
      `scratch_paths` (the paths find_scratch_shape says must stay in scratch, or
      None when the find is not in the one shape that may be exempt).
    An rm is a hit when it is recursive or runs under xargs/parallel (a mass
    delete);
    a single `rm file` / `rm -f file` is not. A find is a hit when it deletes.

    `dir_changed`: some command changes directory (cd/pushd/popd, `env -C`,
    `sudo -D`), so a relative target cannot be resolved against the payload's
    cwd. `relinked` (no scratch exemption for this command): the text is not
    all plain words (`plain_command`), holds an extglob opener, mentions
    CLAUDE_JOB_DIR / SYG_SCRATCH_ROOT other than as `$NAME`
    (`tampers_with_exempt_vars`), or some command changes what a scratch path
    means (`raw_tampers`: env -S/-C, parallel ::::/--workdir, ln/mv/install,
    `cp -s`, shopt, `set -o`, `bash -O`).
    """
    hits = []
    dir_changed = False
    # An extglob (`@(..)`, `+(..)`, `!(..)`, `*(..)`, `?(..)`) reaches the splitter cut at the `(`,
    # so the word it hands back is not what the shell would expand: no exemption for the command.
    # The whole command text must be plain words (the splitter has no spans to judge one delete's
    # own words, so a quote or `$(` in an unrelated command also costs the exemption: an accepted
    # over-block) and must not touch the exemption variables.
    plain_pipelines = _analyze_plain(text)
    relinked = bool(re.search(r"[@!+*?]\(", text)) or plain_pipelines is None \
        or tampers_with_exempt_vars(text)
    pipelines = command_pipelines(text)
    aligned = (
        not relinked
        and plain_pipelines is not None
        and len(plain_pipelines) == len(pipelines)
        and all(
            len(pp) == len(p) and all(deq == raw for (deq, _), raw in zip(pp, p))
            for pp, p in zip(plain_pipelines, pipelines)
        )
    )
    for pi, pipeline in enumerate(pipelines):
        upstream = None
        for si, raw in enumerate(pipeline):
            stage_vars = plain_pipelines[pi][si][1] if aligned else {}
            if raw_tampers(raw):
                relinked = True
            argv, info = unwrap_runners(raw)
            dir_changed = dir_changed or info["chdir"]
            prog = os.path.basename(argv[0]) if argv else ""
            if prog in _DIR_CHANGERS:
                dir_changed = True
            if prog == "rm":
                recursive, targets = rm_args(argv[1:])
                from_stdin = info["stdin"] or info["arg_file"]
                if recursive or info["fanout"]:
                    stdin_cache = False
                    if info["stdin"] and not info["arg_file"] and upstream:
                        up, _ = unwrap_runners(upstream)
                        if up and os.path.basename(up[0]) == "find":
                            _, names, deletes = find_args(up[1:])
                            stdin_cache = bool(names) and not deletes and all(
                                n in CACHES for n in names)
                    hits.append({
                        "kind": "rm", "line": " ".join(argv), "recursive": recursive,
                        "targets": targets + ([STDIN] if from_stdin else []),
                        "stdin": from_stdin, "stdin_cache": stdin_cache,
                        "vars": stage_vars, "pipeline": pipeline,
                        "pipeline_index": pi,
                    })
            elif prog == "find":
                roots, names, deletes = find_args(argv[1:])
                if deletes:
                    hits.append({"kind": "find", "line": " ".join(argv),
                                 "names": names, "roots": roots,
                                 "scratch_paths": find_scratch_shape(argv[1:]),
                                 "vars": stage_vars, "pipeline": pipeline,
                                 "pipeline_index": pi})
            upstream = raw
    return hits, dir_changed, relinked


def cache_lines(hits):
    """What cache-rm-redirect blocks: a recursive rm with a cache target (or
    fed by an upstream cache find), or a deleting find selecting a cache name."""
    lines = []
    for h in hits:
        if h["kind"] == "rm" and h["recursive"]:
            lines += [t for t in h["targets"] if is_cache(t)]
            if h["stdin_cache"]:
                lines.append("find -name ... | xargs rm (" + h["line"] + ")")
        elif h["kind"] == "find":
            lines += ["find -name " + n for n in h["names"] if n in CACHES]
    return lines


def worktree_target(hits):
    """True when an rm target or a find root lies in a .claude/worktrees path (the text of
    the path only: a relative target is not resolved against a cd)."""
    return any(re.search(r"(^|/)\.claude/worktrees(/|$)", p)
               for h in hits for p in h.get("targets", []) + h.get("roots", []))


def cache_only(hit):
    """True when this hit deletes only caches; cache_lines([hit]) is then non-empty."""
    if hit["kind"] == "rm":
        return hit["recursive"] and bool(hit["targets"]) and all(
            is_cache(t) or (t == STDIN and hit["stdin_cache"]) for t in hit["targets"])
    return bool(hit["names"]) and all(n in CACHES for n in hit["names"])


def in_scratch(target, root, cwd, dir_changed, job_dir="", vars=None):
    """True when `target` resolves strictly below `root` (never the dir itself),
    the already-realpath'd scratch dir that bounds the exemption. When `vars` is
    provided, a leading `$NAME` / `${NAME}` bound in `vars` is substituted once
    at the prefix; a literal `$CLAUDE_JOB_DIR` prefix is then expanded with
    `job_dir` (only that prefix); any other `$`, a backtick, `~` or a brace
    expansion is unresolvable. A relative path resolves against `cwd`, and only
    when nothing in the command changed directory. realpath folds `..` and
    follows symlinks that exist. A glob is judged by the folder it expands in,
    which must be root itself or below it; it may sit only in the last path
    component, which must not start with `.` or `[`."""
    if not root or target == STDIN:
        return False
    path = target
    if vars:
        m = _LEADING_VAR.match(path)
        if m:
            name = m.group(1) or m.group(2)
            if name in vars:
                path = vars[name] + path[m.end():]
    if job_dir:
        path = _JOB_DIR_WORD.sub(lambda m: job_dir, path)
    # `(` `)` cover extglob (`@(..)`, `!(..)`, `+(..)`, `*(..)`, `?(..)`); a backslash escapes.
    if any(c in path for c in "$`{()\\") or path.startswith("~"):
        return False
    if not os.path.isabs(path):
        if not cwd or dir_changed:
            return False
        path = os.path.join(cwd, path)
    if any(c in path for c in "*?["):
        head, _, last = path.rpartition("/")
        # A glob only in the last component, which cannot start with `.` (it could match `.`/`..`
        # or a dotfile) or `[` (`[.]`); a glob earlier, or a `/` after one, is not judged.
        if any(c in head for c in "*?[") or last[:1] in ("", ".", "["):
            return False
        base = os.path.realpath(head or "/")
        return base == root or base.startswith(root + "/")
    return os.path.realpath(path).startswith(root + "/")


def scratch_target(hit, roots, cwd, dir_changed, job_dir=""):
    """True when this hit deletes only inside the scratch dirs `roots` (each
    already realpath'd): an rm whose every target is in one of them (cache
    targets are cache-rm-redirect's), a find whose every start path is. Stdin
    targets are never exempt. A find is exempt only in find_scratch_shape's
    allowlisted shape, with every path it names inside."""
    hit_vars = hit.get("vars")

    def inside(t):
        return any(in_scratch(t, r, cwd, dir_changed, job_dir, vars=hit_vars) for r in roots)
    if hit["kind"] == "rm":
        return bool(hit["targets"]) and all(inside(t) or is_cache(t) for t in hit["targets"])
    paths = hit["scratch_paths"]
    return paths is not None and all(inside(p) for p in paths)
