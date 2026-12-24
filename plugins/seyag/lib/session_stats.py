"""The stats block behind bin/session-log's stats command: the per-driver process metrics
over local transcripts (stats_file, render_stats and their helpers). The time, display
and transcript-reading helpers come from session_common.
"""
import json
import os
import re
import shlex
from collections import Counter
from datetime import datetime

from credit_common import is_count
from session_common import FAR_FUTURE, FAR_PAST, REMINDER_RE, Reader, is_owner_turn, iso_utc, mask, result_text, warn

# Per-driver process metrics over local transcripts. The driver is the (model, message-id prefix)
# pair: the same model name can come from several lanes, and the id prefix tells them apart.

MID_TAG_RE = re.compile(r"^<([a-z][a-z0-9-]*)[\s>/]")
HOOK_ERR_RE = re.compile(r"^\w+:\w+ hook error: \[(.*?)\]:")
HOOK_INDEX_RE = re.compile(r"^command hook \d+$")
HOOK_BUNDLE_RE = re.compile(r"run\.sh[\"']?\s+--event\b")
RULE_LINE_RE = re.compile(r"[─-╿\-=_\s]*")
BYPASS_RE = re.compile(r"\b((?:SYG|HARNESS)_(?:ALLOW_[A-Z_]+|[A-Z_]+_CHECKED))=")
CLASSIFIER_REASON_RE = re.compile(r"Reason: \[([^\]]*)\]")
# How the harness opens a refusal. Matched at the start only (after reminders are stripped): an error
# that quotes one of these sentences (a grep, a log) is not a refusal. A prefix the harness adds in
# front of this sentence would show up as a drop in classifier-denied.
CLASSIFIER_DENIED_RE = re.compile(r"Permission (?:for this \w+ was )?denied by the Claude Code auto mode classifier")
# The openers of a refusal the owner declined or a hook or classifier denied, for asks. Matched at the
# start of the text after reminders are stripped; "Permission to use" ... "denied" stays on one line.
# No opener for "[Destructive": a classifier puts that tag inside its "Reason: [...]", after an opener CLASSIFIER_DENIED_RE reads.
DENY = re.compile(
    r"(Permission to use [^\n]*?denied|Permission for this tool use was denied|"
    r"Permission denied by (?:the )?(?:auto-mode )?classifier|The user doesn't want to proceed|"
    r"user rejected|The tool use was rejected)",
    re.I,
)
CLASSIFIER_NO_VERDICT_RE = re.compile(r"The server-side auto mode classifier gave no verdict")
OTHER_DENIED_RE = re.compile(r"Permission for this \w+ was denied by a built-in Claude Code |Permission to read \S[^\n]* has been denied\.")
ERROR_CLASSES = (("classifier-unavailable", re.compile(r"is temporarily unavailable")),
                 ("edit-miss", re.compile(r"String to replace not found")),
                 ("edit-multimatch", re.compile(r"Found \d+ matches of the string to replace")),
                 ("edit-noop", re.compile(r"No changes to make")), ("read-first", re.compile(r"File has not been read yet")),
                 ("stale-read", re.compile(r"File has been modified since read")),
                 ("missing-file", re.compile(r"File does not exist")), ("exit-code", re.compile(r"^Exit code \d+")))
EXIT_CODE_RE = re.compile(r"^Exit code (\d+)")
ENV_ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
SHORT_FLAG_RE = re.compile(r"-[A-Za-z]")
VALUE_SHORT_FLAGS = {"grep": frozenset("efmABCDd"), "rg": frozenset("efmABCgtTjM")}
COMPOUND_TOKS = frozenset((";", "&&", "||", "&"))
DEFAULT_EXPECTED_EXITS = (("grep", ("-c",), 1), ("grep", ("-q",), 1), ("diff", (), 1), ("test", (), 1), ("[", (), 1))
TOKEN_FIELDS = ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens")


