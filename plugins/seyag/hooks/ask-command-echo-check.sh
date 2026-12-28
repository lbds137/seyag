#!/usr/bin/env bash
# Stop hook: when an AskUserQuestion in the current turn carried a runnable line
# (a `!` command, a URL, or a command from a fenced block written before the ask)
# that the closing message does not repeat in a copyable form, block the stop once
# and ask for the repeat.
#
# Why it matters: on a phone client, text inside an AskUserQuestion dialog cannot
# be selected or copied, and text written before the ask is hidden. The owner
# answers the ask, THEN needs the command or link in the turn's closing message
# (the ask is blocking inside a turn: its answer returns as a tool_result and the
# turn continues, so the closing text comes after the answer).
#
# What counts as runnable, per ask (question text, and each option's label,
# description and preview, scanned field by field, never joined):
#   - a `!` command: a `!` at a line start or after whitespace, `(` or a
#     backtick, then at least one space (`!flag` is code negation), then a
#     first token that is not prose ("the one ! line"). Inside
#     a backtick span the command ends at the closing backtick, else at the end
#     of the line. A `!` whose command starts with a backtick is not detected.
#   - a URL (http/https), unless it is a placeholder (`/i/<code>`), an RFC 2606
#     example/test host, localhost or 127.0.0.1.
#   - a plain command: a line of a fenced block in a main-lane assistant text of
#     the turn written BEFORE the ask, that the ask carries in its question or an
#     option label or description (previews are left out: they quote code to
#     choose between). A leading `!` or `$ ` is dropped and whitespace collapsed;
#     a line under 8 chars, without a space, or starting with `#` or `//` is
#     skipped, as is one a listed `!` command equals or runs on from. The banner
#     shows it without `!`.
# Multi-word backtick spans are NOT a trigger: measured, they are mostly command
# mentions rather than things to run.
#
# What satisfies it, in the closing text (the Stop envelope's
# last_assistant_message when non-blank, else the last text block after the last
# AskUserQuestion): a fenced code block line carrying the command, `!` or plain
# (after dropping a leading `!` or `$ `), or for a URL a fenced line holding it or
# a line that is the URL alone (an optional list bullet, and surrounded by any of
# the marks `` ` ``, `<`, `>`, `*`, `_`, balanced or not). The link taken from the ask loses a trailing
# `*` always, and trailing `_` only when a `_` stands right before the link, so a
# real URL ending in `*`, or in `_` after such a mark, is shown without it.
# Inline backticks and prose mentions do not count. A fenced line satisfies a URL
# when it contains it as a substring, so a longer URL that starts with the key
# also passes. Only the last text block is the closing message: a repeat in an
# earlier block after the ask does not count. An envelope field equal to the text
# written before the ask is still judged as the closing: a lagging transcript
# cannot tell a repeat after the ask from the older text, so the hook fails open.
# The command match is loose: a fenced line that CONTAINS the key satisfies it,
# and so does a fenced line of at least 6 chars that is a whole-word prefix of
# the key (the ask's unbackticked line can run on into prose), so a shorter echo
# can pass; accepted under fail-open. With a blank or absent envelope field
# (the fallback path), the judged closing is the last transcript text after the
# last ask. When the turn ends on a closing recorded only as signed-empty
# thinking blocks, an Anthropic-lane shape (TASK-67), the closing exists but is
# unreadable, so the gate passes: fail-open, rather than block once demanding a
# repeat that may have been written (TASK-262). A turn with no assistant entry
# after the ask is still judged, and blocks when the command is unechoed.
#
# Enforcement geometry mirrors blocking-question-channel-check.sh: a tail read of
# the transcript, a strict turn boundary (no genuine user entry found → silent),
# fail-open on every external failure (no jq, no python3, unreadable or
# unparseable transcript).
#
# Block-once is per ask, not per stop chain: asks often happen inside a retry that
# another Stop hook triggered, so the stop that follows them carries
# `stop_hook_active: true` and a flag-based exit would never judge them. The hook
# judges every stop and blocks at most once per LAST AskUserQuestion of the turn
# (its tool_use id, else a hash of its input), remembered in a state file under
# ${XDG_STATE_HOME:-~/.local/state}/seyag/ask-command-echo-check/<session key>.
# If that file cannot be written it blocks only when `stop_hook_active` is false.
# State files older than 7 days are pruned on each write (same convention as
# cwd-drift-guard).
# A "Stop hook feedback:" user entry is not a turn boundary.
#
# Harness shell-escape guard (`SYG_HARNESS_SHELL_ESCAPE=0`): on clients without
# `!` shell-escape support, also scans the turn's closing text (even with no
# AskUserQuestion, and using `last_assistant_message` alone when no transcript
# is present or readable) for `!` command handoffs via `bang_handoffs_in` and
# blocks once per turn (same per-session state file, or `stop_hook_active` when
# both `session_id` and `transcript_path` are empty), and omits the leading `! `
# in the ask-echo `miss:` banner. On the no-transcript path (`turn_id == "lam"`),
# identical bang text is suppressed once per session key (or once per stop chain
# when `session_id` is also empty). Unset or any other value keeps `!` supported
# (behavior unchanged).
#
# Pinned by ask-command-echo-check.probe.sh.

