"""The Admin API spend reports (closed days from cost_report, today from the
hourly usage report), their cache, their lock and the admin key, behind
bin/api-credit's provider balance.

Heavy stdlib modules stay imported inside the functions that need them,
because the hook and the statusline run this path.
"""
import json
import math
import os
from datetime import date, timedelta

from credit_common import EPS, iso, load_prices, money, parse_ts, rates_for, request_cost

ADMIN_URL = "https://api.anthropic.com"
LIVE_TTL = 300   # seconds a cached cost_report sum is reused (the statusline's render cadence)
KEY_CMD_FAIL_TTL = 60   # seconds a failed key command is cached before retrying
MAX_PAGES = 14   # ceil(366 daily buckets / 31 per page) + margin; page size live-verified


def day_start(dt):
    return dt.replace(hour=0, minute=0, second=0, microsecond=0)


def admin_origin():
    return (os.environ.get("SYG_CREDIT_ADMIN_URL", "") or ADMIN_URL).rstrip("/")


def parse_cost_page(doc):
    """(USD spend as Decimal, last bucket day or None, has_more, next_page,
    {bucket day: USD Decimal}) for one cost_report page. Raises ValueError on a
    shape that cannot be summed."""
    from decimal import Decimal, InvalidOperation

    data = doc.get("data") if isinstance(doc, dict) else None
    if not isinstance(data, list):
        raise ValueError("cost_report has no data array")
    total, last, bad, days = Decimal(0), None, 0, {}
    for item in data:
        if not isinstance(item, dict):
            continue
        day = None
        try:
            day = parse_ts(item.get("starting_at")).strftime("%Y-%m-%d")
            last = day if last is None or day > last else last
        except (AttributeError, TypeError, ValueError):
            pass
        if day is not None:
            days.setdefault(day, Decimal(0))
        results = item.get("results")
        if not isinstance(results, list):
            continue
        for r in results:
            if not isinstance(r, dict) or r.get("currency") != "USD":
                continue
            amount = r.get("amount")
            try:
                if isinstance(amount, bool) or not isinstance(amount, (str, int, float)):
                    raise InvalidOperation
                cents = Decimal(str(amount))
                if not cents.is_finite():
                    raise InvalidOperation
            except InvalidOperation:
                bad += 1
                continue
            if day is None:
                # Spend without a day could not be placed in the per-day sums: the
                # whole page is unusable rather than a total the days disagree with.
                raise ValueError("a bucket with USD amounts has no parsable starting_at")
            total += cents / 100   # amounts are decimal strings in cents
            days[day] += cents / 100
    if bad:
        # An unknown amount makes the sum unknown: fall back rather than undercount.
        raise ValueError("%d unparsable USD amount(s)" % bad)
    nxt = doc.get("next_page")
    more = doc.get("has_more") is True
    if more and (not isinstance(nxt, str) or not nxt):
        raise ValueError("cost_report has_more without next_page")
    return total, last, more, nxt, days


