#!/bin/bash
# Lint: a json.loads that reads a transcript line must sit under a handler that catches
# RecursionError. json.loads raises RecursionError (not ValueError) on text nested too deep,
# so a reader that catches only ValueError stops on that one line instead of skipping it.
#
# Rule, over every tracked Python under plugins/seyag (a .py file, a python shebang, or a
# <<'PY…' heredoc in a shell file; *.probe.sh excluded): a json.loads that sits in a loop or
# comprehension, or whose argument names line, ln or raw_line, passes when the innermost try
# that catches ValueError, JSONDecodeError or a wider class also catches RecursionError. An
# enclosing `except Exception` does not rescue an inner handler that catches ValueError only.
# A block that does not parse is reported, never skipped.
#
# Cannot see: a json.loads outside a loop whose argument has another name; json.load on a file;
# `from json import loads`; Python in a `python3 -c` string or an unquoted heredoc; readers
# written in jq (`fromjson?` skips such a line already).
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
ARG_NAMES = {"line", "ln", "raw_line"}
LOOPS = (ast.For, ast.AsyncFor, ast.While, ast.ListComp, ast.GeneratorExp, ast.SetComp, ast.DictComp)
TRIES = tuple(t for t in (ast.Try, getattr(ast, "TryStar", None)) if t is not None)
FUNCS = (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)
HEREDOC = re.compile(r"<<-?\s*'(\w*PY\w*)'[^\n]*\n(.*?)\n\1\b", re.S)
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
        yield text[: m.start(2)].count("\n"), m.group(2)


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
listed = subprocess.run(["git", "-C", REPO, "ls-files", "--", "plugins/seyag"],
                        capture_output=True, text=True, check=True).stdout.split("\n")
judged, problems = 0, []
for rel in listed:
    if not rel or rel.endswith(".probe.sh"):
        continue
    try:
        text = open(os.path.join(REPO, rel), encoding="utf-8").read()
    except (UnicodeDecodeError, IsADirectoryError):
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

sys.exit(failed)
PYLINT
rc=$?
exit "$rc"