def parse_expected_exits(raw):
    """Return [(cmd_head, args_tuple, code), ...] from SYG_SESSION_LOG_EXPECTED_EXITS."""
    if raw is None or raw.strip() == "":
        return list(DEFAULT_EXPECTED_EXITS)
    if raw.strip().lower() == "off":
        return []
    rules = list(DEFAULT_EXPECTED_EXITS)
    for raw_item in raw.split(","):
        item = raw_item.strip()
        if not item:
            continue
        if "=" not in item:
            warn(f"ignoring malformed SYG_SESSION_LOG_EXPECTED_EXITS entry {item!r}")
            continue
        prefix, code_str = item.rsplit("=", 1)
        code_str = code_str.strip()
        if not re.fullmatch(r"\d+", code_str):
            warn(f"ignoring malformed SYG_SESSION_LOG_EXPECTED_EXITS entry {item!r}")
            continue
        code = int(code_str)
        if not (1 <= code <= 255):
            warn(f"ignoring malformed SYG_SESSION_LOG_EXPECTED_EXITS entry {item!r}")
            continue
        try:
            prefix_tokens = shlex.split(prefix)
        except ValueError:
            warn(f"ignoring malformed SYG_SESSION_LOG_EXPECTED_EXITS entry {item!r}")
            continue
        if not prefix_tokens:
            warn(f"ignoring malformed SYG_SESSION_LOG_EXPECTED_EXITS entry {item!r}")
            continue
        head = os.path.basename(prefix_tokens[0])
        if not head:
            warn(f"ignoring malformed SYG_SESSION_LOG_EXPECTED_EXITS entry {item!r}")
            continue
        rules.append((head, tuple(prefix_tokens[1:]), code))
    return rules


def _has_leading_short_flag(rest, flag_char, cmd_name):
    """Return True if short flag -<flag_char> appears in leading option tokens of rest."""
    val_flags = VALUE_SHORT_FLAGS.get(cmd_name, frozenset())
    i = 0
    while i < len(rest):
        tok = rest[i]
        if tok == "--" or not tok.startswith("-") or tok == "-":
            break
        if tok.startswith("--"):
            i += 1
            continue
        for idx, ch in enumerate(tok[1:]):
            if ch == flag_char:
                return True
            if ch in val_flags:
                if idx == len(tok) - 2:
                    i += 1
                break
        i += 1
    return False


def expected_nonzero_label(result_text, cmd_str, rules):
    """Return the matching expected non-zero rule label for a Bash exit-code error, or None."""
    if not rules or not isinstance(cmd_str, str) or not cmd_str or "\n" in cmd_str or "\r" in cmd_str:
        return None
    text = result_text.strip()
    if HOOK_ERR_RE.match(text):
        return None
    m = EXIT_CODE_RE.match(text)
    if not m:
        return None
    code = int(m.group(1))
    try:
        lex = shlex.shlex(cmd_str, posix=True, punctuation_chars=True)
        lex.whitespace_split = True
        tokens = list(lex)
    except ValueError:
        return None
    if not tokens or any(tok in COMPOUND_TOKS for tok in tokens):
        return None
    pipe_idxs = [idx for idx, tok in enumerate(tokens) if tok in ("|", "|&")]
    if pipe_idxs:
        tokens = tokens[pipe_idxs[-1] + 1:]
    i = 0
    while i < len(tokens):
        tok = tokens[i]
        if ENV_ASSIGN_RE.match(tok):
            i += 1
        elif tok in ("command", "env"):
            if i + 1 < len(tokens) and tokens[i + 1].startswith("-"):
                break
            i += 1
        else:
            break
    tokens = tokens[i:]
    if not tokens:
        return None
    head, rest = os.path.basename(tokens[0]), tokens[1:]
    for rule_cmd, rule_args, rule_code in rules:
        if code != rule_code or head != rule_cmd:
            continue
        matched = False
        if not rule_args:
            matched = True
        elif rest[:len(rule_args)] == list(rule_args):
            matched = True
        elif (
            len(rule_args) == 1
            and SHORT_FLAG_RE.fullmatch(rule_args[0])
            and _has_leading_short_flag(rest, rule_args[0][1], head)
        ):
            matched = True
        if matched:
            return f"{' '.join((rule_cmd, *rule_args))}={rule_code}"
    return None


