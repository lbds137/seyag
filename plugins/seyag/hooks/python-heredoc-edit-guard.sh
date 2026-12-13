#!/bin/bash
# PreToolUse hook (matcher: Bash) — blocks an interpreter script that EDITS a
# file, in favor of the Edit tool or a dispatched worker (the seyag rules,
# rules/core.md). Two script shapes are checked:
#
#   inline — the body is on the command line (a `python3 -c`/heredoc
#   invocation, or `node -e`/`--eval`), caught by checks 1+2+3 below;
#
#   written-then-run — the body lives in a script file that the same command
#   or a later one feeds to an interpreter, caught by the two halves described
#   further down (added for TASK-275: a worker wrote `cat > /tmp/x.mjs <<EOF
#   ... EOF` and then ran `node /tmp/x.mjs`, slipping past check 1).
#
# A fresh rewrite-script pays its whole body as output tokens on every edit
# and bypasses edit tracking, unlike the Edit tool's diff-only cost. Plain
# shell redirects (`echo > file`) are explicitly NOT this hook's business —
# only an interpreter invocation whose own body edits a file blocks.
#
# Three checks must ALL match for a block:
#   1. an interpreter-script invocation shape (python -c/-, a heredoc into
#      python, or node -e/-p/--eval/--print). Interpreter options may sit
#      between the name (`python`, `python3`, `python3.N`) and the marker
#      (`python3 -I -c`, `node --no-warnings -e`); `node -p`/`--print`
#      counts like `-e`.
#   2. a file-write call shape inside the command text (open(...,'w'/'a'),
#      write_text/write_bytes, writeFileSync/appendFileSync)
#   3. some write target is also READ in the script, compared as the
#      whitespace-stripped target expression (`open(p)` … `open(p,'w')`,
#      `f.read_text()` … `f.write_text(`). That read-modify-write shape is
#      what an edit looks like; a script that reads inputs and writes a
#      DIFFERENT output is generation and passes. Measured on this machine's
#      transcripts (2026-09-25): of 944 commands that matched checks 1 and 2,
#      798 were read-modify-write edits and 144 wrote derived output (/tmp
#      dumps, staged copies, generated docs). An edit that reaches the same
#      file through two different expressions is a known accepted miss.
#
# The two written-then-run halves run the same check 2 + check 3 on the body
# or the file's content, and only when the inline checks did not already
# block (an inline PASS falls through to them: an inline script's body is
# part of the command text check 3 inspects, but a script file's content in
# the same command is not):
#
#   A. same command: a heredoc or redirect writes a script file ending in
#      .py/.mjs/.js/.cjs/.pl — the shapes `cat > P <<H`, `cat <<H > P`,
#      `tee P <<H`, or a plain `> P` on a heredoc line — and an interpreter
#      (python/python3/python3.N/node/perl) later in the command runs that
#      same path P. Checks 2+3 run on the heredoc BODY, not the whole
#      command.
#   B. later command: reached on an inline PASS or when check 1 did not
#      match (an inline BLOCK exits before the halves run), the command
#      runs an interpreter whose first non-option argument starts with
#      /tmp or $TMPDIR (the literal, or this process's expanded TMPDIR)
#      and ends in a listed extension. The file is read from disk and
#      checks 2+3 run on its content; the read reaches python on an fd,
#      never through argv or env. Files missing, unreadable, or over
#      262144 bytes are skipped silently (fail-open). The cap bounds the
#      python-side work only; the fd handoff is what keeps the 128 KiB
#      MAX_ARG_STRLEN exec limit documented at the check-3 comment below
#      from ever applying.
#
# Scratch exemption (TASK-360): a block is dropped when EVERY edited target
# resolves, after realpath, strictly inside one of three roots: the job tmp
# dir ($CLAUDE_JOB_DIR/tmp), the session scratch dir ($SYG_SCRATCH_ROOT/<session
# id>, default /tmp/seyag-scratch-<uid>), or a Claude Code session scratchpad
# (<$SYG_HARNESS_SCRATCH_ROOT, default /tmp/claude-<uid>>/<a>/<b>/scratchpad/...).
# A target resolves only as a string literal, Path("<literal>") /
# pathlib.Path("<literal>"), or a bare name bound by exactly one literal
# assignment in the text; absolute literals only: relative, ~, $ and backtick
# paths (a literal $CLAUDE_JOB_DIR included), literals whose source text holds a
# backslash, reassigned names, a bare name in a text that also holds a def,
# lambda, function or => (a parameter may shadow it) and anything outside the
# roots keep the block (a mixed scratch + repo script blocks). The def/lambda/
# function/=> refusal scans the whole text, so those words in a path or comment
# also refuse (fail closed); a bare name resolves only when its every other
# occurrence is a detected read/write argument. Any session
# scratchpad under the per-user harness base qualifies, not only this
# session's: the harness directory name is not the session id, so it cannot
# be pinned.
# Set SYG_SCRATCH_EDIT_EXEMPT=0 to turn the exemption off. It judges the edited
# target, so it applies to the inline check and both halves alike.
#
# Accepted misses: script files under the session scratch dir (only /tmp and
# $TMPDIR are checked); unlisted extensions (.sh, .rb, ...); a write-then-run
# split across two commands where the written file sits outside /tmp/$TMPDIR;
# an interpreter run of the written path before the heredoc writes it; a
# quoted script path in the interpreter run (the path is matched after
# whitespace-stripping only). Half A's producer check takes cat/tee at its
# word: a cat WITH file arguments (cat f > P <<H) never consumes the heredoc,
# yet the body is still what gets judged — a false-block risk in a shape
# nobody writes.
#
# Checks 1 and 2 are `grep -P` (PCRE), so the common case never spawns python;
# check 3 and the halves run python only when their cheap pre-filter greps
# match. Fail-open on any internal error (grep -P or python3 unavailable,
# empty input, etc.) — a broken gate must not block real work. Checks 1 and 3
# are linear-time (a 200 KB command costs milliseconds; before, a long space,
# dotted or other whitespace run stalled it).
#
# Bypass for deliberate bulk generation:
#
#   SYG_ALLOW_HEREDOC_EDIT=1 <command>
#   SYG_ALLOW_HEREDOC_EDIT=1; <command>
#   export SYG_ALLOW_HEREDOC_EDIT=1; <command>
#
# (each in the older legacy TZUROT_ALLOW_HEREDOC_EDIT=1 spelling too, still
# accepted for Tzurot compatibility — kept literal: the config-reference
# scanner greps this file for each knobs.tsv name). It is checked before
# everything, so it covers the inline shape and both written-then-run halves.
#
# Fixture check: run hooks/python-heredoc-edit-guard.probe.sh after
# ANY edit to this hook.