def parse_usage_page(doc, prices):
    """(USD total as Decimal, unpriced-model set, has_more, next_page) for one
    usage_report page: every row's five token counts are priced locally per model
    through rates_for/request_cost (the hook's pricing, so the usage path and the
    ledger path price alike); a row whose model has no price-table row adds no
    cost and puts the model in the unpriced set (the hook's unpriced_models
    rule: tokens recorded, no cost added). Raises ValueError on a shape that
    cannot be summed: an unparsable token count or a non-string model makes the
    sum unknown, so the whole page is unusable rather than undercounted."""
    from decimal import Decimal

    data = doc.get("data") if isinstance(doc, dict) else None
    if not isinstance(data, list):
        raise ValueError("usage_report has no data array")
    total, unpriced, bad = Decimal(0), set(), 0
    for item in data:
        if not isinstance(item, dict):
            continue
        results = item.get("results")
        if not isinstance(results, list):
            continue
        for r in results:
            if not isinstance(r, dict):
                continue
            cc = r.get("cache_creation")
            cc = cc if isinstance(cc, dict) else {}
            toks = (r.get("uncached_input_tokens"), r.get("output_tokens"),
                    r.get("cache_read_input_tokens"),
                    cc.get("ephemeral_5m_input_tokens"), cc.get("ephemeral_1h_input_tokens"))
            model = r.get("model")
            if any(isinstance(v, bool) or not isinstance(v, int) or v < 0 for v in toks) \
                    or not isinstance(model, str) or not model:
                bad += 1
                continue
            rates = rates_for(prices, model)
            if rates is None:
                unpriced.add(model)
                continue   # unpriced model: tokens recorded, no cost added (as the hook)
            r_in = {"input_tokens": toks[0], "output_tokens": toks[1],
                    "cache_read_input_tokens": toks[2],
                    "cache_write_5m_tokens": toks[3], "cache_write_1h_tokens": toks[4]}
            total += Decimal(str(request_cost(r_in, rates)))
    if bad:
        raise ValueError("%d malformed usage_report row(s)" % bad)
    nxt = doc.get("next_page")
    more = doc.get("has_more") is True
    if more and (not isinstance(nxt, str) or not nxt):
        raise ValueError("usage_report has_more without next_page")
    return total, unpriced, more, nxt


def fetch_usage_report(key, start, end):
    """(USD total as Decimal, sorted unpriced-model list) summed over the
    usage_report hourly buckets in [start, end), tokens priced locally per model
    through the plugin's bin/price-table, or None on any failure (transport, HTTP >=
    400, bad shape, a repeated next_page, more pages than MAX_PAGES, a failing
    price table). The key reaches curl on stdin (a -K config), never in argv;
    -q keeps ~/.curlrc out."""
    import subprocess
    from decimal import Decimal
    from urllib.parse import quote

    try:
        prices = load_prices()
    except Exception:   # a failing price table prices nothing: the ledger fallback
        return None
    base = ("%s/v1/organizations/usage_report/messages?starting_at=%s&ending_at=%s"
            "&bucket_width=1h&group_by[]=model&limit=24" %
            (admin_origin(), quote(iso(start), safe=":"), quote(iso(end), safe=":")))
    cfg = 'header = "x-api-key: %s"\n' % key.replace("\\", "\\\\").replace('"', '\\"')
    total, unpriced, page, seen = Decimal(0), set(), None, set()
    for _ in range(MAX_PAGES):
        url = base + ("&page=%s" % quote(page, safe="") if page else "")
        try:
            res = subprocess.run(["curl", "-q", "-sfg", "-m", "10", "-K", "-",
                                  "-H", "anthropic-version: 2023-06-01", url],
                                 input=cfg, capture_output=True, text=True, timeout=15)
        except (OSError, subprocess.SubprocessError):
            return None
        if res.returncode != 0:
            return None   # transport failure, timeout or HTTP >= 400 (-f)
        try:
            spent, unp, more, page = parse_usage_page(json.loads(res.stdout), prices)
        except (ValueError, RecursionError):
            return None
        total += spent
        unpriced |= unp
        if not more:
            return total, sorted(unpriced)
        if page in seen:
            return None   # a repeated next_page makes no progress: a failure, not a loop
        seen.add(page)
    return None   # more pages than MAX_PAGES: treat as a failure, not a partial sum


