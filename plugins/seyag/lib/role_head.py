"""The session-start head of a role file for claude-role: the instruction block (the preamble template
with {role}, {path}, {needs} and {in_person} filled in) and the size line that --size prints.

bin/claude-role runs it as `python3 -I -B role_head.py MODE ...`:
  render ROLE PATH NEEDS IN_PERSON   the template on stdin; the filled-in block on stdout (preamble())
  size CAP NEEDS IN_PERSON NOW       stdin: records `PATH NUL ROLE NUL`. For each, one stdout line and one
                                     stderr split line. NOW may be empty: the clock. The context line comes
                                     from CR_CONTEXT and the template from CR_TPL. Exit 1 when a file
                                     cannot be opened (it is named on stderr and skipped).
"""
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from next_due import due_lines  # noqa: E402 - the directory of this file must come first


def arg(s):
    """An argv or environment string as the bytes it was: a non-UTF-8 byte round-trips."""
    return os.fsencode(s).decode("utf-8", "surrogateescape")


def render(template, role, path, needs, in_person):
    """The template with {role}, {path}, {needs} and {in_person} replaced in ONE literal pass (never a bash
    ${t//pat/$v}: bash 5.2 expands &). {path} is normalized to an absolute path, preserving logical $PWD
    when it matches `.`, so relative --file measurements match SessionStart."""
    v = {"role": role, "needs": needs, "in_person": in_person}
    p = path
    if not os.path.isabs(p):
        pwd = os.environ.get("PWD", "")
        try:
            base = pwd if os.path.isabs(pwd) and os.path.samefile(pwd, ".") else os.getcwd()
        except OSError:
            base = os.getcwd()
        p = os.path.join(base, p)
    # normpath folds link/.. into a path that may name another file, so a link keeps the spelling it was given.
    n = os.path.normpath(p)
    try:
        same = not os.path.exists(p) or os.path.samefile(p, n)
    except OSError:
        same = False
    v["path"] = n if same else p
    return re.sub(r"\{(role|path|needs|in_person)\}", lambda m: v[m[1]], template)


def u16(s):
    """The length in UTF-16 units of the text the hook measures: a non-UTF-8 byte counts as one unit."""
    return len(s.encode("utf-8", "surrogateescape").decode("utf-8", "replace").encode("utf-16-le")) // 2


def out(stream, text):
    stream.buffer.write(text.encode("utf-8", "surrogateescape"))
    stream.flush()


def size_records(cap, needs, in_person, now, ctx, tpl, data):
    """Print the size line and the split line for each NUL-terminated PATH, ROLE record; return the exit status."""
    fields = data.split(b"\0")
    status = 0
    for i in range(0, len(fields) - 1, 2):
        path = fields[i].decode("utf-8", "surrogateescape")
        role = fields[i + 1].decode("utf-8", "surrogateescape")
        name = os.path.basename(path)
        try:
            with open(path, "rb") as fh:
                raw = fh.read()
        except OSError:
            out(sys.stderr, f"claude-role: skipping {path}: not a readable file\n")
            status = 1
            continue
        # Read the way next_due.py's main does: utf-8 with errors="replace" and universal newlines.
        text = re.sub(r"\r\n?", "\n", raw.decode("utf-8", "replace"))
        pre = ctx + render(tpl, role, path, needs, in_person)
        due = due_lines(text, now)
        body = raw.decode("utf-8", "surrogateescape")
        n = u16(pre + due + body)
        fixed = u16(pre)
        dues = u16(due)
        out(sys.stdout, f"{name}: {n}/{cap} chars at session start (headroom {cap - n})\n")
        out(sys.stderr, f"claude-role: {name}: fixed text before the file {fixed}, due lines {dues}, "
                        f"the file {n - fixed - dues}\n")
    return status


def main(argv):
    if len(argv) >= 2 and argv[1] == "render" and len(argv) == 6:
        role, path, needs, in_person = (arg(a) for a in argv[2:6])
        tpl = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
        out(sys.stdout, render(tpl, role, path, needs, in_person))
        return 0
    if len(argv) in (5, 6) and argv[1] == "size":
        now = int(argv[5]) if len(argv) == 6 and argv[5] else int(time.time())
        ctx = arg(os.environ.get("CR_CONTEXT", ""))
        tpl = arg(os.environ.get("CR_TPL", ""))
        data = sys.stdin.buffer.read()
        return size_records(int(argv[2]), arg(argv[3]), arg(argv[4]), now, ctx, tpl, data)
    sys.exit("usage: role_head.py render ROLE PATH NEEDS IN_PERSON | size CAP NEEDS IN_PERSON [NOW]")


if __name__ == "__main__":
    sys.exit(main(sys.argv))
