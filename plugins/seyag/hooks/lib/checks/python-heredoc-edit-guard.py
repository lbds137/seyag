"""python-heredoc-edit-guard check module (TASK-438 cohort 3).

`check(payload_text)` folds the old wrapper's every python spawn into one
call: the jq-parity field reads, the bypass check, check 1 (the interpreter-
invocation PCRE), check 2 + check 3 (the read-modify-write scan with the
scratch exemption — verbatim from the old inline interpreter code), and both
written-then-run halves (the TWOSTEP_HELPER extraction verbatim, plus the
Half B file loop with its TMPDIR expansion and size cap). The banner is the
old one byte for byte.

The wrapper keeps the env-side fast path (one jq fork, the bypass, the cheap
grep prefilters) and execs this module only when one of them fires; the
common command still pays no python.

PCRE -> python: the old `grep -P` patterns use possessive quantifiers
(`\\s++`, `++`, `{0,16}+`), which python re lacks below 3.11 — each is
emulated atomically as a unique-named lookahead capture plus backreference
(`(?=(?P<aN>SUB))(?P=aN)`). The names are generated per textual site because
python re breaks a backreference whose group number is redefined in another
alternation branch (empirically: the branch's own capture does not satisfy a
backref whose number a sibling branch also defines). The interpreter-marker
regex keeps the old grep's per-line, C-locale semantics: INTERP_RE compiles
with re.ASCII (so \\s and \\w match ASCII only — a Unicode space such as NBSP
or U+0085 does not join tokens) and is searched one line at a time, so a
marker at the end of one line never pairs with a -c / -e marker on the next.
Fail-open like the old
wrapper: bad JSON, a non-object tool_input, any internal error -> (0, "", "").
"""

import json
import os
import re

import json_fields

_BAR = "━" * 67  # kept its own name: a fused adjacent-literal would steal the * 67

_BANNER = (
    _BAR + "\n" +
    "PYTHON-HEREDOC EDIT GUARD — inline script rewrites a file it reads\n" +
    _BAR + "\n" +
    "A fresh rewrite-script pays its whole body as output tokens every\n" +
    "time (measured ~7x the Edit tool per edit) and bypasses edit\n" +
    "tracking. Use the Edit tool (Read the file first: Edit refuses one\n" +
    "this conversation hasn't Read), or dispatch the unit to a worker.\n" +
    "\n" +
    "Deliberate bulk generation: prefix the command with\n" +
    "SYG_ALLOW_HEREDOC_EDIT=1 to pass this gate.\n" +
    _BAR + "\n"
)


class _Names:
    """Fresh unique group names for each textual atomic site."""

    def __init__(self):
        self.n = 0

    def atom(self, sub):
        """SUB matched possessively (atomic): maximal run, no give-back."""
        self.n += 1
        return "(?=(?P<a%d>%s))(?P=a%d)" % (self.n, sub, self.n)


def _py_opts(names):
    # The old PY_OPTS line, possessives emulated (see module docstring).
    ws = names.atom(r"\s+")
    a1 = names.atom(r"-[bBdEiIOPqRsSuvx]+") + r"(?=\s|<<)"
    a2 = r"-[XW]" + names.atom(r"\s*") + names.atom(r"(?:(?!<<)\S)*")
    a3 = r"--check-hash-based-pycs" + names.atom(r"\s+") + names.atom(r"\S+")
    loop = names.atom("(?:" + ws + "(?:" + a1 + "|" + a2 + "|" + a3 + ")){0,16}")
    return r"python(?:3(?:\.\d+t?)?)?" + loop


def _node_opts(names):
    ws = names.atom(r"\s+")
    b1 = ("(?:-r|--require|--import|--loader|--experimental-loader|-C|--conditions"
          r"|--input-type|--env-file)") + names.atom(r"\s+") + names.atom(r"\S+")
    b2 = (r"(?!-pe\b|-e\b|--eval\b|-p\b|--print\b)--?" + names.atom(r"[\w-]+")
          + "(?:" + names.atom(r"=\S+") + "|"
          + names.atom(r"\s+") + names.atom(r"\d+") + r")?(?=\s)")
    loop = names.atom("(?:" + ws + "(?:" + b1 + "|" + b2 + ")){0,16}")
    return "node" + loop


