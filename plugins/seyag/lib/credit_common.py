"""The time, money, pricing and credit-kind helpers of bin/api-credit,
lib/credit_balance.py and lib/credit_provider.py: EPS, parse_ts, iso, money,
is_num, is_count, and the pricing section (price_command, which runs the plugin's
bin/price-table; load_prices, the long-prompt rate cards, rates_for and
request_cost), and booked_requests, kind_spend and cap_kinds (the kind split of
booked spend). is_count is also used by bin/usage-sweep and lib/session_stats.py.

Heavy stdlib modules (subprocess, shlex, re) stay imported inside the
functions that need them, because the hook and the statusline run this path.
"""
import json
import os
import sys
from datetime import datetime, timezone

EPS = 1e-9
# The name of unlabelled money: a grant or booking with no kind counts as this.
UNSPECIFIED = "unspecified"


# ---------------------------------------------------------------- time helpers

def parse_ts(s):
    """An ISO-8601 time as UTC; a time outside the UTC calendar raises ValueError."""
    s = s.strip()
    if s.endswith("Z") or s.endswith("z"):
        s = s[:-1] + "+00:00"
    dt = datetime.fromisoformat(s)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    try:
        return dt.astimezone(timezone.utc)
    except OverflowError as exc:
        raise ValueError("time is outside the calendar: %s" % s) from exc


def iso(dt):
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def money(x):
    return "{:.2f}".format(x)


# ---------------------------------------------------------------- numbers

def is_num(x):
    # False for NaN, infinities and ints too large for a float; never raises.
    return isinstance(x, (int, float)) and not isinstance(x, bool) and abs(x) <= sys.float_info.max


def is_count(v):
    # A usable token count: an int or float from 0 below 10**15, not a bool. json.loads reads
    # NaN and Infinity as floats; NaN fails the comparison, and a huge value would overflow the
    # weighting. Not is_num, which is for money: it allows a negative and anything up to the float maximum.
    return isinstance(v, (int, float)) and not isinstance(v, bool) and 0 <= v < 10**15


# ---------------------------------------------------------------- pricing

def price_command():
    """The price-table argv without --json: SYG_CREDIT_PRICE_TABLE_CMD split when
    set, else the plugin's bin/price-table program."""
    override = os.environ.get("SYG_CREDIT_PRICE_TABLE_CMD", "")
    if override:
        import shlex

        return shlex.split(override)
    root = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
    return [sys.executable, os.path.join(root, "bin", "price-table")]


def price_source_paths():
    """The files whose change means new prices: every token of the override
    command that is an existing file (so `python3 /x/pt` and `env X=1 /x/pt` both
    watch the script), else the plugin's bin/price-table file."""
    cmd = price_command()
    if os.environ.get("SYG_CREDIT_PRICE_TABLE_CMD", ""):
        return [t for t in cmd if os.path.isfile(t)]
    return [cmd[1]]


RATE_FIELDS = ("input", "output", "cacheRead", "cacheWrite")


def parse_long_card(card):
    if not isinstance(card, dict):
        return None
    above = card.get("above")
    if not is_num(above) or above <= 0 or above != int(above):
        return None
    if not all(is_num(card.get(k)) for k in RATE_FIELDS):
        return None
    out = {"above": int(above)}
    for k in RATE_FIELDS:
        out[k] = float(card[k])
    return out


def load_prices():
    """{model: rates} from the plugin's bin/price-table --json. Raises on failure."""
    import subprocess

    cmd = price_command()
    res = subprocess.run(cmd + ["--json"], stdin=subprocess.DEVNULL, capture_output=True,
                         text=True, timeout=30, check=True)
    doc = json.loads(res.stdout)
    table = doc.get("table") if isinstance(doc, dict) else None
    if not isinstance(table, dict):
        raise ValueError("price-table --json has no table object")
    out = {k: dict(v) if isinstance(v, dict) else v for k, v in table.items()}
    long_cards = doc.get("long")
    if isinstance(long_cards, dict):
        for model, card in long_cards.items():
            if isinstance(out.get(model), dict):
                parsed = parse_long_card(card)
                if parsed is not None:
                    out[model]["long"] = parsed
    return out


