"""Convert an Antigravity (agy) step-record transcript to Claude Code shape.

Stop hooks read Claude records (`{type: user|assistant, message: {content: [...]}}`);
agy writes step records (`{step_index, type: USER_INPUT|PLANNER_RESPONSE|GENERIC|...,
source, content, tool_calls}`). `hooks/lib/agy_adapter.py` calls `convert_file` on
Stop and points `transcript_path` at the converted copy (TASK-420).

Pure Python 3 standard library; safe in isolated mode (-I).

Shape facts the conversion rests on (measured over 1411 local transcripts):
  - agy tool calls carry no id, so tool_use ids are synthesized
    (`agy-<step_index>-<n>`, n = 0-based call position);
  - results pair positionally: a PLANNER_RESPONSE with k tool_calls is followed
    by k GENERIC steps in call order (unless the file ends mid-run or an
    ERROR_MESSAGE arrives first), so the converter keeps a `pending` id queue.

Public functions:
    user_body(raw)                          user text out of a USER_INPUT content wrapper
    convert_records(steps, state)           pure: step dicts -> (Claude records, state)
    convert_file(src, out, state_path)      incremental, append-only file conversion
    converted_path(conversation_id, ino)    (out, state) paths under the cache dir

Stability: the converted file is append-only while the source identity and
size allow it, so byte offsets stored by hooks (handoff-pick-check keys its
state on the transcript basename) stay valid. A replaced source is detected by
dev, inode and a sha256 of its first 4096 bytes, because filesystems can reuse
an inode number after unlink. On any mismatch (or when the source shrank, or
the converted file's size is not what the state recorded) the converted file is
truncated and rewritten under the same basename; the inode stays in the
basename only to separate concurrent copies. Offsets stored for a rewritten
file may then point into different records until they age out.
handoff-pick-check treats a stored offset only as "a write at or before this
offset already fired" (`newest_write_off <= stored`), so a stale offset can
only suppress one re-fire, never crash or block.

Twin: `_agy_user_body` in plugins/seyag/bin/session-log; unifying the two is
tracked separately.
"""

import contextlib
import fcntl
import hashlib
import json
import os
import re
import sys
import time

# Same tail window lib/turn_scan.py and blocking-question-channel-check use.
TAIL_BYTES = 4_000_000
PRUNE_SECONDS = 14 * 24 * 3600
# Source fingerprint: sha256 of the first HEAD_BYTES bytes (see Stability).
HEAD_BYTES = 4096
_ID_RE = re.compile(r"[A-Za-z0-9_-]{1,128}")


def user_body(raw):
    """Return the user's text from an agy USER_INPUT content string.

    Behaviour twin of `_agy_user_body` in plugins/seyag/bin/session-log (that
    copy stays until the two are unified, tracked separately)."""
    start = raw.find("<USER_REQUEST>")
    if start != -1:
        end = raw.rfind("</USER_REQUEST>")
        if end > start:
            return raw[start + len("<USER_REQUEST>"):end].strip()
        if raw.lstrip().startswith("<USER_REQUEST>"):
            raw = raw[start + len("<USER_REQUEST>"):]
    meta = raw.find("<ADDITIONAL_METADATA>")
    if meta != -1:
        raw = raw[:meta]
    return raw.strip()


def _map_tool_call(tc):
    # Lazy and path-explicit: isolated mode (-I) leaves the script dir off sys.path,
    # and importing agy_adapter at module load would be circular.
    here = os.path.dirname(os.path.realpath(__file__))
    if here not in sys.path:
        sys.path.insert(0, here)
    from agy_adapter import _map_tool_call as mapper

    return mapper(tc)


def _int(v):
    return isinstance(v, int) and not isinstance(v, bool)


def _tag(record, step):
    idx = step.get("step_index")
    if _int(idx):
        record["agyStep"] = idx
    return record


