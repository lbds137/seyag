"""Enforce single-writer ownership for configured markdown H2 sections (section-write-guard.sh).

stdin: the PreToolUse payload. SYG_SECTION_GUARD_PATHS_FILE: config file of path globs
and `section: NAME` lines. SYG_SECTION_GUARD_HINT: optional line appended to block
messages. Exit 2 with the block message on stderr when an Edit, Write, or MultiEdit
adds, removes, renames, or modifies a protected section; exit 0 otherwise, and exit 0
on any internal error (fail open).
"""

import fnmatch
import json
import os
import re
import sys

BANNER = (
    "section-write-guard: BLOCKED. Direct edits to protected section(s) are not"
    " allowed (single-writer enforcement):"
)
GUIDANCE = (
    "Use the structured CLI's add/done verbs to update these sections instead"
    " of editing the file directly."
)

OPEN_FENCE_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")
H2_RE = re.compile(r"^ {0,3}##[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$")
H1_RE = re.compile(r"^ {0,3}#[ \t]+")


def read_text(path):
    try:
        with open(path, encoding="utf-8", errors="replace", newline="") as f:
            return f.read()
    except OSError:
        return None


def read_disk_text(path):
    """Return (text, ok). Missing file -> (None, True); unreadable existing path -> (None, False)."""
    try:
        with open(path, encoding="utf-8", errors="replace", newline="") as f:
            return f.read(), True
    except FileNotFoundError:
        if os.path.lexists(path):
            return None, False
        return None, True
    except OSError:
        return None, False


def load_config(path):
    """Return (globs, sections) from the config file; missing file yields ([], []).

    sections preserves insertion order (deduplicated) for deterministic output.
    """
    globs = []
    sections = []
    seen = set()
    text = read_text(path) if path else None
    if text is None:
        return globs, sections
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("section:"):
            name = line[len("section:"):].strip()
            if name and name not in seen:
                seen.add(name)
                sections.append(name)
            continue
        globs.append(line)
    return globs, sections


def expand_glob(glob, home):
    """Expand a leading ~ to HOME; None when the glob needs HOME and HOME is empty."""
    if glob == "~" or glob.startswith("~/"):
        if not home:
            return None
        if glob == "~":
            return home
        return home.rstrip("/") + glob[1:]
    return glob


def _is_closing_fence(line, fence_char, fence_len):
    i = 0
    n = len(line)
    while i < n and i < 3 and line[i] == " ":
        i += 1
    j = i
    while j < n and line[j] == fence_char:
        j += 1
    if j - i < fence_len:
        return False
    while j < n and line[j] in (" ", "\t"):
        j += 1
    return j == n


def _heading_matches(heading_text, name):
    if heading_text == name:
        return True
    if heading_text.startswith(name):
        return heading_text[len(name)] in (" ", "\t", "(")
    return False


def extract_protected_sections(text, protected_names):
    """Return {name: [(heading_text, normalized_body), ...]} in document order."""
    result = {name: [] for name in protected_names}
    if not protected_names:
        return result
    normalized = text.replace("\r\n", "\n").replace("\r", "\n")
    lines = normalized.split("\n")

    fence_char = None
    fence_len = 0
    current_matches = []
    current_heading = ""
    current_body = []

    def flush():
        nonlocal current_matches, current_heading, current_body
        if current_matches:
            body_lines = list(current_body)
            while body_lines and not body_lines[-1].strip():
                body_lines.pop()
            norm_body = "\n".join(body_lines).rstrip("\n")
            for name in current_matches:
                result[name].append((current_heading, norm_body))
        current_matches = []
        current_heading = ""
        current_body = []

    for line in lines:
        if fence_char is not None:
            if current_matches:
                current_body.append(line)
            if _is_closing_fence(line, fence_char, fence_len):
                fence_char = None
                fence_len = 0
            continue

        fm = OPEN_FENCE_RE.match(line)
        if fm is not None:
            run, info = fm.group(1), fm.group(2)
            if not (run[0] == "`" and "`" in info):
                fence_char = run[0]
                fence_len = len(run)
                if current_matches:
                    current_body.append(line)
                continue

        hm = H2_RE.match(line)
        if hm is not None:
            flush()
            heading = hm.group(1).strip()
            matches = [n for n in protected_names if _heading_matches(heading, n)]
            if matches:
                current_matches = matches
                current_heading = heading
                current_body = []
            continue

        if H1_RE.match(line) is not None:
            flush()
            continue

        if current_matches:
            current_body.append(line)

    flush()
    return result


