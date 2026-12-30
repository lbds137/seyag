#!/bin/bash
# Probe for plugins/seyag/hooks/lib/agy_transcript.py: conversion of an agy
# step-record transcript to Claude shape (TASK-420). Fixtures are inline with
# invented content; each row is a separate assertion printed as ok/FAIL.
#
# Usage: tests/agy-transcript.probe.sh   (from anywhere)

set -uo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LIB="$REPO/plugins/seyag/hooks/lib"
# shellcheck source=tests/deep-line-row.sh
. "$REPO/tests/deep-line-row.sh" || { echo "FAIL: cannot source tests/deep-line-row.sh"; exit 1; }

TMP=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$TMP"' EXIT

OUT="$TMP/out.txt"
LIB="$LIB" TMP="$TMP" python3 -I -B - >"$OUT" 2>&1 <<'PYEOF'
import json
import os
import sys
import time

lib = os.environ["LIB"]
tmp = os.environ["TMP"]
sys.path.insert(0, lib)
import agy_transcript as at  # noqa: E402
import handback_tasks  # noqa: E402
import turn_scan  # noqa: E402

failed = 0


def row(label, cond, detail=""):
    global failed
    if cond:
        print(f"ok   {label}")
    else:
        failed = 1
        print(f"FAIL {label} {detail}")


def user(i, text, source="USER_EXPLICIT"):
    return {"step_index": i, "type": "USER_INPUT", "source": source,
            "content": f"<USER_REQUEST>{text}</USER_REQUEST>"}


def planner(i, content=None, calls=None, thinking=None):
    s = {"step_index": i, "type": "PLANNER_RESPONSE", "source": "MODEL"}
    if content is not None:
        s["content"] = content
    if calls is not None:
        s["tool_calls"] = calls
    if thinking is not None:
        s["thinking"] = thinking
    return s


def generic(i, content="result", **extra):
    s = {"step_index": i, "type": "GENERIC", "source": "MODEL", "content": content,
         "status": "DONE"}
    s.update(extra)
    return s


def results(recs):
    out = []
    for r in recs:
        c = r.get("message", {}).get("content")
        if r["type"] == "user" and isinstance(c, list):
            out += [b for b in c if b.get("type") == "tool_result"]
    return out


def write_src(path, steps, final_newline=True):
    with open(path, "w", encoding="utf-8") as fh:
        for n, s in enumerate(steps):
            last = n == len(steps) - 1
            fh.write(json.dumps(s) + ("\n" if (final_newline or not last) else ""))


def read_out(path):
    with open(path, encoding="utf-8") as fh:
        return [json.loads(x) for x in fh if x.strip()]


# 1. no-tool turn
recs, _ = at.convert_records(
    [user(0, "Merge?"), planner(1, content="Yes, merging now.")], None)
row("1. no-tool turn yields 2 records", len(recs) == 2, recs)
row("1. user record text is 'Merge?'",
    recs[0]["type"] == "user" and recs[0]["message"]["content"][0]["text"] == "Merge?"
    and "isMeta" not in recs[0], recs[0])
row("1. assistant record has a text block",
    recs[1]["type"] == "assistant"
    and recs[1]["message"]["content"] == [{"type": "text", "text": "Yes, merging now."}]
    and recs[1]["message"]["id"] == "agy-1", recs[1])

# 2. tool turn with two calls and positional pairing
steps = [
    user(0, "Check it"),
    planner(1, calls=[
        {"name": "run_command", "args": {"CommandLine": "ls"}},
        {"name": "read_file", "args": {"Path": "/x"}},
    ]),
    generic(2, "first"),
    generic(3, "second"),
    planner(4, content="All done."),
]
recs, st = at.convert_records(steps, None)
uses = [b for r in recs if r["type"] == "assistant" for b in r["message"]["content"]
        if b["type"] == "tool_use"]
res = results(recs)
row("2. tool_use ids are agy-1-0 and agy-1-1",
    [u["id"] for u in uses] == ["agy-1-0", "agy-1-1"], uses)
row("2. tool_use names map to Bash and Read",
    [u["name"] for u in uses] == ["Bash", "Read"], uses)
row("2. results pair in call order",
    [(r["tool_use_id"], r["content"]) for r in res]
    == [("agy-1-0", "first"), ("agy-1-1", "second")], res)
row("2. closing text present",
    recs[-1]["message"]["content"] == [{"type": "text", "text": "All done."}], recs[-1])
row("2. pending drained after both results", st["pending"] == [], st)

