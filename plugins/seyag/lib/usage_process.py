"""The --process report of usage-sweep: what drives the weighted bill, read from the call sequence.

usage-sweep feeds each main-scope log through ProcessTracker in file order, with the top-level
usage of every reply (never the advisor iterations). The tracker finds each compaction (a
compact_boundary line) and the first call after it, and whether that call's cache rebuild paid
for itself; it also counts the calls that started a cache and the calls that wrote the context
again without a compaction, after an idle gap or not. kinds_report splits the billed weight into
its four token kinds. Nothing here reads a file or knows a weight: the caller passes
weigh_kinds(usage, model) and family(model). Copied history (a forked log) counts where it is
read first, so a fork read before its original owns the shared calls and compactions in the
per-session numbers; the totals do not change.
"""

import math

LIFETIME_1H = 3600  # seconds a one-hour cache write lives
LIFETIME_5M = 300  # seconds a five-minute cache write lives
REWRITE_SHARE = 0.5  # a write above, and a read below, this share of the predecessor's context: the cache was rewritten

KINDS = (
    ("input", "input_tokens", 0),
    ("output", "output_tokens", 1),
    ("cache_read", "cache_read_input_tokens", 2),
    ("cache_write", "cache_creation_input_tokens", 3),
)


def percentile(vals, p):
    if not vals:
        return 0.0
    sv = sorted(vals)
    k = (len(sv) - 1) * (p / 100.0)
    f = int(k)
    c = min(f + 1, len(sv) - 1)
    d = k - f
    return sv[f] * (1.0 - d) + sv[c] * d


def _median(vals):
    return round(percentile(vals, 50), 1) if vals else None


def _mean(vals):
    return round(sum(vals) / len(vals), 1) if vals else None


def context_of(usage):
    # The tokens a call's request carried: fresh input, cache reads and cache writes.
    return usage["input_tokens"] + usage["cache_read_input_tokens"] + usage["cache_creation_input_tokens"]


def _paid(r):
    # A compaction paid for itself once the calls after it reached its break-even: later calls cannot undo that.
    return r["break_even"] is not None and r["calls_after"] >= r["break_even"]


def _judged(r):
    # The outcome is known: the segment ended, it can never repay, or it has already paid off.
    return r["closed"] or r["break_even"] is None or _paid(r)


