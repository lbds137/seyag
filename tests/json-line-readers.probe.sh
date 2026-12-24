#!/bin/bash
# Lint: a json.loads that reads a transcript line must sit under a handler that catches
# RecursionError. json.loads raises RecursionError (not ValueError) on text nested too deep,
# so a reader that catches only ValueError stops on that one line instead of skipping it.
#
# Rule, over every tracked Python under plugins/seyag (a .py file, a python shebang, or a quoted
# heredoc in a shell file that has a PY marker or whose line runs python; *.probe.sh excluded;
# a here-string is not a heredoc): a json.loads that sits in a loop or
# comprehension, or whose argument names line, ln or raw_line, passes when the innermost try
# that catches ValueError, JSONDecodeError or a wider class also catches RecursionError. An
# enclosing `except Exception` does not rescue an inner handler that catches ValueError only.
# A block that does not parse is reported, never skipped.
#
# Cannot see: a json.loads outside a loop whose argument has another name, `raw` included (it
# mostly names a program's whole output, not one transcript line, so it stays out of the name
# set the rule reads); json.load on a file; `from json import loads`; Python in a `python3 -c`
# string, an unquoted heredoc, or a Python heredoc nested inside another quoted heredoc; readers
# written in jq (`fromjson?` skips such a line already). A heredoc whose python is a variable
# (`"${PY:-python3}" -`) and whose marker has no PY is not read; the word python elsewhere on the
# heredoc's line makes it read as Python.
#
# Rows: the tree is clean (at least 20 sites judged), then one self-test row per fixture.
#
# Usage: tests/json-line-readers.probe.sh   (from anywhere)

set -uo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
python3 -I -B - "$REPO" <<'PYLINT'
import ast
import os
import re
import subprocess
import sys
import textwrap

REPO = sys.argv[1]
failed = 0
WIDE = {"*", "RecursionError", "RuntimeError", "Exception", "BaseException"}
TARGET = {"ValueError", "JSONDecodeError"}
# `raw` is left out on purpose: it mostly names a program's whole output (see the header).
ARG_NAMES = {"line", "ln", "raw_line"}
LOOPS = (ast.For, ast.AsyncFor, ast.While, ast.ListComp, ast.GeneratorExp, ast.SetComp, ast.DictComp)
TRIES = tuple(t for t in (ast.Try, getattr(ast, "TryStar", None)) if t is not None)
FUNCS = (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)
# A quoted heredoc marker (not a here-string, `<<<`): read when the marker has PY or the line runs python.
HEREDOC = re.compile(r"(?<!<)<<-?\s*(['\"])(\w+)\1([^\n]*)\n(.*?)\n\2\b", re.S)
# A python command word on the heredoc's line: not a part of a file name such as python-notes.txt.
PYTHON_CMD = re.compile(r"(?<![\w.-])python[\d.]*(?=[\s<]|$)")
FIX = "write except (ValueError, RecursionError): on the try that parses it"


def row(ok, label, detail=""):
    global failed
    if ok:
        print(f"ok   {label}")
    else:
        failed = 1
        print(f"FAIL {label}" + (f": {detail}" if detail else ""))


def blocks(path, text):
    """(line offset, code) pairs: the whole file for Python, else each PY heredoc body."""
    if path.endswith(".py") or (text.startswith("#!") and "python" in text.split("\n", 1)[0]):
        yield 0, text
        return
    for m in HEREDOC.finditer(text):
        line = text[text.rfind("\n", 0, m.start()) + 1 : m.end(3)]
        if "PY" in m.group(2) or PYTHON_CMD.search(line):
            yield text[: m.start(4)].count("\n"), m.group(4)


def names(handler):
    if handler.type is None:
        return {"*"}
    elts = handler.type.elts if isinstance(handler.type, ast.Tuple) else [handler.type]
    return {ast.unparse(e).split(".")[-1] for e in elts}


def verdict(trys):
    """ok when the innermost try that catches a target class (or a wider one) also catches
    RecursionError (or a wider class); gap otherwise, including when no try catches one."""
    for t in reversed(trys):
        caught = set().union(*(names(h) for h in t.handlers)) if t.handlers else set()
        if caught & (WIDE | TARGET):
            return "ok" if caught & WIDE else "gap"
    return "gap"