# 3. is_error from exit_code / error
steps = [
    user(0, "go"),
    planner(1, calls=[{"name": "run_command", "args": {"CommandLine": "a"}},
                      {"name": "run_command", "args": {"CommandLine": "b"}},
                      {"name": "run_command", "args": {"CommandLine": "c"}}]),
    generic(2, "r1", exit_code=1),
    generic(3, "r2", error="x"),
    generic(4, "r3"),
]
res = results(at.convert_records(steps, None)[0])
row("3. exit_code 1 -> is_error true", res[0]["is_error"] is True, res)
row("3. error 'x' -> is_error true", res[1]["is_error"] is True, res)
row("3. plain result -> is_error false", res[2]["is_error"] is False, res)
res0 = results(at.convert_records([
    user(0, "go"),
    planner(1, calls=[{"name": "run_command", "args": {"CommandLine": "a"}}]),
    generic(2, "ok", exit_code=0),
], None)[0])
row("3. exit_code 0 -> is_error false", res0[0]["is_error"] is False, res0)

# 4. unmatched: 2 calls, 1 result, EOF
recs, st = at.convert_records([
    user(0, "go"),
    planner(1, calls=[{"name": "run_command", "args": {"CommandLine": "a"}},
                      {"name": "read_file", "args": {"Path": "/y"}}]),
    generic(2, "only"),
], None)
row("4. one tool_result only", len(results(recs)) == 1, recs)
row("4. second id stays pending", st["pending"] == ["agy-1-1"], st)

# 5. ERROR_MESSAGE between calls and results
recs, st = at.convert_records([
    user(0, "go"),
    planner(1, calls=[{"name": "run_command", "args": {"CommandLine": "a"}}]),
    {"step_index": 2, "type": "ERROR_MESSAGE", "source": "SYSTEM", "content": "boom"},
    generic(3, "late"),
], None)
row("5. GENERIC after ERROR_MESSAGE is skipped", results(recs) == [], recs)
row("5. pending cleared", st["pending"] == [], st)

# 6. peer mail is meta and does not start the turn
recs, _ = at.convert_records([
    user(0, "Real ask"),
    planner(1, calls=[{"name": "read_file", "args": {"Path": "/z"}}]),
    generic(2, "z"),
    {"step_index": 3, "type": "USER_INPUT", "source": "USER_EXPLICIT",
     "content": "<USER_REQUEST>[PEER MAIL from x] hello</USER_REQUEST>"},
    planner(4, content="Noted."),
], None)
peer = [r for r in recs if r.get("isMeta")]
row("6. peer mail record has isMeta true", len(peer) == 1 and peer[0]["type"] == "user", recs)
turn = turn_scan.current_turn(recs)
row("6. current_turn starts at the earlier genuine user record",
    bool(turn) and turn[0]["message"]["content"][0]["text"] == "Real ask", turn[:1])

# 7. manage_task mapping
recs, _ = at.convert_records([
    user(0, "go"),
    planner(1, calls=[
        {"name": "manage_task", "args": {"Action": "kill", "TaskId": "bg-1"}},
        {"name": "manage_task", "args": {"Action": "status", "TaskId": "bg-1"}},
        {"name": "schedule", "args": {"When": "later"}},
    ]),
], None)
uses = [b for b in recs[1]["message"]["content"] if b["type"] == "tool_use"]
row("7. manage_task kill -> TaskStop with task_id",
    uses[0]["name"] == "TaskStop" and uses[0]["input"] == {"task_id": "bg-1"}, uses[0])
row("7. manage_task status stays raw", uses[1]["name"] == "manage_task", uses[1])
row("7. schedule stays raw", uses[2]["name"] == "schedule", uses[2])

# 7b. thinking-only planner still emitted as the last assistant (empty content)
recs, _ = at.convert_records([
    user(0, "go"),
    planner(1, calls=[{"name": "read_file", "args": {"Path": "/q"}}]),
    generic(2, "q"),
    planner(3, thinking="hmm"),
], None)
row("7b. thinking-only planner emits an empty-content assistant record",
    recs[-1]["type"] == "assistant" and recs[-1]["message"]["content"] == []
    and recs[-1]["message"]["id"] == "agy-3", recs[-1])

# 8. incremental conversion, partial last line, append-only
base = os.path.join(tmp, "cache8")
os.environ["SYG_AGY_TRANSCRIPT_DIR"] = base
src = os.path.join(tmp, "src8.jsonl")
write_src(src, [user(0, "go"),
                planner(1, calls=[{"name": "run_command", "args": {"CommandLine": "a"}}]),
                generic(2, "r")])
