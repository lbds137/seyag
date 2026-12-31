"""The writer behind the claude-role write verbs; it is a script, so importing it runs it."""
# The write verbs (--set, --stamp, --handoff, --need, --need-done, --note, --next) run it as
# `python3 -I -B role_write.py FILE STAMP CAP PAIRS...` (STAMP is the clock as `YYYY-MM-DD HH:MM`,
# CAP the session-start limit, PAIRS `key=value`).
#
# It reads CR_HANDOFF, CR_HAS_NEED, CR_NEED, CR_HAS_DECK, CR_HAS_DUE, CR_DUE, CR_HAS_NEED_DONE,
# CR_NEED_DONE, CR_HAS_NOTE, CR_NOTE, CR_HAS_NEXT, CR_NEXT, CR_HAS_STAMP, CR_HEAD, CR_LIB,
# CR_CLOCK_LIB, CR_NEEDS_SEC, CR_INPERSON_SEC and CR_CREATE, plus SYG_ROLE_NOW_EPOCH,
# SYG_ROLE_NOTE_MAX_AGE_DAYS, SYG_ROLE_SOFT_TARGET and SYG_CLOCK_STAMP_PATHS_FILE.
import atexit, contextlib, datetime, json, os, re, shlex, subprocess, sys, time
sys.path.insert(0, os.environ["CR_LIB"])
from next_due import due_lines, fence_scan, ITEM_MARKER
from role_lock import role_lock
from role_text import (TAG_ADDED_FIND_RE, TAG_DUE_FIND_RE, TAG_RUN_RE, frontmatter_role_info,
                       is_filler, is_marked, tag_prose_tokens)

def die2(msg):
    sys.stderr.write(msg + "\n")
    sys.exit(2)

path, stamp, cap, pairs = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4:]
handoff_path = os.environ.get("CR_HANDOFF", "")
has_need = os.environ.get("CR_HAS_NEED") == "1"
need_text = os.environ.get("CR_NEED", "")
has_deck = os.environ.get("CR_HAS_DECK") == "1"
has_due = os.environ.get("CR_HAS_DUE") == "1"
due_date = os.environ.get("CR_DUE", "")
has_need_done = os.environ.get("CR_HAS_NEED_DONE") == "1"
need_done_match = os.environ.get("CR_NEED_DONE", "")
has_note = os.environ.get("CR_HAS_NOTE") == "1"
note_text = os.environ.get("CR_NOTE", "")
has_next = os.environ.get("CR_HAS_NEXT") == "1"
has_stamp = os.environ.get("CR_HAS_STAMP") == "1"
next_text = os.environ.get("CR_NEXT", "")
head = os.environ.get("CR_HEAD", "")
needs_hdr = "## " + os.environ["CR_NEEDS_SEC"]
inperson_hdr = "## " + os.environ["CR_INPERSON_SEC"]

need_has_added = False
if has_need:
    if not need_text or any(c in need_text for c in "\n\r\x0b\x0c\u0085\u2028\u2029"):
        die2("claude-role --need: TEXT must be one non-empty line")
    if need_text.startswith("- "):
        need_text = need_text[2:]
    if not need_text.strip():
        die2("claude-role --need: TEXT must not be empty")
    added_ms = list(TAG_ADDED_FIND_RE.finditer(need_text))
    due_ms = list(TAG_DUE_FIND_RE.finditer(need_text))
    if len(added_ms) > 1:
        die2("claude-role --need: TEXT contains duplicate (added ...) tags")
    if len(due_ms) > 1:
        die2("claude-role --need: TEXT contains duplicate (due ...) tags")
    if due_ms and has_due:
        die2("claude-role --need: TEXT already contains a (due ...) tag; cannot combine with --due")
    if added_ms:
        m = added_ms[0]
        am = re.fullmatch(r"\(added (\d{4}-\d{2}-\d{2})\)", m.group(0))
        if not am:
            die2(f"claude-role --need: malformed (added ...) tag '{m.group(0)}' (use trailing (added YYYY-MM-DD))")
        try:
            datetime.date.fromisoformat(am.group(1))
        except ValueError:
            die2(f"claude-role --need: '{am.group(1)}' in {m.group(0)} is not a calendar date")
        after = need_text[m.end():].strip()
        if after and not re.fullmatch(r"\(due \d{4}-\d{2}-\d{2}\)", after):
            die2(f"claude-role --need: trailing text after {m.group(0)} is not allowed")
        if has_due:
            die2("claude-role --need: TEXT already ends in (added YYYY-MM-DD); cannot combine with --due")
        need_has_added = True
    if due_ms:
        m = due_ms[0]
        dm = re.fullmatch(r"\(due (\d{4}-\d{2}-\d{2})\)", m.group(0))
        if not dm:
            die2(f"claude-role --need: malformed (due ...) tag '{m.group(0)}' (use --due YYYY-MM-DD)")
        try:
            datetime.date.fromisoformat(dm.group(1))
        except ValueError:
            die2(f"claude-role --need: '{dm.group(1)}' in {m.group(0)} is not a calendar date")
        after = need_text[m.end():].strip()
        if after and not re.fullmatch(r"\(added \d{4}-\d{2}-\d{2}\)", after):
            die2(f"claude-role --need: misplaced {m.group(0)} tag (use --due YYYY-MM-DD)")
    bare_need = TAG_RUN_RE.sub("", need_text).strip()
    if not bare_need:
        die2("claude-role --need: TEXT has an empty description")
    if is_filler(bare_need):
        die2("claude-role --need: TEXT is a placeholder, not an actionable item")
    if bare_need.startswith("—"):
        die2("claude-role --need: TEXT is missing the description before '—'")
    if re.search(r"(?:^|\s)—\s*$", bare_need):
        die2("claude-role --need: TEXT has a trailing '—' with no unblocks clause")