def walk(n, trys, loop, off, sites):
    if isinstance(n, ast.Call) and ast.unparse(n.func) == "json.loads":
        argnames = {x.id for x in ast.walk(n) if isinstance(x, ast.Name)}
        if loop or argnames & ARG_NAMES:
            sites.append((verdict(trys), off + n.lineno))
    if isinstance(n, TRIES):
        for b in n.body:
            walk(b, trys + [n], loop, off, sites)
        for x in n.handlers + n.orelse + n.finalbody:
            walk(x, trys, loop, off, sites)
        return
    if isinstance(n, FUNCS):
        trys, loop = [], False
    if isinstance(n, LOOPS):
        loop = True
    for c in ast.iter_child_nodes(n):
        walk(c, trys, loop, off, sites)


def scan(path, text):
    """(sites, errors): sites are (verdict, file line) for each judged json.loads; errors are
    (file line, message) for a block that does not parse."""
    sites, errors = [], []
    for off, code in blocks(path, text):
        try:
            tree = ast.parse(code)
        except SyntaxError as e:
            errors.append((off + (e.lineno or 1), f"python block does not parse ({e.msg}); fix the syntax"))
            continue
        walk(tree, [], False, off, sites)
    return sites, errors


# ---- the tree -------------------------------------------------------------------------------
def read_tracked(path):
    """(text, error): text is None for a directory or a file that is not UTF-8 (skipped); error
    is the exception name when the path cannot be opened (missing, broken symlink)."""
    try:
        with open(path, encoding="utf-8") as f:
            return f.read(), None
    except (IsADirectoryError, UnicodeDecodeError):
        return None, None
    except OSError as e:
        return None, type(e).__name__


listed = subprocess.run(["git", "-C", REPO, "ls-files", "--", "plugins/seyag"],
                        capture_output=True, text=True, check=True).stdout.split("\n")
judged, problems = 0, []
for rel in listed:
    if not rel or rel.endswith(".probe.sh"):
        continue
    text, err = read_tracked(os.path.join(REPO, rel))
    if err:
        problems.append(f"{rel}: cannot be read ({err})")
        continue
    if text is None:
        continue
    sites, errors = scan(rel, text)
    for ln, msg in errors:
        problems.append(f"{rel}:{ln}: {msg}")
    for v, ln in sites:
        judged += 1
        if v == "gap":
            problems.append(f"{rel}:{ln}: json.loads reads a line but no handler catches RecursionError; {FIX}")
for p in problems:
    print(f"FAIL {p}")
if problems:
    row(False, "json-line-readers: the tree is clean", f"{len(problems)} site(s) to fix")
else:
    row(judged >= 20, "json-line-readers: the tree is clean",
        f"only {judged} sites judged, want at least 20")
    if judged >= 20:
        print(f"     ({judged} json.loads sites judged)")


# ---- self-tests: fixture text, each its own row ---------------------------------------------
def selftest(label, path, text, want_line=None, clean=False):
    sites, errors = scan(path, text)
    gaps = [ln for v, ln in sites if v == "gap"] + [ln for ln, _ in errors]
    if clean:
        row(not gaps, label, f"reported at {gaps}")
    else:
        row(bool(gaps) and (want_line is None or want_line in gaps), label,
            f"not reported at line {want_line} (gaps {gaps})")


selftest("json-line-readers: self-test: a loop with except ValueError is reported", "fixture.py",
         textwrap.dedent("""\
             import json
             def f(rows):
                 for raw in rows:
                     try:
                         json.loads(raw)
                     except ValueError:
                         continue
             """), want_line=5)
selftest("json-line-readers: self-test: except json.JSONDecodeError is reported", "fixture.py",
         textwrap.dedent("""\
             import json
             def f(rows):
                 for raw in rows:
                     try:
                         json.loads(raw)
                     except json.JSONDecodeError:
                         continue
             """), want_line=5)
selftest("json-line-readers: self-test: (ValueError, RecursionError) is not reported", "fixture.py",
         textwrap.dedent("""\
             import json
             def f(rows):
                 for raw in rows:
                     try:
                         json.loads(raw)
                     except (ValueError, RecursionError):
                         continue
             """), clean=True)