def convert_records(steps, state, mapper=None):
    """Convert parsed agy step dicts (file order) to Claude-shape records.

    `state` is None or a dict whose `pending` lists synthesized tool_use ids
    still awaiting a GENERIC result, in call order. Returns (records, state).
    `mapper` maps one agy tool call to (name, input); default: the adapter's,
    imported lazily (the adapter passes its own so it never re-imports itself)."""
    if mapper is None:
        mapper = _map_tool_call
    pending = []
    if isinstance(state, dict) and isinstance(state.get("pending"), list):
        pending = [p for p in state["pending"] if isinstance(p, str)]
    records = []
    for step in steps:
        if not isinstance(step, dict):
            continue
        typ = step.get("type")
        content = step.get("content")
        if typ == "USER_INPUT":
            source = step.get("source")
            if source not in (None, "USER_EXPLICIT"):
                continue
            if not isinstance(content, str):
                continue
            body = user_body(content)
            if not body:
                continue
            rec = {
                "type": "user",
                "message": {"role": "user", "content": [{"type": "text", "text": body}]},
            }
            if body.lstrip().startswith("[PEER MAIL"):
                rec = {"type": "user", "isMeta": True, "message": rec["message"]}
            records.append(_tag(rec, step))
            pending = []
        elif typ == "PLANNER_RESPONSE":
            idx = step.get("step_index")
            sid = idx if _int(idx) else "na"
            blocks = []
            if isinstance(content, str) and content.strip():
                blocks.append({"type": "text", "text": content})
            ids = []
            calls = step.get("tool_calls")
            if isinstance(calls, list):
                for n, tc in enumerate(calls):
                    name, tool_input = mapper(tc if isinstance(tc, dict) else {})
                    tid = f"agy-{sid}-{n}"
                    ids.append(tid)
                    blocks.append(
                        {"type": "tool_use", "id": tid, "name": name, "input": tool_input}
                    )
            rec = {
                "type": "assistant",
                "message": {"id": f"agy-{sid}", "role": "assistant", "content": blocks},
            }
            records.append(_tag(rec, step))
            pending = ids
        elif typ == "GENERIC":
            if not pending:
                continue
            tid = pending.pop(0)
            err = step.get("error")
            code = step.get("exit_code")
            is_error = (isinstance(err, str) and err != "") or (_int(code) and code != 0)
            rec = {
                "type": "user",
                "message": {
                    "role": "user",
                    "content": [
                        {
                            "type": "tool_result",
                            "tool_use_id": tid,
                            "content": content if isinstance(content, str) else "",
                            "is_error": bool(is_error),
                        }
                    ],
                },
            }
            records.append(_tag(rec, step))
        elif typ == "ERROR_MESSAGE":
            pending = []
        # SYSTEM_MESSAGE, CHECKPOINT and unknown types: skipped.
    return records, {"pending": pending}


def converted_path(conversation_id, src_ino):
    """Return (out, state) paths for a conversation and source inode; creates
    the base dir (mode 0700). `conversation_id` is the adapter's resolved
    session id (see agy_adapter._resolve_session_id); it must match `[A-Za-z0-9_-]{1,128}`, else
    ValueError is raised."""
    if not isinstance(conversation_id, str) or not _ID_RE.fullmatch(conversation_id):
        raise ValueError(f"unsafe conversation id: {conversation_id!r}")
    base = os.environ.get("SYG_AGY_TRANSCRIPT_DIR", "")
    if not base:
        cache = os.environ.get("XDG_CACHE_HOME") or os.path.join(
            os.path.expanduser("~"), ".cache"
        )
        base = os.path.join(cache, "seyag", "agy-transcripts")
    os.makedirs(base, mode=0o700, exist_ok=True)
    stem = os.path.join(base, f"{conversation_id}-{int(src_ino)}")
    return stem + ".jsonl", stem + ".state"


def _load_state(state_path):
    try:
        with open(state_path, "r", encoding="utf-8") as fh:
            st = json.load(fh)
    except (OSError, ValueError):
        return None
    return st if isinstance(st, dict) else None