out, state = at.converted_path("conv8", os.stat(src).st_ino)
at.convert_file(src, out, state)
first = open(out, "rb").read()
n1 = len(read_out(out))
step3 = planner(3, content="Partial then whole.")
step4 = user(4, "again")
with open(src, "a", encoding="utf-8") as fh:
    fh.write(json.dumps(step3))  # no trailing newline yet
at.convert_file(src, out, state)
second = open(out, "rb").read()
n2 = len(read_out(out))
with open(src, "a", encoding="utf-8") as fh:
    fh.write("\n" + json.dumps(step4) + "\n")  # completes step 3, adds step 4
at.convert_file(src, out, state)
third = open(out, "rb").read()
recs8 = read_out(out)
row("8. first conversion wrote 3 records", n1 == 3, n1)
row("8. unterminated final JSON line is consumed", n2 == 4 and second != first, n2)
row("8. earlier bytes unchanged (prefix) after each call",
    second.startswith(first) and third.startswith(second))
row("8. step 3 and step 4 each appear exactly once",
    [r.get("agyStep") for r in recs8 if r.get("agyStep") in (3, 4)] == [3, 4],
    [r.get("agyStep") for r in recs8])
at.convert_file(src, out, state)
row("8. an idle convert changes nothing", open(out, "rb").read() == third)

# 9. replaced source (new inode, or the same inode reused) -> rewritten from scratch
src9 = os.path.join(tmp, "src9.jsonl")
write_src(src9, [user(0, "first body"), planner(1, content="one")])
out9, state9 = at.converted_path("conv9", os.stat(src9).st_ino)
at.convert_file(src9, out9, state9)
os.unlink(src9)
write_src(src9, [user(0, "different body"), planner(1, content="two"), planner(2, content="three")])
ino_new = os.stat(src9).st_ino
out9b, state9b = at.converted_path("conv9", ino_new)
at.convert_file(src9, out9b, state9b)
recs9 = read_out(out9b)
row("9. converted content reflects the replacement file only",
    len(recs9) == 3 and recs9[0]["message"]["content"][0]["text"] == "different body", recs9)
# Same inode, shrunk source: out is truncated and rewritten.
with open(src9, "w", encoding="utf-8") as fh:
    fh.write(json.dumps(user(0, "short")) + "\n")
at.convert_file(src9, out9b, state9b)
recs9c = read_out(out9b)
row("9. same-inode shrink resets out from scratch",
    len(recs9c) == 1 and recs9c[0]["message"]["content"][0]["text"] == "short", recs9c)

# 9c. same inode, head rewritten in place with longer content: the inode check
# passes, so only the head fingerprint can notice the replacement.
src9c = os.path.join(tmp, "src9c.jsonl")
write_src(src9c, [user(0, "old body"), planner(1, content="one")])
out9c, state9c = at.converted_path("conv9c", os.stat(src9c).st_ino)
at.convert_file(src9c, out9c, state9c)
new9c = "".join(json.dumps(s) + "\n" for s in
                [user(0, "new body"), planner(1, content="two"), planner(2, content="three")])
with open(src9c, "r+b") as fh:
    fh.seek(0)
    fh.write(new9c.encode("utf-8"))
    fh.flush()
at.convert_file(src9c, out9c, state9c)
recs9d = read_out(out9c)
row("9c. same inode, rewritten head: converted file rebuilt from the new content",
    len(recs9d) == 3 and recs9d[0]["message"]["content"][0]["text"] == "new body", recs9d)

# 9d. a legacy state file (no head_len/head_sha) forces exactly one reset.
src9d = os.path.join(tmp, "src9d.jsonl")
write_src(src9d, [user(0, "legacy"), planner(1, content="one")])
out9d, state9d = at.converted_path("conv9d", os.stat(src9d).st_ino)
at.convert_file(src9d, out9d, state9d)
fresh9d = open(out9d, "rb").read()
with open(state9d, encoding="utf-8") as fh:
    legacy = json.load(fh)
for key in ("head_len", "head_sha"):
    legacy.pop(key, None)
with open(state9d, "w", encoding="utf-8") as fh:
    json.dump(legacy, fh)
at.convert_file(src9d, out9d, state9d)
row("9d. legacy state without head keys resets once (no duplicated records)",
    open(out9d, "rb").read() == fresh9d and len(read_out(out9d)) == 2, read_out(out9d))