if has_due and has_need:
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", due_date):
        die2(f"claude-role --need: invalid --due date '{due_date}' (use YYYY-MM-DD)")
    try:
        datetime.date.fromisoformat(due_date)
    except ValueError:
        die2(f"claude-role --need: '{due_date}' is not a calendar date")

if has_need_done:
    if not need_done_match or "\n" in need_done_match or "\r" in need_done_match:
        die2("claude-role --need-done: MATCH must be one non-empty line")

if has_note:
    if not note_text or "\n" in note_text or "\r" in note_text:
        die2("claude-role --note: TEXT must be one non-empty line")

if has_next:
    if not next_text or "\n" in next_text or "\r" in next_text:
        die2("claude-role --next: TEXT must be one non-empty line")
    if next_text.startswith("- "):
        next_text = next_text[2:]
    if not next_text.strip():
        die2("claude-role --next: TEXT must not be empty")
    if TAG_DUE_FIND_RE.search(next_text):
        die2("claude-role --next: TEXT already contains a (due ...) tag (use --due instead)")
    if has_due:
        dm = re.fullmatch(r"(\d{4}-\d{2}-\d{2})(?: (\d{2}):(\d{2}))?", due_date)
        if not dm:
            die2(f"claude-role --next: invalid --due '{due_date}' (use YYYY-MM-DD or 'YYYY-MM-DD HH:MM')")
        try:
            datetime.date.fromisoformat(dm.group(1))
        except ValueError:
            die2(f"claude-role --next: '{dm.group(1)}' is not a calendar date")
        if dm.group(2) is not None and not (0 <= int(dm.group(2)) <= 23 and 0 <= int(dm.group(3)) <= 59):
            die2(f"claude-role --next: invalid --due time '{dm.group(2)}:{dm.group(3)}' (use 00:00..23:59)")

if not os.path.isfile(path):
    sys.exit(f"claude-role --set: no role file at {path}")
if handoff_path and not os.path.isfile(handoff_path):
    sys.exit(f"claude-role --set: no handoff file at {handoff_path}")

# Hold an exclusive advisory lock across read, archive and replace so concurrent writers never lose
# an update; atexit releases it on every early sys.exit/die2 path. `stamp` is captured before the
# lock wait (minute resolution; accepted).
_lock_stack = contextlib.ExitStack()
try:
    _lock_stack.enter_context(role_lock(path))
except OSError as exc:
    sys.exit(f"claude-role --set: cannot lock {path}: {exc}")
atexit.register(_lock_stack.close)

try:
    raw = open(path, encoding="utf-8").read()
except UnicodeDecodeError:
    sys.exit(f"claude-role --set: {path} is not UTF-8; fix its encoding first")
lines = raw.split("\n")
if not lines or lines[0] != "---" or "---" not in lines[1:]:
    sys.exit(f"claude-role --set: {path} has no leading --- frontmatter block")
end = lines.index("---", 1)
# Only a marked file is a role: a write to any other one (a notes file beside the roles) would make
# it one. --create marks it, and needs the `role:` the read verbs need too.
if not is_marked(lines[1:end]):
    if os.environ.get("CR_CREATE") != "1":
        sys.exit(f"claude-role: refused, nothing written: {path} is not marked as a role file (no `syg_role: true` "
                 "in its frontmatter). If it is a role file, add --create to this command, or run "
                 f"claude-role --migrate --file {shlex.quote(path)}")
    if not frontmatter_role_info(lines[1:end])[2]:
        sys.exit(f"claude-role: refused, nothing written: --create cannot mark {path}: its frontmatter has no role: value")
values = dict(p.split("=", 1) for p in pairs)
# A status that leads with today's date and a guessed clock time later than now misleads every
# reader of the board; `updated` already carries the real time.
# The date may be YYYY-MM-DD or the short MM-DD every role file uses.
now_min = int(stamp[11:13]) * 60 + int(stamp[14:16])

def future_today(date, hh, mm):
    return date in (stamp[:10], stamp[5:10]) and int(hh) * 60 + int(mm) > now_min + 2

m = re.match(r"\s*((?:\d{4}-)?\d{2}-\d{2})\s+~?(\d{1,2}):(\d{2})\b", values.get("status", ""))
if m and future_today(*m.groups()):
    sys.exit(f"claude-role --set: status starts with {m.group(1)} {m.group(2)}:{m.group(3)}, "
             f"but it's {stamp[11:]} now (run `date`); `updated` is stamped for you, so "
             "the status needn't carry a time at all")

def body_scan(cur_lines=None):
    src = lines if cur_lines is None else cur_lines
    return fence_scan((i, src[i]) for i in range(end + 1, len(src)))