def _build_interp_re():
    # PY_OPTS is spelled twice (the two python marker branches); one shared
    # counter keeps every generated name unique across the whole pattern.
    names = _Names()
    ws1 = names.atom(r"\s+")
    ws2 = names.atom(r"\s*")
    ws2b = names.atom(r"\s*")
    ws3 = names.atom(r"\s+")
    return re.compile(
        _py_opts(names) + ws1 + r"(?:-[bBdEiIOPqRsSuvx]*c\b|-(?:\s|$))"
        + "|" + _py_opts(names) + ws2 + "(?:-" + ws2b + r")?<<"
        + "|" + _node_opts(names) + ws3 + r"(?:-pe|-e|--eval|-p|--print)\b",
        re.ASCII,
    )


INTERP_RE = _build_interp_re()

# Anchored to a statement position check is the wrapper's bypass RE (see the
# wrapper header for the accepted narrows).
BYPASS_RE = re.compile(
    r"(^|[ \t\r\n\f\v;&|])(SYG|TZUROT)_ALLOW_HEREDOC_EDIT=1($|[ \t\r\n\f\v;&|])")

WRITE_RE = re.compile(
    r"open\([^)]*,\s*['\"][wa]|\.open\(\s*['\"][wa]|mode\s*=\s*['\"][wa]"
    r"|write_text\(|write_bytes\(|writeFileSync\(|appendFileSync\(")

# Interpreter names and script extensions for the written-then-run halves
# (word-boundary name match, never part of a longer word). re.ASCII: the
# old grep ran per line under LC_ALL=C, so a non-ASCII byte is never a word
# character or a boundary here either.
SCRIPT_NAME_RE = re.compile(r"(?<![\w.])(python3(?:\.\d+t?)?|python|node|perl)(?![\w.])", re.ASCII)
SCRIPT_EXT_RE = re.compile(r"\.(py|mjs|js|cjs|pl)\b", re.ASCII)

# ---- Check 2 + check 3, shared verbatim by the inline path and both halves.

# First call argument, allowing one level of nested parentheses (Path("x"),
# os.path.join(a, b)); OBJ is the receiver of a method call (p, Path("x")).
# ARG is atomic (lookahead+backreference, portable below 3.11), so a consumed
# argument is never re-split, and it absorbs surrounding whitespace, which
# the target comparison strips anyway. OBJ starts only at the start of a
# [\w.] run, scanning a long run once instead of from every position; results
# match the un-anchored form except after a match ending mid-run (degenerate,
# not valid Python).
ARG = r"(?=((?:[^(),]|\([^()]*\))+))\1"
OBJ = r"(?<![\w.])([\w.]+(?:\([^()]*\))?)"
WRITES = [
    r"\bopen\(" + ARG + r"""\s*,\s*(?:mode\s*=\s*)?[rbu]?['"][wa]""",
    OBJ + r"\.write_(?:text|bytes)\(",
    OBJ + r"""\.open\(\s*(?:mode\s*=\s*)?['"][wa]""",
    r"\b(?:writeFileSync|appendFileSync)\(" + ARG + r"\s*,",
]
READS = [
    r"\bopen\(" + ARG + r"""\s*(?:\)|,\s*(?:encoding|errors|newline)\b|,\s*(?:mode\s*=\s*)?[rbu]?['"]r)""",
    OBJ + r"\.read_(?:text|bytes)\(",
    OBJ + r"""\.open\(\s*(?:\)|(?:mode\s*=\s*)?['"]r)""",
    r"\breadFileSync\(" + ARG + r"\s*[,)]",
]
LIT = r"""[rRbB]?(?:"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*')"""
PATH_CALL = r"(?:pathlib\.)?Path\(\s*(" + LIT + r")\s*\)"
TAIL = r"(?=\s*(?:;|$|#|//))"  # the literal ends the expression (a one-line JS script may go on after `;`)


def _targets(patterns, cmd):
    return {re.sub(r"\s+", "", m.group(1)) for p in patterns
            for m in re.finditer(p, cmd)}


def _literal_value(lit):
    import ast
    v = ast.literal_eval(lit)
    return os.fsdecode(v) if isinstance(v, bytes) else v


def _resolve_value(expr):
    # A string literal, or Path(<literal>) / pathlib.Path(<literal>), as a string; else None.
    if re.fullmatch(LIT, expr):
        return _literal_value(expr)
    m = re.fullmatch(PATH_CALL, expr)
    return _literal_value(m.group(1)) if m else None


