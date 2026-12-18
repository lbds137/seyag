"""temporal-marker-guard check module (TASK-438 event bundle).

`check(payload_text)` reproduces, byte for byte, what hooks/temporal-marker-
guard.sh printed and exited before its inline python moved here: the jq field
reads, the raw-text prefilter (`commit`), and the scan itself — the walk of
the command's pipelines (lib/shell_quotes.py, lib/commit_diff.py, imported
plain: the module loader puts hooks/lib on sys.path for the check() call),
the per-language comment prefixes, and the `grep -Ei --binary-files=text -e
<pattern>` subprocess VERBATIM (it is ERE, and stays grep's dialect, not
python re's). TEMPORAL_PATTERN below is the ONE copy; the probe
(hooks/temporal-marker-guard.probe.sh) extracts it from this file with sed,
so it must stay a single-quoted raw-string one-liner. The block text is the
old wrapper's `printf '%s\n' "$RESULT" >&2` bytes. Fail-open like the old
wrapper (`|| exit 0`): no jq/python3, unparsable input or command, a lib
import failure, or any internal error -> (0, "", "").

MEMBER-STATE: commit_diff's toplevel cache is reset at ENTRY, before use (the
reset inside check()): bundle mode runs members in one process, and a
previous member's cached toplevel — a failure cached as None included — must
not answer for this member's lookups.
"""

import json
import os
import re
import shutil
import subprocess

import json_fields

TEMPORAL_PATTERN = r'PR #[0-9]+|\bPR [0-9]+\b|PR-[0-9]+(\.[0-9a-z]+)*|GH-[0-9]+|[Bb]ug #[0-9]+|[Ii]ssue #[0-9]+|\(#[0-9]+\)|(fix(e[sd])?|close[sd]?|resolve[sd]?) #[0-9]+|#[0-9]{4,5}([^0-9]|$)|202[0-9]-[0-9]{2}-[0-9]{2}|Surfaced 202[0-9]|caught in (round|PR )|flagged by (review|PR)|round[- ][0-9]+ (claude-review|review)|Epic Phase|[Pp]ost-[Pp]hase|Phase [0-9]+[a-z]|Phase [0-9]+ (made|added|introduced|landed|removed|renamed|dropped)'

ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$")
MAX_SHOWN = 10

C_EXTS = {"ts", "tsx", "js", "jsx", "mjs", "cjs", "prisma", "go", "rs", "java",
          "kt", "c", "h", "cpp", "cs", "swift"}
HASH_EXTS = {"sh", "bash", "rb"}
CODE_EXTS = C_EXTS | HASH_EXTS | {"py"}
SHEBANG_RE = re.compile(r"^#!.*\b(bash|sh|python[0-9.]*|node)\b")

C_PREFIX = re.compile(r"^\s*(//|\*|/\*)")
HASH_PREFIX = re.compile(r"^\s*#(?!!)")
PY_PREFIX = re.compile(r"^\s*(#(?!!)|\"\"\"|''')")

def _bare(value):
    """jq's `// empty` in front of the shared `s` read: null AND false yield
    nothing, everything else reads like `jq -r`."""
    return "" if value is None or value is False else json_fields.s(value)


def kind_of(top, path):
    """Comment-prefix regex for a judged file, None when not judged or generated."""
    full = os.path.join(top, path)
    base = os.path.basename(path)
    ext = base.rsplit(".", 1)[-1].lower() if "." in base else ""
    try:
        with open(full, "rb") as fh:
            head = fh.read(4096).decode("utf-8", errors="replace").split("\n")[:5]
    except OSError:
        return None
    if any("AUTO-GENERATED FILE" in h or "@generated" in h for h in head):
        return None
    if ext:
        if ext not in CODE_EXTS:
            return None
        if ext == "py":
            return PY_PREFIX
        return HASH_PREFIX if ext in HASH_EXTS else C_PREFIX
    m = SHEBANG_RE.match(head[0]) if head else None
    if not m:
        return None
    iv = m.group(1)
    if iv == "node":
        return C_PREFIX
    return PY_PREFIX if iv.startswith("python") else HASH_PREFIX


