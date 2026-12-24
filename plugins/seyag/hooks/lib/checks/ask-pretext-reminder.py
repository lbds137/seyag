"""ask-pretext-reminder check module.

The python half of hooks/ask-pretext-reminder.sh (TASK-438): find the
payload's tool_use_id in the transcript tail (4 MB, over-4MB first
line dropped), collect same-message pre-ask text of the assistant record that
carries the tool_use (record texts before the tool_use block, plus earlier
records sharing its message.id), and fire the advisory reminder when the text
reaches SYG_ASK_PRETEXT_MIN_CHARS (default 200; a non-integer value means 200)
or carries a `!` command or a fenced code block (lib/ask_detect.py). Anything
odd — unparsable payload, wrong tool, missing/blank tool_use_id, missing or
unreadable transcript, tool_use_id not in the transcript, empty text — is
silent. Always rc 0: PostToolUse advisory, fail-open everywhere.

stdout is the same JSON the wrapper's `jq -nc --arg ctx "$TEXT"
'{hookSpecificOutput: ...}'` emitted: one compact line, key order
hookSpecificOutput / hookEventName / additionalContext, trailing newline.
Pinned by ask-pretext-reminder.probe.sh through the shim wrapper.
"""

import json
import os
import re
import sys

import json_fields
from ask_detect import commands_in, fenced_blocks  # noqa: E402  (hooks/lib)


def _remind(payload):
    if not isinstance(payload, dict):
        return ""
    tname = payload.get("tool_name")
    if isinstance(tname, str) and tname and tname != "AskUserQuestion":
        return ""
    tool_use_id = payload.get("tool_use_id")
    if not isinstance(tool_use_id, str) or not tool_use_id.strip():
        return ""
    tool_use_id = tool_use_id.strip()
    path = payload.get("transcript_path")
    if not isinstance(path, str) or not path or not os.path.isfile(path):
        return ""

    raw_min = os.environ.get("SYG_ASK_PRETEXT_MIN_CHARS", "").strip()
    if re.fullmatch(r"[0-9]+", raw_min):
        min_chars = int(raw_min)
    else:
        min_chars = 200

    tail_bytes = 4_000_000
    with open(path, "rb") as f:
        f.seek(0, os.SEEK_END)
        size = f.tell()
        f.seek(max(0, size - tail_bytes))
        data = f.read()
    lines = data.decode("utf-8", "replace").splitlines()
    if size > tail_bytes and lines:
        lines = lines[1:]

    records = []
    for ln in lines:
        ln = ln.strip()
        if not ln:
            continue
        try:
            rec = json.loads(ln)
        except (ValueError, RecursionError):
            continue
        if isinstance(rec, dict):
            records.append(rec)

    target_idx = None
    target_mid = None
    same_rec_texts = []
    for i in range(len(records) - 1, -1, -1):
        rec = records[i]
        if rec.get("isSidechain") or rec.get("type") != "assistant":
            continue
        msg = rec.get("message")
        if not isinstance(msg, dict):
            continue
        content = msg.get("content")
        if not isinstance(content, list):
            continue
        pre_blocks = []
        found = False
        for b in content:
            if not isinstance(b, dict):
                continue
            if b.get("type") == "tool_use" and b.get("id") == tool_use_id:
                found = True
                break
            if b.get("type") == "text" and isinstance(b.get("text"), str):
                pre_blocks.append(b["text"])
        if found:
            mid = msg.get("id")
            if isinstance(mid, str) and mid.strip():
                target_idx = i
                target_mid = mid.strip()
                same_rec_texts = pre_blocks
            break

    if target_idx is None or not target_mid:
        return ""

    texts = []
    for i in range(target_idx):
        rec = records[i]
        if rec.get("isSidechain") or rec.get("type") != "assistant":
            continue
        msg = rec.get("message")
        if not isinstance(msg, dict) or msg.get("id") != target_mid:
            continue
        content = msg.get("content")
        if not isinstance(content, list):
            continue
        for b in content:
            if isinstance(b, dict) and b.get("type") == "text" and isinstance(b.get("text"), str):
                texts.append(b["text"])
    texts.extend(same_rec_texts)

    # A lone surrogate escape in a transcript line survives json.loads and
    # would raise UnicodeEncodeError at the stdout write, silently dropping
    # the reminder; the wrapper's jq --arg replaced it with U+FFFD instead.
    texts = [json_fields.normalize_surrogates(t) for t in texts]

    n_chars = sum(len(t) for t in texts)
    if n_chars == 0:
        return ""
    has_cmd = any(commands_in(t) for t in texts)
    has_fence = any(fenced_blocks(t) for t in texts)
    if n_chars < min_chars and not has_cmd and not has_fence:
        return ""

    extras = ""
    if has_cmd:
        extras += ", including a `!` command"
    if has_fence:
        extras += ", including a fenced code block"

    return (
        f"ask-pretext-reminder: you wrote {n_chars} characters in the same message before this AskUserQuestion{extras}. "
        "Some clients hide that text behind the ask dialog, so the user may have answered without seeing it. "
        "In your closing reply, repeat whatever they needed from it (commands in a fenced code block); "
        "if it was only narration, no repeat is needed."
    )


def check(payload_text):
    """(rc, stdout, stderr); always rc 0. stdout: the additionalContext JSON
    line when the reminder fires, else empty (the wrapper's `|| exit 0` and
    `[ -n "$TEXT" ] || exit 0`)."""
    try:
        text = _remind(json.loads(payload_text))
    except Exception:
        return (0, "", "")
    if not text:
        return (0, "", "")
    # Byte parity with the wrapper's `jq -nc --arg ctx "$TEXT"` line: compact
    # separators, key order as written, raw UTF-8, one trailing newline.
    out = json.dumps(
        {"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": text}},
        separators=(",", ":"), ensure_ascii=False,
    ) + "\n"
    return (0, out, "")