def _parse(line):
    try:
        obj = json.loads(line.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        return None
    return obj if isinstance(obj, dict) else None


def _head_digest(path, n):
    """Hex sha256 of the first `n` bytes of `path`; None when it holds fewer."""
    with open(path, "rb") as fh:
        head = fh.read(n)
    if len(head) < n:
        return None
    return hashlib.sha256(head).hexdigest()


@contextlib.contextmanager
def _locked(lock_path):
    """Open and flock `lock_path`. After the flock, the held file must still be
    the one at the path (a concurrent _prune may have unlinked it); otherwise
    reopen, up to 3 tries, then proceed on the last lock (fail open)."""
    lock = None
    for attempt in range(3):
        lock = open(lock_path, "a")
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            held = os.fstat(lock.fileno())
            cur = os.stat(lock_path)
            if (held.st_dev, held.st_ino) == (cur.st_dev, cur.st_ino):
                break
        except OSError:
            pass
        if attempt < 2:
            lock.close()
    try:
        yield lock
    finally:
        lock.close()


def convert_file(src, out, state_path, mapper=None):
    """Incrementally convert `src` (agy JSONL) to Claude shape appended to `out`.

    Raises on failure; the caller reports. Holds an exclusive flock on
    `<state_path>.lock` for the whole call. `mapper`: see convert_records."""
    with _locked(state_path + ".lock") as lock:
        # The lock is never written, so its mtime is its creation time; refresh
        # it so _prune (run by other conversations) cannot unlink a live lock.
        os.utime(lock.fileno())
        st_src = os.stat(src)
        state = _load_state(state_path)
        reuse = False
        if state is not None:
            try:
                reuse = (
                    state.get("src_dev") == st_src.st_dev
                    and state.get("src_ino") == st_src.st_ino
                    and _int(state.get("src_offset"))
                    and 0 <= state["src_offset"] <= st_src.st_size
                    and _int(state.get("head_len"))
                    and state["head_len"] <= st_src.st_size
                    and _head_digest(src, state["head_len"]) == state.get("head_sha")
                    and _int(state.get("out_size"))
                    and os.path.exists(out)
                    and os.path.getsize(out) == state["out_size"]
                )
            except OSError:
                reuse = False
        if reuse:
            offset = state["src_offset"]
            pending_state = {"pending": state.get("pending")}
            skip_partial = False
        else:
            offset = max(0, st_src.st_size - TAIL_BYTES)
            pending_state = None
            skip_partial = offset > 0
            with open(out, "wb"):
                pass  # truncate

        with open(src, "rb") as fh:
            fh.seek(offset)
            data = fh.read()
        base_off = offset
        if skip_partial:
            nl = data.find(b"\n")
            if nl == -1:
                # Only a partial line in the window: nothing complete yet.
                data = b""
            else:
                data = data[nl + 1:]
                base_off += nl + 1
        last_nl = data.rfind(b"\n")
        complete = data[: last_nl + 1]
        rest = data[last_nl + 1:]
        consumed = len(complete)
        steps = []
        for line in complete.split(b"\n"):
            if not line.strip():
                continue
            obj = _parse(line)
            if obj is not None:
                steps.append(obj)
        if rest.strip():
            obj = _parse(rest)
            if obj is not None:
                steps.append(obj)
                consumed += len(rest)
        new_offset = base_off + consumed

        records, new_state = convert_records(steps, pending_state, mapper)
        if records:
            payload = "".join(
                json.dumps(r, ensure_ascii=False) + "\n" for r in records
            ).encode("utf-8")
            with open(out, "ab") as fh:
                fh.write(payload)
        head_len = min(HEAD_BYTES, st_src.st_size)
        state_doc = {
            "src_dev": st_src.st_dev,
            "src_ino": st_src.st_ino,
            "src_offset": new_offset,
            "head_len": head_len,
            "head_sha": _head_digest(src, head_len),
            "out_size": os.path.getsize(out),
            "pending": new_state["pending"],
        }
        tmp = state_path + ".tmp"
        with open(tmp, "w", encoding="utf-8") as fh:
            json.dump(state_doc, fh)
        os.replace(tmp, state_path)
        _prune(os.path.dirname(out), os.path.basename(out))


def _prune(base, current_name):
    """Delete .jsonl/.state/.state.lock/.state.tmp files older than 14 days,
    except the current copy's (files whose stem equals the current basename's).
    Other copies, old-inode ones of the same conversation included, age out."""
    try:
        cur_stem = current_name[: -len(".jsonl")] if current_name.endswith(".jsonl") else current_name
        keep = {cur_stem + sfx for sfx in (".jsonl", ".state", ".state.lock", ".state.tmp")}
        cutoff = time.time() - PRUNE_SECONDS
        for name in os.listdir(base):
            if not name.endswith((".jsonl", ".state", ".lock", ".tmp")):
                continue
            if name in keep:
                continue
            path = os.path.join(base, name)
            try:
                if os.stat(path).st_mtime < cutoff:
                    os.unlink(path)
            except OSError:
                pass
    except OSError:
        pass