def str_or_none(v):
    """v when it is a string, else None: a value of another type counts as missing."""
    return v if isinstance(v, str) else None


def driver_key(m, sub=False):
    """The lane of one assistant message, or None for the <synthetic> placeholder."""
    model, mid = str_or_none(m.get("model")) or "?", str_or_none(m.get("id")) or ""
    if model == "<synthetic>":
        return None
    if mid.startswith("gen-"):
        key = f"openrouter:{model}"
    elif mid.startswith("msg_"):
        key = f"{'anthropic' if model.startswith('claude') else 'zai'}:{model}"
    else:
        key = f"unknown:{model}"
    return key + "/sub" if sub else key


def hook_name(bracket):
    tok = bracket.split()[-1].strip("\"'") if bracket.split() else "?"
    return re.sub(r"\.(sh|py|js)$", "", os.path.basename(tok)) or "?"


def banner_name(body):
    """The guard name from a plugin block's banner: the first body line that is not blank or a rule (box-drawing,
    dash, equals or underscore run), cut at the title's separator, lowercased and slugged, with runs of dashes
    collapsed, edge dashes stripped and the result capped at 60 characters (edge dashes stripped again after the
    cap). "" when there is none, so the caller falls back to the index."""
    line = next((ln for ln in body.splitlines() if not RULE_LINE_RE.fullmatch(ln)), "")
    title = re.split(r" — | - |:", line, maxsplit=1)[0].strip().lower()
    slug = re.sub(r"-+", "-", re.sub(r"[^a-z0-9-]", "", re.sub(r"[\s_]+", "-", title))).strip("-")
    return slug[:60].strip("-")


def hook_label(bracket, body):
    """hook_name, except an index or event-bundle bracket (command hook <N>, run.sh --event <Event>) names no guard,
    so its name comes from the banner in the body."""
    if HOOK_INDEX_RE.match(bracket) or HOOK_BUNDLE_RE.search(bracket):
        return banner_name(body) or hook_name(bracket)
    return hook_name(bracket)


def is_deny(stripped):
    """True when a tool error opens with one of the DENY refusal openers. stripped: the text without reminders or outer whitespace."""
    return DENY.match(stripped[:600]) is not None


def refusal(stripped):
    """The kind of refusal a tool error opens with: classifier, no-verdict, other, or None. stripped: as for is_deny."""
    if CLASSIFIER_DENIED_RE.match(stripped):
        return "classifier"
    if CLASSIFIER_NO_VERDICT_RE.match(stripped):
        return "no-verdict"
    if OTHER_DENIED_RE.match(stripped):
        return "other"
    return None


def error_class(text):
    text = REMINDER_RE.sub("", text).strip()
    if m := HOOK_ERR_RE.match(text):
        return "hook:" + mask(hook_label(m.group(1), text[m.end():]))
    kind = refusal(text)
    if kind == "classifier":
        r = CLASSIFIER_REASON_RE.search(text)
        return "classifier-denied:" + (mask(r.group(1))[:60] if r else "unbracketed")
    if kind == "no-verdict":
        return "classifier-unavailable"
    return next((name for name, rx in ERROR_CLASSES if rx.search(text)), "other")


def new_group():
    return {"ids": set(), "anon": 0, "tool_calls": 0, "tool_errors": 0, "expected_nonzero": 0,
            "owner": 0, "tagged": 0, "plain": 0,
            "tags": Counter(), "classes": Counter(), "expected": Counter(), "bypass": Counter()}


