"""Convert an Antigravity (agy) step-record transcript to Claude Code shape.

Stop hooks read Claude records (`{type: user|assistant, message: {content: [...]}}`);
agy writes step records (`{step_index, type: USER_INPUT|PLANNER_RESPONSE|GENERIC|...,
source, content, tool_calls}`). `hooks/lib/agy_adapter.py` calls `convert_file` on
Stop and on ask calls, and points `transcript_path` at the converted copy
(TASK-420, TASK-426).

Pure Python 3 standard library; safe in isolated mode (-I).

Shape facts the conversion rests on (measured over 1411 local transcripts):
  - agy tool calls carry no id, so tool_use ids are synthesized
    (`agy-<step_index>-<n>`, n = 0-based call position);
  - results pair positionally: a PLANNER_RESPONSE with k tool_calls is followed
    by k GENERIC steps in call order (unless the file ends mid-run or an
    ERROR_MESSAGE arrives first), so the converter keeps a `pending` id queue;
  - a step's `created_at`, when a non-empty string, becomes the record's
    `timestamp` unchanged (no key otherwise), and `step_index` becomes `agyStep`;
    the result of an ask call (mapped name AskUserQuestion) takes its
    `Completed At` as the timestamp;
  - PLANNER_RESPONSE carries `model` and non-negative `input_tokens`,
    `cache_read_tokens` (`cache_read_input_tokens`) and `output_tokens` onto
    `message.model` / `message.usage` when present;
  - CHECKPOINT emits `{"type": "system", "subtype": "compact_boundary"}` and
    clears `pending`;
  - a backgrounded Bash (`run_command`) GENERIC result (`status: "RUNNING"`)
    emits `toolUseResult.backgroundTaskId`, and a SYSTEM `SYSTEM_MESSAGE`
    saying `Task id "<id>" finished|was canceled with result:` emits an
    `attachment` `queued_command` (`origin.kind: "task-notification"`) so
    `handback_tasks.live_task_ids` sees launch and completion without starting
    a new turn.

Public exports:
    AGY_STEP_TYPES                          real agy step types (excluding SYSTEM_MESSAGE)
    user_body(raw)                          user text out of a USER_INPUT content wrapper
    is_peer_mail(body)                      True if unwrapped USER_INPUT body is peer mail
    parse_ask_answers(content)              (completed_at, [(k, ans_text), ...]) or None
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

`plugins/seyag/bin/session-log` and `plugins/seyag/bin/relay-ruling` import these helpers;
`plugins/seyag/bin/session-stalled` imports only AGY_STEP_TYPES.
"""

import contextlib
import datetime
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
AGY_STEP_TYPES = ("USER_INPUT", "PLANNER_RESPONSE", "GENERIC", "ERROR_MESSAGE", "CHECKPOINT")
_A1_RE = re.compile(r"^A1:\s*")
_ANS_LINE_RE = re.compile(r"^A(\d+):\s*(.*)")
# Background-task launch and completion wording captured on agy 1.6.5.
# _TASK_DONE_RE expects `[Message]` and `content=Task id "..."` on the same
# physical line; re-check both patterns on agy upgrade (cf. handback_tasks.STOP_PHRASES).
_BG_TASK_RE = re.compile(r"^Tool is running as a background task with task id:[ \t]*(\S+)", re.MULTILINE)
_TASK_DONE_RE = re.compile(r'\[Message\][^\n]*content=Task id "([^"<>]+)" (?:finished|was canceled) with result:')


def user_body(raw):
    """Return the user's text from an agy USER_INPUT content string.

    Used by `convert_records` here, `plugins/seyag/bin/session-log` and `plugins/seyag/bin/relay-ruling`."""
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


def is_peer_mail(body):
    """Return True when an unwrapped USER_INPUT body is a peer-mail wakeup nudge."""
    return isinstance(body, str) and body.lstrip().startswith("[PEER MAIL")


# Shape-only header heuristic (Created At:/Completed At:/A1:) without PLANNER_RESPONSE tool-call correlation.
def parse_ask_answers(content):
    """If `content` is an agy ask_question GENERIC result (Created At + Completed At
    headers then A1: ...), return `(completed_at, [(k, ans_text), ...])`; else None."""
    if not isinstance(content, str):
        return None
    lines = content.splitlines()
    created_at = ""
    completed_at = ""
    idx = 0
    while idx < len(lines):
        ln = lines[idx]
        if _A1_RE.match(ln):
            break
        if ln.strip() == "":
            idx += 1
        elif ln.startswith("Created At:"):
            created_at = ln[len("Created At:"):].strip()
            idx += 1
        elif ln.startswith("Completed At:"):
            completed_at = ln[len("Completed At:"):].strip()
            idx += 1
        elif ln.startswith("Duration:"):
            idx += 1
        else:
            return None
    else:
        return None
    if not created_at or not completed_at:
        return None
    entries = []
    cur_k = None
    cur_lines = []
    for ln in lines[idx:]:
        m = _ANS_LINE_RE.match(ln)
        if m:
            if cur_k is not None:
                entries.append((cur_k, "\n".join(cur_lines).strip()))
            cur_k = int(m.group(1))
            cur_lines = [m.group(2)]
        elif cur_k is not None:
            cur_lines.append(ln)
    if cur_k is not None:
        entries.append((cur_k, "\n".join(cur_lines).strip()))
    return completed_at, entries