with open(state9d, encoding="utf-8") as fh:
    row("9d. the reset state carries head_len and head_sha", "head_sha" in json.load(fh))

# 10. window: a source over 4 MiB converts from the tail
src10 = os.path.join(tmp, "src10.jsonl")
with open(src10, "w", encoding="utf-8") as fh:
    fh.write(json.dumps(user(0, "ancient ask")) + "\n")
    filler = json.dumps({"step_index": 1, "type": "SYSTEM_MESSAGE", "source": "SYSTEM",
                         "content": "x" * 900}) + "\n"
    for _ in range(5000):
        fh.write(filler)
    fh.write(json.dumps(user(2, "recent ask")) + "\n")
    fh.write(json.dumps(planner(3, content="recent answer")) + "\n")
size10 = os.path.getsize(src10)
out10, state10 = at.converted_path("conv10", os.stat(src10).st_ino)
err10 = None
try:
    at.convert_file(src10, out10, state10)
except Exception as exc:  # noqa: BLE001
    err10 = exc
recs10 = read_out(out10) if err10 is None else []
row("10. source is over 4 MiB", size10 > 4 * 1024 * 1024, size10)
row("10. conversion from the tail raises nothing", err10 is None, err10)
row("10. only tail records converted (ancient ask outside the window)",
    [r["message"]["content"][0]["text"] for r in recs10 if r["type"] == "user"] == ["recent ask"],
    len(recs10))

# 11. bad conversation id
for bad in ("../x", "", "a/b", "x" * 129):
    try:
        at.converted_path(bad, 1)
        ok = False
    except ValueError:
        ok = True
    row(f"11. converted_path rejects id {bad[:12]!r}", ok)

# 12. the flock file's mtime is refreshed on every convert (it is never written)
base12 = os.path.join(tmp, "cache12")
os.environ["SYG_AGY_TRANSCRIPT_DIR"] = base12
src12 = os.path.join(tmp, "src12.jsonl")
write_src(src12, [user(0, "go"), planner(1, content="done")])
out12, state12 = at.converted_path("conv12", os.stat(src12).st_ino)
lock12 = state12 + ".lock"
at.convert_file(src12, out12, state12)
old_t = time.time() - 30 * 24 * 3600
os.utime(lock12, (old_t, old_t))
at.convert_file(src12, out12, state12)
row("12. convert refreshes the lock file mtime",
    os.stat(lock12).st_mtime > time.time() - 3600, os.stat(lock12).st_mtime)

# 13. prune removes stale .jsonl/.state/.lock/.tmp of other conversations
stale = [os.path.join(base12, n) for n in
         ("other-1.jsonl", "other-1.state", "other-1.lock", "other-1.state.tmp")]
fresh = os.path.join(base12, "fresh-2.state.tmp")
for p in stale + [fresh]:
    open(p, "w").close()
for p in stale:
    os.utime(p, (old_t, old_t))
at.convert_file(src12, out12, state12)
row("13. prune removes old .jsonl/.state/.lock/.state.tmp",
    not any(os.path.exists(p) for p in stale), [p for p in stale if os.path.exists(p)])
row("13. prune keeps a recent .state.tmp", os.path.exists(fresh))

# 13b. prune skips only the current copy's exact files; everything else ages out
base13 = os.path.join(tmp, "cache13")
os.makedirs(base13)
def mk(name, old=True):
    p = os.path.join(base13, name)
    open(p, "w").close()
    if old:
        os.utime(p, (old_t, old_t))
    return p
cur = [mk("abc-7" + s) for s in (".jsonl", ".state", ".state.lock", ".state.tmp")]
old_ino = mk("abc-5.jsonl")        # same conversation, old inode
prefix_other = mk("abc-def-1.jsonl")  # another conversation whose id starts with "abc-"
at._prune(base13, "abc-7.jsonl")
row("13b. prune keeps the current copy's old files", all(os.path.exists(p) for p in cur),
    [p for p in cur if not os.path.exists(p)])
row("13b. prune removes an old-inode copy of the current conversation", not os.path.exists(old_ino))
row("13b. prune removes an old file of a conversation whose id extends the current id",
    not os.path.exists(prefix_other))

# 14. lock open/prune race: a prune that unlinks the lock between open and flock
# makes convert_file reopen, so the lock it holds is the file at the path
lock14 = os.path.join(tmp, "lock14")
real_flock = at.fcntl.flock
calls14 = []
def racing_flock(fh, op):
    real_flock(fh, op)
    if not calls14:
        os.unlink(lock14)  # the pruner strikes after the first lock is taken
    calls14.append(1)
