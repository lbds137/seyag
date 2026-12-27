"""Handoff-write and boundary-pick detection over a transcript tail.

The one home of what counts as a handoff write and as a pick, shared by the
handoff-pick-check.sh gate (its header is the full specification of the rules)
and session_events.py (the session-event lines). Pure scanning: nothing here
prints, exits or keeps state, so each caller maps its own verdicts.

Public functions:
    load_config(env)              the SYG_HANDOFF_* patterns as a HandoffConfig
    load_offset_records(path)     [(byte offset, entry)] of the tail; None if unreadable
    is_genuine_user(entry)        True for a non-meta user entry carrying text
    turn_start_index(records)     index of the current turn's first record, or None
    parse_emitter(raw)            the SYG_PICK_CMD words, or None (text mode)
    tool_error_map(records)       tool_use id -> its tool_result carried is_error
    emitter_calls(entries, words, errors)  yield (offset, word) per pick-command call
    is_handoff_write(block, cfg)  True when a tool_use block writes a handoff
    newest_handoff_write(turn, cfg)  (offset, file path or "") of the last one, or None
    PICK_RE                       a pick token in closing text
    text_pick(text)               the pick word that text names, or None
"""

import json
import os
import re
import shlex
from collections import namedtuple

from turn_scan import TAIL_BYTES, command_argvs, tail_command_argvs

# How much of an edited file is read to find the section an edit sits in.
FILE_BYTES = 1_048_576

DEFAULT_HANDOFF_PATHS = re.compile(
    r"(^|/)(?:HANDOFF\.md|handoff\.md)$"
)
DEFAULT_HANDOFF_SECTIONS = re.compile(
    r"^##[ \t]*Handoff\b", re.MULTILINE
)
_REGEX_ERRORS = (re.error, TypeError, ValueError, RecursionError, OverflowError)

# wired: SYG_HANDOFF_PATHS or SYG_HANDOFF_CMDS is set. A None paths_re or cmds_re
# is a branch that is off; both None means no write can match.
HandoffConfig = namedtuple("HandoffConfig", "wired paths_re cmds_re sections_re")


def _compile_opt(pat, flags=0):
    if not pat:
        return None
    try:
        return re.compile(pat, flags)
    except _REGEX_ERRORS:
        return None


def load_config(env):
    raw_paths = env.get("SYG_HANDOFF_PATHS", "")
    raw_cmds = env.get("SYG_HANDOFF_CMDS", "")
    if not (raw_paths or raw_cmds):
        return HandoffConfig(False, DEFAULT_HANDOFF_PATHS, None, None)
    paths_re = _compile_opt(raw_paths)
    cmds_re = _compile_opt(raw_cmds)
    sections_re = None
    if paths_re is not None:
        raw_sections = env.get("SYG_HANDOFF_SECTIONS")
        if raw_sections is None:
            sections_re = DEFAULT_HANDOFF_SECTIONS
        elif raw_sections != "":
            sections_re = _compile_opt(raw_sections, re.MULTILINE)
            if sections_re is None:
                paths_re = None  # a broken sections regex disables the file branch
    return HandoffConfig(True, paths_re, cmds_re, sections_re)


def load_offset_records(path):
    # Read only the tail: a long session's transcript can be hundreds of MB, and this
    # runs at every turn end. Same bound as the sibling Stop hooks.
    try:
        with open(path, "rb") as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            f.seek(max(0, size - TAIL_BYTES))
            data = f.read()
    except OSError:
        return None
    base = size - len(data)  # file offset of the tail's first byte
    # Split the raw bytes, not the decoded text, so every record keeps its exact
    # byte offset in the file (a UTF-8 continuation byte is never 0x0A, so the
    # newline split is byte-safe): the gate's fire-once memory identifies a write
    # by where its record starts.
    raw_lines = data.split(b"\n")
    offsets = []
    pos = base
    for ln in raw_lines:
        offsets.append(pos)
        pos += len(ln) + 1
    lines = [ln.decode("utf-8", "replace") for ln in raw_lines]
    if base > 0 and lines:
        lines = lines[1:]  # the first line is cut mid-record
        offsets = offsets[1:]
    records = []
    for off, ln in zip(offsets, lines):
        ln = ln.strip()
        if not ln:
            continue
        try:
            records.append((off, json.loads(ln)))
        except (ValueError, RecursionError):
            continue
    return records


