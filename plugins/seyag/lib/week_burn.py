"""Arithmetic behind plugins/seyag/bin/week-burn-window.

Stdlib only. Importing this module has no side effects and reads no environment and no clock:
the caller passes its own clock. The bash bin owns the environment knobs and the clock of the
log mode; main() here owns the output and exit codes of both CLI modes.
"""

import argparse
import calendar
import json
import math
import re
import sys
import time
import typing

RATE_WINDOW_S = 21600   # slope looks back 6 h at most
MIN_SPAN_S = 1800       # the slope needs >= 30 min between the window's first and last row
STALE_MAX_S = 7200      # a reading older than 2 h is stale unless the fetch record is recent
BURN_RESERVE = 99       # a reserve the week stays under, so the gate passes until 99%
RATE_FLOOR = 1          # %/h capacity default: every computed rate floors at this. Raising it past ~1.98 flips tests/claude-usage.probe.sh's fresh end-to-end row — re-anchor that file on any floor change.
SKEW_S = 300            # a reading dated further ahead of the caller's clock than this is untrusted


class BurnState(typing.NamedTuple):
    cap: float | None     # the cap in force now; None when the caller gave none and nothing is lifted
    burning: bool         # work should be spending this lane now: start <= now < reset
    start: int | None     # epoch seconds when that begins
    lift: int | None      # epoch seconds when the normal cap gives way to the ceiling


def opens_at(ceiling, used, rate, margin_s, reset):
    """The epoch second a burn window opens: the reset minus the window.

    The window is (ceiling - used) / rate hours, in seconds, plus margin_s. The min keeps an
    infinite window (a tiny rate) from raising in floor; for a whole-second now,
    opens_at(...) <= now is the same test as reset - now <= window_s.
    """
    window_s = (ceiling - used) / rate * 3600 + margin_s
    return reset - math.floor(min(window_s, reset))


def _parse_reset(val):  # usage-sweep's reader: null/bool/bad -> None (row kept, reset unknown)
    if val is None or isinstance(val, bool):
        return None
    try:
        return int(val)
    except (AttributeError, TypeError, ValueError, OverflowError):
        return None


