"""Rule 5b (`gate-discard`) check for lossy-pipe-guard (TASK-439, TASK-620).

Detects a listed gate whose exit status is discarded by `;` or newline before
a launch, including bounded wait loops that run out of tries and fall through
to a launch. Stateless: reads SYG_LOSSY_PIPE_GATE_DISCARDS and
SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS from os.environ on every call.
"""

import os
import re

# A stage whose FIRST word is a gate: after optional `!`, group openers and
# env assignments, with an optional path prefix (`./bin/mem-gate`).
_GATE_FIRST_WORD_PREFIX = re.compile(
    r"^\s*(?:!\s*)?(?:[{(]\s*)*(?:[A-Za-z_]\w*=\S*\s+)*(?:\S*/)?"
)
# `set` flags that turn errexit on: `-e`, `-eu`, `-euo pipefail`, `-o errexit`.
_ERREXIT_SET = re.compile(
    r"(?<![-\w])set(?:\s+[^\s;&|]+)*?\s+(?:-[A-Za-z]*e[A-Za-z]*|-o\s+errexit)(?![-\w])"
)
# A read that captures or tests the gate's status: an assignment (`rc=$?`),
# or `$?` inside `[ ]`, `[[ ]]`, `test` or `(( ))`. `echo $?` only prints it.
_STATUS_CAPTURE = re.compile(
    r"^\s*(?:(?:(?:local|declare|typeset|export|readonly)\s+(?:-\w+\s+)*)?"
    r"[A-Za-z_]\w*=\$(?:\?|\{\?\})"
    r"|!?\s*(?:\[\[?|test(?![-\w])|\(\()[^;&|]*\$(?:\?|\{\?\}))"
)
# PIPESTATUS is the only status read that sees a piped gate's own exit code.
_STATUS_PIPESTATUS = re.compile(r"PIPESTATUS")
# A segment led by `exit` or `return`: what a `|| exit 1` guard runs.
_EXIT_LEAD = re.compile(r"^\s*(?:exit|return)(?![-\w])")
# Keywords (and a `!`) that lead a segment but are not its command: the
# condition or body of an `if`/`while`/`for` block. Stripped before a segment
# is read for a launch or a status test.
_BLOCK_LEAD = re.compile(
    r"(?i)^\s*(?:!\s*)?(?:(?:if|elif|while|until|then|do)(?![-\w])\s*)*"
)
_BODY_LEAD_ONLY = re.compile(r"(?i)^\s*(?:(?:then|do|else)(?![-\w])\s*)*")
_BLOCK_BODY_WITH_ELSE = re.compile(
    r"(?i)^\s*(?:!\s*)?(?:(?:if|elif|while|until|then|do|else)(?![-\w])\s*)*"
)
_BRACE_OPEN = re.compile(r"^\s*\{(?=\s|$)")
_CLOSE_BRACE_RE = re.compile(r"^\s*\}(?:\s*(?:$|\d*[<>]|#))")
_DASHDASH_RE = re.compile(r"(?:^|\s)--(?:\s|$)")
_TEST_CMD = re.compile(r"^\s*(?:!\s*)?(?:\[\[?|test(?![-\w])|\(\()")
_BREAK_LEAD = re.compile(
    r"^\s*(?:(?:then|do|else)(?![-\w])\s*|\{(?=\s|$)\s*)*break(?:\s+(\S+))?(?:\s*(?:$|\d*[<>]|#))"
)
_WAIT_LIST_CTRL = re.compile(
    r"^\s*(?:(?:then|do|else)(?![-\w])\s*|\{(?=\s|$)\s*)*"
    r"(?:break(?![-\w])|continue(?![-\w])"
    r"|(?:(?:local|declare|typeset|export|readonly)\s+(?:-\w+\s+)*)?[A-Za-z_]\w*\+?=)"
)
_LEAD_OPEN_PUNCT = re.compile(r"(?:\s+|\{(?=\s|$)|\(|!(?=\s))*")
_LEAD_BODY_KW = re.compile(r"(?i)(do|then|else)(?![-\w=])(?=\s|$|\()")
_LEAD_IF_KW = re.compile(r"(?i)(if|elif)(?![-\w=])(?=\s|$|\()")
_LEAD_FOR_KW = re.compile(r"(?i)(for)(?![-\w=])(?=\s|$|\(\()")
_LEAD_COMP_KW = re.compile(r"(?i)(while|until|select)(?![-\w=])(?=\s|$)")
_LEAD_CLOSE_KW = re.compile(r"(?i)(done|fi)(?![-\w=])(?=\s|$|[<>|})#])")
_EXIT_STRIP_LEAD = re.compile(r"(?i)^(?:(?:then|do|else)(?![-\w])\s*|\{(?=\s|$)\s*)*")