set -uo pipefail

INPUT=$(cat)

# One jq for both fields (no extra spawn on the common path); the session id
# only feeds the scratch-dir exemption in rmw_block.
{ IFS= read -r TOOL_NAME; IFS= read -r SID; } < <(jq -r '(.tool_name // ""), (.session_id // "")' <<<"$INPUT" 2>/dev/null) || true
TOOL_NAME=${TOOL_NAME:-}
SID=${SID:-}
[ "$TOOL_NAME" != "Bash" ] && exit 0

GUARD_CMD=$(jq -r '.tool_input.command // empty' <<<"$INPUT" 2>/dev/null || echo "")
[ -z "$GUARD_CMD" ] && exit 0

# Anchored to a statement position (start of string, or after whitespace,
# `;`, `&`, `|`; an `export ` prefix is covered by that anchor, matching the
# space after `export`), and followed by whitespace, `;`, `&`, `|` or end of
# string — a quote- or punctuation-adjacent
# mention of the literal cannot bypass. (TASK-330: the statement forms a shell
# session naturally writes — `VAR=1;` / `export VAR=1;` — were still blocked.)
# A prose mention with whitespace on both sides still can, as does a string
# quoting the full `export VAR=1;` statement (the space after `export `
# anchors the name). ERE could close these by anchoring the whole statement
# prefix (leading context plus any VAR=value words before the name), but
# that false-blocks deliberate bypasses carrying other prefixes (env, then,
# subshells, bare multi-line statements) — a trade this gate declines; it
# narrows rather than closes.
BYPASS_RE='(^|[[:space:];&|])(SYG|TZUROT)_ALLOW_HEREDOC_EDIT=1($|[[:space:];&|])'
if [[ "$GUARD_CMD" =~ $BYPASS_RE ]]; then
  exit 0