# Only writes that find a section need this; a park must still get through. --stamp needs it too:
# its derivation reads sections, so an unclosed fence would surface as a misleading "no Next
# bullet" instead of the real cause.
if (handoff_path or has_need or has_need_done or has_note or has_next or has_stamp) and body_scan()[2]:
    sys.exit(f"claude-role --set: {path} has an unclosed code fence, which would hide its later sections; close it first")

final = 0
while len(lines) > end + 1 and lines[-1] == "":
    lines.pop()
    final += 1

is_handoff = re.compile(r"## Handoff(\s|\(|$)").match
# Exactly `## Next` (trailing blanks allowed), the heading --json/--board read; `## Next steps` is another section.
is_next = re.compile(r"## Next[ \t]*$").match

# --stamp: the status text is derived from the file's first `## Next` item (a "- ", "* " or
# "N. " line at column 0) — the item marker and padding
# stripped both ends, a trailing "(added YYYY-MM-DD)" tag dropped (bookkeeping, not status content;
# a (due …) suffix stays), otherwise verbatim (bold markers stay), cut at 120 chars on a whitespace
# boundary with `…` appended — so a checkpoint never hand-composes a status. Derived
# before this call's own section edits: it reports the file as it stands on disk. A bullet that
# carries a future clock time (e.g. tonight's call as the live task) stays a valid status
# DELIBERATELY: the future-time guard above only covers hand-set statuses, and a Next item's
# due time is legitimate content, not a mistaken timestamp.
ADDED_TAG_RE = re.compile(r"\s*\(added \d{4}-\d{2}-\d{2}\)\s*$")
# The item markers --stamp reads: "- ", "* ", "N. " and "N) " at column 0 (blanks needed after), from
# next_due.py's ITEM_MARKER, the one definition the due-time parser shares.
NEXT_ITEM_RE = re.compile(ITEM_MARKER)
# A divider line (three or more of one `*`, `-` or `_`, blanks allowed between) is not a status.
DIVIDER_RE = re.compile(r"(\*|-|_)(?:[ \t]*\1){2,}")
stamp_text = ""
if has_stamp:
    heads0, unfenced0, _, _ = body_scan()
    nxt0 = [i for i in heads0 if is_next(lines[i])]
    derived = None
    if nxt0:
        start = nxt0[0]
        stop = next((i for i in heads0 if i > start), len(lines))
        for i in range(start + 1, stop):
            m = NEXT_ITEM_RE.match(lines[i])
            if i not in unfenced0 or m is None or DIVIDER_RE.fullmatch(lines[i].strip()):
                continue
            candidate = lines[i][m.end():].strip()
            if not candidate or is_filler("- " + candidate):
                continue
            derived = candidate
            break
    if derived is None:
        sys.exit("claude-role --stamp: no Next bullet to derive status from; use claude-role --set status=…")
    derived = ADDED_TAG_RE.sub("", derived).rstrip()
    if len(derived) > 120:
        # Not `head`: that name is the module-global CR_HEAD preamble that rendered_u16()
        # prepends — clobbering it would corrupt every size check below.
        cut = derived[:120]
        if not derived[120].isspace():
            boundary = next((j for j in range(len(cut) - 1, -1, -1) if cut[j].isspace()), None)
            if boundary is not None:
                cut = cut[:boundary]
        derived = cut.rstrip() + "…"
    stamp_text = derived
    values["status"] = derived

# --handoff FILE: FILE replaces the `## Handoff` section, from its heading to the next `## `
# heading; with none, it goes in before the exact `## Next` heading (else last). FILE may
# start with its own `## Handoff` heading; without one, the heading is added (a first line that
# is another heading, or a near-miss such as `##Handoff`, is refused). Headings
# inside fenced code blocks don't count; the file's trailing newlines are kept as they were.
if handoff_path:
    new = open(handoff_path, encoding="utf-8").read().rstrip("\n").split("\n")
    # Leading blank lines are dropped, so a file that opens blank then `## Handoff` keeps its heading.
    while len(new) > 1 and not new[0].strip():
        new.pop(0)
    # Line-leading stamps only (the heading's parenthetical, a `- **MM-DD HH:MM` bullet): dated today
    # and later than now, they're guessed. A dated schedule mid-line ("opens 11-11 06:43") is fine.
    # Lines inside code fences are examples, not stamps.
    _, new_unfenced, _, _ = fence_scan(enumerate(new))
    for k, l in enumerate(new):
        if k not in new_unfenced:
            continue
        sm = (re.match(r"## Handoff\s*\([^)]*?((?:\d{4}-)?\d{2}-\d{2})\s+~?(\d{1,2}):(\d{2})\b", l)
              or re.match(r"- \*\*((?:\d{4}-)?\d{2}-\d{2})\s+~?(\d{1,2}):(\d{2})\b", l))
        if sm and future_today(*sm.groups()):
            sys.exit(f"claude-role --set: {handoff_path} stamps {sm.group(1)} {sm.group(2)}:{sm.group(3)}, "
                     f"but it's {stamp[11:]} now (run `date`): {l[:80]} (a line-leading stamp records "
                     "when something happened; write a future schedule mid-line instead)")
    if not is_handoff(new[0]):
        # A markdown heading, or a Handoff near-miss such as `##Handoff`; `#649 merged` is prose.
        if re.match(r" {0,3}#{1,6}(\s|$)", new[0]) or re.match(r" {0,3}#{2,}\s*handoff\b", new[0], re.I):
            sys.exit(f"claude-role --set: {handoff_path} must start with a `## Handoff` heading "
                     f"(its first line is `{new[0][:60]}`)")
        new = ["## Handoff", ""] + new
    if any(l.startswith("## ") for l in new[1:]):
        sys.exit(f"claude-role --set: {handoff_path} holds a second `## ` section; the handoff is one section")
    if fence_scan(enumerate(new))[2]:
        sys.exit(f"claude-role --set: {handoff_path} has an unclosed code fence, which would hide later sections; close it first")
    heads, _, _, _ = body_scan()
    hand = [i for i in heads if is_handoff(lines[i])]
    if len(hand) > 1:
        sys.exit(f"claude-role --set: {path} has {len(hand)} Handoff sections; merge them by hand first")
    if hand:
        start = hand[0]
        stop = next((i for i in heads if i > start), len(lines))
    else:
        start = stop = next((i for i in heads if is_next(lines[i])), len(lines))
        if start < len(lines) and lines[start - 1] != "":
            new = [""] + new   # never fuse `## Handoff` with the previous section's last line
    if stop < len(lines):
        new = new + [""]
    elif start == len(lines) and lines[-1] != "":
        new = [""] + new
    lines[start:stop] = new