class ProcessTracker:
    """Feeds the calls and compactions of one sweep, one main-scope file at a time.

    call() takes a reply key (None when the reply has no id: every line feeds), the time in epoch
    seconds, the model, a usage dict (see usage-sweep's extract_usage) and whether the call lies in
    the report window. boundary() takes a compact_boundary's uuid, time, trigger, postTokens (None
    unless a count) and the window flag. end_file() closes the file: a boundary still waiting for
    its call is unmeasured, and the file's keys become the earlier-file keys that mark copies.
    """

    def __init__(self, weigh_kinds, family):
        self._weigh = weigh_kinds
        self._family = family
        self.seen_calls = set()  # reply keys fed by earlier files: a repeat there is a copy
        self.seen_bounds = set()  # boundary uuids fed by earlier files: a repeat there is a copy
        self.compactions = []  # one record per counted boundary
        self.calls = []  # (session, context, model) of each counted billed call
        self.starts = []  # (context, weighted cache write) of each counted start
        self.rewrites = {"idle": [], "other": []}  # weighted cache write of each counted rewrite
        self._session = None
        self._file_keys = set()
        self._file_bounds = set()
        self._pred = None  # (context, time, model) of the last fed billed call in this file
        self._pending = None  # {"rec": record or None} for a boundary whose next call is not seen yet
        self._open = None  # the record whose segment is open
        self._lifetime = LIFETIME_1H  # lifetime of the newest cache write seen in this file

    def begin_file(self, session):
        self._session = session
        self._file_keys = set()
        self._file_bounds = set()
        self._pred = None
        self._pending = None
        self._open = None
        self._lifetime = LIFETIME_1H

    def end_file(self):
        self._resolve_unmeasured()
        self._pending = None
        self._open = None
        self.seen_calls |= self._file_keys
        self.seen_bounds |= self._file_bounds

    def boundary(self, uuid, t, trigger, post, in_window):
        copy = uuid is not None and uuid in self.seen_bounds
        self._resolve_unmeasured()
        self._close_open()
        rec = None
        if in_window and not copy:
            rec = {"session": self._session, "trigger": trigger, "post": post, "measured": None,
                   "old": None, "new": None, "write": None, "write_w": None, "model": None,
                   "break_even": None, "first": None, "last": None, "calls_after": 0, "closed": False}
            self.compactions.append(rec)
        if uuid is not None:
            self._file_bounds.add(uuid)
        self._pending = {"rec": rec}

    def call(self, key, t, model, usage, in_window):
        ctx = context_of(usage)
        if self._family(model) == "unbilled":
            if ctx == 0:
                return
            self._resolve_unmeasured()
            self._pending = None
            self._pred = None
            self._close_open()
            return
        if key is not None:
            if key in self._file_keys:
                return  # a repeated line of a reply feeds once
            self._file_keys.add(key)
            if key in self.seen_calls:
                # A copy (forked history): it updates the predecessor and resolves a waiting boundary
                # as an original call would, so the next original call is not taken for its successor.
                self._resolve_unmeasured()
                self._pending = None
                self._pred = (ctx, t, model)
                self._note_write(usage)
                return
        pend = self._pending
        self._pending = None
        w = self._weigh(usage, model)
        opened = False
        if pend is not None:
            if pend["rec"] is not None:
                opened = self._measure(pend["rec"], ctx, t, model, usage, w)
        elif in_window:
            if self._pred is None:
                self.starts.append((ctx, w[3]))
            elif (usage["cache_creation_input_tokens"] > REWRITE_SHARE * self._pred[0]
                  and usage["cache_read_input_tokens"] < REWRITE_SHARE * self._pred[0]):  # the old context was not reused
                kind = "idle" if t - self._pred[1] > self._lifetime else "other"
                self.rewrites[kind].append(w[3])
        if in_window:
            self.calls.append((self._session, ctx, model))
            if self._open is not None and not opened:
                self._open["calls_after"] += 1
                self._open["last"] = ctx
        self._pred = (ctx, t, model)
        self._note_write(usage)

    def _measure(self, rec, ctx, t, model, usage, w):
        # The first call after a compaction: what the old context would have cost here, against
        # what this call paid for the rebuilt one. Returns True when it opens a segment.
        if self._pred is None:
            rec["measured"] = False
            return False
        old, old_t, _ = self._pred
        lifetime = self._lifetime
        if t - old_t <= lifetime:
            keep = self._weigh({"cache_read_input_tokens": old}, model)[2]
        else:
            keep = self._weigh({"cache_creation_input_tokens": old,
                                "cache_creation_1h": old if lifetime == LIFETIME_1H else 0}, model)[3]
        extra = w[2] + w[3] - keep
        save = (old - ctx) * self._weigh({"cache_read_input_tokens": 1}, model)[2]
        if extra <= 0:
            break_even = 0.0
        elif save <= 0:
            break_even = None
        else:
            break_even = extra / save
        rec.update(measured=True, old=old, new=ctx, write=usage["cache_creation_input_tokens"],
                   write_w=w[3], model=model, break_even=break_even, first=ctx, last=ctx,
                   calls_after=0, closed=False)
        self._open = rec
        return True

    def _resolve_unmeasured(self):
        p = self._pending
        if p is not None and p["rec"] is not None and p["rec"]["measured"] is None:
            p["rec"]["measured"] = False

    def _close_open(self):
        if self._open is not None:
            self._open["closed"] = True
            self._open = None

    def _note_write(self, usage):
        if usage["cache_creation_input_tokens"] > 0:
            self._lifetime = LIFETIME_1H if usage["cache_creation_1h"] > 0 else LIFETIME_5M


def kinds_report(rows, weigh_kinds, family):
    # rows: (model, scope, usage) for every reply in the report window. Unbilled rows only add to
    # unbilled_weighted; the billed ones fill the four kinds and the main/subagent split.
    tokens = {name: 0 for name, _, _ in KINDS}
    weighted = {name: 0.0 for name, _, _ in KINDS}
    unbilled = main = sub = 0.0
    for model, scope, usage in rows:
        w = weigh_kinds(usage, model)
        if family(model) == "unbilled":
            unbilled += sum(w)
            continue
        for name, field, idx in KINDS:
            tokens[name] += usage.get(field) or 0
            weighted[name] += w[idx]
        if scope == "subagent":
            sub += sum(w)
        else:
            main += sum(w)
    return {
        "kinds": {name: {"tokens": tokens[name], "weighted": round(weighted[name])} for name, _, _ in KINDS},
        "billed_weighted": round(sum(weighted.values())),
        "unbilled_weighted": round(unbilled),
        "main_weighted": round(main),
        "subagent_weighted": round(sub),
    }


