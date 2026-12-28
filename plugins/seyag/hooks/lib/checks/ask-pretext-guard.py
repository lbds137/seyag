"""ask-pretext-guard check module (TASK-438 event bundle).

`check(payload_text)` holds what hooks/ask-pretext-guard.sh printed and exited
before its python judge and verdict rendering moved here.
The payload ARRIVES as the argument (the old fd-3 whole-payload read dies with
the wrapper): check() parses it with plain json.loads, the old judge's read.
`judge()` below started as the old heredoc judge — the judged fields
(lib/ask_detect.py's ask_fields, one by one, never joined; rule (a) leaves out
`preview`), rule (a) the pointer regex, rule (a2) the unsupported `!` handoff under
SYG_HARNESS_SHELL_ESCAPE=0 (read via os.environ), and rule (b) the readable
earlier-message `!` commands and fenced code blocks of the current turn, with
the state write ported from write_state: the state dir
`${XDG_STATE_HOME:-$HOME/.local/state}/seyag/ask-pretext-guard`, the
first-line==IDENT pass, the prune of regular files (symlinks never followed)
older than 7 days (the `find -maxdepth 1 -type f -mtime +7` port, errors
ignored), and the atomic write (mkstemp in the state dir + os.replace); a
state dir that cannot be made or written passes — rule (b) never blocks
without state, so retries cannot loop. The three block texts started as byte
copies of the old heredocs; their wording has changed since. Fail-open everywhere, like the old wrapper (`|| exit 0`, and its
inner try printed "ok" on any exception): a parse failure, a missing
transcript, or any internal error -> (0, "", ""). json_fields is imported at
module top for the module loader's contract (cli_runner/event_bundle put
hooks/lib on sys.path); the field reads stay plain json.loads, the old
judge's reads.
"""

import hashlib
import json
import os
import re
import tempfile
import time

import json_fields  # noqa: F401 - the module loader's contract, see docstring

from ask_detect import ask_fields, bang_handoffs_in, commands_in, fenced_blocks

POINTER_RE = re.compile(
    r"\b(?:(?:see|shown|listed|described|written|explained|outlined|noted|quoted|posted|given|mentioned|detailed|pasted)\s+(?:it\s+)?above"
    r"|above\s+(?:message|reply|response)"
    r"|the\s+(?:line|command|commands|table|list|plan|summary|diff|output|details|options?|block|snippet|link|url|text|steps?)\s+above"
    r"|in\s+my\s+(?:last\s+|previous\s+|earlier\s+|prior\s+)?(?:message|reply|response|turn|note|text)"
    r"|(?:my|see\s+the)\s+(?:previous|earlier|prior|last)\s+message"
    r"|as\s+I\s+(?:said|mentioned|noted|wrote|explained|described)"
    r"|scroll\s+up)\b",
    re.IGNORECASE,
)

_BAR = "━" * 67