def _resolve_target(expr, cmd):
    # Targets arrive whitespace-stripped: a literal judged in that form must appear verbatim
    # in the text, or a path with a space in it could be placed in the wrong dir.
    if not re.fullmatch(r"[A-Za-z_]\w*", expr) and expr not in cmd:
        return None
    s = _resolve_value(expr)
    src = expr  # the literal's source text, judged for backslashes below
    if s is None and re.fullmatch(r"[A-Za-z_]\w*", expr):
        # A bare name counts only when it is bound exactly once in the text, and never
        # when the text has a function/parameter shadow, non-ASCII / \u escape, or
        # dynamic namespace/eval/attribute-frame rebind that could rebind it unseen.
        if (re.search(r"\b(?:def|lambda|function)\b|=>|\b(?:globals|locals|vars|exec|eval|setattr)\s*\(|__dict__|\bsys\.modules\b|\b(?:__main__|__import__|f_globals|f_locals|_getframe)\b|\\u", cmd)
                or any(ord(c) > 127 for c in cmd)):
            return None
        binds = list(re.finditer(
            r"(?<![\w.$])" + expr + r"\s*(?::=|[-+*/%&|^@<>]*=(?!=))", cmd))
        binds += re.finditer(r"\b(?:for|as)\s+" + expr + r"\b", cmd)
        if len(binds) != 1 or not re.fullmatch(expr + r"\s*=", binds[0].group(0)):  # plain `=` only
            return None
        # Every other occurrence must be a detected read/write argument: a rebind the bind
        # regex cannot see (annotation, unpack, for-of, destructuring) is an occurrence too.
        rhs = cmd[binds[0].end():].split("\n", 1)[0]
        bound = re.match(r"\s*(" + LIT + "|" + PATH_CALL + ")" + TAIL, rhs)
        if not bound:
            return None
        ok_spans = [binds[0].span()] + [
            m.span(1) for p in WRITES + READS for m in re.finditer(p, cmd)
            if re.sub(r"\s+", "", m.group(1)) == expr]
        # The name can be a segment of the bound path (`/s/`). LIT cannot tell where a Python
        # string really ends, so that span is skipped only when its body is bare path
        # characters, which cannot rebind anything even if it is really code.
        inner = 2 if bound.group(2) else 1  # group 2 is the literal inside Path()
        if re.fullmatch(r"""[rRbB]?(["'])[\w./-]*\1""", bound.group(inner)):
            ok_spans.append(tuple(binds[0].end() + i for i in bound.span(inner)))
        for o in re.finditer(r"(?<![\w.$])" + re.escape(expr) + r"(?!\w)", cmd):
            if not any(a <= o.start() and o.end() <= b for a, b in ok_spans):
                return None
        src = bound.group(1)
        s = _resolve_value(src)
    if s is None or "\\" in src:
        return None  # unresolvable, or an escape the interpreter decodes differently
    if "$" in s or "`" in s or not s.startswith("/"):
        return None  # relative, ~, or shell-expanded: cannot be placed statically
    return os.path.realpath(s)


def _rmw(text, sid):
    """Checks 2+3 on one text: True on a read-modify-write edit, False
    otherwise. Every internal failure returns False (fail-open), the way the
    old wrapper's EDITED-empty path did."""
    try:
        return _rmw_inner(text, sid)
    except Exception:
        return False


def _rmw_inner(text, sid):
    if not WRITE_RE.search(text):
        return False
    edited = _targets(WRITES, text) & _targets(READS, text)

    # Scratch exemption: drop the block when EVERY edited target resolves inside a session
    # scratch root. A target that cannot be resolved statically, or lands outside, keeps it.
    try:
        if edited and os.environ.get("SYG_SCRATCH_EDIT_EXEMPT") != "0":
            # hooks/lib is already on sys.path (the one-loader contract).
            from scratch_roots import harness_scratchpad_root_ok, session_roots
            roots, _ = session_roots(os.environ.get("CLAUDE_JOB_DIR", ""), sid,
                                     os.environ.get("SYG_SCRATCH_ROOT", ""), True)

            def inside(expr):
                p = _resolve_target(expr, text)
                return p is not None and (any(p.startswith(r + "/") for r in roots)
                                          or harness_scratchpad_root_ok(p))

            if all(inside(e) for e in edited):
                edited = set()
    except Exception:
        pass
    return bool(edited)


# ---- The two written-then-run halves: the TWOSTEP_HELPER extraction,
# verbatim (its modes a / aw / b are the three functions below).

EXTS = (".py", ".mjs", ".js", ".cjs", ".pl")


def _norm(s):
    return re.sub(r"\s+", "", s)