set -uo pipefail

INPUT=$(cat)

ACTIVE=$(jq -r '.stop_hook_active // false' <<<"$INPUT" 2>/dev/null || echo "false")

TRANSCRIPT=$(jq -r '.transcript_path // empty' <<<"$INPUT" 2>/dev/null || echo "")
# Stop envelope's last_assistant_message: closing text before the async transcript catches up.
LAM=$(jq -r '.last_assistant_message // empty' <<<"$INPUT" 2>/dev/null || echo "")
if [ -z "$TRANSCRIPT" ] || [ ! -f "$TRANSCRIPT" ]; then
  if [ "${SYG_HARNESS_SHELL_ESCAPE:-}" != "0" ] || [ -z "$LAM" ]; then
    exit 0
  fi
fi

HOOKS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
HOOK_LIB="$HOOKS_DIR/lib"

SESSION_ID=$(jq -r '.session_id // empty' <<<"$INPUT" 2>/dev/null || echo "")
STATE_DIR=""
STATE_FILE=""
PREV_IDENT=""
if [ -n "$SESSION_ID" ] || [ -n "$TRANSCRIPT" ]; then
  SKEY=${SESSION_ID:-$(basename "$TRANSCRIPT")}
  SKEY=$(printf '%s' "$SKEY" | tr -c 'A-Za-z0-9._-' '_')
  STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/seyag/ask-command-echo-check"
  STATE_FILE="$STATE_DIR/$SKEY"
  if [ -f "$STATE_FILE" ]; then
    PREV_IDENT=$(head -n 2 "$STATE_FILE" 2>/dev/null || echo "")
  fi
fi