if has_next:
    heads, _, _, _ = body_scan()
    nxt = [i for i in heads if is_next(lines[i])]
    next_line = f"- {next_text} (due {due_date})" if has_due else f"- {next_text}"
    if nxt:
        start = nxt[0]
        stop = next((i for i in heads if i > start), len(lines))
        last_nb = max(i for i in range(start, stop) if lines[i].strip())
        lines.insert(last_nb + 1, next_line)
    else:
        pos = next(
            (i for i in heads if lines[i].rstrip(" \t") == needs_hdr),
            next((i for i in heads if lines[i].rstrip(" \t") == inperson_hdr), len(lines)),
        )
        new_sec = ["## Next", next_line]
        if pos < len(lines):
            new_sec = new_sec + [""]
            if lines[pos - 1] != "":
                new_sec = [""] + new_sec
        elif pos == len(lines) and lines[-1] != "":
            new_sec = [""] + new_sec
        lines[pos:pos] = new_sec

if has_note:
    heads, _, _, _ = body_scan()
    hand = [i for i in heads if is_handoff(lines[i])]
    if len(hand) > 1:
        sys.exit(f"claude-role --note: {path} has {len(hand)} Handoff sections; merge them by hand first")
    note_line = f"- **{stamp[5:]}:** {note_text}"
    if hand:
        start = hand[0]
        stop = next((i for i in heads if i > start), len(lines))
        last_nb = max(i for i in range(start, stop) if lines[i].strip())
        lines.insert(last_nb + 1, note_line)
    else:
        pos = next((i for i in heads if is_next(lines[i])), len(lines))
        new_sec = ["## Handoff", note_line]
        if pos < len(lines):
            new_sec = new_sec + [""]
            if lines[pos - 1] != "":
                new_sec = [""] + new_sec
        elif pos == len(lines) and lines[-1] != "":
            new_sec = [""] + new_sec
        lines[pos:pos] = new_sec

def bare_bullet(line):
    s = line.strip()
    if s.startswith("- "):
        s = s[2:]
    return TAG_RUN_RE.sub("", s).strip()

out_msgs = []
need_added = False
if has_need:
    if need_has_added:
        bullet = f"- {need_text.rstrip()}"
    elif has_due:
        bullet = f"- {need_text} (due {due_date}) (added {stamp[:10]})"
    else:
        bullet = f"- {need_text} (added {stamp[:10]})"
    target_hdr = inperson_hdr if has_deck else needs_hdr
    heads, unfenced, _, _ = body_scan()
    sec_hits = [i for i in heads if lines[i].rstrip(" \t") == target_hdr]
    if sec_hits:
        start = sec_hits[0]
        stop = next((i for i in heads if i > start), len(lines))
        existing = next(
            (lines[i] for i in range(start + 1, stop)
             if i in unfenced and lines[i].startswith("- ") and not is_filler(lines[i])
             and bare_bullet(lines[i]) == bare_bullet(bullet)),
            None,
        )
        if existing is not None:
            out_msgs.append(f"already there: {existing}")
        else:
            for i in [i for i in range(stop - 1, start, -1) if i in unfenced and is_filler(lines[i])]:
                del lines[i]
                stop -= 1
                # The filler's own leading blank goes too, or the section keeps a doubled one.
                if i - 1 > start and not lines[i - 1].strip() and (i >= stop or not lines[i].strip()):
                    del lines[i - 1]
                    stop -= 1
            last_nb = max(i for i in range(start, stop) if lines[i].strip())
            lines.insert(last_nb + 1, bullet)
            need_added = True
    else:
        if has_deck:
            pos = len(lines)
        else:
            pos = next((i for i in heads if lines[i].rstrip(" \t") == inperson_hdr), len(lines))
        new_sec = [target_hdr, bullet]
        if pos < len(lines):
            new_sec = new_sec + [""]
            if lines[pos - 1] != "":
                new_sec = [""] + new_sec
        elif pos == len(lines) and lines[-1] != "":
            new_sec = [""] + new_sec
        lines[pos:pos] = new_sec
        need_added = True