selftest("json-line-readers: self-test: a ValueError-only handler inside except Exception is reported",
         "fixture.py",
         textwrap.dedent("""\
             import json
             def g(lines):
                 try:
                     for ln in lines:
                         try:
                             json.loads(ln)
                         except ValueError:
                             continue
                 except Exception:
                     pass
             """), want_line=6)
selftest("json-line-readers: self-test: a helper def f(line) outside any loop is reported", "fixture.py",
         textwrap.dedent("""\
             import json
             def f(line):
                 return json.loads(line)
             """), want_line=3)
selftest("json-line-readers: self-test: the same gap in a <<'PYEOF' heredoc is reported at its file line",
         "fixture.sh",
         textwrap.dedent("""\
             #!/bin/bash
             x=1
             python3 -I -B - <<'PYEOF'
             import json
             for raw in ["{}"]:
                 try:
                     json.loads(raw)
                 except ValueError:
                     pass
             PYEOF
             """), want_line=7)
selftest("json-line-readers: self-test: a parse of a whole file outside a loop is not reported", "fixture.py",
         textwrap.dedent("""\
             import json
             cfg = json.loads(open_text)
             """), clean=True)
selftest("json-line-readers: self-test: a python block that does not parse is reported, not skipped",
         "fixture.py", "def broken(:\n    pass\n", want_line=1)
selftest("json-line-readers: self-test: the <<\"PYEOF\" heredoc's gap is reported at its file line",
         "fixture.sh",
         textwrap.dedent("""\
             #!/bin/bash
             x=1
             python3 -I -B - <<"PYEOF"
             import json
             for raw in ["{}"]:
                 try:
                     json.loads(raw)
                 except ValueError:
                     pass
             PYEOF
             """), want_line=7)
selftest("json-line-readers: self-test: a quoted marker without PY is reported when its line holds python",
         "fixture.sh",
         textwrap.dedent("""\
             #!/bin/bash
             x=1
             python3 -I -B - <<'EOF'
             import json
             for raw in ["{}"]:
                 try:
                     json.loads(raw)
                 except ValueError:
                     pass
             EOF
             """), want_line=7)
selftest("json-line-readers: self-test: a here-string is not a heredoc", "fixture.sh",
         textwrap.dedent("""\
             #!/bin/bash
             python3 -I -B - <<< 'PYEOF'
             import json
             for raw in ["{}"]:
                 try:
                     json.loads(raw)
                 except ValueError:
                     pass
             PYEOF
             """), clean=True)
selftest("json-line-readers: self-test: a quoted heredoc fed to cat whose body is not Python is not parsed",
         "fixture.sh",
         textwrap.dedent("""\
             #!/bin/bash
             cat <<'EOF'
             this is not python at all ((
             EOF
             """), clean=True)
selftest("json-line-readers: self-test: a heredoc written to python-notes.txt whose body is not Python is not parsed",
         "fixture.sh",
         textwrap.dedent("""\
             #!/bin/bash
             cat > python-notes.txt <<'EOF'
             this is not python at all ((
             EOF
             """), clean=True)
selftest("json-line-readers: self-test: a /usr/bin/python3 - <<'EOF' heredoc with the gap is reported at its file line",
         "fixture.sh",
         textwrap.dedent("""\
             #!/bin/bash
             x=1
             /usr/bin/python3 - <<'EOF'
             import json
             for raw in ["{}"]:
                 try:
                     json.loads(raw)
                 except ValueError:
                     pass
             EOF
             """), want_line=7)
# A tracked path that cannot be opened is a problem line, not a traceback; a directory is skipped.
read_result = read_tracked(os.path.join(REPO, "tests", "no-such-file.sh"))
row(read_result == (None, "FileNotFoundError"),
    "json-line-readers: self-test: a missing tracked path is a read error, not a traceback",
    f"got {read_result}")
row(read_tracked(os.path.join(REPO, "tests")) == (None, None),
    "json-line-readers: self-test: a directory is skipped, not an error",
    "a directory did not come back as skipped")

sys.exit(failed)
PYLINT
rc=$?
exit "$rc"