def is_genuine_user(entry):
    # A user turn carrying real text, not a tool_result envelope: that bounds the
    # current turn (same delimiter the sibling Stop hooks use).
    if entry.get("type") != "user" or entry.get("isMeta"):
        return False
    content = entry.get("message", {}).get("content")
    if isinstance(content, str):
        return len(content.strip()) > 0
    if isinstance(content, list):
        return any(isinstance(b, dict) and b.get("type") == "text" for b in content)
    return False


def turn_start_index(records):
    for i in range(len(records) - 1, -1, -1):
        if is_genuine_user(records[i][1]):
            return i
    return None


def parse_emitter(raw):
    """The words of a SYG_PICK_CMD value; None when it is blank or multi-line
    (text mode). Any value SessionStart advertises (non-blank, single-line) turns
    emitter mode on, so the hooks never disagree on the mode: an unbalanced quote
    falls back to a whitespace split, and an empty first word (`''`) matches no
    call, so the gate blocks and names the bad value."""
    if "\n" in raw or "\r" in raw or not raw.strip(" \t\n\r\v\f"):
        return None
    try:
        words = shlex.split(raw)
    except ValueError:
        words = raw.split()
    return words or [""]


def tool_error_map(records):
    errors = {}
    for _, entry in records:
        if entry.get("type") != "user":
            continue
        content = entry.get("message", {}).get("content")
        if not isinstance(content, list):
            continue
        for block in content:
            if isinstance(block, dict) and block.get("type") == "tool_result":
                tid = block.get("tool_use_id")
                if isinstance(tid, str):
                    errors[tid] = block.get("is_error") is True
    return errors


def _is_emitter_argv(a, words):
    n = len(words)
    return (
        words[0] != ""
        and len(a) > n
        and a[n] in ("clear", "compact", "keep")
        and a[1:n] == words[1:]
        and (a[0] == words[0] or os.path.basename(a[0]) == os.path.basename(words[0]))
    )


def emitter_calls(entries, words, errors):
    """Yield (off, word) for each assistant Bash tool_use in entries whose
    command has an emitter argv and whose id is not errored; word is the
    matching argv's pick word (the last matching argv in the call)."""
    n = len(words)
    for off, entry in entries:
        if entry.get("type") != "assistant":
            continue
        for block in entry.get("message", {}).get("content", []) or []:
            if not isinstance(block, dict) or block.get("type") != "tool_use":
                continue
            if block.get("name") != "Bash":
                continue
            inp = block.get("input")
            cmd = inp.get("command") if isinstance(inp, dict) else None
            if not isinstance(cmd, str):
                continue
            argvs = command_argvs(cmd)
            if not argvs:
                # TASK-181: an ambiguous command (a backslash, `$'`, a quoted
                # `#`) yields no argvs; recover its LAST top-level statement
                # conservatively (turn_scan.tail_command_argvs), so an
                # emitter call chained after the ambiguous part still counts.
                argvs = tail_command_argvs(cmd)
            matches = [a[n] for a in argvs if _is_emitter_argv(a, words)]
            if not matches:
                continue
            tid = block.get("id")
            if isinstance(tid, str) and errors.get(tid):
                continue
            yield off, matches[-1]


HEADING_RE = re.compile(r"^[ \t]*#{1,6}[ \t].*", re.MULTILINE)


def _iter_strings(obj):
    if isinstance(obj, str):
        yield obj
    elif isinstance(obj, dict):
        for v in obj.values():
            yield from _iter_strings(v)
    elif isinstance(obj, list):
        for item in obj:
            yield from _iter_strings(item)


def _item_fires(item, text, sections_re):
    if not isinstance(item, dict):
        return True
    new_str = item.get("new_string")
    is_deletion = not (isinstance(new_str, str) and new_str.strip())
    p = -1
    for key in ("new_string", "old_string"):
        s = item.get(key)
        if isinstance(s, str) and s.strip():
            p = text.find(s)
            if p != -1:
                break
    if p == -1:
        return not is_deletion
    section = None
    for m in HEADING_RE.finditer(text):
        if m.start() <= p:
            section = m.group(0)
        else:
            break
    return bool(section is not None and sections_re.search(section.lstrip()))