if has_need_done:
    heads, unfenced, _, _ = body_scan()
    candidates = []
    for sec_hdr in (needs_hdr, inperson_hdr):
        for start in (i for i in heads if lines[i].rstrip(" \t") == sec_hdr):
            stop = next((i for i in heads if i > start), len(lines))
            for i in range(start + 1, stop):
                if i in unfenced and lines[i].startswith("- ") and not is_filler(lines[i]):
                    candidates.append((i, stop))
    q = need_done_match.lower()
    hits = [(i, stop) for i, stop in candidates if q in lines[i].lower()]
    if len(hits) != 1:
        shown = [lines[i] for i, _ in (hits if hits else candidates)]
        listing = "\n".join(f"  {b}" for b in shown) if shown else "  (none)"
        label = f"{len(hits)} bullets match" if hits else "no bullet matches"
        sys.exit(f"claude-role --need-done: {label} {need_done_match!r}; candidates:\n{listing}")
    idx, stop = hits[0]
    del_end = idx + 1
    while del_end < stop and lines[del_end][:1] in (" ", "\t") and lines[del_end].strip():
        del_end += 1
    out_msgs.append(f"removed: {lines[idx]}")
    del lines[idx:del_end]

lines += [""] * final

if "status" in values or "holds" in values or (has_need and need_added) or has_need_done or has_note or has_next:
    values["updated"] = stamp
if "status" in values:
    values["status_at"] = stamp   # status age, apart from updated: every status= write, same text too

if "week-exempt" in values and values["week-exempt"] in ("", "false"):
    for j in [i for i in range(end - 1, 0, -1) if re.match(r"^(\s*)week-exempt:", lines[i])]:
        del lines[j]
        end -= 1
    values.pop("week-exempt")

def quote(key, value):
    # `updated` and `status_at` stay bare, matching every existing role file; `week-exempt` and
    # `syg_role` are bare YAML booleans (consumers grep the literal or strict-parse the boolean;
    # `"true"` as a string fails both); free text is quoted.
    return value if key in ("updated", "status_at", "week-exempt", "syg_role") else json.dumps(value, ensure_ascii=False)

_, role_indent, role_val = frontmatter_role_info(lines[1:end])
if role_val:
    values["syg_role"] = "true"

def u16(s):
    return len(s.encode("utf-8", "surrogateescape").decode("utf-8", "replace").encode("utf-16-le")) // 2   # as the hook measures: replace bad bytes

# Indent of the role fields: that of the `role:` line, else top level.
indent = role_indent if role_indent is not None else next(
    (m.group(1) for l in lines[1:end] if (m := re.match(r"^(\s*)role:", l))), ""
)
# Tool-managed stamp overhead (inserting updated/status_at, or inserting/normalizing syg_role)
# is not user growth.
stamp_growth = 0
for key, value in values.items():
    pat = re.compile(r"^(\s*)" + re.escape(key) + r":")
    hits = [i for i in range(1, end) if pat.match(lines[i])]
    old_syg_u16 = sum(u16(lines[i]) + 1 for i in hits) if key == "syg_role" else 0
    new_line = indent + key + ": " + quote(key, value)
    keep = next((i for i in hits if pat.match(lines[i]).group(1) == indent), None)
    if keep is not None:
        # Keep the hit at the role fields' indent; a duplicate at another indent (e.g. a stray
        # top-level line from a botched hand edit inside a nested block) is dropped.
        lines[keep] = new_line
        for j in sorted((i for i in hits if i != keep), reverse=True):
            del lines[j]
            end -= 1
    else:
        if hits:
            # No hit at the role fields' indent — all hits are strays at another indent (e.g. a
            # top-level line from a botched hand edit above a nested block): drop them all,
            # then take the normal insert path rather than rewriting hits[0] in place.
            for j in sorted(hits, reverse=True):
                del lines[j]
                end -= 1
        if key == "syg_role":
            role_rel_idx = frontmatter_role_info(lines[1:end])[0]
            lines.insert(1 + role_rel_idx + 1, new_line)
        else:
            lines.insert(end, new_line)
        end += 1
        if key in ("updated", "status_at") and not hits:
            stamp_growth += u16(new_line) + 1
    if key == "syg_role":
        stamp_growth += max(0, (u16(new_line) + 1) - old_syg_u16)

now_ep = int(os.environ["SYG_ROLE_NOW_EPOCH"]) if os.environ.get("SYG_ROLE_NOW_EPOCH") else int(time.time())

raw_max_age = os.environ.get("SYG_ROLE_NOTE_MAX_AGE_DAYS")
if raw_max_age is None:
    max_age_days = 7
elif raw_max_age == "":
    max_age_days = 0
elif re.fullmatch(r"[0-9]{1,9}", raw_max_age):
    max_age_days = int(raw_max_age)
else:
    preview = raw_max_age if len(raw_max_age) <= 40 else raw_max_age[:40] + "..."
    sys.stderr.write(
        f"claude-role: invalid SYG_ROLE_NOTE_MAX_AGE_DAYS {preview!r}; using default 7\n"
    )
    max_age_days = 7