VERDICT=$(HOOK_LIB="$HOOK_LIB" TRANSCRIPT="$TRANSCRIPT" LAM="$LAM" PREV_IDENT="$PREV_IDENT" SYG_HARNESS_SHELL_ESCAPE="${SYG_HARNESS_SHELL_ESCAPE:-}" python3 -I "${SYG_PY_CACHE_ARG:--B}" << 'PYEOF'
import hashlib, json, os, re, sys

sys.path.insert(0, os.environ["HOOK_LIB"])
from ask_detect import ask_fields, bang_handoffs_in, commands_in, fenced_blocks  # noqa: E402
from turn_scan import is_signed_empty  # noqa: E402


def norm_cmd(line):
    """A fenced line as a command: no leading `!` or `$ `, whitespace collapsed."""
    return re.sub(r"\s+", " ", re.sub(r"^(?:!|\$ )\s*", "", line)).strip()


def judge():
    no_bang = os.environ.get("SYG_HARNESS_SHELL_ESCAPE") == "0"
    lam = os.environ.get("LAM", "")
    path = os.environ.get("TRANSCRIPT", "")

    ask_inputs = []
    ask_fenced = []  # per ask: the fenced lines written before it in this turn
    fenced_so_far = []
    last_ask_id = ""
    text_after_ask = ""
    last_text = ""
    turn_id = "lam"
    closing_any = ""

    if path and os.path.isfile(path):
        # Tail read: a long session's transcript can be hundreds of MB and this runs
        # at every turn end.
        tail_bytes = 4_000_000
        try:
            with open(path, "rb") as f:
                f.seek(0, os.SEEK_END)
                size = f.tell()
                f.seek(max(0, size - tail_bytes))
                data = f.read()
        except OSError:
            if no_bang and lam.strip():
                closing_any = lam
                turn_id = "lam"
                ask_inputs = []
            else:
                return "ok"
        else:
            lines = data.decode("utf-8", "replace").splitlines()
            if size > tail_bytes and lines:
                lines = lines[1:]  # the first line is cut mid-record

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

            # A user entry carrying real text, not a tool_result envelope: the turn boundary.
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
                if no_bang and lam.strip():
                    closing_any = lam
                    turn_id = "lam"
                    ask_inputs = []
                else:
                    return "ok"  # strict: only judge asks known to be in this turn
            else:
                turn_rec, turn_raw = records[turn_start]
                turn_uuid = turn_rec.get("uuid")
                if isinstance(turn_uuid, str) and turn_uuid.strip():
                    turn_id = re.sub(r"\s+", "", turn_uuid.strip())
                else:
                    turn_id = hashlib.sha1(turn_raw.encode("utf-8", "replace")).hexdigest()
                turn = [rec for rec, _ in records[turn_start:] if not rec.get("isSidechain")]

                # Walk the turn's assistant blocks in order: asks, the last text after
                # the last ask, and the last text block in the turn overall.
                for entry in turn:
                    if entry.get("type") != "assistant":
                        continue
                    content = entry.get("message", {}).get("content", []) or []
                    if not isinstance(content, list):
                        continue
                    for block in content:
                        if not isinstance(block, dict):
                            continue
                        if block.get("type") == "tool_use" and block.get("name") == "AskUserQuestion":
                            ask_inputs.append(block.get("input") or {})
                            ask_fenced.append(list(fenced_so_far))
                            last_ask_id = block.get("id") if isinstance(block.get("id"), str) else ""
                            text_after_ask = ""
                        elif block.get("type") == "text":
                            t = block.get("text", "") or ""
                            text_after_ask = t
                            last_text = t
                            fenced_so_far.extend(ln for blk in fenced_blocks(t) for ln in blk)

                # Empty-closing disposition (TASK-262): blank LAM and a turn ending on a
                # signed-empty thinking entry means a closing exists that the transcript
                # does not carry, so pass (fail open) rather than demand a repeat that
                # may have been written. Visible text before that entry is not the closing
                # (the closing is the entry whose prose is missing), so it is not judged
                # either. A turn with nothing after the ask is still judged.
                assistant_entries = [e for e in turn if e.get("type") == "assistant"]
                if not lam.strip() and assistant_entries and is_signed_empty(assistant_entries[-1]):
                    return "ok"
                closing_any = lam if lam.strip() else (text_after_ask if ask_inputs else last_text)
    elif no_bang and lam.strip():
        closing_any = lam
        turn_id = "lam"
        ask_inputs = []
    else:
        return "ok"

    prev_idents = {ln for ln in os.environ.get("PREV_IDENT", "").splitlines() if ln}
    if no_bang:
        bangs = list(dict.fromkeys(bang_handoffs_in(closing_any)))
        if bangs:
            b_sha = hashlib.sha1("\n".join(sorted(bangs)).encode("utf-8", "replace")).hexdigest()
            ident = f"bang:{turn_id}:{b_sha}"
            if ident not in prev_idents:
                return "bang:" + ident + "\n" + "\n".join(c[:200] for c in bangs)

    if not ask_inputs:
        return "ok"

    url_re = re.compile(r"https?://[^\s<>`\"'\])]+")
    skip_hosts = ("example.com", "example.net", "example.org")
    skip_suffixes = (".example", ".test", ".invalid", ".localhost")

    def urls_in(text):
        out = []
        for m in url_re.finditer(text):
            if text[m.end():m.end() + 1] == "<":
                continue
            url = m.group(0).rstrip(".,;:!?*")
            if text[:m.start()].endswith("_"):
                url = url.rstrip("_").rstrip(".,;:!?*")
            host = re.split(r"[/?#]", url.split("://", 1)[1], maxsplit=1)[0]
            host = host.rsplit("@", 1)[-1]
            host = re.sub(r":\d*$", "", host).lower()
            if host in ("localhost", "127.0.0.1"):
                continue
            if any(host == d or host.endswith("." + d) for d in skip_hosts):
                continue
            if host.endswith(skip_suffixes):
                continue
            out.append(url)
        return out

    keys = []  # (kind, key), deduped, first-seen order
    seen = set()
    for inp in ask_inputs:
        for text in ask_fields(inp):
            for kind, found in (("C", commands_in(text)), ("U", urls_in(text))):
                for key in found:
                    if (kind, key) not in seen:
                        seen.add((kind, key))
                        keys.append((kind, key))
    # P: a plain fenced line written before an ask and carried by that ask. Option
    # previews are left out: they quote code to choose between.
    cmd_keys = [key for kind, key in keys if kind == "C"]
    for inp, lines_before in zip(ask_inputs, ask_fenced):
        fields = [re.sub(r"\s+", " ", f) for f in ask_fields(inp, include_preview=False)]
        for line in lines_before:
            key = norm_cmd(line)
            if len(key) < 8 or " " not in key or key.startswith(("#", "//")):
                continue
            # A `!` key is the same command when equal (C drops end punctuation)
            # or when it runs on into prose; a shorter one is another command.
            bare = key.rstrip(" .,;:?!)")
            if ("P", key) in seen or any(c == bare or c.startswith(key + " ") for c in cmd_keys):
                continue
            if any(key in f for f in fields):
                seen.add(("P", key))
                keys.append(("P", key))
    if not keys:
        return "ok"

    closing = closing_any

    fenced = []
    in_fence = False
    closing_lines = closing.splitlines()
    for ln in closing_lines:
        s = ln.strip()
        if s.startswith("```") or s.startswith("~~~"):
            in_fence = not in_fence
            continue
        if in_fence:
            fenced.append(norm_cmd(s))

    def satisfied(kind, key):
        if kind in ("C", "P"):
            for L in fenced:
                if not L:
                    continue
                if L == key or key in L:
                    return True
                if len(L) >= 6 and key.startswith(L + " "):
                    return True
            return False
        if any(key in L for L in fenced):
            return True
        return any(
            re.fullmatch(r"[`<>*_]*" + re.escape(key) + r"[`<>*_]*",
                         re.sub(r"^[-*]\s+", "", ln.strip()).strip())
            for ln in closing_lines
        )

    missing = [(k, key) for k, key in keys if not satisfied(k, key)]
    if not missing:
        return "ok"
    ident = last_ask_id.strip()
    if not ident:
        ident = "sha1:" + hashlib.sha1(
            json.dumps(ask_inputs[-1], sort_keys=True).encode("utf-8", "replace")
        ).hexdigest()
    ident = re.sub(r"\s+", "", ident)
    return "miss:" + ident + "\n" + "\n".join(f"{k}\t{key[:200]}" for k, key in missing)


try:
    print(judge())
except Exception:
    print("ok")
PYEOF
) || exit 0