def judge(payload):
    try:
        if not isinstance(payload, dict):
            return "ok"
        tname = payload.get("tool_name")
        if isinstance(tname, str) and tname and tname != "AskUserQuestion":
            return "ok"
        tool_input = payload.get("tool_input")
        if not isinstance(tool_input, dict):
            return "ok"

        raw_fields = list(ask_fields(tool_input, include_header=True))
        if not raw_fields:
            return "ok"

        # Rule (a): pointer phrase in any judged field blocks every time, no state.
        # Option previews are left out: they often hold quoted code whose comments say "see above".
        for field in ask_fields(tool_input, include_header=True, include_preview=False):
            m = POINTER_RE.search(field)
            if m:
                phrase = re.sub(r"\s+", " ", m.group(0)).strip()
                return "ptr:" + phrase

        # Rule (a2): when the harness does not support `!` shell-escape, block any
        # `!` command handoff in any judged field every time, with no state.
        if os.environ.get("SYG_HARNESS_SHELL_ESCAPE") == "0":
            bangs = list(dict.fromkeys(k for f in raw_fields for k in bang_handoffs_in(f)))
            if bangs:
                return "bang:" + "\n".join(c[:200] for c in bangs)

        # Rule (b): readable earlier-message pre-ask code in this turn.
        path = payload.get("transcript_path")
        if not isinstance(path, str) or not path or not os.path.isfile(path):
            return "ok"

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
                records.append((rec, ln))

        def is_genuine_user(entry):
            if entry.get("type") != "user" or entry.get("isMeta"):
                return False
            content = entry.get("message", {}).get("content")
            fb = "Stop hook feedback:"
            if isinstance(content, str):
                return len(content.strip()) > 0 and not content.lstrip().startswith(fb)
            if isinstance(content, list):
                for b in content:
                    if isinstance(b, dict) and b.get("type") == "text":
                        return not str(b.get("text") or "").lstrip().startswith(fb)
            return False

        turn_start = None
        for i in range(len(records) - 1, -1, -1):
            if not records[i][0].get("isSidechain") and is_genuine_user(records[i][0]):
                turn_start = i
                break
        if turn_start is None:
            return "ok"

        turn_rec, turn_raw = records[turn_start]
        turn = [rec for rec, _ in records[turn_start:] if not rec.get("isSidechain")]

        texts = []
        for entry in turn:
            if entry.get("type") != "assistant":
                continue
            content = entry.get("message", {}).get("content", []) or []
            if not isinstance(content, list):
                continue
            for block in content:
                if isinstance(block, dict) and block.get("type") == "text":
                    t = block.get("text", "") or ""
                    if isinstance(t, str) and t:
                        texts.append(t)
        if not texts:
            return "ok"

        norm_fields = [re.sub(r"\s+", " ", f) for f in raw_fields]

        def cmd_carried(key):
            return any(key in nf for nf in norm_fields)

        def fence_carried(blk):
            for ln in blk:
                norm_ln = re.sub(r"\s+", " ", ln)
                if not any(ln in rf or norm_ln in nf for rf, nf in zip(raw_fields, norm_fields)):
                    return False
            return True

        seen = set()
        block_rows = []  # ("F", shown, hk): an uncarried block, listed once
        fenced_cmds = set()  # commands inside a listed block: their block row carries them
        for t in texts:
            for blk in fenced_blocks(t):
                if fence_carried(blk):
                    continue
                hk = "F:" + "\n".join(blk)
                if hk in seen:
                    continue
                seen.add(hk)
                # One row per command line, all under the block's one key.
                for shown_ln in [ln for ln in blk if commands_in(ln)] or blk[:1]:
                    shown = re.sub(r"[\r\n\t]+", " ", shown_ln)[:80]
                    block_rows.append(("F", shown, hk))
                fenced_cmds.update(commands_in("\n".join(blk)))
        cmd_rows = []  # ("C", key, hk): an uncarried `!` command outside a listed block
        for t in texts:
            for key in commands_in(t):
                if cmd_carried(key) or key in fenced_cmds:
                    continue
                hk = "C:" + key
                if hk not in seen:
                    seen.add(hk)
                    cmd_rows.append(("C", key, hk))
        uncarried = cmd_rows + block_rows

        if not uncarried:
            return "ok"

        turn_uuid = turn_rec.get("uuid")
        if isinstance(turn_uuid, str) and turn_uuid.strip():
            turn_id = re.sub(r"\s+", "", turn_uuid.strip())
        else:
            turn_id = hashlib.sha1(turn_raw.encode("utf-8", "replace")).hexdigest()

        keys_sha1 = hashlib.sha1(
            "\n".join(sorted({hk for _, _, hk in uncarried})).encode("utf-8", "replace")
        ).hexdigest()
        ident = f"{turn_id}:{keys_sha1}"

        sid = payload.get("session_id")
        if not isinstance(sid, str) or not sid:
            sid = os.path.basename(path)
        skey = re.sub(r"[^A-Za-z0-9._-]", "_", sid)

        body = "\n".join(f"{k}\t{disp}" for k, disp, _ in uncarried)
        return f"code:{skey}\t{ident}\n{body}"
    except Exception:
        return "ok"


def _write_state(state_dir, state_file, ident):
    """write_state ported: mkdir, prune (regular files only, older than 7
    days, errors ignored), then the atomic temp-file write. False = the old
    `return 1`: the caller passes (never blocks without state)."""
    try:
        os.makedirs(state_dir, exist_ok=True)
    except OSError:
        return False
    # Prune regular files (not symlinks) older than 7 days; errors ignored.
    # `find -mtime +7` matches an age whose whole-day floor is above 7.
    now = time.time()
    try:
        with os.scandir(state_dir) as entries:
            for entry in entries:
                try:
                    if not entry.is_file(follow_symlinks=False):
                        continue
                    if (now - entry.stat().st_mtime) // 86400 > 7:
                        os.unlink(entry.path)
                except OSError:
                    pass
    except OSError:
        pass
    # Atomic write: temp file in the state dir, then rename onto the state file.
    try:
        fd, tmp = tempfile.mkstemp(prefix=".tmp.", dir=state_dir)
    except OSError:
        return False
    data = (ident + "\n").encode("utf-8")
    try:
        while data:
            data = data[os.write(fd, data):]
    except OSError:
        os.close(fd)
        try:
            os.unlink(tmp)
        except OSError:
            pass
        return False
    os.close(fd)
    try:
        os.replace(tmp, state_file)
    except OSError:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        return False
    return True