at.fcntl.flock = racing_flock
try:
    with at._locked(lock14) as held:
        same = os.fstat(held.fileno()).st_ino == os.stat(lock14).st_ino
finally:
    at.fcntl.flock = real_flock
row("14. a lock unlinked after open is reopened and re-locked", same and len(calls14) == 2, calls14)

# 15. the mapper parameter is used instead of the lazy adapter import
seen15 = []
def fake_mapper(tc):
    seen15.append(tc)
    return "Fake", {"x": 1}
recs15, _ = at.convert_records([planner(1, calls=[{"name": "run_command", "args": {}}])], None, fake_mapper)
row("15. convert_records uses the passed mapper",
    seen15 and recs15[0]["message"]["content"][0]["name"] == "Fake", recs15)

# 16. shared user_body and is_peer_mail exports
ub16 = (
    at.user_body("<USER_REQUEST>hi</USER_REQUEST><ADDITIONAL_METADATA>m"),
    at.user_body("  <USER_REQUEST>open\n<ADDITIONAL_METADATA>m"),
    at.user_body("bare\n<ADDITIONAL_METADATA>m"),
)
row("16. user_body unwraps closed tag, leading unclosed tag, and strips metadata",
    ub16 == ("hi", "open", "bare"), ub16)
row("16. is_peer_mail matches [PEER MAIL prefix with optional leading whitespace",
    at.is_peer_mail("[PEER MAIL from a] x") and at.is_peer_mail("  \n[PEER MAIL - synthetic]"),
    (at.is_peer_mail("[PEER MAIL from a] x"), at.is_peer_mail("  \n[PEER MAIL - synthetic]")))
row("16. is_peer_mail rejects normal text, embedded marker, and non-str",
    not at.is_peer_mail("hello") and not at.is_peer_mail("see [PEER MAIL")
    and not at.is_peer_mail(None) and not at.is_peer_mail(123))

# 17. shared parse_ask_answers export
ask_ok = "Created At: 2026-01-01T00:00:00Z\nCompleted At: 2026-01-01T00:01:00Z\nA1: first\ncont\nA2: second"
ask_res = at.parse_ask_answers(ask_ok)
row("17. parse_ask_answers parses Created At, Completed At, and multi-line A1..A2 answers",
    ask_res == ("2026-01-01T00:01:00Z", [(1, "first\ncont"), (2, "second")]), ask_res)
ask_dur = "Created At: 2026-01-01T00:00:00Z\nCompleted At: 2026-01-01T00:01:56Z\nDuration: 1m56s\n\nA1: yes"
ask_dur_res = at.parse_ask_answers(ask_dur)
row("17. parse_ask_answers accepts optional Duration header between Completed At and A1",
    ask_dur_res == ("2026-01-01T00:01:56Z", [(1, "yes")]), ask_dur_res)
ask_skip = "Created At: 2026-01-01T00:00:00Z\nCompleted At: 2026-01-01T00:02:00Z\nA1: User Skipped\nA2: "
ask_skip_res = at.parse_ask_answers(ask_skip)
row("17. parse_ask_answers preserves User Skipped and blank answers for caller filtering",
    ask_skip_res == ("2026-01-01T00:02:00Z", [(1, "User Skipped"), (2, "")]), ask_skip_res)
ask_bad = [
    at.parse_ask_answers("Completed At: 2026-01-01T00:01:00Z\nA1: x"),
    at.parse_ask_answers("Created At: 2026-01-01T00:00:00Z\nA1: x"),
    at.parse_ask_answers("Created At: 2026-01-01T00:00:00Z\nCompleted At: 2026-01-01T00:01:00Z\n"),
    at.parse_ask_answers("Created At: 2026-01-01T00:00:00Z\nFoo: bar\nCompleted At: 2026-01-01T00:01:00Z\nA1: x"),
    at.parse_ask_answers(None),
]
row("17. parse_ask_answers rejects missing headers, missing A1, unknown header, and non-str",
    all(r is None for r in ask_bad), ask_bad)

# 18. shared AGY_STEP_TYPES export
row("18. AGY_STEP_TYPES contains the 5 real step types and excludes SYSTEM_MESSAGE",
    at.AGY_STEP_TYPES == ("USER_INPUT", "PLANNER_RESPONSE", "GENERIC", "ERROR_MESSAGE", "CHECKPOINT")
    and "SYSTEM_MESSAGE" not in at.AGY_STEP_TYPES,
    at.AGY_STEP_TYPES)