# A checkpoint-marked write: a line that starts with the word `Checkpoint`
# (optionally after a list marker and `**`). A mid-unit checkpoint is not a
# unit close, so it does not demand a pick; the pick is demanded at the close.
CHECKPOINT_RE = re.compile(r"(?im)^[ \t]*(?:[-*][ \t]+)?\**checkpoint\b")


def _added_texts(name, inp):
    # The text a file-tool write adds to the file, one string per edit.
    if name == "Edit":
        items = [inp.get("new_string")]
    elif name == "MultiEdit":
        edits = inp.get("edits")
        items = [e.get("new_string") for e in edits if isinstance(e, dict)] if isinstance(edits, list) else []
    elif name == "Write":
        items = [inp.get("content")]
    elif name == "NotebookEdit":
        items = [inp.get("new_source")]
    else:
        items = []
    return [s for s in items if isinstance(s, str)]


def _written_path(inp):
    return inp.get("file_path") or inp.get("notebook_path")


def is_handoff_write(block, cfg):
    if not isinstance(block, dict) or block.get("type") != "tool_use":
        return False
    name = block.get("name")
    inp = block.get("input")
    if not isinstance(inp, dict):
        return False
    sections_re = cfg.sections_re
    if name in ("Edit", "Write", "MultiEdit", "NotebookEdit") and cfg.paths_re is not None:
        texts = _added_texts(name, inp)
        if (
            any(CHECKPOINT_RE.search(s) for s in texts)
            and not (sections_re is not None and any(sections_re.search(s) for s in texts))
            and all(CHECKPOINT_RE.match(line) for s in texts for line in s.splitlines() if line.strip())
        ):
            return False
        fp = _written_path(inp)
        if not (isinstance(fp, str) and cfg.paths_re.search(fp)):
            return False
        if sections_re is None or DEFAULT_HANDOFF_PATHS.search(fp):
            return True
        if any(sections_re.search(s) for s in _iter_strings(inp)):
            return True
        if name == "Edit":
            items = [inp]
        elif name == "MultiEdit":
            edits = inp.get("edits")
            if not isinstance(edits, list) or not edits:
                return True
            items = edits
        else:
            return False
        try:
            with open(fp, "rb") as f:
                text = f.read(FILE_BYTES).decode("utf-8", "replace")
        except OSError:
            return True
        if not text.strip("\ufffd"):
            return True
        return any(_item_fires(it, text, sections_re) for it in items)
    if name == "Bash" and cfg.cmds_re is not None:
        cmd = inp.get("command")
        if not isinstance(cmd, str):
            return False
        # TASK-108: match the EXECUTED argvs, not the raw text, so a command that
        # only carries the pattern as data (an env prefix, a heredoc body) is not
        # a handoff write; an ambiguous command (no argvs) falls back to the raw
        # text search, as before.
        argvs = command_argvs(cmd)
        if argvs:
            return any(cfg.cmds_re.search(" ".join(a)) for a in argvs)
        return bool(cfg.cmds_re.search(cmd))
    return False


def newest_handoff_write(turn, cfg):
    """The newest matching write in the turn (records are in file order, so the
    last match wins): its record-start byte offset, which is the write's
    identity, and the file it wrote ("" for a command, never the command text)."""
    newest = None
    for off, entry in turn:
        if entry.get("type") != "assistant":
            continue
        for block in entry.get("message", {}).get("content", []) or []:
            if is_handoff_write(block, cfg):
                newest = (off, "" if block["name"] == "Bash" else _written_path(block["input"]))
    return newest


PICK_RE = re.compile(r"(?<![\w/])/(?:clear|compact)\b|\bkeep\b", re.I)


def text_pick(text):
    """The pick word PICK_RE finds in the text (clear, compact or keep), or None.
    Several tokens: the last slash command wins, and `keep` counts only without
    one, because it is also an ordinary word. The gate asks this only about the
    closing of a turn that wrote a handoff; anywhere else a bare `keep` is
    usually prose, so other callers keep to the same scope."""
    words = [m.group(0).lower().lstrip("/") for m in PICK_RE.finditer(text)]
    if not words:
        return None
    commands = [w for w in words if w != "keep"]
    return commands[-1] if commands else "keep"