def stats_file(path, sub, gk, since, until, st, expected_rules=DEFAULT_EXPECTED_EXITS):
    """Fold one transcript into st; returns True when it contributed anything in the window."""
    seq, tool_drv, tool_pos, tool_cmd, tool_names, used = [], {}, {}, {}, [], False
    msgno, last_mid = 0, None  # tool_names entries are (name, reply number): a reply = one message.id
    for t, ts, e in Reader(path).scan():
        inwin = bool(ts and since <= ts < until)
        m = e.get("message")
        m = m if isinstance(m, dict) else {}
        if t == "assistant":
            drv = driver_key(m, sub)
            if drv is None:
                continue
            seq.append(("a", drv))
            g = st["groups"].setdefault(gk(drv), new_group()) if inwin else None
            mid = str_or_none(m.get("id"))
            if not mid or mid != last_mid:
                msgno += 1
            last_mid = mid
            content = m.get("content")
            for p in content if isinstance(content, list) else []:
                if isinstance(p, dict) and p.get("type") == "tool_use":
                    pid = str_or_none(p.get("id"))
                    name = p.get("name") if isinstance(p.get("name"), str) else "?"
                    if pid:
                        tool_drv[pid], tool_pos[pid] = drv, len(tool_names)
                        if name == "Bash" and isinstance(p.get("input"), dict) and isinstance(p["input"].get("command"), str):
                            tool_cmd[pid] = p["input"]["command"]
                    tool_names.append((name, msgno))
                    if inwin:
                        g["tool_calls"] += 1
                        text = json.dumps(p.get("input"), ensure_ascii=False)
                        for bypass in set(BYPASS_RE.findall(f'{name} {text}')):
                            g["bypass"][bypass] += 1
            if inwin:
                used = True
                if mid:
                    g["ids"].add(mid)
                else:
                    g["anon"] += 1
                st["anon"] += not mid
                u = m.get("usage")
                u = u if isinstance(u, dict) else {}
                key = (gk(drv), mid, str_or_none(e.get("requestId"))) if mid else ("anon", st["anon"])
                cur = st["usage"].setdefault(key, [gk(drv)] + [0] * len(TOKEN_FIELDS))
                for i, f in enumerate(TOKEN_FIELDS, 1):
                    # A count that is not a usable one is 0: a bool, a negative, or 10**15 or more. The bound
                    # is below the float range because the sums and the text report's division overflow on a huge int.
                    n = u.get(f)
                    n = n if is_count(n) else 0
                    cur[i] = max(cur[i], n)
        elif not inwin:
            continue
        elif t == "user":
            c = m.get("content")
            for p in c if isinstance(c, list) else []:
                if isinstance(p, dict) and p.get("type") == "tool_result" and p.get("is_error"):
                    seq.append(("e", str_or_none(p.get("tool_use_id")), result_text(p)))
            if is_owner_turn(t, e, sub):
                seq.append(("o",))
        elif t == "queue-operation" and e.get("operation") == "enqueue" and isinstance(e.get("content"), str):
            seq.append(("m", e["content"]))
    nxt, n = [None] * len(seq), None
    for i in range(len(seq) - 1, -1, -1):
        n = seq[i][1] if seq[i][0] == "a" else n
        nxt[i] = n
    prev = None
    for i, it in enumerate(seq):
        if it[0] == "a":
            prev = it[1]
            continue
        used = True
        if it[0] == "e":
            drv = tool_drv.get(it[1]) or prev or "unknown:?"
        else:
            drv = nxt[i] or prev or "unknown:?"
        g = st["groups"].setdefault(gk(drv), new_group())
        if it[0] == "o":
            g["owner"] += 1
        elif it[0] == "m":
            tag = MID_TAG_RE.match(it[1].lstrip())
            g["tagged" if tag else "plain"] += 1
            if tag:
                g["tags"][tag.group(1)] += 1
        else:
            exp = expected_nonzero_label(it[2], tool_cmd.get(it[1]), expected_rules)
            if exp is not None:
                g["expected_nonzero"] += 1
                g["expected"][exp] += 1
            else:
                cls = error_class(it[2])
                g["tool_errors"] += 1
                g["classes"][cls] += 1
                if cls.startswith("hook:"):
                    r = st["retries"].setdefault(cls[5:], Counter())
                    r["blocks"] += 1
                    pos = tool_pos.get(it[1])
                    later = next((n for n, k in tool_names[pos + 1:] if k > tool_names[pos][1]), None) if pos is not None else None
                    r["retried" if later is not None and later == tool_names[pos][0] else "moved_on"] += 1
    return used