# SYG_ROLE_SOFT_TARGET: soft render target (same digits-only + warn shape). Disabled (0) when
# unset, empty, `0` (silently) or invalid; a digits-only value at or above the hard cap warns
# once naming the value and the cap, then disables for this invocation.
raw_soft = os.environ.get("SYG_ROLE_SOFT_TARGET")
soft_target = 0
if raw_soft is not None and raw_soft != "":
    if re.fullmatch(r"[0-9]{1,9}", raw_soft):
        t = int(raw_soft)
        if t == 0:
            pass
        elif t < cap:
            soft_target = t
        else:
            sys.stderr.write(
                f"claude-role: invalid SYG_ROLE_SOFT_TARGET {raw_soft}; "
                f"at or above the {cap}-char hard cap, disabled\n"
            )
    else:
        preview = raw_soft if len(raw_soft) <= 40 else raw_soft[:40] + "..."
        sys.stderr.write(
            f"claude-role: invalid SYG_ROLE_SOFT_TARGET {preview!r}; disabled\n"
        )

def rendered_u16(s):   # what the hook renders: the head, the "Due now" block, then the file
    return u16(head + due_lines(s, now_ep) + s)

text = "\n".join(lines)
old_size = rendered_u16(raw)
new_size = rendered_u16(text)
guarded = bool({"status", "holds"} & values.keys() or handoff_path or has_need or has_note or has_next)
NOTE_RE = re.compile(
    r"^- (?:\*\*)?(?:(?:(\d{4})-)?(\d{2})-(\d{2}) ~?)?(\d{2}):(\d{2})(?(2)(?!\d)|:)"
)   # bold/plain; a leading YYYY-MM-DD/MM-DD date, then the time however the text goes on (no digit after it), or a bare HH:MM: that needs its colon; document order is age order (the tool appends) — never sort by the stamp

def parse_note_dt(m, now_dt):
    if m.group(2) is None:
        return None
    yr = int(m.group(1)) if m.group(1) else None
    mo, day, hh, mm = int(m.group(2)), int(m.group(3)), int(m.group(4)), int(m.group(5))
    if yr is not None:
        try:
            return datetime.datetime(yr, mo, day, hh, mm)
        except ValueError:
            return None
    limit = now_dt + datetime.timedelta(days=1)
    # A yearless MM-DD stamp resolves to the LATEST year (searched newest-first) whose date+time
    # is <= tomorrow, so one dated within the year AHEAD reads as ~1 year old, never future;
    # write YYYY-MM-DD when the year matters.
    for y in range(now_dt.year + 1, max(0, now_dt.year - 9), -1):
        try:
            dt = datetime.datetime(y, mo, day, hh, mm)
        except ValueError:
            continue
        if dt <= limit:
            return dt
    return None

def handoff_notes(cur_lines):
    heads, unfenced, unclosed, fence_ends = body_scan(cur_lines)
    if unclosed:
        return []
    hand = [i for i in heads if is_handoff(cur_lines[i])]
    if len(hand) != 1:
        return []
    h_start = hand[0]
    h_stop = next((i for i in heads if i > h_start), len(cur_lines))
    notes = []
    i = h_start + 1
    while i < h_stop:
        if i in unfenced and NOTE_RE.match(cur_lines[i]):
            j = i + 1
            while j < h_stop:
                if j in fence_ends:
                    # Indented fence opening inside this note: consume exactly THIS fenced block
                    # (opening fence, body incl. blank lines, closing fence). An immediately adjacent
                    # 0-space top-level fence is checked on the next iteration and stops the note.
                    if cur_lines[j][:1] in (" ", "\t"):
                        j = fence_ends[j]
                        continue
                    break
                if j not in unfenced:
                    break
                if cur_lines[j][:1] in (" ", "\t") and cur_lines[j].strip():
                    j += 1
                    continue
                if not cur_lines[j].strip():
                    # Consume blank line(s) only when followed by an indented continuation (text or indented fence).
                    k = j
                    while k < h_stop and not cur_lines[k].strip():
                        k += 1
                    if k < h_stop and cur_lines[k][:1] in (" ", "\t"):
                        j = k
                        continue
                break
            notes.append((i, j))
            i = j
        else:
            i += 1
    # Never move the note this call adds (--note inserts it last; compare the line, don't assume).
    if has_note and notes and cur_lines[notes[-1][0]] == note_line:
        notes = notes[:-1]
    return notes

def largest_sections_str():
    heads, _, _, _ = body_scan()
    secs = []
    for idx, start in enumerate(heads):
        stop = heads[idx + 1] if idx + 1 < len(heads) else len(lines)
        name = lines[start][3:].strip()
        sec_text = "\n".join(lines[start:stop]).rstrip("\n")
        secs.append((name, u16(sec_text)))
    return ", ".join(f"{n} {sz}" for n, sz in sorted(secs, key=lambda x: -x[1])[:3])