KIND_TAG=""
case $VERDICT in
  miss:*)
    KIND_TAG="miss"
    IDENT=${VERDICT%%$'\n'*}
    IDENT=${IDENT#miss:}
    ;;
  bang:*)
    KIND_TAG="bang"
    IDENT=${VERDICT%%$'\n'*}
    IDENT=${IDENT#bang:}
    ;;
  *) exit 0 ;;
esac
BODY=${VERDICT#*$'\n'}

# Block once per ask/turn: skip when the state file already holds this identity.
if [ -z "$STATE_FILE" ]; then
  # LAM-only call without session_id: skip shared state file, use native once-per-stop-chain rule.
  [ "$ACTIVE" = "true" ] && exit 0
else
  if [ -n "$PREV_IDENT" ] && grep -Fxq -- "$IDENT" < <(printf '%s\n' "$PREV_IDENT"); then
    exit 0
  fi
  write_state() {
    local tmp line
    mkdir -p "$STATE_DIR" || return 1
    # Prune regular files (not symlinks) older than 7 days; errors ignored.
    find "$STATE_DIR" -maxdepth 1 -type f -mtime +7 -exec rm -f -- {} + 2>/dev/null || true
    # Atomic write: keep at most one line per kind (bang: vs miss:) so an
    # illustrative bang retry falling through to miss: does not forget bang:.
    tmp=$(mktemp "$STATE_DIR/.tmp.XXXXXX") || return 1
    if {
      while IFS= read -r line; do
        [ -n "$line" ] || continue
        if [ "$KIND_TAG" = "bang" ]; then
          case $line in bang:*) continue ;; esac
        else
          case $line in bang:*) ;; *) continue ;; esac
        fi
        printf '%s\n' "$line"
      done <<<"$PREV_IDENT"
      printf '%s\n' "$IDENT"
    } >"$tmp" && mv -f "$tmp" "$STATE_FILE"; then
      return 0
    fi
    rm -f -- "$tmp"
    return 1
  }
  if ! write_state 2>/dev/null; then
    # State unwritable: fall back to the native once-per-stop-chain rule, never fail closed.
    [ "$ACTIVE" = "true" ] && exit 0
  fi