def label(key):
    return "|".join(key)


def render_stats(a, since, until, st, files, subs):
    rows = sorted(st["groups"].items(), key=lambda kv: -len(kv[1]["ids"]) - kv[1]["anon"])
    tok = {k: [0] * len(TOKEN_FIELDS) for k in st["groups"]}
    for gkey, *vals in st["usage"].values():
        for i, v in enumerate(vals):
            tok[gkey][i] += v
    if a.json:
        out = {"since": iso_utc(since), "until": iso_utc(until), "by": a.by, "groups": [], "retries": {h: {k: c[k] for k in ("blocks", "retried", "moved_on")} for h, c in st["retries"].items()},
               "transcripts": files, "subagent_files": subs}
        for key, g in rows:
            out["groups"].append({"key": list(key), "replies": len(g["ids"]) + g["anon"], "tool_calls": g["tool_calls"],
                                  "tool_errors": g["tool_errors"], "expected_nonzero": g["expected_nonzero"],
                                  "owner_turns": g["owner"], "midturn_tagged": g["tagged"],
                                  "midturn_plain": g["plain"], "midturn_tags": dict(g["tags"]),
                                  **dict(zip(TOKEN_FIELDS, tok[key])), "error_classes": dict(g["classes"]),
                                  "expected_nonzero_classes": dict(g["expected"]), "bypass": dict(g["bypass"])})
        print(json.dumps(out, indent=1))
        return
    fmt = lambda dt, edge: edge if dt in (FAR_PAST, FAR_FUTURE) else dt.astimezone().strftime("%Y-%m-%d %H:%M")
    tz = datetime.now().astimezone().tzname()
    print(f"# session-log stats  {fmt(since, 'beginning')} → {fmt(until, 'end')}  (local transcripts{' + subagents' if a.subagents else ''}; times local ({tz}))")
    ncols = 1 if a.by == "driver" else 2
    heads = ["project" if a.by == "slug" else "session"] * (a.by != "driver") + ["driver"]
    w = [max([len(k[i]) for k, _ in rows] + [len(heads[i])]) for i in range(ncols)]
    print("  ".join(h.ljust(x) for h, x in zip(heads, w))
          + "  replies  tools  errors  err%  owner  mid(tag/plain)  in_tok  out_tok")
    for key, g in rows:
        t = tok[key]
        pct = f"{g['tool_errors'] / g['tool_calls'] * 100:.1f}" if g["tool_calls"] else "-"
        print("  ".join(k.ljust(x) for k, x in zip(key, w)) + f"  {len(g['ids']) + g['anon']:>7}  {g['tool_calls']:>5}  {g['tool_errors']:>6}  {pct:>4}  "
              f"{g['owner']:>5}  {str(g['tagged']) + '/' + str(g['plain']):>14}  {round((t[0] + t[1] + t[2]) / 1000):>5}K  {round(t[3] / 1000):>6}K")
    for title, field in (("error classes", "classes"), ("expected non-zero", "expected"), ("bypass prefixes", "bypass")):
        print(f"## {title}")
        tot = Counter()
        for _, g in rows:
            tot.update(g[field])
        for name, n in tot.most_common():
            pairs = " ".join(f"{label(k)}={g[field][name]}" for k, g in rows if g[field][name])
            print(f"{name}  {pairs}  total={n}")
        if not tot:
            print("none")
    print("## retry after hook block")
    for h, c in sorted(st["retries"].items(), key=lambda kv: -kv[1]["blocks"]):
        print(f"{h}  blocks={c['blocks']} retried={c['retried']} moved_on={c['moved_on']}")
    print(f"{len(rows)} groups, {files} transcripts" + (f", {subs} subagent files" if a.subagents else ""))