def _diff_sections(before_map, after_map, sections, is_new_file):
    violations = []
    for name in sections:
        b = before_map[name]
        a = after_map[name]
        if b == a:
            continue
        if is_new_file and not b and all(body.strip() == "" for _, body in a):
            continue
        if not b and a:
            kind = "added"
        elif b and not a:
            kind = "removed"
        else:
            kind = "modified"
        violations.append((name, kind))
    return violations


def _unmatched_added_sections(new_s, sections):
    new_map = extract_protected_sections(new_s, sections)
    return [
        name for name in sections
        if any(body.strip() for _, body in new_map[name])
    ]


def render(violations):
    out = [BANNER]
    for name, kind in violations:
        out.append("  - ## %s (%s)" % (name, kind))
    out.append(GUIDANCE)
    hint = os.environ.get("SYG_SECTION_GUARD_HINT", "").strip()
    if hint:
        out.append(hint)
    return "\n".join(out) + "\n"


def check(payload):
    if not isinstance(payload, dict):
        return None
    tool = payload.get("tool_name")
    if tool not in ("Edit", "Write", "MultiEdit"):
        return None
    tin = payload.get("tool_input")
    if not isinstance(tin, dict):
        return None
    file_path = tin.get("file_path")
    if not isinstance(file_path, str) or not file_path:
        return None

    globs, sections = load_config(os.environ.get("SYG_SECTION_GUARD_PATHS_FILE", ""))
    if not globs or not sections:
        return None

    cwd = payload.get("cwd")
    if not isinstance(cwd, str) or not cwd:
        cwd = os.getcwd()
    abs_path = os.path.abspath(os.path.join(cwd, file_path))
    real_path = os.path.realpath(abs_path)
    home = os.environ.get("HOME", "")
    pats = [p for p in (expand_glob(g, home) for g in globs) if p]
    if not any(fnmatch.fnmatchcase(c, p) for p in pats for c in (abs_path, real_path)):
        return None

    disk_text, ok = read_disk_text(abs_path)
    if not ok:
        return None
    is_new_file = disk_text is None
    before_text = disk_text or ""

    if tool == "Write":
        after_text = tin.get("content") if isinstance(tin.get("content"), str) else ""
        violations = _diff_sections(
            extract_protected_sections(before_text, sections),
            extract_protected_sections(after_text, sections),
            sections,
            is_new_file,
        )
    elif tool == "Edit":
        old = tin.get("old_string")
        old = old.replace("\r\n", "\n") if isinstance(old, str) else ""
        new_s = tin.get("new_string")
        new_s = new_s.replace("\r\n", "\n") if isinstance(new_s, str) else ""
        norm_disk = disk_text.replace("\r\n", "\n") if disk_text is not None else None
        replace_all = tin.get("replace_all") is True
        if old == "" and not norm_disk:
            after_text = new_s
            violations = _diff_sections(
                extract_protected_sections(before_text, sections),
                extract_protected_sections(after_text, sections),
                sections,
                is_new_file,
            )
        elif old and norm_disk is not None and old in norm_disk:
            after_text = (
                norm_disk.replace(old, new_s)
                if replace_all
                else norm_disk.replace(old, new_s, 1)
            )
            violations = _diff_sections(
                extract_protected_sections(before_text, sections),
                extract_protected_sections(after_text, sections),
                sections,
                is_new_file,
            )
        else:
            violations = [
                (name, "added") for name in _unmatched_added_sections(new_s, sections)
            ]
    else:
        edits = tin.get("edits") if isinstance(tin.get("edits"), list) else []
        pairs = [
            (e.get("old_string"), e.get("new_string"), e.get("replace_all") is True)
            for e in edits
            if isinstance(e, dict)
        ]
        running = disk_text.replace("\r\n", "\n") if disk_text is not None else None
        unmatched_added = set()
        for old, new_text, replace_all in pairs:
            old = old.replace("\r\n", "\n") if isinstance(old, str) else ""
            new_s = new_text.replace("\r\n", "\n") if isinstance(new_text, str) else ""
            if old and running is not None and old in running:
                running = (
                    running.replace(old, new_s)
                    if replace_all
                    else running.replace(old, new_s, 1)
                )
            elif not old and not running:
                running = new_s
            else:
                unmatched_added.update(_unmatched_added_sections(new_s, sections))
        diff_map = dict(
            _diff_sections(
                extract_protected_sections(before_text, sections),
                extract_protected_sections(running or "", sections),
                sections,
                is_new_file,
            )
        )
        violations = []
        for name in sections:
            if name in diff_map:
                violations.append((name, diff_map[name]))
            elif name in unmatched_added:
                violations.append((name, "added"))

    if not violations:
        return None
    return render(violations)


def main():
    try:
        msg = check(json.loads(sys.stdin.read()))
    except Exception:
        return 0
    if msg:
        sys.stderr.write(msg)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