def _break_even_median(recs):
    # A never-repaid compaction (break_even None) counts as infinite, so it pulls the median up; the
    # median is None when it lands on one. The middle one or two values are taken directly, because
    # percentile() would interpolate inf * 0.0, which is nan. A null result with never above 0 means
    # the median is never; with no measured compaction at all it means there is no data.
    vals = sorted(float("inf") if r["break_even"] is None else r["break_even"] for r in recs)
    if not vals:
        return None
    mid = (vals[(len(vals) - 1) // 2] + vals[len(vals) // 2]) / 2
    return round(mid, 1) if math.isfinite(mid) else None


def compaction_stats(recs):
    # The compaction keys shared by the whole report and each model. recs are the counted compactions.
    measured = [r for r in recs if r["measured"]]
    judged = [r for r in measured if _judged(r)]
    grown = [r for r in measured if r["calls_after"] > 0]
    growth = None
    if grown:
        growth = round(sum(r["last"] - r["first"] for r in grown) / sum(r["calls_after"] for r in grown), 1)
    return {
        "count": len(recs),
        "open": len(measured) - len(judged),
        "judged": len(judged),
        "paid_off": sum(1 for r in judged if _paid(r)),
        "never": sum(1 for r in measured if r["break_even"] is None),
        "old_context_median": _median([r["old"] for r in measured]),
        "new_context_median": _median([r["new"] for r in measured]),
        "summary_median": _median([r["post"] for r in recs if r["post"] is not None]),
        "write_median": _median([r["write"] for r in measured]),
        "break_even_median": _break_even_median(measured),
        "calls_after_median": _median([r["calls_after"] for r in judged]),
        "rebuild_write_weighted": round(sum(r["write_w"] for r in measured)),
        "growth_per_call": growth,
    }


def short_streak(recs, runs, calls):
    # The last `runs` compactions, when each was followed by fewer than `calls` calls; else None. Each
    # record's run is ended by the next record. A run that a requested ("manual") compaction ended says
    # nothing about room, so a streak that holds one is None. The compaction that just ran may not be in
    # the log yet: an automatic one gives the same answer either way, a requested one then goes unseen.
    # With only its rebuild call logged it has no run yet and does not count. Read it before end_file().
    done = [r for r in recs if r["measured"] is not None]
    if done and done[-1]["measured"] and not done[-1]["closed"] and done[-1]["calls_after"] == 0:
        done.pop()
    last = done[-runs:]
    if len(last) < runs or not all(r["measured"] and r["calls_after"] < calls for r in last):
        return None
    if any(r["trigger"] == "manual" for r in recs[len(done) - runs + 1:]):
        return None
    first = percentile([r["new"] for r in last], 50)
    return {"calls": [r["calls_after"] for r in last], "first": round(first),
            "room": max(0, round(max(r["last"] for r in last) - first))}


def process_report(tracker, kind_rows, weigh_kinds, family):
    out = kinds_report(kind_rows, weigh_kinds, family)
    ctxs = [ctx for _, ctx, _ in tracker.calls]
    out["calls"] = {"count": len(ctxs), "context_mean": _mean(ctxs), "context_median": _median(ctxs)}
    out["starts"] = {
        "count": len(tracker.starts),
        "context_median": _median([c for c, _ in tracker.starts]),
        "write_weighted": round(sum(w for _, w in tracker.starts)),
    }
    recs = tracker.compactions
    stats = compaction_stats(recs)
    comp = {"count": stats["count"],
            "auto": sum(1 for r in recs if r["trigger"] == "auto"),
            "manual": sum(1 for r in recs if r["trigger"] == "manual"),
            "unmeasured": sum(1 for r in recs if r["measured"] is False)}
    comp.update({k: v for k, v in stats.items() if k != "count"})
    out["compactions"] = comp
    out["rewrites"] = {kind: {"count": len(ws), "write_weighted": round(sum(ws))}
                       for kind, ws in tracker.rewrites.items()}
    models = {}
    for r in recs:
        if r["measured"]:
            models.setdefault(r["model"], []).append(r)
    out["by_model"] = {m: compaction_stats(rs) for m, rs in models.items()}
    return out


def session_block(tracker):
    # Per session key: the counted calls' mean context, and its compactions, paid-off and still-open ones.
    def fresh():
        return {"ctxs": [], "compactions": 0, "paid_off": 0, "open": 0}

    acc = {}
    for sess, ctx, _ in tracker.calls:
        acc.setdefault(sess, fresh())["ctxs"].append(ctx)
    for r in tracker.compactions:
        e = acc.setdefault(r["session"], fresh())
        e["compactions"] += 1
        if r["measured"] and _paid(r):
            e["paid_off"] += 1
        if r["measured"] and not _judged(r):
            e["open"] += 1
    return {s: {"calls": len(v["ctxs"]), "context_mean": _mean(v["ctxs"]),
                "compactions": v["compactions"], "paid_off": v["paid_off"], "open": v["open"]}
            for s, v in acc.items()}


def _fmt(x):
    return "-" if x is None else f"{x:,.0f}"


def _fmt_break_even(x):
    # never for a None; one decimal under ten, so 0.4 does not print as 0.
    if x is None:
        return "never"
    return f"{x:.1f}" if x < 10 else _fmt(x)


def process_text(proc, by_session=False):
    # The text block for --process: plain lines, the caller prints them.
    lines = ["", "process (Claude models only):"]
    billed = proc["billed_weighted"]
    labels = {"input": "input", "output": "output", "cache_read": "cache read", "cache_write": "cache write"}
    for name, label in labels.items():
        k = proc["kinds"][name]
        share = 100.0 * k["weighted"] / billed if billed else 0.0
        lines.append(f"  {label:<12} {k['tokens']:>12,} tokens  {k['weighted'] / 1e6:9.2f}M weighted  {share:5.1f}%")
    c = proc["calls"]
    lines.append(f"  context per call: mean {_fmt(c['context_mean'])}, median {_fmt(c['context_median'])}"
                 f" over {c['count']} calls")
    s = proc["starts"]
    lines.append(f"  starts: {s['count']} (median context {_fmt(s['context_median'])},"
                 f" {s['write_weighted'] / 1e6:.2f}M weighted write)")
    p = proc["compactions"]
    lines.append(f"  compactions: {p['count']} ({p['auto']} auto, {p['manual']} manual, {p['unmeasured']} unmeasured);"
                 f" context {_fmt(p['old_context_median'])} -> {_fmt(p['new_context_median'])} (old -> new, medians)")
    if p["judged"]:
        lines.append(f"    median break-even {_fmt_break_even(p['break_even_median'])} calls vs median"
                     f" {_fmt(p['calls_after_median'])} calls after; {p['paid_off']} of"
                     f" {p['judged']} judged ones paid off ({p['never']} can never repay);"
                     f" {p['open']} still open")
    else:
        lines.append(f"    none judged yet; {p['open']} still open")
    r = proc["rewrites"]
    lines.append(f"  rewrites: idle {r['idle']['count']} ({r['idle']['write_weighted'] / 1e6:.2f}M weighted),"
                 f" other {r['other']['count']} ({r['other']['write_weighted'] / 1e6:.2f}M weighted)")
    lines.append("  break-even: the later calls it takes to repay a compaction's extra cache write"
                 " (0.0 means repaid at once; never means the context did not shrink)")
    lines.append("note: the call that writes a compaction's summary is not in the logs, so its cost is not counted")
    if proc["unbilled_weighted"] > 0:
        lines.append(f"note: {proc['unbilled_weighted'] / 1e6:.2f}M weighted of unbilled-family tokens is"
                     " excluded from this block")
    if by_session and proc.get("by_session"):
        lines.append("  heaviest sessions (weight includes their subagents, calls and context do not):")
        top = sorted(proc["by_session"].items(), key=lambda kv: -kv[1]["weighted"])[:10]
        for key, v in top:
            lines.append(f"    {key:<56} {v['weighted'] / 1e6:8.2f}M  main-loop calls {v['calls']:5d}"
                         f"  context {_fmt(v['context_mean'])}  compactions {v['compactions']}"
                         f" ({v['paid_off']} paid off, {v['open']} still open)")
    return lines
