"""ask-quiet-hours check module (TASK-583).

`check(payload_text)` judges a PreToolUse `AskUserQuestion` payload against the
nightly quiet window `SYG_ASK_QUIET_WINDOW` (parse/membership in the sibling
`quiet_window.py`; its docstring holds the semantics, including the
`SYG_ASK_QUIET_NOW` probe override and the malformed/zero-length rules).

Verdict: when the window is unset/empty the feature is off — (0, "", ""). A
malformed (or zero-length) window stays off but notices ONCE per session, as
PreToolUse additionalContext with a marker under
`${XDG_STATE_HOME:-$HOME/.local/state}/seyag/ask-quiet-hours/` (the
command-rules-guard once-per-session pattern: sid[.agent_id].<sha256[:16]> of
the notice text, O_CREAT|O_EXCL; an unusable id or folder notices every time).
Outside the window: silent allow. Inside it the ask is DENIED (2, "", text on
stderr — the fork caller blocks on rc 2 and event mode turns that stderr into
the block text) unless an escape applies:

- Urgent escape: `tool_input.metadata.source` is a string whose stripped form
  starts with `urgent` (case-insensitive) followed by a separator (`:`,
  whitespace, `-`) or the string's end and carries a non-empty reason (the
  rest after `urgent`, stripped of leading `[: \\t-]+`) -> silent allow. An
  `urgent` with an empty reason denies with the standard text plus one last
  line naming the reason requirement.
- Owner-present bypass (`SYG_ASK_QUIET_OWNER_ACTIVE_MIN`, default 30, `0`
  disables): at least one qualifying record in the transcript tail (last 4 MB,
  `turn_scan.load_records`) whose parsed `.timestamp` (trailing `Z` ->
  `+00:00`, `datetime.fromisoformat`; no parseable timestamp, no credit) sits
  within the REAL `now` minus N minutes. Qualifying: a non-meta, non-sidechain,
  non-compaction (`isCompactSummary`/`isVisibleInTranscriptOnly`) user entry
  whose text (string content, or the join of its `text` blocks,
  `<system-reminder>` spans stripped) is non-empty and does not start with
  `<task-notification>`, `<local-command-stdout>`, `<local-command-stderr>`,
  `<local-command-caveat>`, `[agent-typed`, `<cross-session-message` or
  `Stop hook feedback:`; a `queue-operation` enqueue with string content not
  starting with any of those prefixes (`[agent-typed`-typed launches do not
  count); and an ask ANSWER (a user entry carrying a `tool_result` whose
  `tool_use_id` matches an `AskUserQuestion` `tool_use` id collected from the
  tail's assistant entries): the owner just made a dialog decision, so the
  next ask goes through. An errored result (a hook's refusal, an owner
  dismissal) is not an answer and does not credit presence. A sidechain ask
  answer does not count. The classifier is self-contained here: repo-root
  `lib/session_common.py` is NOT importable from `hooks/lib`.

Fail-open everywhere: a payload that does not parse, an unreadable or
unparseable transcript, or any internal error -> (0, "", ""). A tail holding raw
agy step records (any record with a `step_index` key) does the same while the
recency bypass is on (minutes above 0). Pinned by ask-quiet-hours.probe.sh.
"""

import hashlib
import json
import os
import re
from datetime import datetime, timedelta, timezone

import quiet_window
from turn_scan import load_records

_DEFAULT_OWNER_ACTIVE_MIN = 30
_REMINDER_RE = re.compile(r"<system-reminder>.*?</system-reminder>", re.S)
_SKIP_PREFIXES = (
    "<task-notification>",
    "<local-command-stdout>",
    "<local-command-stderr>",
    "<local-command-caveat>",
    "[agent-typed",
    "<cross-session-message",
    "Stop hook feedback:",
)
_ID = r"[A-Za-z0-9._-]+"
_MARKER_DAYS = 30


def deny_text(win, end_str):
    lines = [
        "QUIET HOURS (ask-quiet-hours, window " + win + "): this question waits until "
        + end_str + " local.",
        "Do now:",
        "1. Write the question down in the project's tracking surface (backlog task or "
        "the session status file): one line, plus your recommendation.",
        "2. Carry on with other open work.",
        "3. End the turn with a closing line saying the question is written down until "
        + end_str + " — blocking-question-channel-check accepts exactly that shape "
        "while the window holds.",
        "4. Do NOT substitute PushNotification for the question: it reaches the "
        "owner's phone.",
        "Truly urgent: re-ask with metadata {\"source\": \"urgent: <why>\"} — the "
        "reason is required.",
    ]
    return "\n".join(lines) + "\n"