def reserve_from_log(log, hold, now, margin_s, rate, last_fetch):
    """The log mode's decision: BURN_RESERVE while burning, else hold.

    log is the readings log (JSONL rows {"epoch": int, "weekly_pct": number,
    "weekly_resets_at": int, ...}). Malformed lines and rows without an integer epoch or a finite
    numeric weekly_pct are skipped; a null or wrong-typed weekly_resets_at keeps the row with the
    reset unknown; an out-of-range float such as 1e999 degrades the same way. An unreadable or
    empty log holds.

    week is the latest row's weekly_pct and reset its weekly_resets_at.

    rate is None or the caller's override, taken as given and never floored (the > 100 clamp
    still applies). None computes the slope of the rows in the last RATE_WINDOW_S:
    - >= 2 rows spanning >= MIN_SPAN_S give (last - first) / span_hours; a fresh fetch record
      (last_fetch within STALE_MAX_S) substitutes now for the latest row's epoch, so a meter that
      climbed and then parked (dedupe writes no rows) gets a decaying rate rather than a stale
      steep one. >= 2 rows over a shorter span is an unreliable slope: hold.
    - < 2 rows in the window with a fresh fetch record is the parked-meter shape: the meter was
      read but has not moved since its latest row, so the rate is 0.
    - < 2 rows with the fetch record stale or missing: no usable rate, hold.
    A rate above 100 clamps to 100. Every computed rate is floored at RATE_FLOOR, so a held or
    trickle week sizes its window by capacity instead.

    last_fetch is the fetch epoch claude-usage writes to readings.jsonl.last on every refresh
    (0 when unknown; mtime is not trusted).

    Freshness: the latest row counts as fresh when its epoch or last_fetch is within STALE_MAX_S;
    both stale holds. A latest row more than SKEW_S ahead of now holds: untrusted clock skew.

    The window is (100 - week) / rate hours, in seconds, plus margin_s. Burn iff the reset is
    after now, week < 100, and the window opens at or before now: opens_at(100, week, rate,
    margin_s, reset) <= now.

    Pacing, not a bug: while burning, the fleet consumes faster, the window shrinks below
    time-to-reset, and the decision flips back to hold until the rate falls again.
    """
    rows = []
    try:
        fh = open(log, errors="replace")
    except OSError:
        return hold  # no log: nothing has been read, so nothing may burn
    with fh:
        for raw in fh:
            try:
                e = json.loads(raw)
                week = float(e["weekly_pct"])
                if not math.isfinite(week):
                    raise ValueError  # NaN or an out-of-range float (1e999): drop the row, untrusted
                rows.append({"epoch": int(e["epoch"]), "week": week,
                             "reset": _parse_reset(e.get("weekly_resets_at"))})
            except (AttributeError, KeyError, TypeError, ValueError, OverflowError, RecursionError):
                continue  # a malformed line, or a JSON-valid one with wrong-typed/out-of-range values

    if not rows:
        return hold
    rows.sort(key=lambda r: r["epoch"])
    latest = rows[-1]
    if now - latest["epoch"] > STALE_MAX_S and now - last_fetch > STALE_MAX_S:
        return hold  # stale: the latest row AND the fetch record are old (or .last is missing)
    if latest["epoch"] > now + SKEW_S:
        return hold  # future-dated latest row: untrusted clock skew
    week, reset = latest["week"], latest["reset"]
    if reset is None or reset <= now or week >= 100:
        return hold
    if rate is not None:
        rate_h = rate
    else:
        win = [r for r in rows if r["epoch"] >= now - RATE_WINDOW_S]
        if len(win) >= 2:
            # A fresh fetch record substitutes now for the latest row's epoch: the meters were
            # read within STALE_MAX_S, so the slope's endpoint becomes (now, latest["week"]).
            # (win[-1] indexing stays inside this branch: an empty window must reach the parked
            # path below, never here.)
            span_ep = now if now - last_fetch <= STALE_MAX_S else win[-1]["epoch"]
            if span_ep - win[0]["epoch"] >= MIN_SPAN_S:
                rate_h = (latest["week"] - win[0]["week"]) / ((span_ep - win[0]["epoch"]) / 3600)
            else:
                return hold  # a slope over a tiny span is unreliable: no reading, no burn
        elif not win:
            # Empty window: a fresh fetch reads flat (the parked path), a stale one has no rate.
            if now - last_fetch <= STALE_MAX_S:
                rate_h = 0
            else:
                return hold
        elif now - last_fetch <= STALE_MAX_S:
            # The parked-meter path: log_reading dedupes identical readings, so the fetch record
            # is what still moves; the reading has not moved since the latest row: flat.
            rate_h = 0
        else:
            return hold  # < 2 in-window rows and no recent fetch record: no usable rate
    if rate is None and rate_h < RATE_FLOOR:
        # The capacity default, one mechanism over every computed rate: floored, a held or
        # trickle week burns only once the reset is close enough.
        rate_h = RATE_FLOOR
    if rate_h > 100:
        rate_h = 100
    return BURN_RESERVE if opens_at(100, week, rate_h, margin_s, reset) <= now else hold


def _number(v):
    """v as a finite float, or None for a bool, a non-number, an overflowing int or a non-finite value."""
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return None
    try:
        f = float(v)
    except OverflowError:
        return None
    return f if math.isfinite(f) else None