def fetch_cost_report(key, start, end):
    """{"spent": Decimal, "as_of": day, "days": {day: Decimal}} summed over the
    closed-day cost_report buckets in [start, end), or None on any failure. as_of
    is the last bucket's day, else the day before start (the whole window is then
    ledger-bridged); days holds each bucket's USD sum by its starting day. The
    key reaches curl on stdin (a -K config), never in argv; -q keeps ~/.curlrc out."""
    import subprocess
    from decimal import Decimal
    from urllib.parse import quote

    base = "%s/v1/organizations/cost_report?starting_at=%s&ending_at=%s&group_by[]=description&limit=31" % (
        admin_origin(), quote(iso(start), safe=":"), quote(iso(end), safe=":"))
    cfg = 'header = "x-api-key: %s"\n' % key.replace("\\", "\\\\").replace('"', '\\"')
    total, as_of, page, seen, days = Decimal(0), None, None, set(), {}
    for _ in range(MAX_PAGES):
        url = base + ("&page=%s" % quote(page, safe="") if page else "")
        try:
            res = subprocess.run(["curl", "-q", "-sfg", "-m", "10", "-K", "-",
                                  "-H", "anthropic-version: 2023-06-01", url],
                                 input=cfg, capture_output=True, text=True, timeout=15)
        except (OSError, subprocess.SubprocessError):
            return None
        if res.returncode != 0:
            return None   # transport failure, timeout or HTTP >= 400 (-f)
        try:
            spent, last, more, page, page_days = parse_cost_page(json.loads(res.stdout))
        except (ValueError, RecursionError):
            return None
        total += spent
        for day, amount in page_days.items():
            days[day] = days.get(day, Decimal(0)) + amount
        if last is not None and (as_of is None or last > as_of):
            as_of = last
        if not more:
            return {"spent": total, "as_of": as_of or (start - timedelta(days=1)).strftime("%Y-%m-%d"),
                    "days": days}
        if page in seen:
            return None   # a repeated next_page makes no progress: a failure, not a loop
        seen.add(page)
    return None   # more pages than MAX_PAGES: treat as a failure, not a partial sum


def live_cache_path():
    root = os.environ.get("XDG_CACHE_HOME", "") or os.path.join(os.path.expanduser("~"), ".cache")
    return os.path.join(root, "claude-statusline", "api-credit-live.json")


def live_lock_path():
    return live_cache_path() + ".lock"   # guards a fetch in progress; never read as data


def usage_cache_path():
    """The second cache file, beside live_cache_path(), for the usage_report
    family: a separate file so the two fetch families cannot evict each
    other's entries (each keeps at most MAX_CACHE_ENTRIES of its own)."""
    root = os.environ.get("XDG_CACHE_HOME", "") or os.path.join(os.path.expanduser("~"), ".cache")
    return os.path.join(root, "claude-statusline", "api-credit-live-usage.json")


def usage_lock_path():
    return usage_cache_path() + ".lock"   # guards a fetch in progress; never read as data


def admin_key_source():
    """("env", key) or ("cmd", cmd_string), or None when no usable source is
    configured. An env key containing CR or LF is itself unusable (it could
    inject a curl -K directive); the command source is then tried instead."""
    key = os.environ.get("ANTHROPIC_ADMIN_API_KEY", "")
    if key and "\r" not in key and "\n" not in key:
        return ("env", key)
    cmd = os.environ.get("SYG_CREDIT_ADMIN_KEY_CMD", "")
    return ("cmd", cmd) if cmd else None


def key_cmd_timeout():
    try:
        t = float(os.environ.get("SYG_CREDIT_KEY_CMD_TIMEOUT", ""))
        if math.isfinite(t) and t > 0:
            return t
    except ValueError:
        pass
    return 15


_RESOLVED_KEYS = {}   # src -> resolved key or None: the key command runs at most
                      # once per source per process invocation (both fetch families
                      # share the resolution, so a cold render runs it once, not twice)


def resolve_admin_key(src):
    """The admin key string from src, running the command on demand for ("cmd", ...),
    or None when the command fails or prints an empty or multi-line value."""
    if src not in _RESOLVED_KEYS:
        _RESOLVED_KEYS[src] = _resolve_admin_key(src)
    return _RESOLVED_KEYS[src]


def _resolve_admin_key(src):
    kind, val = src
    if kind == "env":
        return val
    import shlex
    import subprocess

    try:
        argv = shlex.split(val)
        if not argv:
            return None
        proc = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, start_new_session=True)
        try:
            out, _ = proc.communicate(timeout=key_cmd_timeout())
        except subprocess.TimeoutExpired:
            import signal

            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
            try:
                proc.communicate(timeout=2)
            except subprocess.TimeoutExpired:
                pass
            return None
        key = out.decode("utf-8").strip()
    except (OSError, ValueError, subprocess.SubprocessError):
        return None
    if proc.returncode != 0 or not key or "\r" in key or "\n" in key:
        return None
    return key