def _block_body(segment):
    """The segment without its leading `!` and block keywords."""
    return segment[_BLOCK_LEAD.match(segment).end() :]


def leading_keywords(segment, *, stop_on_if=True):
    """Return (keywords, remainder) for bash keywords leading segment.

    Continues past body introducers (do/then/else) so `do if mem-gate` and
    `else if mem-gate` yield both keywords; stops after compound openers
    (for/while/until/select, and if/elif when stop_on_if=True) so a leading
    `!` stays in remainder, and stops after closers (done/fi).
    """
    kws = []
    pos = 0
    stop_pats = (
        (_LEAD_IF_KW, _LEAD_FOR_KW, _LEAD_COMP_KW, _LEAD_CLOSE_KW)
        if stop_on_if
        else (_LEAD_FOR_KW, _LEAD_COMP_KW, _LEAD_CLOSE_KW)
    )
    while pos < len(segment):
        m = _LEAD_OPEN_PUNCT.match(segment, pos)
        after_punct = m.end() if m else pos
        mk = _LEAD_BODY_KW.match(segment, after_punct) or (
            None if stop_on_if else _LEAD_IF_KW.match(segment, after_punct)
        )
        if mk:
            kws.append(mk.group(1).lower())
            pos = mk.end()
            continue
        for pat in stop_pats:
            mk = pat.match(segment, after_punct)
            if mk:
                kws.append(mk.group(1).lower())
                pos = mk.end()
                return kws, segment[pos:]
        break
    return kws, segment[pos:]


def _paren_delta(text):
    """Net change in unquoted `(` / `)` count across text.

    Note: `case` pattern `)` closers also decrement depth (clamped at 0 by the
    caller), so a `case` block inside a subshell can undercount depth.
    """
    return text.count("(") - text.count(")")


def _parse_structure(segs):
    """Parse completed loops, completed ifs, cond_indices, and paren_before."""
    loops, ifs = [], []
    cond_indices = set()
    paren_before = []
    loop_stack, if_stack = [], []
    depth = 0
    for idx, (seg_text, _term) in enumerate(segs):
        paren_before.append(depth)
        kws, rem = leading_keywords(seg_text)
        for kw in kws:
            if kw in ("for", "while", "until", "select"):
                loop_stack.append(
                    {"kind": kw, "head": idx, "do": None, "done": None, "head_rem": rem}
                )
            elif kw == "do":
                if loop_stack and loop_stack[-1]["do"] is None:
                    loop_stack[-1]["do"] = idx
                    cond_indices.update(range(loop_stack[-1]["head"], idx))
            elif kw == "done":
                if loop_stack:
                    loop = loop_stack.pop()
                    if loop["do"] is not None:
                        loop["done"] = idx
                        loops.append(loop)
            elif kw == "if":
                if_stack.append(
                    {
                        "head": idx,
                        "arms": [{"cond_start": idx, "then": None, "body_end": None, "head_rem": rem}],
                        "else": None,
                        "fi": None,
                    }
                )
            elif kw == "elif":
                if if_stack and if_stack[-1]["else"] is None:
                    prev_arm = if_stack[-1]["arms"][-1]
                    if prev_arm["then"] is not None and prev_arm["body_end"] is None:
                        prev_arm["body_end"] = idx
                    if_stack[-1]["arms"].append(
                        {"cond_start": idx, "then": None, "body_end": None, "head_rem": rem}
                    )
            elif kw == "then":
                if if_stack and if_stack[-1]["else"] is None:
                    arm = if_stack[-1]["arms"][-1]
                    if arm["then"] is None:
                        arm["then"] = idx
                        cond_indices.update(range(arm["cond_start"], idx))
            elif kw == "else":
                if if_stack and if_stack[-1]["else"] is None:
                    arm = if_stack[-1]["arms"][-1]
                    if arm["then"] is not None and arm["body_end"] is None:
                        arm["body_end"] = idx
                    if_stack[-1]["else"] = idx
            elif kw == "fi":
                if if_stack:
                    node = if_stack.pop()
                    arm = node["arms"][-1]
                    if arm["then"] is not None and arm["body_end"] is None:
                        arm["body_end"] = idx
                    node["fi"] = idx
                    ifs.append(node)
        depth = max(0, depth + _paren_delta(seg_text))
    return loops, ifs, cond_indices, paren_before