def burn_state(week, reset, now, *, ceiling, rate, margin_min=30, cap=None, read_at=None, stale_s=STALE_MAX_S):
    """The burn state of one lane, from the caller's own values.

    Formulas: window = (ceiling - week) / rate hours, in seconds, + margin_min minutes;
    start = reset - floor(min(window, reset)). With cap None, lift = start; with cap >= ceiling
    there is no lift (None); otherwise lift = reset - floor(min(window', reset)) with window'
    computed from max(week, cap). burning = start <= now; the returned cap is ceiling once
    lift <= now, else cap. burning can be true while the normal cap still holds (between start
    and lift). The rate is taken as given: no floor and no clamp.

    Settings that are not usable raise ValueError naming the setting: ceiling a finite number
    1-100, rate finite and > 0, margin_min and stale_s finite and >= 0, cap None or a finite
    number 0-100. A finite week < 0 raises too: it is a bad value, not a reading. Other
    readings that are not usable are not errors: week None or not finite (not known), reset not
    a finite number or int(reset) <= now, read_at not a finite number, more than stale_s old,
    or more than SKEW_S ahead of now, or week >= ceiling all return BurnState(cap, False, None, None).

    The caller passes its own clock (now, read_at: epoch seconds); nothing here reads the clock.
    """
    ceiling_f = _number(ceiling)
    if ceiling_f is None or not 1 <= ceiling_f <= 100:
        raise ValueError(f"ceiling={ceiling!r} must be a finite number 1-100")
    rate_f = _number(rate)
    if rate_f is None or rate_f <= 0:
        raise ValueError(f"rate={rate!r} must be a finite number > 0")
    margin = _number(margin_min)
    if margin is None or margin < 0:
        raise ValueError(f"margin_min={margin_min!r} must be a finite number >= 0")
    stale = _number(stale_s)
    if stale is None or stale < 0:
        raise ValueError(f"stale_s={stale_s!r} must be a finite number >= 0")
    if cap is not None:
        cap_f = _number(cap)
        if cap_f is None or not 0 <= cap_f <= 100:
            raise ValueError(f"cap={cap!r} must be None or a finite number 0-100")
        cap = cap_f

    week_f = _number(week)
    reset_f = _number(reset)
    read_f = _number(read_at)
    if week_f is None:
        return BurnState(cap, False, None, None)
    if week_f < 0:
        raise ValueError(f"week={week!r} must be a finite number >= 0, or not known")
    if reset_f is None or int(reset_f) <= now:
        return BurnState(cap, False, None, None)
    if read_f is None or now - read_f > stale or read_f - now > SKEW_S:
        return BurnState(cap, False, None, None)
    if week_f >= ceiling_f:
        return BurnState(cap, False, None, None)

    reset_i = int(reset_f)
    margin_s = margin * 60
    start = opens_at(ceiling_f, week_f, rate_f, margin_s, reset_i)
    if cap is None:
        lift = start
    elif cap >= ceiling_f:
        lift = None
    else:
        lift = opens_at(ceiling_f, max(week_f, cap), rate_f, margin_s, reset_i)
    burning = start <= now
    shown = ceiling_f if lift is not None and lift <= now else cap
    return BurnState(shown, burning, start, lift)


_EPOCH_RE = re.compile(r"[0-9]{1,12}")
_STAMP_RE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z")


def _fmt(v):
    if v is None:
        return "-"
    if isinstance(v, float) and v.is_integer():
        return str(int(v))
    return str(v)


def _lane_parser():
    parser = argparse.ArgumentParser(
        prog="week-burn-window", allow_abbrev=False,
        formatter_class=argparse.RawDescriptionHelpFormatter,
        description="Caller mode: the burn state of one lane from the caller's own values. "
                    "No log-mode setting applies.",
        epilog="Output: CAP STATE, STATE burning or hold; with --times, CAP STATE START LIFT. "
               "start is the epoch second the burn window opens (reset minus the window, 0 when the "
               "window reaches back past the epoch); lift is "
               "the epoch second the normal cap gives way to the ceiling (start itself when no cap "
               "is given, - when the cap is at or over the ceiling). burning means work should "
               "spend this lane now (start <= now); between start and lift the normal cap still "
               "holds. - means none or not known. For --week, --reset, --read-at and --cap an "
               "empty value or - means not known (none). T is epoch seconds (1-12 digits, 0 = not "
               "known) or a UTC stamp such as 2026-12-26T22:51:16Z. Exit 0 on a decided state; "
               "exit 2 with the reason on stderr for a bad flag value; exit 1 for a failure that is "
               "not a flag value (a missing python3 or lib file, an invalid test clock).")
    parser.add_argument("--ceiling", required=True, help="the cap the week burns to, 1-100")
    parser.add_argument("--rate", required=True, help="burn capacity in percent per hour, > 0")
    parser.add_argument("--week", help="the week's used percent now, >= 0 (- or empty: not known)")
    parser.add_argument("--reset", help="the weekly reset as T (- or empty: not known)")
    parser.add_argument("--read-at", dest="read_at",
                        help="when the week was read, as T (- or empty: not known); a call without "
                             "--read-at never burns")
    parser.add_argument("--cap", help="the normal cap in force, 0-100 (- or empty: none)")
    parser.add_argument("--margin-min", dest="margin_min", default="30",
                        help="minutes added to the window (default 30)")
    parser.add_argument("--stale-min", dest="stale_min", default="120",
                        help="minutes after which a reading is stale (default 120)")
    parser.add_argument("--times", action="store_true", help="also print the start and lift epochs")
    return parser