def _bypass_minutes():
    raw = os.environ.get("SYG_ASK_QUIET_OWNER_ACTIVE_MIN", "")
    if not raw.strip():
        return _DEFAULT_OWNER_ACTIVE_MIN
    try:
        minutes = int(raw.strip())
    except ValueError:
        return _DEFAULT_OWNER_ACTIVE_MIN
    return minutes if minutes >= 0 else _DEFAULT_OWNER_ACTIVE_MIN


def _record_timestamp(entry):
    """The entry's `.timestamp` as an aware UTC datetime, or None."""
    ts = entry.get("timestamp")
    if not isinstance(ts, str) or not ts:
        return None
    if ts.endswith("Z"):
        ts = ts[:-1] + "+00:00"
    try:
        parsed = datetime.fromisoformat(ts)
    except ValueError:
        return None
    return parsed


def _is_recent(entry, cutoff):
    stamp = _record_timestamp(entry)
    if stamp is None:
        return False
    try:
        if stamp.tzinfo is None:
            stamp = stamp.replace(tzinfo=timezone.utc)
        return stamp >= cutoff
    except (TypeError, ValueError, OSError, OverflowError):
        return False


def _user_text(entry):
    """The entry's owner-visible text, or "" when it cannot be one."""
    if entry.get("type") != "user" or any(
        entry.get(k)
        for k in ("isMeta", "isSidechain", "isCompactSummary", "isVisibleInTranscriptOnly")
    ):
        return ""
    content = entry.get("message", {}).get("content")
    if isinstance(content, str):
        text = content
    elif isinstance(content, list):
        text = "".join(
            b.get("text", "")
            for b in content
            if isinstance(b, dict) and b.get("type") == "text" and isinstance(b.get("text"), str)
        )
    else:
        return ""
    text = _REMINDER_RE.sub("", text).strip()
    if not text:
        return ""
    for prefix in _SKIP_PREFIXES:
        if text.startswith(prefix):
            return ""
    return text


def _enqueue_text(entry):
    """The enqueue's owner-visible content, or "" when it cannot be one."""
    if entry.get("type") != "queue-operation" or entry.get("operation") != "enqueue":
        return ""
    content = entry.get("content")
    if not isinstance(content, str) or not content.strip():
        return ""
    for prefix in _SKIP_PREFIXES:
        if content.startswith(prefix):
            return ""
    return content


def _ask_answer(entry, ask_ids):
    """True for the non-sidechain user record that answers one of the tail's asks."""
    if entry.get("type") != "user" or entry.get("isMeta") or entry.get("isSidechain") or not ask_ids:
        return False
    content = entry.get("message", {}).get("content")
    if not isinstance(content, list):
        return False
    return any(
        isinstance(b, dict)
        and b.get("type") == "tool_result"
        and b.get("tool_use_id") in ask_ids
        and not b.get("is_error")
        for b in content
    )


def _owner_active(transcript_path):
    """True/False, or None when the tail cannot be read, or holds raw agy step
    records while the bypass is on (fail-open: the caller allows when owner
    absence cannot be established)."""
    try:
        records = load_records(transcript_path)
    except Exception:
        return None
    if records is None:
        return None
    minutes = _bypass_minutes()
    if minutes <= 0:
        return False
    # Raw agy step records (conversion off or failed) carry no shape this
    # classifier reads, so presence is unknown. Converted records use `agyStep`.
    if any(isinstance(r, dict) and "step_index" in r for r in records):
        return None
    cutoff = datetime.now(timezone.utc) - timedelta(minutes=minutes)
    ask_ids = set()
    for entry in records:
        if not isinstance(entry, dict) or entry.get("type") != "assistant":
            continue
        content = entry.get("message", {}).get("content")
        if not isinstance(content, list):
            continue
        for block in content:
            if (
                isinstance(block, dict)
                and block.get("type") == "tool_use"
                and block.get("name") == "AskUserQuestion"
                and isinstance(block.get("id"), str)
                and block["id"]
            ):
                ask_ids.add(block["id"])
    for entry in records:
        if not isinstance(entry, dict):
            continue
        if _user_text(entry) or _enqueue_text(entry) or _ask_answer(entry, ask_ids):
            if _is_recent(entry, cutoff):
                return True
    return False