def drop_notes(cur_lines, spans):
    """cur_lines without the (start, stop) spans, ascending. A run of blank lines left where a note
    stood becomes one blank line. The spans are unfenced, so the blank lines beside one are too."""
    kept, seams, prev = [], [], 0
    for s_i, e_i in spans:
        kept.extend(cur_lines[prev:s_i])
        seams.append(len(kept))
        prev = e_i
    kept.extend(cur_lines[prev:])
    limit = len(kept) - final   # the last `final` entries are the file's trailing newlines
    done = len(kept) + 1
    for seam in reversed(seams):   # bottom-up, so a deletion shifts no seam still to come
        if seam >= done:
            continue   # inside the run just collapsed
        lo = hi = seam
        while lo > 0 and not kept[lo - 1].strip():
            lo -= 1
        while hi < limit and not kept[hi].strip():
            hi += 1
        if hi - lo > 1:
            del kept[lo + 1:hi]
            limit -= hi - lo - 1
        done = lo
    return kept

base = os.path.basename(path)
stem = base[:-3] if base.endswith(".md") else base
# The archive's file name follows the write's own clock (`stamp`), while note age follows the
# SYG_ROLE_NOW_EPOCH seam.
arch_base = f"{stem}-handoff-archive-{stamp[:10]}.md"
arch_path = os.path.join(os.path.dirname(path), "archive", arch_base)
arch_blocks = []

if max_age_days > 0 and not handoff_path and (guarded or has_need_done):
    now_dt = datetime.datetime.fromtimestamp(now_ep)
    cutoff = datetime.timedelta(days=max_age_days)
    aged_spans = []
    for s_i, e_i in handoff_notes(lines):
        m = NOTE_RE.match(lines[s_i])
        dt = parse_note_dt(m, now_dt) if m else None
        if dt is not None and now_dt - dt > cutoff:
            aged_spans.append((s_i, e_i))
    if aged_spans:
        aged_lines = []
        for s_i, e_i in aged_spans:
            aged_lines.extend(lines[s_i:e_i])
        lines = drop_notes(lines, aged_spans)
        text = "\n".join(lines)
        new_size = rendered_u16(text)
        aged_count = len(aged_spans)
        arch_blocks.append((
            f"## Moved by claude-role {stamp} (Handoff notes older than {max_age_days}d, verbatim)",
            aged_lines,
        ))
        out_msgs.append(
            f"archived {aged_count} Handoff {'note' if aged_count == 1 else 'notes'} "
            f"older than {max_age_days}d to archive/{arch_base}"
        )

# The growth half of the hard-cap predicate, captured BEFORE the soft trim: the soft path
# shrinks new_size, and recomputing growth after it would let an already-over-cap file whose
# notes cannot reach the cap land silently above the cap (the refusal would skip on a
# non-growing post-soft size) instead of refusing as it does with the knob disabled.
hard_growth = guarded and new_size > old_size + stamp_growth

def trim_oldest(cur_lines, target, require_fit=False, keep_newest=False):
    notes = handoff_notes(cur_lines)
    if keep_newest:
        notes = notes[:-1]   # document order is age order; a note this write adds is already left out
    if not notes:
        return None
    moved_lines = []
    moved_count = 0
    cand_text = ""
    cand_size = 0
    for s_i, e_i in notes:
        moved_lines.extend(cur_lines[s_i:e_i])
        moved_count += 1
        cand_lines = drop_notes(cur_lines, notes[:moved_count])
        cand_text = "\n".join(cand_lines)
        cand_size = rendered_u16(cand_text)
        if cand_size <= target:
            return cand_lines, cand_text, cand_size, moved_lines, moved_count
    if require_fit:
        return None
    return cand_lines, cand_text, cand_size, moved_lines, moved_count

# Soft target (SYG_ROLE_SOFT_TARGET): same guarded-write trigger as the hard cap (growth-guarded,
# never --handoff FILE), but the trim aims at the target and is best-effort — when the notes run
# out above it the write still lands (the warning below), instead of refusing.
soft_over = False
if soft_target and hard_growth and new_size > soft_target and not handoff_path:
    soft_over = True
    # The newest stamped note already in the file stays, under a --note write too.
    trimmed = trim_oldest(lines, soft_target, require_fit=False, keep_newest=True)
    if trimmed is not None:
        lines, text, new_size, moved_lines, moved_count = trimmed
        arch_blocks.append((
            f"## Moved by claude-role {stamp} (oldest Handoff notes, verbatim, toward the soft target {soft_target})",
            moved_lines,
        ))
        out_msgs.append(f"archived {moved_count} oldest Handoff notes to archive/{arch_base}")

if hard_growth and new_size > cap and not handoff_path:
    trimmed = trim_oldest(lines, cap, require_fit=True)
    if trimmed is not None:
        lines, text, new_size, moved_lines, moved_count = trimmed
        arch_blocks.append((
            f"## Moved by claude-role {stamp} (oldest Handoff notes, verbatim, to fit the 10000 cap)",
            moved_lines,
        ))
        out_msgs.append(f"archived {moved_count} oldest Handoff notes to archive/{arch_base}")

if hard_growth and new_size > cap:
    top = largest_sections_str()
    sys.exit(
        f"claude-role: refused, nothing written: {os.path.basename(path)} would render "
        f"{new_size}/{cap} chars at session start (over by {new_size - cap}). "
        f"Fixed text before the file: {u16(head)}. "
        f"Largest sections: {top}. Trim one (rewrite Handoff, don't append), then rerun."
    )