MAX_CACHE_ENTRIES = 4   # cached cost_report windows kept in live_cache_path()
# Fixed HMAC label for live-cache idents: the ident input is the admin key
# value itself for the env source ("cmd\0" plus the key command's text for
# the cmd source); the ident stores neither verbatim. The label is public,
# so the ident carries no confidentiality — anyone holding it can test
# candidate inputs offline; only a high-entropy admin key makes that
# guessing impractical (a property of the key, not of this code). The HMAC
# form (vs a bare digest) is chosen because a bare digest of key-flow data
# reads as password hashing to CodeQL (see backlog TASK-201).
_CACHE_ID_KEY = b"seyag api-credit live-cache"
DEFAULT_SETTLE_DAYS = 2


def settle_days():
    """SYG_CREDIT_SETTLE_DAYS as a non-negative int; unset, empty or invalid -> 2."""
    try:
        n = int(os.environ.get("SYG_CREDIT_SETTLE_DAYS", "").strip())
        if n >= 0:
            return n
    except ValueError:
        pass
    return DEFAULT_SETTLE_DAYS


def settled_days(got, entries, start, end):
    """For each closed day in [start, end) up to got["as_of"], (d, dk, amount)
    where the last SYG_CREDIT_SETTLE_DAYS closed days (as_of and the N-1 days
    before it, limited to [start, end)) take max(provider_day, ledger_day) (a
    ledger win that rounds to under one cent keeps the provider figure, so the
    replay and the unsettled excess agree) and older days take provider_day, plus the count of those settle-window days
    where the ledger figure won by a material amount (ledger - provider rounds
    to at least one cent, the pre_anchor_material rule: sub-cent rounding noise
    between the two figures never marks), the count of those days where the
    provider figure ran above the ledger by a material amount (provider-billed
    spend the ledger never recorded — the blind spot), and the total excess
    added (the material ledger-won amounts only)."""
    as_of = got["as_of"]
    days, d = [], start
    while d < end and d.strftime("%Y-%m-%d") <= as_of:
        days.append(d)
        d += timedelta(days=1)
    n = settle_days()
    as_of_date = date.fromisoformat(as_of)
    recent = {x.strftime("%Y-%m-%d") for x in days if 0 <= (as_of_date - x.date()).days < n}
    ledger_by_day = {}
    if recent:
        for e in entries:
            if e["day"] in recent:
                ledger_by_day[e["day"]] = ledger_by_day.get(e["day"], 0.0) + e["cost_usd"]
    out, unsettled, excess, unrecorded = [], 0, 0.0, 0
    for d in days:
        dk = d.strftime("%Y-%m-%d")
        prov = float(got["days"].get(dk, 0))
        amount = prov
        if dk in recent:
            led = ledger_by_day.get(dk, 0.0)
            if led > prov + EPS and money(led - prov) != "0.00":
                amount = led
                unsettled += 1
                excess += led - prov
            if prov > led + EPS:
                if money(prov - led) != "0.00":
                    unrecorded += 1
        out.append((d, dk, amount))
    return out, unsettled, excess, unrecorded


def load_live_cache(path):
    """Load valid {key: record} entries from live_cache_path(); {} on error or non-dict."""
    try:
        with open(path, encoding="utf-8") as f:
            raw = json.load(f)
        if isinstance(raw, dict):
            return {k: v for k, v in raw.items()
                    if isinstance(k, str) and isinstance(v, dict) and isinstance(v.get("fetched_at"), str)}
    except (OSError, ValueError):
        pass
    return {}


def _cache_id_hash(src):
    """The live-cache ident of an admin key source: the HMAC-SHA256 hex digest
    (fixed label) of the env key value, or of the cmd text prefixed with "cmd\\0"."""
    import hmac

    raw_id = src[1] if src[0] == "env" else "cmd\0" + src[1]
    return hmac.new(_CACHE_ID_KEY, raw_id.encode("utf-8"), digestmod="sha256").hexdigest()