def temporal_hits(lines, prefix):
    cand = [ln for ln in lines if prefix.match(ln)]
    if not cand:
        return []
    r = subprocess.run(["grep", "-Ei", "--binary-files=text", "-e", TEMPORAL_PATTERN],
                       input="\n".join(cand).encode("utf-8", errors="replace"),
                       capture_output=True)
    return [h for h in r.stdout.decode("utf-8", errors="replace").split("\n") if h]


def check(payload_text):
    allow = (0, "", "")
    if shutil.which("jq") is None or shutil.which("python3") is None:
        return allow
    try:
        payload = json.loads(payload_text)
    except Exception:
        return allow
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return allow
    tool_input = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    if _bare(payload.get("tool_name")) != "Bash":
        return allow
    cmd = _bare(tool_input.get("command"))
    if not cmd:
        return allow
    # Fast path: only a command mentioning `commit` can commit.
    if "commit" not in cmd:
        return allow
    cwd = _bare(payload.get("cwd")) or "."

    try:
        from commit_diff import commit_lines, join_dir, parse_add, parse_commit, parse_git, toplevel
        # MEMBER-STATE (entry reset): commit_diff caches toplevel per
        # directory INCLUDING failures as None; reset before use so a
        # previous bundle member's cache cannot answer for this member's
        # lookups (member order cannot matter). It touches no git_unanswered
        # state — reset only what it uses.
        import commit_diff
        commit_diff.reset_top()
        from shell_quotes import command_pipelines, unwrap_runners

        violations = {}  # path -> [trimmed line]
        seen = set()
        state_cwd = cwd
        adds = []

        for pipeline in command_pipelines(cmd):
            for argv in pipeline:
                unwrapped, _info = unwrap_runners(argv)
                if not unwrapped:
                    continue
                name = os.path.basename(unwrapped[0])
                if name == "cd":
                    tgt = [a for a in unwrapped[1:] if not a.startswith("-")]
                    if len(tgt) == 1:
                        state_cwd = join_dir(state_cwd, tgt[0])
                    continue
                if name != "git":
                    continue
                d, sub, rest = parse_git(unwrapped[1:], state_cwd)
                if sub in ("add", "stage"):
                    spec = parse_add(rest)
                    spec["dir"] = d
                    adds.append(spec)
                    continue
                if sub != "commit":
                    continue
                prefix_words = argv[: max(0, len(argv) - len(unwrapped))]
                bypass = False
                for w in prefix_words:
                    m = ASSIGN_RE.match(w)
                    if m and m.group(1) == "SYG_ALLOW_TEMPORAL":
                        bypass = m.group(2) == "1"
                if bypass:
                    continue
                top = toplevel(d)
                if not top:
                    continue
                by_file = {}
                for path, line in commit_lines(d, parse_commit(rest), adds):
                    by_file.setdefault(path, []).append(line)
                for path, lines in by_file.items():
                    prefix = kind_of(top, path)
                    if prefix is None:
                        continue
                    for h in temporal_hits(lines, prefix):
                        key = (top, path, h)
                        if key in seen:
                            continue
                        seen.add(key)
                        violations.setdefault(path, []).append(h.strip())
    except Exception:
        return allow  # the old `|| exit 0`

    if not violations:
        return allow

    lines = ["TEMPORAL-MARKER GUARD: added code-comment line(s) carry a date, PR/issue number or review archaeology:"]
    shown = 0
    total = sum(len(v) for v in violations.values())
    for path, hits in violations.items():
        if shown >= MAX_SHOWN:
            break
        lines.append("  " + path + ":")
        for h in hits:
            if shown >= MAX_SHOWN:
                break
            lines.append("    " + h[:200])
            shown += 1
    if total > shown:
        lines.append("  ... and " + str(total - shown) + " more")
    lines.append("Dates, PR/issue numbers and review rounds in code comments rot; keep the invariant,")
    lines.append("put the history in the commit message or PR body.")
    if adds:
        lines.append("A blocked 'git add && git commit' never ran its add: stage alone, check 'git diff --cached', then commit.")
    lines.append("If a marker must stay (a quoted spec date), put SYG_ALLOW_TEMPORAL=1 in the commit command's own prefix.")
    # printf '%s\n' "$RESULT" >&2: the collected print output plus one
    # trailing newline.
    return (2, "", "\n".join(lines) + "\n")