def _prune(folder):
    """Unlink the regular files in folder older than _MARKER_DAYS; errors ignored."""
    cutoff = datetime.now() - timedelta(days=_MARKER_DAYS)
    try:
        with os.scandir(folder) as entries:
            for entry in entries:
                try:
                    if entry.is_file(follow_symlinks=False) and (
                        datetime.fromtimestamp(entry.stat(follow_symlinks=False).st_mtime) < cutoff
                    ):
                        os.unlink(entry.path)
                except OSError:
                    pass
    except OSError:
        pass


def _malformed_notice(payload):
    """Once per session: PreToolUse additionalContext naming the malformed knob."""
    sid = payload.get("session_id") if isinstance(payload, dict) else ""
    aid = payload.get("agent_id") if isinstance(payload, dict) else ""
    sid = sid if isinstance(sid, str) else ""
    aid = aid if isinstance(aid, str) else ""
    knob = os.environ.get("SYG_ASK_QUIET_WINDOW", "")
    notice = (
        "ask-quiet-hours: SYG_ASK_QUIET_WINDOW \"" + knob + "\" is malformed "
        "(want \"HH:MM-HH:MM\", start may be after end to cross midnight; equal "
        "times are a zero-length window); quiet hours stay off."
    )
    if sid not in (".", "..") and re.fullmatch(_ID, sid) is not None and (
        not aid or (aid not in (".", "..") and re.fullmatch(_ID, aid) is not None)
    ):
        base = os.environ.get("XDG_STATE_HOME") or os.path.join(
            os.path.expanduser("~"), ".local", "state"
        )
        if os.path.isabs(base):
            folder = os.path.join(base, "seyag", "ask-quiet-hours")
            digest = hashlib.sha256(notice.encode("utf-8", "surrogatepass")).hexdigest()[:16]
            name = sid + ("." + aid if aid else "") + "." + digest
            try:
                os.makedirs(folder, exist_ok=True)
                fd = os.open(
                    os.path.join(folder, name), os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600
                )
            except FileExistsError:
                # This session already saw this exact notice.
                return (0, "", "")
            except OSError:
                fd = None
            if fd is not None:
                os.close(fd)
                _prune(folder)
    context = {"hookEventName": "PreToolUse", "additionalContext": notice}
    return (0, json.dumps({"hookSpecificOutput": context}) + "\n", "")


def check(payload_text):
    allow = (0, "", "")
    try:
        try:
            payload = json.loads(payload_text)
        except Exception:
            return allow
        if not isinstance(payload, dict):
            return allow
        knob = os.environ.get("SYG_ASK_QUIET_WINDOW", "")
        window = quiet_window.parse_window(knob)
        if window is None:
            if knob.strip():
                return _malformed_notice(payload)
            return allow
        start, end, end_str = window
        if not quiet_window.in_window(start, end, quiet_window.now_minutes()):
            return allow

        # Urgent escape: a stated reason passes; `urgent` alone falls through to
        # the deny with an extra last line.
        urgent_without_reason = False
        tool_input = payload.get("tool_input")
        if isinstance(tool_input, dict):
            metadata = tool_input.get("metadata")
            if isinstance(metadata, dict) and isinstance(metadata.get("source"), str):
                source = metadata["source"].strip()
                m = re.match(r"urgent(?=$|[:\s-])", source, re.I)
                if m:
                    reason = re.sub(r"^[: \t-]+", "", source[m.end():])
                    if reason:
                        return allow
                    urgent_without_reason = True

        transcript_path = payload.get("transcript_path")
        if not isinstance(transcript_path, str) or not transcript_path:
            # No transcript, no owner-presence evidence: fail open.
            return allow
        owner_active = _owner_active(transcript_path)
        if owner_active is not False:
            # True: the bypass holds. None: unreadable tail, fail open.
            return allow
        text = deny_text(knob.strip(), end_str)
        if urgent_without_reason:
            text += "The urgent escape needs the reason: metadata {\"source\": \"urgent: <why>\"}\n"
        return (2, "", text)
    except Exception:
        return allow