def _brace_group_end(segs, start, limit):
    """Index of the matching `}` for a `{` group starting at start, else start."""
    if not _BRACE_OPEN.match(segs[start][0]):
        return start
    bdepth = 0
    for idx in range(start, min(limit, len(segs))):
        text = segs[idx][0]
        if _BRACE_OPEN.match(text):
            bdepth += 1
        elif _CLOSE_BRACE_RE.match(text):
            bdepth -= 1
            if bdepth == 0:
                return idx
    return start


def _group_exits(segs, start):
    """True when segs[start] opens a bare `{ ...; }` group holding an exit or
    return. A `( ... )` subshell never counts: its exit leaves the outer shell
    running. One level only: the walk ends at the first closing brace."""
    if not _BRACE_OPEN.match(segs[start][0]):
        return False
    for idx in range(start, len(segs)):
        text = segs[idx][0]
        if idx == start:
            text = _BRACE_OPEN.sub("", text, count=1)
        if _EXIT_LEAD.match(_block_body(text)):
            return True
        if _CLOSE_BRACE_RE.match(text):
            return False
    return False


def _segment_exit_depth(segment, p_before):
    """Paren depth of an unpiped exit/return leading segment, else None.

    Strips only leading body keywords and `{` (never `(`), so `(exit 1)`
    returns None while `|| (echo fail; exit 1)` returns depth >= 1.
    """
    if "|" in segment:
        return None
    rest = _EXIT_STRIP_LEAD.sub("", segment.lstrip(), count=1)
    if _EXIT_LEAD.match(rest):
        return p_before
    return None


def _innermost_loop(idx, loops):
    """Smallest loop containing idx in range(do, done), else None."""
    best = None
    for loop in loops:
        if loop["do"] <= idx < loop["done"]:
            if best is None or (loop["done"] - loop["do"]) < (best["done"] - best["do"]):
                best = loop
    return best


def _body_breaks_loop(segs, loop, loops):
    """True when a break inside loop's body can exit loop itself."""
    for k in range(loop["do"], loop["done"]):
        m = _BREAK_LEAD.match(segs[k][0])
        if not m:
            continue
        arg = m.group(1)
        if arg is None:
            n = 1
        elif arg.isdigit():
            n = int(arg)
        else:
            return True
        inner_count = sum(
            1
            for other in loops
            if other is not loop
            and other["do"] <= k < other["done"]
            and loop["do"] <= other["do"]
            and other["done"] <= loop["done"]
        )
        if n > inner_count:
            return True
    return False


def _reads_status(segment, piped):
    """True when segment captures or tests the gate's status. After a piped
    gate `$?` is the last stage's status, so only PIPESTATUS counts."""
    if _STATUS_PIPESTATUS.search(segment):
        return True
    return not piped and _STATUS_CAPTURE.match(segment) is not None


