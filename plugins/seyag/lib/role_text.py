"""Text helpers shared by the claude-role verbs: the frontmatter `role:` reader, the (added|due)
tag finders and the filler-bullet test. bin/claude-role (--migrate, --lint) and lib/role_write.py
import them."""
import re

# Shared frontmatter `role:` helper for --migrate and write verbs, matching bin/claude-role's FIELD_AWK_LIB
# semantics: leading spaces/tabs allowed, double-quoted one-pass unescape (\\ \" \n \t \/),
# single-quoted '' -> ', else bare. Returns (idx, indent, role_val) (0-based idx within fm_lines)
# if non-empty after stripping trailing whitespace, else (None, None, "").
def _fm_unescape_dq(s):
    out, i, n = [], 0, len(s)
    esc = {"\\": "\\", '"': '"', "n": "\n", "t": "\t", "/": "/"}
    while i < n:
        c = s[i]
        if c == "\\" and i + 1 < n and s[i + 1] in esc:
            out.append(esc[s[i + 1]])
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)

def _fm_value(raw_val):
    raw_val = raw_val.rstrip(" \t")
    if len(raw_val) >= 2 and raw_val[0] == '"' and raw_val[-1] == '"':
        return _fm_unescape_dq(raw_val[1:-1])
    if len(raw_val) >= 2 and raw_val[0] == "'" and raw_val[-1] == "'":
        return raw_val[1:-1].replace("''", "'")
    return raw_val

def frontmatter_role_info(fm_lines):
    for idx, line in enumerate(fm_lines):
        s = line[:-1] if line.endswith("\r") else line
        m = re.match(r"^([ \t]*)role: *(.*)$", s)
        if m:
            val = _fm_value(m.group(2)).rstrip()
            if val:
                return idx, m.group(1), val
            return None, None, ""
    return None, None, ""

# bin/claude-role's is_role, on frontmatter lines: the first `syg_role:` value (indent allowed) is the
# bare `true`. A change to either parse must come to the other.
def is_marked(fm_lines):
    for line in fm_lines:
        s = line.rstrip("\r").lstrip(" \t")
        if s.startswith("syg_role:"):
            return re.sub(r"^[^:]*: *", "", s).rstrip(" \t") == "true"
    return False

# Shared (added|due) tag finders: a parenthetical is a tag only when whitespace then a digit follows
# the word (prose like "(due diligence)" is not). --lint and --need both read these, so they
# cannot drift. tag_prose_tokens also lists the text-only parentheticals that --need and --next name
# on stderr.
TAG_ADDED_FIND_RE = re.compile(r"\(added\s+\d[^)]*\)", re.IGNORECASE)
TAG_DUE_FIND_RE = re.compile(r"\(due\s+\d[^)]*\)", re.IGNORECASE)
# The trailing run of (added|due) tags on a bullet: what --lint, --need and the bullet comparison strip.
TAG_RUN_RE = re.compile(r"(\s*\((?:added|due) \d{4}-\d{2}-\d{2}\))+\s*$")
def tag_prose_tokens(text, word):
    """(word ...) parentheticals the tag finders do not take as tags: read as text. An unknown word raises KeyError."""
    strict = {"added": TAG_ADDED_FIND_RE, "due": TAG_DUE_FIND_RE}[word]
    loose = re.finditer(r"\(" + word + r"\b[^)]*\)", text, re.IGNORECASE)
    return [m.group(0) for m in loose if not strict.fullmatch(m.group(0))]


def is_filler(line):
    s = line.strip()
    if not s:
        return False
    if s.startswith("- "):
        s = s[2:].strip()
    s = re.sub(r"[_*()]", "", s).strip()
    s = s.rstrip(".").strip()
    return s.lower() in {"none", "nothing", "nothing open", "nothing pending", "-", "—"}