# 19. timestamp copied from created_at on every record kind (TASK-426)
call19 = [{"name": "run_command", "args": {"CommandLine": "true"}}]
steps19 = [user(0, "hi"), planner(1, content="ok", calls=call19), generic(2)]
for n, s in enumerate(steps19):
    s["created_at"] = f"2026-01-01T00:0{n}:00Z"
recs19, _ = at.convert_records(steps19, None)
got19 = [r.get("timestamp") for r in recs19]
row("19. timestamp is copied from created_at on user, assistant and result records",
    got19 == ["2026-01-01T00:00:00Z", "2026-01-01T00:01:00Z", "2026-01-01T00:02:00Z"], got19)
bad19 = [user(0, "a"), dict(user(1, "b"), created_at=""), dict(user(2, "c"), created_at=5)]
recs19b, _ = at.convert_records(bad19, None)
row("19. no timestamp key when created_at is absent, empty or not a string",
    len(recs19b) == 3 and not any("timestamp" in r for r in recs19b), recs19b)
askcall19 = [{"name": "ask_question", "args": {"questions": [{"question": "Proceed?", "options": ["yes"]}]}}]
ask19 = "Created At: 2026-01-01T00:01:00Z\nCompleted At: 2026-01-01T03:00:00Z\nA1: yes"
res19 = dict(generic(2, content=ask19), created_at="2026-01-01T00:01:00Z")
recs19c, _ = at.convert_records([planner(1, calls=askcall19), res19], None)
row("19. an ask answer is dated by Completed At, not created_at",
    recs19c[-1].get("timestamp") == "2026-01-01T03:00:00Z", recs19c)
bad19c = ask19.replace("2026-01-01T03:00:00Z", "not a time")
recs19d, _ = at.convert_records([planner(1, calls=askcall19), dict(res19, content=bad19c)], None)
row("19. an unparsable Completed At keeps created_at",
    recs19d[-1].get("timestamp") == "2026-01-01T00:01:00Z", recs19d)
recs19e, _ = at.convert_records([planner(1, calls=call19), res19], None)
row("19. a run_command result with the ask headers keeps created_at",
    recs19e[-1].get("timestamp") == "2026-01-01T00:01:00Z", recs19e)

# The ask is converted on one call and its answer on the next, through the state file.
src19 = os.path.join(tmp, "s19.jsonl")
out19 = os.path.join(tmp, "s19.out")
st19 = os.path.join(tmp, "s19.state")
write_src(src19, [planner(1, calls=askcall19)])
at.convert_file(src19, out19, st19)
with open(st19, encoding="utf-8") as fh:
    saved19 = json.load(fh)
with open(src19, "a", encoding="utf-8") as fh:
    fh.write(json.dumps(res19) + "\n")
at.convert_file(src19, out19, st19)
with open(out19, encoding="utf-8") as fh:
    last19 = json.loads(fh.read().splitlines()[-1])
row("19. a resumed convert still dates the answer by Completed At",
    last19.get("timestamp") == "2026-01-01T03:00:00Z", (saved19, last19))
# A state file holding pending ids but no record of which are asks.
recs19f, _ = at.convert_records([res19], {"pending": ["agy-1-0"]})
row("19. a state without ask ids pairs the result and keeps created_at",
    len(recs19f) == 1 and recs19f[0].get("timestamp") == "2026-01-01T00:01:00Z", recs19f)

# 20. PLANNER_RESPONSE model/usage and CHECKPOINT -> compact_boundary (TASK-633)
p20 = planner(1, content="ok")
p20.update({"model": "gemini-4-neon-high", "input_tokens": 1200, "cache_read_tokens": 3400, "output_tokens": 250})
p20_bad = planner(2, content="bad")
p20_bad.update({"model": "  ", "input_tokens": -5, "cache_read_tokens": True, "output_tokens": "9"})
p20_part = planner(3, content="part")
p20_part.update({"input_tokens": 0, "cache_read_tokens": -1})
p20_pend = planner(4, calls=[{"name": "run_command", "args": {"CommandLine": "sleep 1"}}])
cp20 = {"step_index": 5, "type": "CHECKPOINT", "source": "SYSTEM", "content": "# Resuming", "created_at": "2026-01-01T00:05:00Z"}
gen20_after = generic(6, "stale")
recs20, st20 = at.convert_records([p20, p20_bad, p20_part, p20_pend, cp20, gen20_after], None)
row("20. PLANNER_RESPONSE copies model and token usage to message.model/message.usage",
    recs20[0]["message"].get("model") == "gemini-4-neon-high"
    and recs20[0]["message"].get("usage") == {
        "input_tokens": 1200, "cache_read_input_tokens": 3400, "output_tokens": 250
    }, recs20[0])