def _launch_info_read(segment, match_end, suite_info_read_re):
    """True when --help/-h/--version appears after match_end in the same pipe
    stage before any `--` separator."""
    pipe_at = segment.find("|", match_end)
    tail = segment[match_end:] if pipe_at == -1 else segment[match_end:pipe_at]
    dd = _DASHDASH_RE.search(tail)
    if dd:
        tail = tail[: dd.start()]
    return suite_info_read_re.search(tail) is not None


def _gate_stage_info(segment, gate_target):
    """None when no stage of segment starts with a gate word, else (piped, gate_name)."""
    stages = segment.split("|")
    for i, stage in enumerate(stages):
        pre = _GATE_FIRST_WORD_PREFIX.match(stage)
        if pre:
            m = gate_target.match(stage, pre.end())
            if m:
                return (i < len(stages) - 1, m.group(0).lower())
    return None


def _is_unbounded_wait(segs, loop, loops, prior_before_head, gate_target, pipefail_set):
    """True only for a strictly unbounded `while ! <gate>` or `until <gate>`."""
    if loop["kind"] not in ("while", "until"):
        return False
    cond_segs = []
    for k in range(loop["head"], loop["do"]):
        text = loop["head_rem"] if k == loop["head"] else segs[k][0]
        stripped = text.strip()
        if stripped and not stripped.startswith("#"):
            cond_segs.append(text)
    if len(cond_segs) != 1:
        return False
    cond = cond_segs[0]
    info = _gate_stage_info(cond, gate_target)
    if info is None:
        return False
    piped, _gname = info
    if cond.lstrip().startswith("!") != (loop["kind"] == "while"):
        return False
    if piped and not pipefail_set.search(prior_before_head):
        return False
    return not _body_breaks_loop(segs, loop, loops)