def _is_inline_marker(tok):
    # -c / -e / heredoc shapes are check 1's; a script-file run never starts
    # with one, so such an occurrence is not a file run.
    return (tok == "-"
            or re.match(r"^-[bBdEiIOPqRsSuvx]*c(?:=|$)", tok) is not None
            or re.match(r"^-(?:pe|e|p)$", tok) is not None
            or re.match(r"^--(?:eval|print)(?:=.*)?$", tok) is not None)


def _takes_value(tok, nxt):
    if tok in ("-X", "-W") or tok in ("-r", "--require", "--import", "--loader",
                                      "--experimental-loader", "-C", "--conditions",
                                      "--input-type", "--env-file"):
        return True
    return tok.startswith("--") and nxt.isdigit()


def _script_arg(rest):
    # First non-option token after an interpreter name, mirroring the hook's
    # PY_OPTS/NODE_OPTS pattern: at most 16 options are consumed
    # possessively, a value-taking option consumes its value, and an inline
    # marker disqualifies the occurrence.
    toks = rest.split()
    opts = 0
    i = 0
    while i < len(toks):
        tok = toks[i]
        if not tok.startswith("-"):
            return tok
        if _is_inline_marker(tok) or opts >= 16:
            return None
        opts += 1
        nxt = toks[i + 1] if i + 1 < len(toks) else ""
        if _takes_value(tok, nxt) and nxt and not nxt.startswith("-"):
            i += 2
        else:
            i += 1
    return None


def _run_matches(text, path):
    t = _norm(path)
    for n in SCRIPT_NAME_RE.finditer(text):
        arg = _script_arg(text[n.end():])
        if arg is not None and _norm(arg) == t:
            return True
    return False


# The `(?<!<)` lookbehind keeps a here-string `<<<word` from matching as a
# heredoc opener (the second/third `<` are preceded by `<`; matching from the
# first `<` dies on the third, which is no name character).
HEREDOC_RE = re.compile(r"(?<!<)<<-?\s*[\"']?([A-Za-z_]\w*)[\"']?")


def _heredoc_terminator(lines, idx, name):
    for j in range(idx + 1, len(lines)):
        if lines[j].strip() == name:
            return j
    return None


def _heredoc_line_writes(line, h):
    # Paths this heredoc line writes through its redirect/tee shapes, under
    # the producer/post-marker qualifier — the candidates _half_a_body and
    # _written_paths both consider, shared so the two never drift. Producer:
    # cat/tee as a word anywhere BEFORE the heredoc marker (`cd repo &&
    # cat > P <<H`, `set -e; cat > P <<H`), never inside a longer name
    # (mycat) or a path (bin/cat is excluded by the `.` lookahead refusal).
    producer = re.search(r"(?<![\w.])(?:cat|tee)(?![\w.])",
                         line[:h.start()]) is not None
    cands = [(m.group(2), m.start())
             for m in re.finditer(r"(?<![0-9])(>>?)\s*(\S+)", line)]
    tm = re.search(r"\btee\s+(?:-\w+\s+)?(\S+)", line)
    if tm is not None:
        cands.append((tm.group(1), tm.start()))
    return [p for p, pos in cands
            if (producer or pos > h.start()) and p.endswith(EXTS)]


def _written_paths(cmd):
    # Every candidate path the command's heredoc/redirect shapes write — the
    # same candidates _half_a_body considers, WITHOUT the run_matches
    # requirement. These go to the Half B loop, which skips them: a path
    # written by this same command holds the (already judged) heredoc body at
    # run time, never a stale disk file left by an earlier command.
    paths = []
    lines = cmd.split("\n")
    for idx, line in enumerate(lines):
        h = HEREDOC_RE.search(line)
        if h is None or _heredoc_terminator(lines, idx, h.group(1)) is None:
            continue
        for p in _heredoc_line_writes(line, h):
            if p not in paths:
                paths.append(p)
    return paths


def _half_a_body(cmd):
    lines = cmd.split("\n")
    for idx, line in enumerate(lines):
        h = HEREDOC_RE.search(line)
        if h is None:
            continue
        term = _heredoc_terminator(lines, idx, h.group(1))
        if term is None:
            continue
        # The remainder of the opener line counts too: the one-liner form
        # `cat > P <<'E' && python3 P` runs P on the line that opens it.
        after = lines[idx][h.end():] + "\n" + "\n".join(lines[term + 1:])
        for p in _heredoc_line_writes(line, h):
            if _run_matches(after, p):
                return "\n".join(lines[idx + 1:term])
    return None


