"""The grants, balance, provider-balance, month and anchor functions of
bin/api-credit: load_grants, balance, with_provider, with_month, the anchor file
readers and anchored_balance.

zoneinfo stays imported inside _zoneinfo, because the hook and the statusline
run this path.
"""
import json
import os
import sys
from datetime import date, datetime, timedelta, timezone

from credit_common import EPS, cap_kinds, is_num, iso, kind_spend, money, parse_ts
from credit_provider import (admin_key_source, day_start, provider_spend, settled_days,
                             stale_keys, today_usage)


def pre_anchor_material(pre):
    """Whether pre-anchor same-day spend rounds to at least one cent at 2dp
    (matching money() and the 'by kind:' cent threshold)."""
    return pre > 0 and money(pre) != "0.00"


# ---------------------------------------------------------------- grants and balance

def parse_when(val, tz):
    if not isinstance(val, str) or not val.strip():
        raise ValueError("bad time")
    val = val.strip()
    if len(val) == 10:
        d = date.fromisoformat(val)
        return datetime(d.year, d.month, d.day, tzinfo=tz).astimezone(timezone.utc)
    s = val[:-1] + "+00:00" if val[-1] in "Zz" else val
    dt = datetime.fromisoformat(s)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=tz)
    return dt.astimezone(timezone.utc)


def _zoneinfo(tzname):
    from zoneinfo import ZoneInfo

    return ZoneInfo(tzname)


def load_grants():
    """(currency, [grant dicts]) or None when there is no usable grants config. A
    grant's "kind": "unspecified" reads as None, the same as no kind."""
    path = os.environ.get("SYG_CREDIT_GRANTS", "")
    if not path:
        return None
    try:
        with open(path, encoding="utf-8") as f:
            cfg = json.load(f)
    except (OSError, ValueError):
        return None
    if not isinstance(cfg, dict) or not isinstance(cfg.get("grants"), list):
        return None
    out = []
    for g in cfg["grants"]:
        if not isinstance(g, dict) or not is_num(g.get("amount")) or g["amount"] <= 0:
            continue
        try:
            tzname = g.get("tz") or "UTC"
            tz = timezone.utc if tzname == "UTC" else _zoneinfo(tzname)
            granted = parse_when(g.get("granted"), tz)
            expires = parse_when(g["expires"], tz) if g.get("expires") else None
        except Exception:  # unknown tz, bad date, missing granted: skip this grant
            continue
        raw_kind = g.get("kind")
        kind = raw_kind.strip() or None if isinstance(raw_kind, str) else None
        if kind == "unspecified":
            kind = None   # the name of unlabelled money, not a kind of its own
        out.append({"amount": float(g["amount"]), "granted": granted, "expires": expires,
                    "kind": kind, "remaining": float(g["amount"]), "lapsed": False})
    currency = cfg.get("currency") if isinstance(cfg.get("currency"), str) else "USD"
    return currency, out


FAR = datetime.max.replace(tzinfo=timezone.utc)
_KINDS = object()   # key of a synthetic event's kind split: a JSON row can never hold it


def booked_by_day(entries):
    """{day: [entries with book_requests]}, in entry order."""
    out = {}
    for e in entries:
        if e.get("book_requests"):
            out.setdefault(e["day"], []).append(e)
    return out


def live_of(grants, now):
    """The grants live at now: granted by then and not lapsed by balance()'s replay."""
    return [g for g in grants if not g["lapsed"] and g["granted"] <= now]