# clock-stamp-guard's checker judges the stamps this write adds (it reads the role file on disk as the
# old text, and is inert unless its paths file matches). Fails open: no lib, no python3, a timeout or
# an OSError proceeds with the write; only the checker's exit 2 refuses.
def clock_stamp_refusal(file_path, new_text):
    lib = os.environ.get("CR_CLOCK_LIB", "")
    if not lib or not os.path.isfile(lib):
        return None
    cfg = os.environ.get("SYG_CLOCK_STAMP_PATHS_FILE") or os.path.join(
        os.environ.get("XDG_CONFIG_HOME") or f"{os.environ.get('HOME', '')}/.config",
        "seyag", "clock-stamp-paths")
    abs_path = os.path.abspath(file_path)
    payload = {"tool_name": "Write", "cwd": os.path.dirname(abs_path),
               "tool_input": {"file_path": abs_path, "content": new_text}}
    try:
        # json.dumps escapes lone surrogates, so the encode cannot fail. A line with bytes that are not
        # UTF-8 reads differently in the checker's own read of the disk, so it is judged as added.
        res = subprocess.run([sys.executable or "python3", "-I", "-B", lib], input=json.dumps(payload).encode("utf-8"),
                             capture_output=True, timeout=10,
                             env=dict(os.environ, SYG_CLOCK_STAMP_PATHS_FILE=cfg))
    except (OSError, subprocess.SubprocessError):
        return None
    if res.returncode != 2:
        return None
    return res.stderr.decode("utf-8", "replace").strip()

if text != raw:
    # The checker judges the note's own text as a bullet, not claude-role's `**MM-DD HH:MM:**` prefix
    # (that stamp is the clock's own, and the checker reads a line's leading stamp only). This rewrites
    # the checker's input alone; the file is still written from `text`.
    judged = text
    if has_note:
        judged_lines = text.split("\n")
        # The added note is the LAST line equal to it: an older identical one can stand above.
        for i in range(len(judged_lines) - 1, -1, -1):
            if judged_lines[i] == note_line:
                judged_lines[i] = "- " + note_text
                break
        judged = "\n".join(judged_lines)
    refusal = clock_stamp_refusal(path, judged)
    if refusal:
        die2("claude-role: refused, nothing written: " + refusal)

# The soft path ran, the write lands (<= cap), but the render is still above the target: one warning.
if soft_over and new_size > soft_target and new_size <= cap:
    reason = ("only the newest stamped Handoff note is left, and it stays" if handoff_notes(lines)
              else "no archivable stamped Handoff notes")
    sys.stderr.write(
        f"claude-role: warning: {os.path.basename(path)} still renders {new_size}/{cap}, "
        f"above soft target {soft_target} ({reason})\n"
    )

# Text-only (due|added) parentheticals are accepted as prose; name each on stderr. This sits after
# every refusal (the hard cap included), so a refused run prints no note, and before any write.
if has_need:
    for tok in tag_prose_tokens(need_text, "due"):
        sys.stderr.write(f"claude-role --need: note: '{tok}' is read as text, not a due date (use --due YYYY-MM-DD)\n")
    for tok in tag_prose_tokens(need_text, "added"):
        sys.stderr.write(f"claude-role --need: note: '{tok}' is read as text, not an (added ...) tag (the tag is added automatically)\n")
if has_next:
    for tok in tag_prose_tokens(next_text, "due"):
        sys.stderr.write(f"claude-role --next: note: '{tok}' is read as text, not a due date (use --due YYYY-MM-DD)\n")

# Archive first: a failure between the two writes leaves the notes in both files (a retry archives
# them again, a duplicate), never in neither. role_lock(path) serializes writers across read,
# archive and replace.
if arch_blocks:
    rendered_blocks = "\n\n".join(
        "\n".join([hdr] + blines) for hdr, blines in arch_blocks
    )
    if os.path.exists(arch_path):
        prev = open(arch_path, encoding="utf-8").read()
        prefix = prev.rstrip("\n") + "\n\n" if prev.strip() else ""
        arch_text = prefix + rendered_blocks + "\n"
    else:
        arch_text = f"# {stem} Handoff archive\n\n" + rendered_blocks + "\n"
    os.makedirs(os.path.dirname(arch_path), exist_ok=True)
    arch_tmp = f"{arch_path}.{os.getpid()}.tmp"
    with open(arch_tmp, "w", encoding="utf-8") as f:
        f.write(arch_text)
    os.replace(arch_tmp, arch_path)
if text != raw:
    tmp = f"{path}.{os.getpid()}.tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(tmp, path)
_lock_stack.close()
for msg in out_msgs:
    print(msg)
stamp_tail = f"; status set from Next: {stamp_text}" if stamp_text else ""
print(f"{os.path.basename(path)}: {new_size}/{cap} chars at session start (rendered, not wc bytes){stamp_tail}")
if new_size > cap:
    top = largest_sections_str()
    top_part = f" Largest sections: {top}." if top else ""
    sys.stderr.write(
        f"claude-role: warning: {os.path.basename(path)} renders {new_size}/{cap} chars at session start "
        f"(over by {new_size - cap}). Fixed text before the file: {u16(head)}.{top_part} Trim it before next session start.\n"
    )