fi

if [ "$KIND_TAG" = "bang" ]; then
  cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
UNSUPPORTED '!' COMMAND — blocked once
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
SYG_HARNESS_SHELL_ESCAPE=0: this client does not support `!`
shell-escape commands, so the user cannot run `!`-prefixed lines
from chat.

Found in the closing message:
MSG
  while IFS= read -r CMD; do
    [ -n "$CMD" ] && printf >&2 '  ! %s\n' "$CMD"
  done <<<"$BODY"
  cat >&2 << 'MSG'

Replace each one with a plain command (no leading '!') in a fenced
code block for a separate terminal, then end the turn. If a line was
illustrative, say so in one line and stop again (this gate fires
only once per turn).
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
  exit 2
fi

cat >&2 << 'MSG'
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
ASK-DIALOG COMMAND — not repeated in the closing message
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
An AskUserQuestion this turn carried a command or link. Dialog text
can't be copied on a phone, and text written before the ask is hidden
there, so the owner needs it in your closing message.

Missing from the closing message:
MSG
while IFS=$'\t' read -r KIND KEY; do
  case $KIND in
    C)
      if [ "${SYG_HARNESS_SHELL_ESCAPE:-}" = "0" ]; then
        printf >&2 '  %s\n' "$KEY"
      else
        printf >&2 '  ! %s\n' "$KEY"
      fi
      ;;
    P | U) printf >&2 '  %s\n' "$KEY" ;;
  esac
done <<<"$BODY"
if [ "${SYG_HARNESS_SHELL_ESCAPE:-}" = "0" ]; then
  cat >&2 << 'MSG'

Repeat each one now in a fenced code block (without a leading '!';
a link may instead stand alone on its own line), then end the turn.
If a line was illustrative (nothing the user runs or opens), say so
in one line and stop again (this gate fires only once per ask).
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
else
  cat >&2 << 'MSG'

Repeat each one now in a fenced code block (a link may instead stand
alone on its own line), then end the turn. If a line was illustrative
(nothing the user runs or opens), say so in one line and stop again (this
gate fires only once per ask).
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
MSG
fi
exit 2