def balance(entries, grants_cfg, now):
    spent = sum(e["cost_usd"] for e in entries)
    result = {"estimate": True, "currency": "USD", "spent_usd": round(spent, 6),
              "remaining_usd": None, "remaining_by_kind": {}, "overage_usd": 0.0,
              "lapsed_usd": 0.0, "live_grants": 0, "next_expiry": None,
              "days_left": None, "granted_total_live": 0.0}
    if grants_cfg is None:
        return result
    currency, grants = grants_cfg
    grants.sort(key=lambda g: (g["expires"] or FAR, g["granted"]))
    events = []
    for e in entries:
        try:
            events.append((parse_ts(e["last_ts"]), e["cost_usd"],
                           e[_KINDS] if _KINDS in e else kind_spend([e])))
        except ValueError:
            continue
    events.sort(key=lambda ev: ev[0])
    overage = lapsed = 0.0
    uncovered = {}

    def lapse_upto(t):
        nonlocal lapsed
        for g in grants:
            if not g["lapsed"] and g["expires"] is not None and g["expires"] <= t:
                lapsed += g["remaining"]
                g["lapsed_usd"] = g["remaining"]
                g["remaining"] = 0.0
                g["lapsed"] = True

    def draw(t, left, kind):
        """Take left from the grants usable at t (of kind only, unless None); the rest."""
        for g in grants:
            if left <= 0:
                break
            if g["lapsed"] or g["granted"] > t or g["remaining"] <= 0:
                continue
            if kind is not None and (g.get("kind") or "unspecified") != kind:
                continue
            take = min(left, g["remaining"])
            g["remaining"] -= take
            left -= take
        return left

    for t, amount, kinds in events:
        lapse_upto(t)
        rest = amount
        for kind, want in sorted(cap_kinds(kinds, amount).items()):
            rest -= want
            short = draw(t, want, kind)
            if short > EPS:
                overage += short
                uncovered[kind] = uncovered.get(kind, 0.0) + short
        short = draw(t, rest, None)
        if short > EPS:
            overage += short
    lapse_upto(now)
    live = live_of(grants, now)
    remaining = sum(g["remaining"] for g in live)
    exps = [g["expires"] for g in live if g["remaining"] > EPS and g["expires"] is not None]
    nxt = min(exps) if exps else None
    by_kind, kind_exp = {}, {}
    for g in live:
        k = g.get("kind") or "unspecified"
        by_kind[k] = by_kind.get(k, 0.0) + g["remaining"]
        if g["remaining"] > EPS:
            exp = g["expires"] or FAR
            if k not in kind_exp or exp < kind_exp[k]:
                kind_exp[k] = exp
    rem_by_kind = {
        k: round(by_kind[k], 6)
        for k in sorted((k for k, v in by_kind.items() if v > EPS),
                        key=lambda k: (kind_exp.get(k, FAR), k))
    }
    result.update({
        "currency": currency,
        "remaining_usd": round(remaining, 6),
        "remaining_by_kind": rem_by_kind,
        "overage_usd": round(overage, 6),
        "lapsed_usd": round(lapsed, 6),
        "live_grants": len(live),
        "granted_total_live": round(sum(g["amount"] for g in live), 6),
        "next_expiry": iso(nxt) if nxt else None,
        "days_left": max(0, int((nxt - now) // timedelta(days=1))) if nxt else None,
    })
    if uncovered:
        result["uncovered_by_kind"] = {k: round(v, 6) for k, v in uncovered.items()}
    return result


# ---------------------------------------------------------------- provider balance

def with_provider(b, entries, grants_cfg, now, cover_start=None):
    """Overlay the provider balance onto b when an admin key source is set and a
    live grant exists. The fetch window starts at the earliest grant in the
    overlap closure of the live grants, clamped to at most 366 days before today.
    Provider per-day sums in the window and ledger entries after the last bucket
    (plus pre-clamp ledger entries when clamped) are replayed soonest-expiry
    first. Each grant in the chain takes its lapse from the provider replay, and
    older grants take theirs from the ledger replay (also reported as
    ledger_lapsed_usd). estimate is False unless the window is clamped
    (provider_clamped), a grant starts or expires mid-UTC-day on a
    provider-bucket day (provider_subday), any of the last
    SYG_CREDIT_SETTLE_DAYS closed days are unsettled (ledger > provider + EPS,
    provider_unsettled_days > 0), or any of them ran provider-above-ledger
    (provider > ledger + EPS, provider_unrecorded_days > 0: provider-billed
    spend the ledger never recorded). A held lock or a failed fetch gives the
    same-day cached sum, marked provider_stale and provider_fetched_at, else the
    labeled ledger fallback; b is untouched when no fetch is attempted."""
    src = admin_key_source()
    if src is None or grants_cfg is None:
        return b
    # live_of reads the sort and "lapsed" flags balance() set on grants_cfg[1] in
    # place; the window derives from that list, so a copying balance() breaks it.
    live = live_of(grants_cfg[1], now)
    if not live:
        return b
    s = min(g["granted"] for g in live)
    while True:
        older = [g["granted"] for g in grants_cfg[1]
                 if g["granted"] < s and (g["expires"] is None or g["expires"] > s)]
        if not older:
            break
        s = min(older)
    s_day, clamp, end = day_start(s), day_start(now) - timedelta(days=366), day_start(now)
    clamped = s_day < clamp
    start = max(s_day, clamp)
    if start >= end:
        return b   # no closed day since the earliest live grant: nothing to fetch
    start_day = start.strftime("%Y-%m-%d")
    today_key = now.strftime("%Y-%m-%d")
    today_led = sum(e["cost_usd"] for e in entries if e["day"] == today_key)
    b.update({"source": "ledger", "estimate": True, "provider_as_of": None,
              "provider_window_start": start_day, "ledger_bridge_days": None,
              "today_source": "ledger", "today_spend_usd": round(today_led, 6)})
    try:
        got = provider_spend(src, start, end, now,
                             fetch_start=min(start, cover_start) if cover_start is not None else None)
    except Exception:  # the balance must never fail on the live path
        got = None
    if got is None:
        return b   # no cost figure: the usage report is not fetched either
    today_fig, today_unpriced = today_usage(src, now)
    if today_fig is not None:
        # today's figure takes the ruling's source: the usage report's. It replaces
        # today's ledger figure in the replay below; the today fields name it.
        b.update({"today_source": "usage_report",
                  "today_spend_usd": round(float(today_fig), 6),
                  "today_unpriced_models": list(today_unpriced)})
    as_of, s_key = got["as_of"], s_day.strftime("%Y-%m-%d")
    events = [e for e in entries if s_key <= e["day"] < start_day] if clamped else []
    day_rows, unsettled, _, unrecorded = settled_days(got, entries, start, end)
    # The provider's totals and usage figure carry no credit kind: the booked requests give the split.
    booked = booked_by_day(entries)
    for d, dk, amount in day_rows:
        when = min(d + timedelta(days=1) - timedelta(seconds=1), now)
        kinds = cap_kinds(kind_spend(booked.get(dk, ())), amount)
        events.append({"last_ts": iso(when), "cost_usd": amount, _KINDS: kinds})
    bridged = [e for e in entries if e["day"] > as_of]
    if today_fig is not None:
        # today's ledger entries are not replayed: one event dated at now carries
        # the usage figure (the ruling names today's source). It is not a ledger
        # day: ledger_bridge_days counts the ledger days before it joins.
        bridged = [e for e in bridged if e["day"] != today_key]
        bridge_days = len({e["day"] for e in bridged})
        kinds = cap_kinds(kind_spend(booked.get(today_key, ())), float(today_fig))
        bridged = bridged + [{"last_ts": iso(now), "cost_usd": float(today_fig), _KINDS: kinds}]
    else:
        bridge_days = len({e["day"] for e in bridged})
    subday = any(
        t is not None and start < t and t.strftime("%Y-%m-%d") <= as_of and t != day_start(t)
        for g in grants_cfg[1] for t in (g["granted"], g["expires"])
    )
    fresh_cfg = (grants_cfg[0], [dict(g, remaining=g["amount"], lapsed=False, lapsed_usd=0.0) for g in grants_cfg[1]])
    b.pop("uncovered_by_kind", None)   # the ledger replay's: this replay sets its own
    b.update(balance(events + bridged, fresh_cfg, now))
    # fresh_cfg[1][i] copies grants_cfg[1][i]: pairing by position reads each copy's
    # replayed lapse without stamping an "idx" into the caller's grant dicts.
    lapsed = sum((pg if og["granted"] >= s else og).get("lapsed_usd", 0.0)
                 for og, pg in zip(grants_cfg[1], fresh_cfg[1]))
    ledger_lapsed = sum(lg.get("lapsed_usd", 0.0) for lg in grants_cfg[1] if lg["granted"] < s)
    b.update({"lapsed_usd": round(lapsed, 6), "ledger_lapsed_usd": round(ledger_lapsed, 6),
              "source": "provider", "estimate": clamped or subday or unsettled > 0 or unrecorded > 0,
              "provider_as_of": as_of, "provider_window_start": start_day,
              "provider_chain_start": s_key,
              "provider_clamped": clamped, "provider_subday": subday,
              "provider_unsettled_days": unsettled, "provider_unrecorded_days": unrecorded,
              "ledger_bridge_days": bridge_days})
    b.update(stale_keys("provider", got))
    return b


def with_month(b, entries, now):
    """Add month-to-date spend fields (month_start, month_spend_usd,
    month_as_of, month_source, month_estimate, month_bridge_days) to b for the
    current UTC month. Uses provider_spend for closed UTC days when an admin key
    source is set and the month has closed days (with the last
    SYG_CREDIT_SETTLE_DAYS closed days taking max(provider_day, ledger_day)),
    bridging later days from the ledger; falls back to the ledger on the 1st of
    the month, without a key, or on a failure with no same-day cached sum (a
    stale-served one is marked month_stale and month_fetched_at)."""
    end = day_start(now)
    start = end.replace(day=1)
    month_start, today = start.strftime("%Y-%m-%d"), end.strftime("%Y-%m-%d")
    ledger_spent = sum(e["cost_usd"] for e in entries if month_start <= e["day"] <= today)
    b.update({"month_start": month_start, "month_spend_usd": round(ledger_spent, 6),
              "month_as_of": None, "month_source": "ledger", "month_estimate": True,
              "month_bridge_days": 0})
    src = admin_key_source()
    if src is None or start >= end:
        return b
    if b.get("source") == "ledger" and b.get("provider_window_start") is not None:
        return b   # the balance fetch just failed: don't run the key command a second time
    try:
        got = provider_spend(src, start, end, now)
        if got is None:
            return b
        as_of = got["as_of"]
        if as_of < month_start:
            return b   # no provider bucket this month yet: the figure is all ledger
        _, unsettled, excess, unrecorded = settled_days(got, entries, start, end)
        usage_today = b.get("today_source") == "usage_report"
        bridged = [e for e in entries if month_start <= e["day"] <= today and e["day"] > as_of
                   and not (usage_today and e["day"] == today)]
        spent = float(got["spent"]) + excess + sum(e["cost_usd"] for e in bridged)
        if usage_today:
            # today's portion of the month is the usage figure, not the ledger's
            spent += float(b["today_spend_usd"])
        b.update({"month_spend_usd": round(spent, 6), "month_as_of": as_of,
                  "month_source": "provider", "month_estimate": unsettled > 0 or unrecorded > 0,
                  "month_bridge_days": len({e["day"] for e in bridged})})
        b.update(stale_keys("month", got))
    except Exception:  # the balance must never fail on the live path
        pass
    return b


# ---------------------------------------------------------------- anchor

def anchor_path(ledger):
    return os.environ.get("SYG_CREDIT_ANCHOR", "") or ledger + ".anchor.json"


def read_anchor_doc(path):
    """The anchor file as a dict with an "anchors" list ({"anchors": []} when the
    file is missing). Raises ValueError when it exists but is unreadable."""
    try:
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
    except FileNotFoundError:
        return {"anchors": []}
    except (OSError, ValueError) as exc:
        raise ValueError(str(exc))
    if not isinstance(doc, dict) or not isinstance(doc.get("anchors"), list):
        raise ValueError("no anchors list")
    return doc


def anchor_of(rec):
    """One anchor record -> {"amount", "at", "pre", "kinds"}, or None when it is unusable."""
    if not isinstance(rec, dict):
        return None
    amount, pre = rec.get("amount"), rec.get("pre_anchor_day_usd")
    if not is_num(amount) or amount < 0 or not is_num(pre) or pre < 0 or not isinstance(rec.get("at"), str):
        return None
    try:
        at = parse_ts(rec["at"])
    except ValueError:
        return None
    raw_kinds = rec.get("kinds")
    kinds = {}
    if isinstance(raw_kinds, dict):
        ok = True
        for k, v in raw_kinds.items():
            if not isinstance(k, str) or not k.strip() or not is_num(v) or v < 0:
                ok = False
                break
            sk = k.strip()
            if sk == "unspecified":
                continue   # unlabelled money: part of the remainder, as in load_grants
            if sk in kinds:
                ok = False
                break
            kinds[sk] = float(v)
        if not ok or sum(kinds.values()) > float(amount) + EPS:
            kinds = {}
    return {"amount": float(amount), "at": at, "pre": float(pre), "kinds": kinds}


def governing_anchor(ledger, now, warn=False):
    """The usable anchor with the latest "at" no later than now (of equal ones, the
    last recorded), or None. An unreadable file is ignored (one stderr line when
    warn)."""
    path = anchor_path(ledger)
    try:
        doc = read_anchor_doc(path)
    except ValueError:
        if warn:
            print("api-credit: ignoring unreadable anchor file %s" % path, file=sys.stderr)
        return None
    best = None
    for rec in doc["anchors"]:
        a = anchor_of(rec)
        if a is not None and a["at"] <= now and (best is None or a["at"] >= best["at"]):
            best = a
    return best


def pool(amount, granted, expires, kind=None):
    return {"amount": amount, "granted": granted, "expires": expires, "kind": kind,
            "remaining": amount, "lapsed": False}


def anchor_pools(entries, grants, currency, anc):
    """Fresh pool dicts carrying the anchor's amount: the grants granted by the
    anchor are replayed to its instant (ledger days before its day plus the
    pre-anchor spend) for their remainders and lapses; stated kinds fill their
    own non-lapsed pre-anchor grants latest-expiring first up to each grant's
    full amount (excess becomes a pool of that kind with its latest live
    expiry), and the remaining amount fills the unstated kinds' non-lapsed
    pre-anchor grants latest-expiring first (no expiry = latest), each capped
    at its full amount when any kind is stated else its replayed remainder, and
    the rest is one cash pool without expiry, kept even at 0."""
    t, day = anc["at"], anc["at"].strftime("%Y-%m-%d")
    pre = [dict(g) for g in grants if g["granted"] <= t]
    if pre:
        kinds = cap_kinds(kind_spend([e for e in entries if e["day"] == day], before=t), anc["pre"])
        replay = [e for e in entries if e["day"] < day] + [{"last_ts": iso(t), "cost_usd": anc["pre"], _KINDS: kinds}]
        balance(replay, (currency, pre), t)   # sets each copy's remaining and lapsed
    kinds = anc.get("kinds") or {}
    pools = []
    for k in sorted(kinds):
        k_left = kinds[k]
        k_grants = sorted((g for g in pre if g.get("kind") == k and not g["lapsed"]),
                          key=lambda g: g["expires"] or FAR, reverse=True)
        for g in k_grants:
            take = min(k_left, g["amount"])
            if take > EPS:
                pools.append(pool(take, t, g["expires"], k))
                k_left -= take
        if k_left > EPS:
            pools.append(pool(k_left, t, k_grants[0]["expires"] if k_grants else None, k))
    left = max(0.0, anc["amount"] - sum(kinds.values()))
    unstated = [g for g in pre if g.get("kind") not in kinds and not g["lapsed"]]
    for g in sorted(unstated, key=lambda g: g["expires"] or FAR, reverse=True):
        cap = g["amount"] if kinds else max(g["remaining"], 0.0)
        take = min(left, cap)
        if take > EPS:
            pools.append(pool(take, t, g["expires"], g.get("kind")))
            left -= take
    pools.append(pool(left if left > EPS else 0.0, t, None, None))
    return pools


def anchor_day_event(day_entries, anc):
    """The anchor day's ledger spend after the anchor: that day's total minus the
    pre-anchor spend (clamped at 0), dated at the later of the anchor and the
    day's last request."""
    when, total = anc["at"], 0.0
    for e in day_entries:
        try:
            when = max(when, parse_ts(e["last_ts"]))
        except ValueError:
            continue   # no instant to date it at (balance() and pre_anchor_spend skip it too)
        total += e["cost_usd"]
    cost = max(0.0, total - anc["pre"])
    return {"last_ts": iso(when), "cost_usd": cost,
            _KINDS: cap_kinds(kind_spend(day_entries, since=anc["at"]), cost)}


def anchored_balance(entries, grants_cfg, now, anc, cover_start=None):
    """The balance from an anchor: its pools plus the grants granted after it,
    minus the spend after it; provider figures for the closed days when the
    admin key answers. The provider window clamps to 366 days before today as
    with_provider's does (the anchor's day through the clamp replays from the
    ledger, provider_clamped), and estimate is true while clamped, on a
    mid-UTC-day grant boundary inside the provider window (provider_subday;
    the anchor's own instant is exempt: its day's bucket is pre-corrected
    through pre_anchor_day_usd), on unsettled settle-window days, on
    settle-window days whose provider figure ran above the ledger
    (provider_unrecorded_days), or when a pre_anchor_day_usd that rounds to a
    cent or more is subtracted from the anchor day's provider bucket
    (provider_anchor_pre; sub-cent pre-anchor spend stays exact)."""
    currency, grants = grants_cfg if grants_cfg is not None else ("USD", [])
    t = anc["at"]
    day = t.strftime("%Y-%m-%d")

    def cfg():
        # balance() sorts and mutates its grant list: build a fresh one per call.
        return currency, anchor_pools(entries, grants, currency, anc) + [dict(g) for g in grants if g["granted"] > t]

    day_entries = [e for e in entries if e["day"] == day]
    events = [e for e in entries if e["day"] > day] + [anchor_day_event(day_entries, anc)]
    b = balance(events, cfg(), now)
    b.update({"anchor_at": iso(t), "anchor_usd": round(anc["amount"], 6)})

    src = admin_key_source()
    if src is None:
        return b
    start, end = day_start(t), day_start(now)
    clamp = end - timedelta(days=366)
    clamped = start < clamp
    if clamped:
        start = clamp
    start_day = start.strftime("%Y-%m-%d")
    if start >= end:
        return b   # no closed day since the anchor's day: nothing to fetch
    today_key = now.strftime("%Y-%m-%d")
    today_led = sum(e["cost_usd"] for e in entries if e["day"] == today_key)
    b.update({"source": "ledger", "estimate": True, "provider_as_of": None,
              "provider_window_start": start_day, "ledger_bridge_days": None,
              "today_source": "ledger", "today_spend_usd": round(today_led, 6)})
    try:
        got = provider_spend(src, start, end, now,
                             fetch_start=min(start, cover_start) if cover_start is not None else None)
    except Exception:  # the balance must never fail on the live path
        got = None
    if got is None:
        return b   # no cost figure: the usage report is not fetched either
    today_fig, today_unpriced = today_usage(src, now)
    if today_fig is not None:
        # today's figure takes the ruling's source: the usage report's. It replaces
        # today's ledger figure in the replay below; the today fields name it.
        b.update({"today_source": "usage_report",
                  "today_spend_usd": round(float(today_fig), 6),
                  "today_unpriced_models": list(today_unpriced)})
    as_of, events = got["as_of"], []
    if clamped:
        # The window opens at the clamp: the anchor's day through the day before it
        # replay from the ledger (the anchor day's spend pre-corrected), as
        # with_provider's clamped bridge does.
        events = [e for e in entries if day < e["day"] < start_day]
        events.append(anchor_day_event(day_entries, anc))
    day_rows, unsettled, _, unrecorded = settled_days(got, entries, start, end)
    anchor_pre_on_provider = False
    booked = booked_by_day(entries)   # the kind split, as in with_provider
    for d, dk, amount in day_rows:
        when = min(d + timedelta(days=1) - timedelta(seconds=1), now)
        since = None
        if dk == day:
            if pre_anchor_material(anc["pre"]):
                anchor_pre_on_provider = True
            amount, when, since = max(0.0, amount - anc["pre"]), max(t, when), t
        kinds = cap_kinds(kind_spend(booked.get(dk, ()), since=since), amount)
        events.append({"last_ts": iso(when), "cost_usd": amount, _KINDS: kinds})
    bridged = [e for e in entries if e["day"] > as_of and e["day"] > day]
    if today_fig is not None and day < today_key:
        # the anchor sits on an earlier day: today's ledger entries would be
        # bridged; the usage figure replaces them (one event dated at now). It
        # is not a ledger day: used counts the ledger days before it joins.
        bridged = [e for e in bridged if e["day"] != today_key]
        used = {e["day"] for e in bridged}
        kinds = cap_kinds(kind_spend(booked.get(today_key, ())), float(today_fig))
        bridged = bridged + [{"last_ts": iso(now), "cost_usd": float(today_fig), _KINDS: kinds}]
    else:
        used = {e["day"] for e in bridged}
    if day > as_of:
        # an anchor on today's day never reaches here: start == end returned above
        events.append(anchor_day_event(day_entries, anc))
        used.update(e["day"] for e in day_entries)
    prov_cfg = cfg()
    subday = any(
        x is not None and x != t and start < x and x.strftime("%Y-%m-%d") <= as_of and x != day_start(x)
        for g in prov_cfg[1] for x in (g["granted"], g["expires"])
    )
    b.pop("uncovered_by_kind", None)
    b.update(balance(events + bridged, prov_cfg, now))
    b.update({"source": "provider",
              "estimate": clamped or subday or unsettled > 0 or unrecorded > 0 or anchor_pre_on_provider,
              "provider_as_of": as_of, "provider_window_start": start_day,
              "provider_clamped": clamped, "provider_subday": subday,
              "provider_anchor_pre": anchor_pre_on_provider,
              "provider_unsettled_days": unsettled, "provider_unrecorded_days": unrecorded,
              "ledger_bridge_days": len(used)})
    b.update(stale_keys("provider", got))
    return b