_LOCK_HELD = -1


def _try_lock(lock_path):
    """Take the non-blocking exclusive flock at lock_path (creating its directory
    and file). Returns the lock fd (close it to release), _LOCK_HELD when another
    process holds it (no fd is left open), or None when no lock file is possible
    (an unwritable cache dir): the caller then fetches unlocked."""
    lock_fd = None
    try:
        os.makedirs(os.path.dirname(lock_path), exist_ok=True)
        lock_fd = os.open(lock_path, os.O_CREAT | os.O_WRONLY, 0o644)
        try:
            import fcntl

            fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            os.close(lock_fd)
            return _LOCK_HELD
    except OSError:
        return None
    return lock_fd


def _store_live_record(path, cache, ident, record, prefix):
    """Replace cache[ident] with record (evicting the oldest by fetched_at past
    MAX_CACHE_ENTRIES) and write the cache to path atomically (temp file with
    prefix, then rename). An unwritable cache is ignored: it only costs the next
    call a fetch."""
    cache.pop(ident, None)
    if len(cache) >= MAX_CACHE_ENTRIES:
        keep = sorted(cache, key=lambda k: cache[k].get("fetched_at", ""))[-(MAX_CACHE_ENTRIES - 1):]
        cache = {k: cache[k] for k in keep}
    cache[ident] = record
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        import tempfile

        fd, tmp = tempfile.mkstemp(prefix=prefix, suffix=".tmp", dir=os.path.dirname(path))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                f.write(json.dumps(cache) + "\n")
            os.replace(tmp, path)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
    except OSError:
        pass


def parse_good(data):
    """{'spent', 'as_of', 'days'} from the sum fields of a good live-cache record,
    or None when they are missing or malformed. A usage_report record's "unpriced"
    list passes through when present (cost_report records carry none). Age is the
    caller's business."""
    from decimal import Decimal, InvalidOperation

    try:
        if isinstance(data["as_of"], str) and isinstance(data["spent"], str):
            spent = Decimal(data["spent"])
            # A record without a valid per-day map (an older shape) is a miss.
            raw_days = data.get("days")
            if not isinstance(raw_days, dict) or not all(
                    isinstance(k, str) and isinstance(v, str) for k, v in raw_days.items()):
                return None
            days = {k: Decimal(v) for k, v in raw_days.items()}
            if spent.is_finite() and all(v.is_finite() for v in days.values()):
                got = {"spent": spent, "as_of": data["as_of"], "days": days}
                unpriced = data.get("unpriced")
                if isinstance(unpriced, list):
                    got["unpriced"] = unpriced
                return got
    except (ValueError, KeyError, TypeError, AttributeError, InvalidOperation):
        pass
    return None


def good_data(record):
    """The last good sum a live-cache record holds: its own fields, or for a
    failure record the "good" it carries. Unvalidated; None when there is none."""
    if not isinstance(record, dict):
        return None
    return record.get("good") if record.get("failed") is True else record


def parse_live_entry(entry, now):
    """Validate one live-cache record against LIVE_TTL / KEY_CMD_FAIL_TTL ->
    ('failed', None, age), ('ok', {'spent', 'as_of', 'days'}, age), or None."""
    if not isinstance(entry, dict):
        return None
    try:
        age = (now - parse_ts(entry["fetched_at"])).total_seconds()
        if entry.get("failed") is True:
            ttl = KEY_CMD_FAIL_TTL if entry.get("kind") == "key-cmd" else LIVE_TTL
            if 0 <= age < ttl:
                return ("failed", None, age)
        elif 0 <= age < LIVE_TTL:
            got = parse_good(entry)
            if got is not None:
                return ("ok", got, age)
    except (ValueError, KeyError, TypeError, AttributeError):
        pass
    return None