def gate_discard_block(
    text,
    *,
    gate_target,
    suite_runner,
    suite_target,
    suite_flag_runner,
    probe_script,
    suite_info_read_re,
    job_target,
    pipefail_set,
    cond_lead,
    bare_close_brace,
    noop_segment,
):
    """True when a listed gate's verdict is discarded by `;`/newline before a launch,
    or when a bounded wait loop runs out of tries before an unguarded launch."""
    if gate_target is None or os.environ.get("SYG_LOSSY_PIPE_GATE_DISCARDS", "1") == "0":
        return False
    launch_parts = [
        re.escape(tok)
        for tok in re.split(r"[ \t\n]+", os.environ.get("SYG_LOSSY_PIPE_GATE_LAUNCH_CMDS", ""))
        if tok
    ]
    launch_extra = (
        re.compile(
            r"(?i)(?:^|[;&|\n(])\s*(?:" + suite_runner + r"\s+)*(?:[A-Za-z0-9._/-]+/)?(?<![-\w])(?:"
            + "|".join(launch_parts)
            + r")(?![-\w])(?!\s+(?:status|wait|results|list|show|logs?|help|--help|-h|--version)(?![-\w]))"
        )
        if launch_parts
        else None
    )

    def _launch_start(segment):
        hits = []
        m = suite_target.search(segment)
        if m:
            lo = segment.rfind("|", 0, m.start()) + 1
            hi = segment.find("|", m.end())
            stage = segment[lo:] if hi == -1 else segment[lo:hi]
            info_ok = (
                suite_flag_runner.search(stage) is not None
                and probe_script.search(stage) is None
                and _launch_info_read(segment, m.end(), suite_info_read_re)
            )
            if not info_ok:
                hits.append(m.start())
        m = job_target.search(segment)
        if m and not _launch_info_read(segment, m.end(), suite_info_read_re):
            hits.append(m.start())
        if launch_extra is not None:
            m = launch_extra.search(segment)
            if m and not _launch_info_read(segment, m.end(), suite_info_read_re):
                hits.append(m.start())
        return min(hits) if hits else None

    text = text.replace("|&", "|")
    parts = re.split(r"(&&|\|\||;|\n)", text)
    segs = [(parts[k], parts[k + 1] if k + 1 < len(parts) else "") for k in range(0, len(parts), 2)]
    prior_before = []
    acc = ""
    for segment, term in segs:
        prior_before.append(acc)
        acc += segment + term
    loops, ifs, cond_indices, paren_before = _parse_structure(segs)
    loop_gates = {id(loop): set() for loop in loops}
    success_arm_segs = {id(loop): set() for loop in loops}

    for loop in loops:
        if loop["kind"] in ("while", "until"):
            for k in range(loop["head"], loop["do"]):
                cond_text = loop["head_rem"] if k == loop["head"] else segs[k][0]
                info = _gate_stage_info(cond_text, gate_target)
                if info is not None:
                    loop_gates[id(loop)].add(info[1])
    for node in ifs:
        enclosing = _innermost_loop(node["head"], loops)
        if enclosing is None:
            continue
        lid = id(enclosing)
        for a_idx, arm in enumerate(node["arms"]):
            if arm["then"] is None or arm["body_end"] is None:
                continue
            for k in range(arm["cond_start"], arm["then"]):
                cond_text = arm["head_rem"] if k == arm["cond_start"] else segs[k][0]
                info = _gate_stage_info(cond_text, gate_target)
                if info is not None:
                    loop_gates[lid].add(info[1])
                    if not cond_text.lstrip().startswith("!"):
                        success_arm_segs[lid].update(range(arm["then"], arm["body_end"]))
                    elif node["else"] is not None and node["fi"] is not None and a_idx == len(node["arms"]) - 1:
                        success_arm_segs[lid].update(range(node["else"], node["fi"]))

    # Part B: per-gate discard check (non-condition segments).
    for i, (segment, _term) in enumerate(segs):
        if i in cond_indices:
            continue
        prior = prior_before[i]
        end = i
        while end + 1 < len(segs):
            if segs[end][1] in ("&&", "||"):
                end += 1
                if _BRACE_OPEN.match(segs[end][0]):
                    end = _brace_group_end(segs, end, len(segs))
                continue
            break
        if segs[end][1] not in (";", "\n"):
            continue
        lead = segment.lstrip()
        if lead.startswith("!"):
            lead = lead[1:]
        if cond_lead.match(lead):
            continue
        info = _gate_stage_info(_block_body(segment), gate_target)
        if info is None:
            continue
        piped, gname = info
        if end + 1 < len(segs) and bare_close_brace.match(segs[end + 1][0]) and segs[end + 1][1] in ("&&", "||"):
            continue
        negated = _BODY_LEAD_ONLY.sub("", segment, count=1).lstrip().startswith("!")
        errexit_on = _ERREXIT_SET.search(prior) and (not piped or pipefail_set.search(prior))
        if end == i and not negated and errexit_on:
            continue
        enclosing = _innermost_loop(i, loops)
        succ_op = "||" if negated else "&&"
        fail_op = "&&" if negated else "||"
        honoured = False
        honoured_by_status = False
        in_succ_arm = False
        in_fail_arm = False
        group_end = -1
        for k in range(i, end + 1):
            if k > i:
                if k > group_end:
                    prev_op = segs[k - 1][1]
                    in_succ_arm = prev_op == succ_op
                    in_fail_arm = prev_op == fail_op
                    if _BRACE_OPEN.match(segs[k][0]):
                        group_end = min(end, _brace_group_end(segs, k, end + 1))
                body = _block_body(segs[k][0])
                is_launch = _launch_start(body) is not None
                if is_launch and in_fail_arm:
                    return True
                if not is_launch and _reads_status(body, piped):
                    honoured = True
                    honoured_by_status = True
                    break
                if enclosing is not None and in_succ_arm:
                    success_arm_segs[id(enclosing)].add(k)
            if k < end and segs[k][1] == fail_op and (
                _EXIT_LEAD.match(segs[k + 1][0]) or _group_exits(segs, k + 1)
            ):
                honoured = True
                break
        if honoured:
            if honoured_by_status and enclosing is not None:
                loop_gates[id(enclosing)].add(gname)
            continue
        is_wait_gate = False
        if (
            enclosing is not None
            and end > i
            and not (segs[i][1] == "||" and i + 1 < len(segs) and noop_segment.match(segs[i + 1][0]))
            and (not piped or pipefail_set.search(prior))
            and any(_WAIT_LIST_CTRL.match(segs[k][0]) for k in range(i + 1, end + 1))
        ):
            is_wait_gate = True
            loop_gates[id(enclosing)].add(gname)
        scan_limit = enclosing["done"] if is_wait_gate else len(segs)
        for j in range(end + 1, scan_limit):
            later = _block_body(segs[j][0])
            start = _launch_start(later)
            if start is not None:
                if not _reads_status(later[:start], piped):
                    return True
                break
            if _reads_status(later, piped):
                if enclosing is not None:
                    loop_gates[id(enclosing)].add(gname)
                break

    # Part A: wait-loop exhaustion check.
    for loop in loops:
        gates = loop_gates[id(loop)]
        if not gates:
            continue
        if _is_unbounded_wait(segs, loop, loops, prior_before[loop["head"]], gate_target, pipefail_set):
            continue
        succ = success_arm_segs[id(loop)]
        body_exit_depth = None
        for k in range(loop["do"], loop["done"]):
            if k in succ:
                continue
            d = _segment_exit_depth(segs[k][0], paren_before[k])
            if d is not None:
                body_exit_depth = d if body_exit_depth is None else min(body_exit_depth, d)
        post_exit_depth = None
        post_if_stack = []
        test_and_active = False
        test_brace_depth = 0
        other_gate_skip_until = -1
        for j in range(loop["done"] + 1, len(segs)):
            seg_text, term = segs[j]
            kws, rem = leading_keywords(seg_text)
            for kw in kws:
                if kw == "if":
                    post_if_stack.append([_TEST_CMD.match(rem) is not None, False])
                elif kw == "elif":
                    if post_if_stack:
                        post_if_stack[-1] = [_TEST_CMD.match(rem) is not None, False]
                elif kw in ("then", "else"):
                    if post_if_stack:
                        post_if_stack[-1][1] = True
                elif kw == "fi":
                    if post_if_stack:
                        post_if_stack.pop()
            fresh_info = _gate_stage_info(_block_body(seg_text), gate_target)
            if fresh_info is None and any(k in ("if", "elif", "while", "until") for k in kws):
                fresh_info = _gate_stage_info(rem, gate_target)
            if fresh_info is not None:
                f_piped, f_name = fresh_info
                if f_name in gates and (not f_piped or pipefail_set.search(prior_before[j])):
                    break
                if f_name not in gates:
                    o_end = j
                    while o_end + 1 < len(segs) and segs[o_end][1] in ("&&", "||"):
                        o_end += 1
                        if _BRACE_OPEN.match(segs[o_end][0]):
                            o_end = _brace_group_end(segs, o_end, len(segs))
                    other_gate_skip_until = max(other_gate_skip_until, o_end)
            if j > other_gate_skip_until:
                d = _segment_exit_depth(seg_text, paren_before[j])
                if d is not None:
                    post_exit_depth = d if post_exit_depth is None else min(post_exit_depth, d)
                    if post_exit_depth == 0:
                        break
            body_j = _BLOCK_BODY_WITH_ELSE.sub("", seg_text, count=1)
            start = _launch_start(body_j)
            if start is not None:
                prefix_len = len(seg_text) - len(body_j) + start
                launch_depth = max(0, paren_before[j] + _paren_delta(seg_text[:prefix_len]))
                guarded = (
                    (body_exit_depth is not None and body_exit_depth <= launch_depth)
                    or (post_exit_depth is not None and post_exit_depth <= launch_depth)
                    or test_and_active
                    or test_brace_depth > 0
                    or any(is_t and in_b for is_t, in_b in post_if_stack)
                )
                if not guarded:
                    return True
            if test_and_active and _BRACE_OPEN.match(seg_text):
                test_brace_depth += 1
            if test_brace_depth > 0 and _CLOSE_BRACE_RE.match(seg_text):
                test_brace_depth -= 1
            if term == "&&":
                test_and_active = test_and_active or (_TEST_CMD.match(body_j) is not None)
            else:
                test_and_active = False
    return False