def rates_for(prices, model):
    """Rates for a model id: the exact id, else with a trailing [...] suffix
    stripped, else — for claude-* and anthropic/claude-* only — with the
    anthropic/ prefix stripped, dotted versions normalized (5.5 -> 5-5) and/or a
    trailing -YYYYMMDD date stripped. Other ids keep their date: a dated id with
    no row of its own is unpriced. Variant suffixes (:batch, :nitro) are never
    stripped. Mirrors price-table's covered(); keep the two normalization orders
    in sync."""
    import re

    base = re.sub(r"\[[^\]]*\]$", "", model)
    cands = [model, base]
    if base.startswith("anthropic/claude-"):
        stripped = base[len("anthropic/"):]
        dashed = re.sub(r"(?<=\d)\.(?=\d)", "-", stripped)
        cands.extend((
            stripped,
            dashed,
            re.sub(r"-\d{8}$", "", stripped),
            re.sub(r"-\d{8}$", "", dashed),
        ))
    elif base.startswith("claude-"):
        dashed = re.sub(r"(?<=\d)\.(?=\d)", "-", base)
        cands.extend((
            dashed,
            re.sub(r"-\d{8}$", "", base),
            re.sub(r"-\d{8}$", "", dashed),
        ))
    row = None
    for cand in cands:
        row = prices.get(cand)
        if row is not None:
            break
    if not isinstance(row, dict):
        return None
    try:
        out = {k: float(row[k]) for k in RATE_FIELDS}
    except (KeyError, TypeError, ValueError):
        return None
    long_card = parse_long_card(row.get("long"))
    if long_card is not None:
        out["long"] = long_card
    return out


def request_cost(r, rates):
    """USD, an estimate. 1h cache writes at 2x the input rate (an assumption from
    the provider's published multipliers; the table carries the 5m rate only);
    per-request threshold cards from the table are applied. Not priced: server
    tool requests and the fast-mode premium (standard rates are used)."""
    long_card = rates.get("long")
    if isinstance(long_card, dict):
        prompt = (r["input_tokens"] + r["cache_read_input_tokens"]
                  + r["cache_write_5m_tokens"] + r["cache_write_1h_tokens"])
        if prompt > long_card["above"]:
            rates = long_card
    return (r["input_tokens"] * rates["input"] + r["output_tokens"] * rates["output"]
            + r["cache_read_input_tokens"] * rates["cacheRead"]
            + r["cache_write_5m_tokens"] * rates["cacheWrite"]
            + r["cache_write_1h_tokens"] * 2 * rates["input"]) / 1e6


# ---------------------------------------------------------------- credit kinds

def booked_requests(entry):
    """Yield (at, cost, kind) for each readable book_requests item [ts, cost, kind?]
    of an entry: a list of two or more elements with a finite numeric cost and a ts
    parse_ts reads. kind is the third element, stripped, when it is a string that
    is not empty and not UNSPECIFIED; otherwise None. Any other item is skipped,
    never raised on."""
    items = entry.get("book_requests")
    for x in items if isinstance(items, list) else ():
        if not (isinstance(x, list) and len(x) >= 2 and is_num(x[1])):
            continue
        try:
            at = parse_ts(x[0])
        except (AttributeError, TypeError, ValueError):
            continue
        kind = x[2].strip() if len(x) > 2 and isinstance(x[2], str) else ""
        if kind in ("", UNSPECIFIED):
            kind = None
        yield at, x[1], kind


def kind_spend(entries, since=None, before=None):
    """{credit kind: cost} over the entries' booked requests (booked_requests), for
    requests at or after since and before before. An item without a kind, a
    positive cost or a readable ts is skipped."""
    out = {}
    for e in entries:
        for at, cost, kind in booked_requests(e):
            if kind is None or not cost > 0:
                continue
            if (since is None or at >= since) and (before is None or at < before):
                out[kind] = out.get(kind, 0.0) + cost
    return out


def cap_kinds(kinds, amount):
    """kinds, scaled down to sum to amount when it sums to more; {} for amount <= 0."""
    if amount <= 0:
        return {}
    total = sum(kinds.values())
    return kinds if total <= amount else {k: v * amount / total for k, v in kinds.items()}