def _half_b_paths(cmd):
    prefixes = ("/tmp", "$TMPDIR", "${TMPDIR}")
    tmpdir = os.environ.get("TMPDIR", "")
    if tmpdir and tmpdir not in prefixes:
        prefixes = prefixes + (tmpdir,)
    seen = set()
    out = []
    for n in SCRIPT_NAME_RE.finditer(cmd):
        arg = _script_arg(cmd[n.end():])
        if arg is None or arg in seen:
            continue
        seen.add(arg)
        if arg.endswith(EXTS) and arg.startswith(prefixes):
            out.append(arg)
    return out


def _fields(payload_text):
    """The wrapper's two jq reads: `(.tool_name // ""), (.session_id // "")`
    and `.tool_input.command // empty`. `//` maps null AND false to empty; a
    non-null non-object tool_input makes the command read fail (jq exits
    non-zero), which allows like the wrapper's empty GUARD_CMD. A lone
    surrogate is normalized to U+FFFD (json_fields.normalize_surrogates)."""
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
    def blank(v):
        return "" if v is None or v is False else json_fields.s(v)
    return (blank(payload.get("tool_name")),
            blank(payload.get("session_id")),
            blank(tool_input.get("command")))


def check(payload_text):
    allow = (0, "", "")
    fields = _fields(payload_text)
    if fields is None:
        return allow
    tool_name, sid, cmd = fields
    if tool_name != "Bash":
        return allow
    if not cmd:
        return allow
    if BYPASS_RE.search(cmd):
        return allow

    # Check 1 (inline): a block ends the check here; an inline PASS falls
    # through to the halves, a written-then-run shape later in the same
    # command may still match (its script file's content is not part of the
    # command text). The interpreter marker is searched PER LINE, one line
    # at a time — the old grep -P never crossed a newline, so a marker at
    # one line's end must not pair with the next line's inline marker.
    if any(INTERP_RE.search(line) for line in cmd.split("\n")) and _rmw(cmd, sid):
        return (2, "", _BANNER)

    # Half A: a script file written by a heredoc/redirect, run later in the
    # SAME command. Checks 2+3 run on the heredoc BODY alone.
    half_a_paths = []
    if ("<<" in cmd and SCRIPT_NAME_RE.search(cmd)
            and SCRIPT_EXT_RE.search(cmd)):
        body = _half_a_body(cmd)
        if body is not None and _rmw(body, sid):
            return (2, "", _BANNER)
        # Paths this same command writes through a heredoc/redirect (collected
        # only after the body passed, so a block pays no extra work): Half B
        # must skip them — the file's content at run time is the body judged
        # above, never a stale disk file left by an earlier command.
        half_a_paths = _written_paths(cmd)

    # Half B: a later command running an already-written temp script. The
    # interpreter's first non-option argument starts with /tmp, $TMPDIR or
    # ${TMPDIR} (or the process's expanded TMPDIR) and ends in a listed
    # extension, and the file content goes through the same checks 2+3.
    # Missing, unreadable or oversized files are skipped silently
    # (fail-open). A path the same command writes through a heredoc/redirect
    # is skipped: its content at run time is the (already judged) heredoc
    # body, not a stale disk file.
    tmpdir = os.environ.get("TMPDIR", "")
    lits = ("/tmp", "$TMPDIR", "${TMPDIR}") + ((tmpdir,) if tmpdir else ())
    if (SCRIPT_NAME_RE.search(cmd) and any(lit in cmd for lit in lits)
            and SCRIPT_EXT_RE.search(cmd)):
        for script_f in _half_b_paths(cmd):
            if script_f in half_a_paths:
                continue
            # A leading literal $TMPDIR or ${TMPDIR} expands only when TMPDIR is
            # set; unset, the path stays literal, fails the file test, and passes
            # (fail-open).
            if tmpdir:
                if script_f.startswith("$TMPDIR"):
                    script_f = tmpdir + script_f[len("$TMPDIR"):]
                if script_f.startswith("${TMPDIR}"):
                    script_f = tmpdir + script_f[len("${TMPDIR}"):]
            if not (os.path.isfile(script_f) and os.access(script_f, os.R_OK)):
                continue
            try:
                size = os.path.getsize(script_f)
            except OSError:
                continue
            if size > 262144:
                continue
            try:
                with open(script_f, "rb") as f:
                    content = os.fsdecode(f.read())
            except OSError:
                continue
            if _rmw(content, sid):
                return (2, "", _BANNER)
    return allow