row("20. invalid/blank model and negative/bool/string token fields are omitted",
    "model" not in recs20[1]["message"] and "usage" not in recs20[1]["message"], recs20[1])
row("20. zero input_tokens is kept while invalid sibling is omitted",
    recs20[2]["message"].get("usage") == {"input_tokens": 0}, recs20[2])
row("20. CHECKPOINT emits compact_boundary with agyStep/timestamp and clears pending",
    recs20[4] == {"type": "system", "subtype": "compact_boundary", "agyStep": 5, "timestamp": "2026-01-01T00:05:00Z"}
    and len(recs20) == 5 and st20["pending"] == [], (recs20[4:], st20))

# 21. Background task launch & completion/cancellation for handback_tasks (TASK-633)
bg_launch_msg = (
    "Created At: 2026-01-01T00:00:01Z\n"
    "Tool is running as a background task with task id: conv-bg/task-1\n"
    "Task Description: long cmd"
)
bg_done_msg = (
    "The following is a <SYSTEM_MESSAGE>\n"
    "[Message] timestamp=2026-01-01T00:01:00Z sender=conv-bg/task-1 priority=MESSAGE_PRIORITY_HIGH "
    'content=Task id "conv-bg/task-1" finished with result:\nok'
)
bg_cancel_msg = (
    "[Message] timestamp=2026-01-01T00:02:00Z sender=conv-bg/task-2 priority=MESSAGE_PRIORITY_LOW "
    'content=Task id "conv-bg/task-2" was canceled with result:\ncanceled'
)
steps21_open = [
    user(0, "start job"),
    planner(1, calls=[{"name": "run_command", "args": {"CommandLine": "build"}}]),
    generic(2, bg_launch_msg, status="RUNNING"),
    planner(3, content="Running."),
]
recs21_open, _ = at.convert_records(steps21_open, None)
row("21. RUNNING run_command emits toolUseResult.backgroundTaskId and is live",
    recs21_open[2].get("toolUseResult") == {"backgroundTaskId": "conv-bg/task-1"}
    and handback_tasks.live_task_ids(recs21_open) == ["conv-bg/task-1"],
    (recs21_open[2], handback_tasks.live_task_ids(recs21_open)))
recs21_done, _ = at.convert_records(
    steps21_open + [{"step_index": 4, "type": "SYSTEM_MESSAGE", "source": "SYSTEM", "content": bg_done_msg}],
    None,
)
row("21. SYSTEM_MESSAGE finished emits queued_command attachment, ends live task, keeps current_turn",
    recs21_done[-1]["type"] == "attachment"
    and recs21_done[-1]["attachment"]["type"] == "queued_command"
    and recs21_done[-1]["attachment"]["origin"] == {"kind": "task-notification"}
    and handback_tasks.live_task_ids(recs21_done) == []
    and turn_scan.current_turn(recs21_done)[0]["message"]["content"][0]["text"] == "start job",
    recs21_done[-1])
# Canceled task also ends liveness.
recs21_cancel, _ = at.convert_records([
    user(0, "start job 2"),
    planner(1, calls=[{"name": "run_command", "args": {"CommandLine": "build2"}}]),
    generic(2, bg_launch_msg.replace("task-1", "task-2"), status="RUNNING"),
    {"step_index": 3, "type": "SYSTEM_MESSAGE", "source": "SYSTEM", "content": bg_cancel_msg},
], None)
row("21. SYSTEM_MESSAGE was canceled ends live task",
    handback_tasks.live_task_ids(recs21_cancel) == [], recs21_cancel)
# DONE run_command echoing phrase and RUNNING schedule emit no toolUseResult.
recs21_non = at.convert_records([
    user(0, "echo"),
    planner(1, calls=[
        {"name": "run_command", "args": {"CommandLine": "echo phrase"}},
        {"name": "schedule", "args": {"DurationSeconds": 60, "Prompt": "ping"}},
    ]),
    generic(2, bg_launch_msg, status="DONE"),
    generic(3, bg_launch_msg.replace("task-1", "task-3"), status="RUNNING"),
], None)[0]
row("21. DONE run_command and RUNNING schedule emit no backgroundTaskId",
    all("toolUseResult" not in r for r in recs21_non)
    and handback_tasks.live_task_ids(recs21_non) == [], recs21_non)