fi

# `grep -P` failing for a reason OTHER than "no match" (e.g. PCRE support
# missing) must not be mistaken for "no match" — capture the exit status
# rather than relying on `&&`/`||` short-circuiting alone.
# Interpreter options may sit between the name and the inline-script marker
# (`python3 -I -c`, `python3 -X utf8 - <<E`, `node --no-warnings -e`). Each is
# consumed possessively and must end at whitespace (or `<<`), so `-Ic` still
# reaches the `-c` branch. At most 16 options are taken: that keeps a chain of
# interpreter names linear (grep retries from every `python`/`node`, and a
# value-taking option can swallow the next name). `-m` is deliberately not an
# option. Accepted misses: an inline marker after `--` or after more than 16
# options, and a node option outside the listed value-takers whose value is a
# non-number separated by a space.
PY_OPTS='python(?:3(?:\.\d+t?)?)?(?:\s++(?:-[bBdEiIOPqRsSuvx]++(?=\s|<<)|-[XW]\s*+(?:(?!<<)\S)*+|--check-hash-based-pycs\s++\S++)){0,16}+'
NODE_NOT_EVAL='(?!-pe\b|-e\b|--eval\b|-p\b|--print\b)'
NODE_OPTS="node(?:\s++(?:(?:-r|--require|--import|--loader|--experimental-loader|-C|--conditions|--input-type|--env-file)\s++\S++|${NODE_NOT_EVAL}--?[\w-]++(?:=\S++|\s++\d++)?(?=\s))){0,16}+"
INTERP_RE="${PY_OPTS}\s++(?:-[bBdEiIOPqRsSuvx]*c\b|-(?:\s|$))|${PY_OPTS}\s*+(?:-\s*+)?<<|${NODE_OPTS}\s++(?:-pe|-e|--eval|-p|--print)\b"
WRITE_RE="open\([^)]*,\s*['\"][wa]|\.open\(\s*['\"][wa]|mode\s*=\s*['\"][wa]|write_text\(|write_bytes\(|writeFileSync\(|appendFileSync\("

# Interpreter names and script extensions for the written-then-run halves
# (word-boundary name match, never part of a longer word).
SCRIPT_NAME_RE='(?<![\w.])(python3(?:\.\d+t?)?|python|node|perl)(?![\w.])'
SCRIPT_EXT_RE='\.(py|mjs|js|cjs|pl)\b'

grep -Pq "$INTERP_RE" <<<"$GUARD_CMD" 2>/dev/null
INTERP_RC=$?