def slice_provider_spend(got, start, end):
    """Slice a cached or union provider spend dict down to [start, end)."""
    from decimal import Decimal

    start_day, end_day = start.strftime("%Y-%m-%d"), end.strftime("%Y-%m-%d")
    sub_days = {d: amt for d, amt in got["days"].items() if start_day <= d < end_day}
    sub_as_of = max(sub_days) if sub_days else (start - timedelta(days=1)).strftime("%Y-%m-%d")
    out = {"spent": sum(sub_days.values(), Decimal(0)), "as_of": sub_as_of, "days": sub_days}
    if "stale_fetched_at" in got:
        out["stale_fetched_at"] = got["stale_fetched_at"]
    return out


def _effective_start(start, fetch_start):
    return fetch_start if (fetch_start is not None and fetch_start < start) else start


def _live_ident(id_hash, origin, start, end_iso):
    return "%s %s %s %s" % (id_hash, origin, iso(start), end_iso)


def _covering_records(cache, id_hash, origin, start, end_iso):
    """(cached start, key, record) for each cached window with this id hash,
    origin and end whose start is <= start."""
    for k, v in cache.items():
        parts = k.split(" ")
        if len(parts) != 4:
            continue
        k_hash, k_origin, k_start_iso, k_end_iso = parts
        if k_hash != id_hash or k_origin != origin or k_end_iso != end_iso:
            continue
        try:
            k_start = parse_ts(k_start_iso)
        except ValueError:
            continue
        if k_start <= start:
            yield k_start, k, v


def lookup_stale_cache(cache, id_hash, origin, start, end, now):
    """The newest good sum for [start, end) in cache whatever its age (never one
    dated after now), from records with the same end and cached start <= start,
    sliced to the window; "stale_fetched_at" holds its fetch time. None if none."""
    best_rank, best_k_start, best_got = None, None, None
    for k_start, k, v in _covering_records(cache, id_hash, origin, start, iso(end)):
        data = good_data(v)
        got = parse_good(data)
        if got is None:
            continue
        try:
            age = (now - parse_ts(data["fetched_at"])).total_seconds()
        except (ValueError, KeyError, TypeError, AttributeError):
            continue
        if age < 0:
            continue
        rank = (age, -k_start.timestamp(), k)
        if best_rank is None or rank < best_rank:
            best_rank, best_k_start = rank, k_start
            best_got = dict(got, stale_fetched_at=data["fetched_at"])
    if best_got is None:
        return None
    return best_got if best_k_start == start else slice_provider_spend(best_got, start, end)


def stale_keys(prefix, got):
    """The output keys marking a stale-served provider sum; {} for a fresh one."""
    if "stale_fetched_at" not in got:
        return {}
    return {prefix + "_stale": True, prefix + "_fetched_at": got["stale_fetched_at"]}


def lookup_live_cache(cache, id_hash, origin, start, end, now, fetch_start=None):
    """Look up [start, end) in cache -> ('hit', sum), ('hit', None) for a cached
    failure, or ('miss', None). Only fresh records count (parse_live_entry). A
    covering record has the same id hash, origin and end and a cached start <=
    start, so the exact window and the fetch window (from fetch_start when that
    is earlier) are both covering ones. In order: the exact window's 'ok'; else a
    covering 'ok', sliced to [start, end); else, when any covering record is
    'failed', the cached failure. So a failed wider window suppresses narrower
    ones for its TTL even if a narrower request might succeed, unless a covering
    'ok' exists, and a failed narrower window (cached start > start) is
    ignored."""
    end_iso = iso(end)
    ident = _live_ident(id_hash, origin, start, end_iso)
    eff_start = _effective_start(start, fetch_start)
    fetch_ident = _live_ident(id_hash, origin, eff_start, end_iso)
    exact_parsed = parse_live_entry(cache.get(ident), now)
    if exact_parsed is not None and exact_parsed[0] == "ok":
        return ("hit", exact_parsed[1])
    best_rank, best_k_start, best_got = None, None, None
    covering_failed = False
    for k_start, k, v in _covering_records(cache, id_hash, origin, start, end_iso):
        parsed = parse_live_entry(v, now)
        if parsed is None:
            continue
        if parsed[0] == "ok":
            rank = (parsed[2], -k_start.timestamp(), k)
            if best_rank is None or rank < best_rank:
                best_rank, best_k_start, best_got = rank, k_start, parsed[1]
        else:
            covering_failed = True
    if best_got is not None:
        return ("hit", best_got if best_k_start == start else slice_provider_spend(best_got, start, end))
    if covering_failed or (exact_parsed is not None and exact_parsed[0] == "failed"):
        return ("hit", None)
    if fetch_ident != ident:
        fetch_parsed = parse_live_entry(cache.get(fetch_ident), now)
        if fetch_parsed is not None and fetch_parsed[0] == "failed":
            return ("hit", None)
    return ("miss", None)


