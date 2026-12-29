"""The session-start head of a role file for claude-role: the instruction block (the preamble template
with {role}, {path}, {needs} and {in_person} filled in) and the size line that --size prints.

bin/claude-role runs it as `python3 -I -B role_head.py MODE ...`:
  render ROLE PATH NEEDS IN_PERSON   the template on stdin (ignored when CR_TPL_DEFAULT=1:
                                     uses DEFAULT_PREAMBLE); the filled-in block on stdout (preamble())
  size CAP NEEDS IN_PERSON NOW       stdin: records `PATH NUL ROLE NUL`. For each, one stdout line and one
                                     stderr split line. NOW may be empty: the clock. The context line comes
                                     from CR_CONTEXT and the template from CR_TPL (or DEFAULT_PREAMBLE when
                                     CR_TPL_DEFAULT=1). Exit 1 when a file cannot be opened (it is named on
                                     stderr and skipped).
"""
import os
import re
import sys
import time

_LIB_DIR = os.path.dirname(os.path.abspath(__file__))
if _LIB_DIR not in sys.path:
    sys.path.insert(0, _LIB_DIR)
from next_due import due_lines  # noqa: E402 - the directory of this file must come first

# The built-in instruction block (the template when SYG_ROLE_PREAMBLE_FILE is unset); it ends in one blank line.
DEFAULT_PREAMBLE = (
    '[Role] You are the "{role}" session. Your role file is {path}; its contents follow.\n'
    '- At each checkpoint, run: claude-role --stamp (status is derived from your first `## Next` bullet — keep the live task first there; never edit the frontmatter by hand). claude-role --set status="…" holds="…" is for a status that is not a Next item. claude-role --note "…" adds a time-stamped Handoff line. Any clock time you write comes from `date`, never a guess.\n'
    "- The Handoff holds only what a fresh session needs to resume: the current unit, the next step, open waits, and pointers. Progress detail goes in the task's notes, standing rulings in the role's reference file. A routine step is one claude-role --note append; a full --set --handoff rewrite happens only at a boundary (refresh, /clear, compact, stop, pause), not per step.\n"
    '- Before a /clear, or when your context is getting large: rewrite Handoff and Next so a fresh session could continue from them alone (`claude-role --set --handoff FILE` swaps in a Handoff section you wrote to FILE). Every write prints the size against the 10000-character session-start limit; dated Handoff notes older than `$SYG_ROLE_NOTE_MAX_AGE_DAYS` days, or the oldest stamped notes past the limit, auto-archive to archive/<name>-handoff-archive-<date>.md beside the role file (a --handoff FILE rewrite over the limit is refused instead). `claude-role --size` shows headroom; `claude-role --next "…"` (`--due "YYYY-MM-DD HH:MM"`) appends a Next bullet.\n'
    "- After a fresh start or /clear, open with one line: your role and the next task. Then continue.\n"
    "- `claude-role --board` shows every role's status.\n"
    '- Anything waiting on the owner gets one bullet the turn it arises: `claude-role --need "what they do — what it unblocks"` (stamps the date; `--due YYYY-MM-DD` optional) writes "## {needs}"; add `--in-person` when they must be physically present, which writes "## {in_person}". `claude-role --need-done "words from the bullet"` deletes it once done.\n'
    "\n"
)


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


def context_prefix(env=None):
    """SYG_ROLE_CONTEXT_LINE plus a newline, or '' when empty/unset."""
    src = os.environ if env is None else env
    val = arg(src.get("SYG_ROLE_CONTEXT_LINE", ""))
    return (val + "\n") if val else ""


def load_template(preamble_file=None, warn=None):
    """Return the session-start preamble template.

    If `preamble_file` is None, reads `SYG_ROLE_PREAMBLE_FILE` from the environment.
    Unset/empty -> DEFAULT_PREAMBLE. Readable regular file (even 0-byte) -> its decoded
    content. Otherwise invokes `warn(path)` if provided and returns DEFAULT_PREAMBLE.
    """
    if preamble_file is None:
        preamble_file = arg(os.environ.get("SYG_ROLE_PREAMBLE_FILE", ""))
    if not preamble_file:
        return DEFAULT_PREAMBLE
    try:
        if os.path.isfile(preamble_file):
            with open(preamble_file, "rb") as fh:
                return fh.read().decode("utf-8", "surrogateescape")
    except OSError:
        pass
    if warn is not None:
        warn(preamble_file)
    return DEFAULT_PREAMBLE


def measure_bytes(raw_bytes, path, role, *, ctx=None, tpl=None, needs=None, in_person=None, now=None):
    """Measure rendered session-start size for `raw_bytes` identically to `claude-role --size`.

    Returns `(total, fixed, dues, file_chars)` in UTF-16 code units.
    """
    if ctx is None:
        ctx = context_prefix()
    if tpl is None:
        tpl = load_template()
    if needs is None:
        needs = arg(os.environ.get("SYG_NEEDS_OWNER_SECTION", "")) or "Needs Owner"
    if in_person is None:
        in_person = arg(os.environ.get("SYG_IN_PERSON_SECTION", "")) or "In Person"
    if now is None:
        raw_now = os.environ.get("SYG_ROLE_NOW_EPOCH", "")
        now = int(raw_now) if raw_now else int(time.time())
    # Read the way next_due.py's main does: utf-8 with errors="replace" and universal newlines.
    text = re.sub(r"\r\n?", "\n", raw_bytes.decode("utf-8", "replace"))
    pre = ctx + render(tpl, role, path, needs, in_person)
    due = due_lines(text, now)
    body = raw_bytes.decode("utf-8", "surrogateescape")
    n = u16(pre + due + body)
    fixed = u16(pre)
    dues = u16(due)
    return n, fixed, dues, n - fixed - dues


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
        n, fixed, dues, file_chars = measure_bytes(
            raw, path, role, ctx=ctx, tpl=tpl, needs=needs, in_person=in_person, now=now
        )
        out(sys.stdout, f"{name}: {n}/{cap} chars at session start (headroom {cap - n})\n")
        out(sys.stderr, f"claude-role: {name}: fixed text before the file {fixed}, due lines {dues}, "
                        f"the file {file_chars}\n")
    return status


def main(argv):
    use_default = os.environ.get("CR_TPL_DEFAULT") == "1"
    if len(argv) >= 2 and argv[1] == "render" and len(argv) == 6:
        role, path, needs, in_person = (arg(a) for a in argv[2:6])
        tpl = DEFAULT_PREAMBLE if use_default else sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
        out(sys.stdout, render(tpl, role, path, needs, in_person))
        return 0
    if len(argv) in (5, 6) and argv[1] == "size":
        now = int(argv[5]) if len(argv) == 6 and argv[5] else int(time.time())
        ctx = arg(os.environ.get("CR_CONTEXT", ""))
        tpl = DEFAULT_PREAMBLE if use_default else arg(os.environ.get("CR_TPL", ""))
        data = sys.stdin.buffer.read()
        return size_records(int(argv[2]), arg(argv[3]), arg(argv[4]), now, ctx, tpl, data)
    sys.exit("usage: role_head.py render ROLE PATH NEEDS IN_PERSON | size CAP NEEDS IN_PERSON [NOW]")


if __name__ == "__main__":
    sys.exit(main(sys.argv))