# ---- Check 2 + check 3, shared verbatim by the inline path and both halves.
# The text to inspect arrives on stdin (the whole command, a heredoc body, or
# a script file's content): exit 2 with the banner on a read-modify-write
# edit, 0 otherwise — every internal failure returns 0 (fail-open). grep exit
# codes: 0 = match, 1 = no match, 2 = error (bad pattern, no PCRE support);
# only a clean match proceeds, anything else falls through to allow.
rmw_block() {
  local text
  text=$(cat) || return 0
  grep -Pq "$WRITE_RE" <<<"$text" 2>/dev/null || return 0
  # Check 3. Prints the edited target(s) on a read-modify-write, nothing
  # otherwise; any python failure leaves EDITED empty, which allows.
  # The text goes to python on fd 3, never through the environment or argv:
  # Linux caps one env string at 128 KiB (MAX_ARG_STRLEN), and python failing
  # to exec would fail open.
  local hook_dir; hook_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  EDITED=$(SID="$SID" HOOK_LIB="$hook_dir/lib" python3 -I "${SYG_PY_CACHE_ARG:--B}" - 3<<<"$text" 2>/dev/null <<'PYEOF'
import os, re, sys

cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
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

def targets(patterns):
    return {re.sub(r"\s+", "", m.group(1)) for p in patterns for m in re.finditer(p, cmd)}

edited = targets(WRITES) & targets(READS)

# Scratch exemption: drop the block when EVERY edited target resolves inside a session
# scratch root. A target that cannot be resolved statically, or lands outside, keeps it.
LIT = r"""[rRbB]?(?:"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*')"""
PATH_CALL = r"(?:pathlib\.)?Path\(\s*(" + LIT + r")\s*\)"
TAIL = r"(?=\s*(?:;|$|#|//))"  # the literal ends the expression (a one-line JS script may go on after `;`)


def literal_value(lit):
    import ast
    v = ast.literal_eval(lit)
    return os.fsdecode(v) if isinstance(v, bytes) else v


def resolve_value(expr):
    # A string literal, or Path(<literal>) / pathlib.Path(<literal>), as a string; else None.
    if re.fullmatch(LIT, expr):
        return literal_value(expr)
    m = re.fullmatch(PATH_CALL, expr)
    return literal_value(m.group(1)) if m else None


def resolve_target(expr):
    # Targets arrive whitespace-stripped: a literal judged in that form must appear verbatim
    # in the text, or a path with a space in it could be placed in the wrong dir.
    if not re.fullmatch(r"[A-Za-z_]\w*", expr) and expr not in cmd:
        return None
    s = resolve_value(expr)
    src = expr  # the literal's source text, judged for backslashes below
    if s is None and re.fullmatch(r"[A-Za-z_]\w*", expr):
        # A bare name counts only when it is bound exactly once in the text, and never
        # when the text has a function/parameter shadow, non-ASCII / \u escape, or
        # dynamic namespace/eval call that could rebind it unseen.
        if (re.search(r"\b(?:def|lambda|function)\b|=>|\b(?:globals|locals|vars|exec|eval)\s*\(|\\u", cmd)
                or any(ord(c) > 127 for c in cmd)):
            return None
        binds = list(re.finditer(
            r"(?<![\w.$])" + expr + r"\s*(?::=|[-+*/%&|^@<>]*=(?!=))", cmd))
        binds += re.finditer(r"\b(?:for|as)\s+" + expr + r"\b", cmd)
        if len(binds) != 1 or not re.fullmatch(expr + r"\s*=", binds[0].group(0)):  # plain `=` only
            return None
        # Every other occurrence must be a detected read/write argument: a rebind the bind
        # regex cannot see (annotation, unpack, for-of, destructuring) is an occurrence too.
        ok_spans = [binds[0].span()] + [
            m.span(1) for p in WRITES + READS for m in re.finditer(p, cmd)
            if re.sub(r"\s+", "", m.group(1)) == expr]
        for o in re.finditer(r"(?<![\w.$])" + re.escape(expr) + r"(?!\w)", cmd):
            if not any(a <= o.start() and o.end() <= b for a, b in ok_spans):
                return None
        rhs = cmd[binds[0].end():].split("\n", 1)[0]
        m = re.match(r"\s*(" + LIT + "|" + PATH_CALL + ")" + TAIL, rhs)
        if not m:
            return None
        src = m.group(1)
        s = resolve_value(src)
    if s is None or "\\" in src:
        return None  # unresolvable, or an escape the interpreter decodes differently
    if "$" in s or "`" in s or not s.startswith("/"):
        return None  # relative, ~, or shell-expanded: cannot be placed statically
    return os.path.realpath(s)


try:  # an import or resolution failure leaves `edited` as is: the block stays
    if edited and os.environ.get("SYG_SCRATCH_EDIT_EXEMPT") != "0":
        sys.path.insert(0, os.environ["HOOK_LIB"])
        from scratch_roots import harness_scratchpad_root_ok, session_roots
        roots, _ = session_roots(os.environ.get("CLAUDE_JOB_DIR", ""), os.environ.get("SID", ""),
                                 os.environ.get("SYG_SCRATCH_ROOT", ""), True)

        def inside(expr):
            p = resolve_target(expr)
            return p is not None and (any(p.startswith(r + "/") for r in roots)
                                      or harness_scratchpad_root_ok(p))

        if all(inside(e) for e in edited):
            edited = set()
except Exception:
    pass

print("\n".join(sorted(edited)))
PYEOF
)
  [ -n "$EDITED" ] || return 0
  cat >&2 <<'EOF'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
PYTHON-HEREDOC EDIT GUARD — inline script rewrites a file it reads
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
A fresh rewrite-script pays its whole body as output tokens every
time (measured ~7x the Edit tool per edit) and bypasses edit
tracking. Use the Edit tool (Read the file first: Edit refuses one
this conversation hasn't Read), or dispatch the unit to a worker.

Deliberate bulk generation: prefix the command with
SYG_ALLOW_HEREDOC_EDIT=1 to pass this gate.
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
EOF
  return 2
}

if [ "$INTERP_RC" -eq 0 ]; then
  if rmw_block <<<"$GUARD_CMD"; then
    : # An inline PASS does not end the check: a written-then-run shape later
      # in the same command may still match (its script file's content is not
      # part of the command text), so fall through to the halves below.
  else
    exit $?
  fi
fi

# ---- The two written-then-run halves. Cheap pre-filter greps keep every
# ordinary command (and the adversarial long-input rows of the probe) from
# spawning python; the helper script below does the precise extraction and
# empty output means no match. All failures fail open.

# The helper python is built lazily: an ordinary command (neither half's
# pre-filter matched) must not pay the cat fork an unconditional build
# costs on every Bash call (review round 1). One build, shared by both
# halves; the guard makes whichever branch fires first build it.
TWOSTEP_HELPER=""
HALF_A_PATHS=""
twostep_helper() {
  [ -n "$TWOSTEP_HELPER" ] && return 0
  TWOSTEP_HELPER=$(cat <<'PYHELP'
import os, re, sys

# Extraction for the two written-then-run halves of
# python-heredoc-edit-guard.sh. The command arrives on fd 3. Mode "a"
# (Half A): print the heredoc BODY of the first same-command
# write-then-run, or nothing. Mode "aw": print every path the command
# writes through a heredoc/redirect shape (Half B's same-command skip set).
# Mode "b" (Half B): print every interpreter
# script argument that points at a /tmp, $TMPDIR or ${TMPDIR} script file
# with a listed extension. Any internal failure exits nonzero; empty output
# means no match.
mode = sys.argv[1] if len(sys.argv) > 1 else ""
cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")

EXTS = (".py", ".mjs", ".js", ".cjs", ".pl")
NAME_RE = re.compile(r"(?<![\w.])(?:python3(?:\.\d+t?)?|python|node|perl)(?![\w.])")
NODE_VALUE_OPTS = {"-r", "--require", "--import", "--loader",
                   "--experimental-loader", "-C", "--conditions",
                   "--input-type", "--env-file"}
MAX_OPTS = 16

def norm(s):
    return re.sub(r"\s+", "", s)

def is_inline_marker(tok):
    # -c / -e / heredoc shapes are check 1's; a script-file run never starts
    # with one, so such an occurrence is not a file run.
    return (tok == "-"
            or re.match(r"^-[bBdEiIOPqRsSuvx]*c(?:=|$)", tok) is not None
            or re.match(r"^-(?:pe|e|p)$", tok) is not None
            or re.match(r"^--(?:eval|print)(?:=.*)?$", tok) is not None)

def takes_value(tok, nxt):
    if tok in ("-X", "-W") or tok in NODE_VALUE_OPTS:
        return True
    return tok.startswith("--") and nxt.isdigit()

def script_arg(rest):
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
        if is_inline_marker(tok) or opts >= MAX_OPTS:
            return None
        opts += 1
        nxt = toks[i + 1] if i + 1 < len(toks) else ""
        if takes_value(tok, nxt) and nxt and not nxt.startswith("-"):
            i += 2
        else:
            i += 1
    return None

def run_matches(text, path):
    t = norm(path)
    for n in NAME_RE.finditer(text):
        arg = script_arg(text[n.end():])
        if arg is not None and norm(arg) == t:
            return True
    return False

# The `(?<!<)` lookbehind keeps a here-string `<<<word` from matching as a
# heredoc opener (the second/third `<` are preceded by `<`; matching from the
# first `<` dies on the third, which is no name character).
HEREDOC_RE = re.compile(r"(?<!<)<<-?\s*[\"']?([A-Za-z_]\w*)[\"']?")

def heredoc_terminator(lines, idx, name):
    for j in range(idx + 1, len(lines)):
        if lines[j].strip() == name:
            return j
    return None

def heredoc_line_writes(line, h):
    # Paths this heredoc line writes through its redirect/tee shapes, under
    # the producer/post-marker qualifier — the candidates half_a_body and
    # written_paths both consider, shared so the two never drift. Producer:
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

def written_paths():
    # Every candidate path the command's heredoc/redirect shapes write — the
    # same candidates half_a_body considers, WITHOUT the run_matches
    # requirement. Mode "aw" hands these to the bash Half B loop, which
    # skips them: a path written by this same command holds the (already
    # judged) heredoc body at run time, never a stale disk file left by an
    # earlier command.
    paths = []
    lines = cmd.split("\n")
    for idx, line in enumerate(lines):
        h = HEREDOC_RE.search(line)
        if h is None or heredoc_terminator(lines, idx, h.group(1)) is None:
            continue
        for p in heredoc_line_writes(line, h):
            if p not in paths:
                paths.append(p)
    return paths

def half_a_body():
    lines = cmd.split("\n")
    for idx, line in enumerate(lines):
        h = HEREDOC_RE.search(line)
        if h is None:
            continue
        term = heredoc_terminator(lines, idx, h.group(1))
        if term is None:
            continue
        # The remainder of the opener line counts too: the one-liner form
        # `cat > P <<'E' && python3 P` runs P on the line that opens it.
        after = lines[idx][h.end():] + "\n" + "\n".join(lines[term + 1:])
        for p in heredoc_line_writes(line, h):
            if run_matches(after, p):
                return "\n".join(lines[idx + 1:term])
    return None

def half_b_paths():
    prefixes = ("/tmp", "$TMPDIR", "${TMPDIR}")
    tmpdir = os.environ.get("TMPDIR", "")
    if tmpdir and tmpdir not in prefixes:
        prefixes = prefixes + (tmpdir,)
    seen = set()
    out = []
    for n in NAME_RE.finditer(cmd):
        arg = script_arg(cmd[n.end():])
        if arg is None or arg in seen:
            continue
        seen.add(arg)
        if arg.endswith(EXTS) and arg.startswith(prefixes):
            out.append(arg)
    return out

if mode == "a":
    body = half_a_body()
    if body is not None:
        print(body)
elif mode == "aw":
    for p in written_paths():
        print(p)
elif mode == "b":
    for p in half_b_paths():
        print(p)
PYHELP
) || TWOSTEP_HELPER=""
}

# Half A: a script file written by a heredoc/redirect, run later in the SAME
# command. Checks 2+3 run on the heredoc BODY alone.
if grep -qF -- '<<' <<<"$GUARD_CMD" 2>/dev/null \
   && grep -Pq "$SCRIPT_NAME_RE" <<<"$GUARD_CMD" 2>/dev/null \
   && grep -Pq "$SCRIPT_EXT_RE" <<<"$GUARD_CMD" 2>/dev/null; then
  twostep_helper
  HALF_A_BODY=$(printf '%s' "$TWOSTEP_HELPER" | python3 -I "${SYG_PY_CACHE_ARG:--B}" - a \
    3<<<"$GUARD_CMD" 2>/dev/null) || HALF_A_BODY=""
  if [ -n "$HALF_A_BODY" ]; then
    rmw_block <<<"$HALF_A_BODY" || exit $?
  fi
  # Paths this same command writes through a heredoc/redirect (collected
  # only after the body passed, so a block pays no extra spawn): Half B
  # must skip them — the file's content at run time is the body judged
  # above, never a stale disk file left by an earlier command.
  HALF_A_PATHS=$(printf '%s' "$TWOSTEP_HELPER" | python3 -I "${SYG_PY_CACHE_ARG:--B}" - aw \
    3<<<"$GUARD_CMD" 2>/dev/null) || HALF_A_PATHS=""
fi

# Half B: a later command running an already-written temp script. Reached on
# an inline PASS or when check 1 did not match (an inline BLOCK exits above);
# the interpreter's first non-option argument starts with /tmp, $TMPDIR or
# ${TMPDIR} (or the process's expanded TMPDIR) and ends in a listed
# extension, and the file content goes through the same rmw_block on stdin —
# never through argv or env. Missing, unreadable or oversized files are
# skipped silently (fail-open). A path the same command writes through a
# heredoc/redirect is skipped: its content at run time is the (already
# judged) heredoc body, not a stale disk file.
if grep -Pq "$SCRIPT_NAME_RE" <<<"$GUARD_CMD" 2>/dev/null \
   && grep -qF -e '/tmp' -e '$TMPDIR' -e '${TMPDIR}' ${TMPDIR:+-e "$TMPDIR"} <<<"$GUARD_CMD" 2>/dev/null \
   && grep -Pq "$SCRIPT_EXT_RE" <<<"$GUARD_CMD" 2>/dev/null; then
  twostep_helper
  HALF_B_PATHS=$(printf '%s' "$TWOSTEP_HELPER" | python3 -I "${SYG_PY_CACHE_ARG:--B}" - b \
    3<<<"$GUARD_CMD" 2>/dev/null) || HALF_B_PATHS=""
  while IFS= read -r SCRIPT_F; do
    [ -n "$SCRIPT_F" ] || continue
    # Written by this same command: skip before the TMPDIR expansion, so the
    # literal forms in HALF_A_PATHS match verbatim.
    grep -qFx -- "$SCRIPT_F" <<<"$HALF_A_PATHS" 2>/dev/null && continue
    # A leading literal $TMPDIR or ${TMPDIR} expands only when TMPDIR is
    # set; unset, the path stays literal, fails the file test, and passes
    # (fail-open).
    [ -n "${TMPDIR:-}" ] && SCRIPT_F="${SCRIPT_F/#\$TMPDIR/$TMPDIR}"
    [ -n "${TMPDIR:-}" ] && SCRIPT_F="${SCRIPT_F/#\$\{TMPDIR\}/$TMPDIR}"
    [ -f "$SCRIPT_F" ] && [ -r "$SCRIPT_F" ] || continue
    SCRIPT_SIZE=$(wc -c <"$SCRIPT_F" 2>/dev/null) || continue
    case "$SCRIPT_SIZE" in ''|*[!0-9]*) continue ;; esac
    [ "$SCRIPT_SIZE" -le 262144 ] || continue
    rmw_block <"$SCRIPT_F" || exit $?
  done <<<"$HALF_B_PATHS"
fi

exit 0