def check(payload_text):
    allow = (0, "", "")
    try:
        payload = json.loads(payload_text)
    except Exception:
        payload = None  # the old fd-3 read/parse failure: judge -> "ok"
    verdict = judge(payload)
    if not verdict or verdict == "ok":
        return allow

    if verdict.startswith("ptr:"):
        phrase = verdict[len("ptr:"):]
        stderr = (
            _BAR + "\n" +
            "ASK POINTS OUTSIDE ITSELF — blocked\n" +
            _BAR + "\n" +
            "This ask refers to text outside the dialog (\"" + phrase + "\").\n" +
            "Text written before an ask is hidden on some clients, so the user\n"
            "cannot see what it points to. Put what they need inside the question\n"
            "or option text, or end the turn with plain text and no ask.\n"
            "For a command the user needs: put the exact line in the question or an\n"
            "option and repeat it fenced in your closing message. If they must copy\n"
            "it before answering, end the turn with it fenced and no ask.\n" +
            _BAR + "\n"
        )
        return (2, "", stderr)

    if verdict.startswith("bang:"):
        bangs = verdict[len("bang:"):]
        lines = [
            _BAR,
            "UNSUPPORTED '!' COMMAND IN ASK — blocked",
            _BAR,
            "SYG_HARNESS_SHELL_ESCAPE=0: this client does not support `!`",
            "shell-escape commands, so the user cannot run `!`-prefixed lines",
            "from chat.",
            "",
            "Found in the ask:",
        ]
        for cmd in bangs.split("\n"):
            if cmd:
                lines.append("  ! " + cmd)
        lines += [
            "",
            "Hand a plain one-line command (no leading '!') for a separate",
            "terminal, or satisfy the gate another way.",
            _BAR,
        ]
        return (2, "", "\n".join(lines) + "\n")

    if not verdict.startswith("code:"):
        return allow

    first_nl = verdict.find("\n")
    header = verdict[len("code:"):] if first_nl == -1 else verdict[len("code:"):first_nl]
    body = "" if first_nl == -1 else verdict[first_nl + 1:]
    # bash IFS read parity: `read -r` strips leading/trailing IFS
    # whitespace from the whole line BEFORE field-splitting, so edge tabs go
    # first; then a tab RUN is one separator — the old `read -r skey ident`
    # collapsed interior runs, so split on runs, not the first single tab.
    header = header.strip("\t")
    parts = re.split(r"\t+", header, maxsplit=1)
    skey = parts[0]
    ident = parts[1] if len(parts) > 1 else ""
    if not skey or not ident:
        return allow

    state_dir = (os.environ.get("XDG_STATE_HOME")
                 or ((os.environ.get("HOME") or "") + "/.local/state")
                 ) + "/seyag/ask-pretext-guard"
    state_file = state_dir + "/" + skey
    try:
        with open(state_file, "rb") as f:
            first_line = f.readline().decode("utf-8", "replace").rstrip("\n")
    except OSError:
        first_line = ""
    if first_line == ident:
        return allow

    # State unwritable -> pass. Rule (b) never blocks without state, because a
    # retry would loop.
    if not _write_state(state_dir, state_file, ident):
        return allow

    lines = [
        _BAR,
        "ASK AFTER HIDDEN CODE — blocked once",
        _BAR,
        "Text written before an ask is hidden on some clients, so the user",
        "cannot see what it points to. Put what they need inside the question",
        "or option text, or end the turn with plain text and no ask.",
        "For a command the user needs: put the exact line in the question or an",
        "option and repeat it fenced in your closing message. If they must copy",
        "it before answering, end the turn with it fenced and no ask.",
        "",
        "Not inside the ask:",
    ]
    for row in body.split("\n"):
        # bash IFS read parity: edge tabs first, then a tab RUN is
        # one separator — see the header split above.
        row = row.strip("\t")
        parts = re.split(r"\t+", row, maxsplit=1)
        kind = parts[0]
        key = parts[1] if len(parts) > 1 else ""
        if kind == "C":
            if os.environ.get("SYG_HARNESS_SHELL_ESCAPE") == "0":
                lines.append("  " + key)
            else:
                lines.append("  ! " + key)
        elif kind == "F":
            lines.append("  fenced block: " + key)
    lines += [
        "",
        "This fires once per turn: if it was illustrative, ask again unchanged.",
        _BAR,
    ]
    return (2, "", "\n".join(lines) + "\n")