# SYSTEM_MESSAGE does not clear pending tool ids.
recs21_pend, st21_pend = at.convert_records([
    user(0, "pending"),
    planner(1, calls=[{"name": "run_command", "args": {"CommandLine": "x"}}]),
    {"step_index": 2, "type": "SYSTEM_MESSAGE", "source": "SYSTEM", "content": bg_done_msg},
    generic(3, "paired"),
], None)
row("21. SYSTEM_MESSAGE does not clear pending tool_use ids",
    len(results(recs21_pend)) == 1 and st21_pend["pending"] == [], (recs21_pend, st21_pend))
# Resumed convert_file preserves bash pending state across calls.
src21 = os.path.join(tmp, "s21.jsonl")
out21 = os.path.join(tmp, "s21.out")
st21 = os.path.join(tmp, "s21.state")
write_src(src21, [user(0, "inc"), planner(1, calls=[{"name": "run_command", "args": {"CommandLine": "bg"}}])])
at.convert_file(src21, out21, st21)
with open(src21, "a", encoding="utf-8") as fh:
    fh.write(json.dumps(generic(2, bg_launch_msg, status="RUNNING")) + "\n")
at.convert_file(src21, out21, st21)
live21_mid = handback_tasks.live_task_ids(read_out(out21))
with open(src21, "a", encoding="utf-8") as fh:
    fh.write(json.dumps({"step_index": 3, "type": "SYSTEM_MESSAGE", "source": "SYSTEM", "content": bg_done_msg}) + "\n")
at.convert_file(src21, out21, st21)
live21_end = handback_tasks.live_task_ids(read_out(out21))
row("21. incremental convert_file preserves bash pending state through launch and completion",
    live21_mid == ["conv-bg/task-1"] and live21_end == [], (live21_mid, live21_end))

sys.exit(failed)
PYEOF
rc=$?

# Deep-line row: a step line nested too deep is skipped like a broken one, so both good steps
# still convert and a second convert adds nothing. The stack is pinned for this short python
# call only (in a subshell, status checked): how deep is too deep follows the stack size.
cat >"$TMP/deep_row.py" <<'PYEOF'
import json, os, sys
sys.path.insert(0, os.environ["LIB"])
import agy_transcript as at  # noqa: E402
src, out, state = sys.argv[1:4]
at.convert_file(src, out, state)
first = open(out, "rb").read()
at.convert_file(src, out, state)
steps = [json.loads(line).get("agyStep") for line in first.decode("utf-8").splitlines() if line.strip()]
print(json.dumps({"steps": steps, "again_adds_nothing": open(out, "rb").read() == first}))
PYEOF
U0='{"step_index": 0, "type": "USER_INPUT", "source": "USER_EXPLICIT", "content": "<USER_REQUEST>go</USER_REQUEST>"}'
P1='{"step_index": 1, "type": "PLANNER_RESPONSE", "source": "MODEL", "content": "done"}'
deep=$(deep_json)
printf '%s\n%s\n' "$U0" "$P1" >"$TMP/deep-base.jsonl"
{ printf '%s\n' "$U0"; printf '{"type":"x","usage":%s}\n' "$deep"; printf '%s\n' "$P1"; } >"$TMP/deep-deep.jsonl"
for v in base deep; do
  res=$( (ulimit -Ss 8192 || exit 99; LIB="$LIB" python3 -I -B "$TMP/deep_row.py" "$TMP/deep-$v.jsonl" "$TMP/deep-$v.out" "$TMP/deep-$v.st") 2>&1 ); pin=$?
  if [ "$pin" = 0 ] && [ "$res" = '{"steps": [0, 1], "again_adds_nothing": true}' ]; then
    echo "ok   deep step line between good steps: both convert, a second convert adds nothing ($v)" >>"$OUT"
  else
    echo "FAIL deep step line ($v): pin=$pin got: $res" >>"$OUT"; rc=1
  fi
done

cat "$OUT"
if [ "$rc" -ne 0 ] || grep -q '^FAIL' "$OUT"; then
  echo "agy-transcript probe: FAILED (rc=$rc)"
  exit 1
fi
echo "agy-transcript probe: all rows ok"