def _lane(argv):
    parser = _lane_parser()
    if not argv or not _EPOCH_RE.fullmatch(argv[0]):
        print("week-burn-window: NOW must be epoch seconds", file=sys.stderr)
        return 2
    now = int(argv[0])
    args = parser.parse_args(argv[1:])

    def number(flag, text):
        try:
            return float(text)
        except ValueError:
            parser.error(f"{flag}={text!r} is not a number")

    def opt_number(flag, text):
        if text in (None, "", "-"):
            return None
        return number(flag, text)

    def opt_epoch(flag, text):
        if text in (None, "", "-"):
            return None
        if _EPOCH_RE.fullmatch(text):
            return int(text) or None
        if _STAMP_RE.fullmatch(text):
            try:
                return calendar.timegm(time.strptime(text, "%Y-%m-%dT%H:%M:%SZ")) or None
            except ValueError:
                pass
        parser.error(f"{flag}={text!r} is neither epoch seconds nor a UTC stamp like 2026-12-26T22:51:16Z")

    week = opt_number("--week", args.week)
    cap = opt_number("--cap", args.cap)
    reset = opt_epoch("--reset", args.reset)
    read_at = opt_epoch("--read-at", args.read_at)
    ceiling = number("--ceiling", args.ceiling)
    rate = number("--rate", args.rate)
    margin_min = number("--margin-min", args.margin_min)
    stale_min = number("--stale-min", args.stale_min)
    # burn_state's parameter name -> (flag, the text the user typed), so a refusal echoes what was typed
    typed = {"ceiling": ("--ceiling", args.ceiling), "rate": ("--rate", args.rate),
             "margin_min": ("--margin-min", args.margin_min), "stale_s": ("--stale-min", args.stale_min),
             "week": ("--week", args.week), "cap": ("--cap", args.cap)}
    try:
        st = burn_state(week, reset, now, ceiling=ceiling, rate=rate,
                        margin_min=margin_min, cap=cap, read_at=read_at,
                        stale_s=stale_min * 60)
    except ValueError as e:
        # burn_state's messages open with its parameter (margin_min=...) and its rule ("must be ...");
        # a known parameter is re-stated with its flag and the typed text, quoted as the not-a-number
        # refusals quote it, and the rule's None or not known reads "- or empty"; any other message is passed on.
        name, _, rest = str(e).partition("=")
        flag, text = typed.get(name, (None, None))
        rule = rest.partition(" must be ")[2]
        if flag is None or not rule:
            parser.error(str(e))
        if rule.startswith("None or "):
            rule = "- or empty, or " + rule[len("None or "):]
        elif rule.endswith(", or not known"):
            rule = "- or empty, or " + rule[:-len(", or not known")]
        parser.error(f"{flag}={text!r} must be {rule}")
    line = f"{_fmt(st.cap)} {'burning' if st.burning else 'hold'}"
    if args.times:
        line += f" {_fmt(st.start)} {_fmt(st.lift)}"
    print(line)
    return 0


def main(argv):
    if argv[:1] == ["lane"]:
        return _lane(argv[1:])
    if len(argv) == 7 and argv[0] == "log":
        log, hold, now, margin_s = argv[1], int(argv[2]), int(argv[3]), int(argv[4])
        rate = float(argv[5]) if argv[5] else None
        last_fetch = int(argv[6])
        print(reserve_from_log(log, hold, now, margin_s, rate, last_fetch))
        return 0
    print("usage: week_burn.py log LOG HOLD NOW MARGIN_S RATE LAST_FETCH | lane NOW [flags]",
          file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