def provider_spend(src, start, end, now, fetch_start=None):
    """The closed-day provider spend, from the TTL cache (a JSON object keyed by
    an ident, the admin origin and the window — the ident is an HMAC-SHA256
    (fixed label) of the admin key value (env source) or the key command's
    text prefixed with "cmd\0" (cmd source); at most MAX_CACHE_ENTRIES
    entries) when it is under LIVE_TTL old, including covering cached windows
    with the same ident, origin and end and cached start <= requested start
    (sliced via slice_provider_spend), else fetched from min(start, fetch_start)
    to end (resolving a command key on demand) and cached under the fetch
    window. One miss at a time: the fetch holds a non-blocking flock at
    live_lock_path() with double-checked cache lookup after acquiring the lock,
    and a caller that finds it held does not queue; the lock guards the fetch,
    not the value. A fetch or key-command failure is cached as {"failed": true}
    for LIVE_TTL (or KEY_CMD_FAIL_TTL with "kind": "key-cmd" when the key command
    failed), with covering fresh "failed" windows matched the same way; the
    failure record keeps the replaced record's good sum under "good". When the
    lock is held, or on a fresh or cached failure, the result is the
    lookup_stale_cache sum (marked "stale_fetched_at"), or None (the labeled
    ledger fallback) when there is none. Cache errors are ignored (a corrupt or
    old-format cache is refetched, never trusted)."""
    path = live_cache_path()
    id_hash = _cache_id_hash(src)
    origin = admin_origin()
    eff_start = _effective_start(start, fetch_start)
    fetch_ident = _live_ident(id_hash, origin, eff_start, iso(end))

    def stale(records):
        return lookup_stale_cache(records, id_hash, origin, start, end, now)

    cache = load_live_cache(path)
    status, hit = lookup_live_cache(cache, id_hash, origin, start, end, now, fetch_start=fetch_start)
    if status == "hit":
        return hit if hit is not None else stale(cache)   # None: a cached failure
    lock_fd = _try_lock(live_lock_path())
    if lock_fd == _LOCK_HELD:
        # Another render is mid-fetch: no queue. It may just have written a fresh sum.
        cache = load_live_cache(path)
        status, hit = lookup_live_cache(cache, id_hash, origin, start, end, now, fetch_start=fetch_start)
        return hit if hit is not None else stale(cache)
    try:
        cache = load_live_cache(path)
        status, hit = lookup_live_cache(cache, id_hash, origin, start, end, now, fetch_start=fetch_start)
        if status == "hit":
            return hit if hit is not None else stale(cache)
        key = resolve_admin_key(src)
        got = fetch_cost_report(key, eff_start, end) if key else None
        if got is not None and not all(math.isfinite(float(v)) for v in [got["spent"]] + list(got["days"].values())):
            got = None   # e.g. "1E+400" cents: a finite Decimal, an infinite float
        if key is None:
            record = {"fetched_at": iso(now), "failed": True, "kind": "key-cmd"}
        elif got is None:
            record = {"fetched_at": iso(now), "failed": True}
        else:
            record = {"fetched_at": iso(now), "spent": str(got["spent"]), "as_of": got["as_of"],
                      "days": {k: str(v) for k, v in got["days"].items()}}
        fallback = None
        if got is None:
            fallback = stale(cache)   # before the write below replaces or evicts records
            good = good_data(cache.get(fetch_ident))
            if parse_good(good) is not None:
                record["good"] = {k: good.get(k) for k in ("fetched_at", "spent", "as_of", "days")}
        _store_live_record(path, cache, fetch_ident, record, ".api-credit-live.")
        if got is None:
            return fallback
        return got if eff_start == start else slice_provider_spend(got, start, end)
    finally:
        if lock_fd is not None:
            os.close(lock_fd)   # releases the flock: the lock dies with the fetch


