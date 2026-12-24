"""compaction_streak: says in one line when this session's last compactions were each followed by only a few calls.

session-start.sh runs it on a compact start: python3 -I -B compaction_streak.py LOG. It prints the advice
line when usage_process.short_streak finds the streak, and nothing otherwise. It reads LOG only.
"""

import json
import math
import os
import signal
import sys

RUNS = 3  # at least 2: the line lists the runs as "a and b"
CALLS = 10
TAIL_BYTES = 16_000_000  # three short runs spanned at most 7 MB in real logs; a longer span is not a short streak
MAX_SECONDS = 5

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "..", "..", "lib")]

from turn_scan import tail_lines  # noqa: E402
from usage_lines import feed_boundary, feed_call, is_boundary, parse_ts  # noqa: E402
from usage_process import ProcessTracker, short_streak  # noqa: E402


def _no_weight(usage, model):
    return (0, 0, 0, 0)


def _family(model):
    # weights play no part here, every real model counts, and the harness's own <synthetic> replies do not.
    return "unbilled" if model.startswith("<") else "model"


def _numbers(calls):
    return ", ".join(str(c) for c in calls[:-1]) + " and " + str(calls[-1])


def _thousands(n):
    return round(n / 1000)


def streak_line(streak):
    return ("Compaction streak: the last {runs} compactions of this session were followed by only {calls} calls. "
            "The context is already about {first}k tokens right after a compaction, with about {room}k of room "
            "before the next one, so compacting again buys little. At the next clean boundary, write the handoff "
            "to disk and name /clear, not /compact.").format(
        runs=RUNS, calls=_numbers(streak["calls"]), first=_thousands(streak["first"]),
        room=_thousands(streak["room"]))


def main(path):
    tracker = ProcessTracker(_no_weight, _family)
    tracker.begin_file("compaction-streak")
    for raw in tail_lines(path, TAIL_BYTES):
        if b'"usage"' not in raw and b'"compact_boundary"' not in raw:
            continue
        try:
            e = json.loads(raw)
        except (ValueError, RecursionError):
            continue
        if not isinstance(e, dict):
            continue
        if is_boundary(e):
            feed_boundary(tracker, e, -math.inf, math.inf)
            continue
        msg = e.get("message")
        if not isinstance(msg, dict):
            continue
        u = msg.get("usage")
        if e.get("type") != "assistant" or not isinstance(u, dict) or not u:
            continue
        try:
            t = parse_ts(e.get("timestamp")).timestamp()
        except ValueError:
            continue
        feed_call(tracker, e, t, -math.inf, math.inf)
    # Read before end_file(): it would resolve the compaction that just ran, which is still waiting for its call.
    streak = short_streak(tracker.compactions, RUNS, CALLS)
    if streak is not None:
        print(streak_line(streak))


if __name__ == "__main__":
    signal.signal(signal.SIGALRM, lambda *_: os._exit(0))  # a slow read says nothing; needs no `timeout` binary
    signal.alarm(MAX_SECONDS)
    try:
        if len(sys.argv) == 2:
            main(sys.argv[1])
    except OSError:
        pass
    sys.exit(0)