def _iso(text):
    """True when `text` parses as an ISO timestamp (a trailing Z allowed)."""
    try:
        datetime.datetime.fromisoformat(text[:-1] + "+00:00" if text.endswith("Z") else text)
    except ValueError:
        return False
    return True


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


def _nonneg_int(v):
    return _int(v) and v >= 0


def _tag(record, step):
    idx = step.get("step_index")
    if _int(idx):
        record["agyStep"] = idx
    created = step.get("created_at")
    if isinstance(created, str) and created:
        record["timestamp"] = created
    return record


def convert_records(steps, state, mapper=None):
    """Convert parsed agy step dicts (file order) to Claude-shape records.

    `state` is None or a dict whose `pending` lists synthesized tool_use ids
    still awaiting a GENERIC result, in call order, whose `asks` lists the
    ones that are AskUserQuestion calls, and whose `bash` lists the ones that
    are Bash calls. Returns (records, state).
    `mapper` maps one agy tool call to (name, input); default: the adapter's,
    imported lazily (the adapter passes its own so it never re-imports itself)."""
    if mapper is None:
        mapper = _map_tool_call
    pending = []
    if isinstance(state, dict) and isinstance(state.get("pending"), list):
        pending = [p for p in state["pending"] if isinstance(p, str)]
    asks = set()
    if isinstance(state, dict) and isinstance(state.get("asks"), list):
        asks = {p for p in state["asks"] if isinstance(p, str)}
    bash_calls = set()
    if isinstance(state, dict) and isinstance(state.get("bash"), list):
        bash_calls = {p for p in state["bash"] if isinstance(p, str)}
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
            if is_peer_mail(body):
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
                    if name == "AskUserQuestion":
                        asks.add(tid)
                    else:
                        asks.discard(tid)
                    if name == "Bash":
                        bash_calls.add(tid)
                    else:
                        bash_calls.discard(tid)
                    blocks.append(
                        {"type": "tool_use", "id": tid, "name": name, "input": tool_input}
                    )
            msg = {"id": f"agy-{sid}", "role": "assistant", "content": blocks}
            model = step.get("model")
            if isinstance(model, str) and model.strip():
                msg["model"] = model.strip()
            usage = {}
            if _nonneg_int(step.get("input_tokens")):
                usage["input_tokens"] = step["input_tokens"]
            if _nonneg_int(step.get("cache_read_tokens")):
                usage["cache_read_input_tokens"] = step["cache_read_tokens"]
            if _nonneg_int(step.get("output_tokens")):
                usage["output_tokens"] = step["output_tokens"]
            if usage:
                msg["usage"] = usage
            rec = {"type": "assistant", "message": msg}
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
            _tag(rec, step)
            # An ask's answer is dated when it was given, not when the step was created.
            # Only an ask call's result: other output can carry the same headers.
            answered = parse_ask_answers(content) if tid in asks else None
            if answered and _iso(answered[0]):
                rec["timestamp"] = answered[0]
            if tid in bash_calls and step.get("status") == "RUNNING" and isinstance(content, str):
                m_bg = _BG_TASK_RE.search(content)
                if m_bg:
                    rec["toolUseResult"] = {"backgroundTaskId": m_bg.group(1)}
            records.append(rec)
        elif typ == "ERROR_MESSAGE":
            pending = []
        elif typ == "CHECKPOINT":
            records.append(_tag({"type": "system", "subtype": "compact_boundary"}, step))
            pending = []
        elif typ == "SYSTEM_MESSAGE":
            if step.get("source") == "SYSTEM" and isinstance(content, str):
                m_done = _TASK_DONE_RE.search(content)
                if m_done:
                    bg_tid = m_done.group(1).strip()
                    if bg_tid:
                        records.append(
                            _tag(
                                {
                                    "type": "attachment",
                                    "attachment": {
                                        "type": "queued_command",
                                        "origin": {"kind": "task-notification"},
                                        "prompt": f"<task-id>{bg_tid}</task-id>",
                                    },
                                },
                                step,
                            )
                        )
        # Other SYSTEM_MESSAGE and unknown types: skipped.
    return records, {
        "pending": pending,
        "asks": [p for p in pending if p in asks],
        "bash": [p for p in pending if p in bash_calls],
    }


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
    except (UnicodeDecodeError, ValueError, RecursionError):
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
            pending_state = {
                "pending": state.get("pending"),
                "asks": state.get("asks"),
                "bash": state.get("bash"),
            }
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
            "asks": new_state["asks"],
            "bash": new_state["bash"],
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