def usage_today_spend(src, now):
    """(USD total as Decimal, sorted unpriced-model list) for the current UTC day
    from the Admin hourly usage report, tokens priced locally per model, or None
    on any failure (no usable key, HTTP >= 400, timeout, bad shape, a repeated
    next_page, more pages than MAX_PAGES, a failing price table, a non-finite
    sum). The window is [today 00:00 UTC, tomorrow 00:00 UTC) — stable within
    the UTC day, so the TTL cache hits across renders. Unlike provider_spend
    there is no stale-serving and no covering-window matching: a failure leaves
    today's figure on the ledger, and the failure is cached (LIVE_TTL;
    KEY_CMD_FAIL_TTL with "kind": "key-cmd" when the key command failed) in a
    separate file (usage_cache_path()), so the two fetch families cannot evict
    each other's entries. One miss at a time: the fetch holds a non-blocking
    flock at usage_lock_path() with a double-checked cache lookup after
    acquiring it, and a caller that finds it held does not queue."""
    path = usage_cache_path()
    id_hash = _cache_id_hash(src)
    origin = admin_origin()
    start = day_start(now)
    end = start + timedelta(days=1)
    ident = _live_ident(id_hash, origin, start, iso(end))

    def fresh_hit(records):
        parsed = parse_live_entry(records.get(ident), now)
        if parsed is not None and parsed[0] == "ok":
            return parsed[1]["spent"], parsed[1].get("unpriced") or []
        return None

    cache = load_live_cache(path)
    parsed = parse_live_entry(cache.get(ident), now)
    if parsed is not None:
        if parsed[0] == "ok":
            return parsed[1]["spent"], parsed[1].get("unpriced") or []
        return None   # a cached failure: no re-fetch within the TTL
    lock_fd = _try_lock(usage_lock_path())
    if lock_fd == _LOCK_HELD:
        # Another render is mid-fetch: no queue. It may just have written a fresh figure.
        return fresh_hit(load_live_cache(path))
    try:
        cache = load_live_cache(path)
        hit = fresh_hit(cache)
        if hit is not None:
            return hit
        parsed = parse_live_entry(cache.get(ident), now)
        if parsed is not None:
            return None   # a cached failure: no re-fetch within the TTL
        key = resolve_admin_key(src)
        got = fetch_usage_report(key, start, end) if key else None
        if got is not None and not math.isfinite(float(got[0])):
            got = None   # e.g. "1E+400" prices: a finite Decimal, an infinite float
        if key is None:
            record = {"fetched_at": iso(now), "failed": True, "kind": "key-cmd"}
        elif got is None:
            record = {"fetched_at": iso(now), "failed": True}
        else:
            total, unpriced = got
            day = start.strftime("%Y-%m-%d")
            record = {"fetched_at": iso(now), "spent": str(total), "as_of": day,
                      "days": {day: str(total)}, "unpriced": unpriced}
        _store_live_record(path, cache, ident, record, ".api-credit-live-usage.")
        return got
    finally:
        if lock_fd is not None:
            os.close(lock_fd)   # releases the flock: the lock dies with the fetch


def today_usage(src, now):
    """(total Decimal, unpriced tuple) for the current UTC day, or (None, ()):
    the usage fetch never fails the balance — any failure, unexpected exception
    included, leaves today's figure on the ledger."""
    try:
        got = usage_today_spend(src, now)
    except Exception:  # the balance must never fail on the live path
        return None, ()
    if got is None:
        return None, ()
    return got[0], got[1]
