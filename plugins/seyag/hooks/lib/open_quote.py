"""Where bash stops reading a command that never closes a quote.

bash reads a script line by line: with a quote still open at the end, it runs
the lines before the one that opens it and nothing from that line on. A guard
that gives up on such a command misses the lines that did run.
"""

import bisect
import posixpath
import re

from shell_quotes import (
    _COMPOUND_CLOSERS,
    _COMPOUND_OPENERS,
    _LEADING_KEYWORDS,
    _PIPE_OPS,
    _WORD_SEPARATORS,
    MAX_WRAPPER_DEPTH,
    _ScanState,
    _blank_ranges,
    _executed_span_interiors,
    _reads_script_from_stdin,
    _scan,
    _strip_heredoc,
    command_pipelines,
    strip_heredoc_bodies,
    strip_redirections,
    substitution_span_offsets,
    unwrap_runners,
)

_TEE_VALUE_LONG = ("--output-error",)
_OUT_REDIR_RE = re.compile(r"^(?:1?>\||1?>>?|&>>?)(.*)$")
_IN_REDIR_RE = re.compile(r"^0?<(?!<)(.*)$")
_WRITE_OPS = frozenset((">", ">>", "1>", "1>>", ">|", "1>|", "&>", "&>>"))
_READ_OPS = frozenset(("<", "0<"))


def _norm_path(path):
    if not path or any(ch in path for ch in "$`"):
        return path
    return posixpath.normpath(path)


def _is_dynamic(path):
    return not path or any(ch in path for ch in "$`")


def _extract_redirects(argv):
    """Return `(writes, reads, has_dynamic_write, has_dynamic_read, has_stdin_op)`."""
    writes, reads = set(), set()
    dyn_w = dyn_r = has_stdin_op = False
    j = 0
    while j < len(argv):
        w = argv[j]
        if w in _WRITE_OPS:
            if j + 1 < len(argv):
                tgt = argv[j + 1]
                if _is_dynamic(tgt):
                    dyn_w = True
                else:
                    writes.add(_norm_path(tgt))
                j += 2
                continue
        elif w in _READ_OPS:
            has_stdin_op = True
            if j + 1 < len(argv):
                tgt = argv[j + 1]
                if _is_dynamic(tgt):
                    dyn_r = True
                else:
                    reads.add(_norm_path(tgt))
                j += 2
                continue
        elif w.startswith("<<<") or w.startswith("0<<<") or w.startswith("<<") or w.startswith("0<<"):
            has_stdin_op = True
        elif w.startswith("<&") or w.startswith("0<&"):
            has_stdin_op = True
            dyn_r = True
        else:
            m = _OUT_REDIR_RE.match(w)
            if m and m.group(1) and not m.group(1).startswith("&"):
                tgt = m.group(1)
                if _is_dynamic(tgt):
                    dyn_w = True
                else:
                    writes.add(_norm_path(tgt))
            else:
                mr = _IN_REDIR_RE.match(w)
                if mr and mr.group(1):
                    has_stdin_op = True
                    tgt = mr.group(1)
                    if tgt.startswith("&") or _is_dynamic(tgt):
                        dyn_r = True
                    else:
                        reads.add(_norm_path(tgt))
                elif ">" in w and not w.startswith(">"):
                    pos = w.find(">")
                    prefix = w[:pos]
                    if not (prefix.isdigit() and int(prefix) >= 2):
                        rest = w[pos:]
                        if rest.startswith((">>", ">|")):
                            tgt = rest[2:]
                        else:
                            tgt = rest[1:]
                        if tgt and not tgt.startswith("&"):
                            if _is_dynamic(tgt):
                                dyn_w = True
                            else:
                                writes.add(_norm_path(tgt))
        j += 1
    # Check tee file targets after stripping redirections (e.g. `tee 2>/dev/null f`).
    unwrapped, _ = unwrap_runners(argv)
    clean = strip_redirections(unwrapped)
    if clean and clean[0].rsplit("/", 1)[-1] == "tee":
        k = 1
        opts_done = False
        while k < len(clean):
            a = clean[k]
            if not opts_done and a == "--":
                opts_done = True
                k += 1
                continue
            if not opts_done and a.startswith("-") and a != "-":
                if a in _TEE_VALUE_LONG:
                    k += 2
                else:
                    k += 1
                continue
            if a == "-":
                k += 1
                continue
            if _is_dynamic(a):
                dyn_w = True
            else:
                writes.add(_norm_path(a))
            k += 1
    return writes, reads, dyn_w, dyn_r, has_stdin_op


def _cat_read_files(argv):
    """Return `(reads, has_dynamic_read)` for file operands of a `cat` command."""
    unwrapped, _ = unwrap_runners(argv)
    clean = strip_redirections(unwrapped)
    if not clean or clean[0].rsplit("/", 1)[-1] != "cat":
        return set(), False
    reads = set()
    dyn_r = False
    opts_done = False
    for a in clean[1:]:
        if not opts_done and a == "--":
            opts_done = True
            continue
        if not opts_done and a.startswith("-") and a != "-":
            continue
        if a == "-":
            continue
        if _is_dynamic(a):
            dyn_r = True
        else:
            reads.add(_norm_path(a))
    return reads, dyn_r


def _neutralize_selected(raw, opener_triples, keep_flags):
    """Neutralize unbalanced quotes only in bodies where `keep_flags[i]` is True.
    Returns `(neutralized_raw, data_regions)`."""
    pieces = []
    data_regions = []
    last = 0
    for (op_start, start, end), keep in zip(opener_triples, keep_flags):
        if not keep:
            data_regions.append((start, end))
            continue
        cut = raw.rfind("\n", start, end)
        if cut < 0:
            continue
        body = neutralize_unbalanced_bodies(raw[start:cut], 1)
        kept = len(before_open_quote(body))
        body = body[:kept] + body[kept:].replace("'", "_").replace('"', "_")
        pieces.append(raw[last:start])
        pieces.append(body)
        last = cut
    pieces.append(raw[last:])
    return "".join(pieces), data_regions


def _is_source_cmd(argv):
    unwrapped, _ = unwrap_runners(argv)
    return bool(unwrapped) and unwrapped[0] in ("source", ".")


def _tokenize_with_spans(blanked):
    """Tokenize `blanked` (bodies replaced with spaces) into tokens and control ops,
    preserving `(start, end)` offsets and noting `dq_subst` boundaries.

    Kept in `open_quote.py` rather than `shell_quotes.py`: it needs `(start, end)`
    offsets and `descend_dq=True` for `select_heredoc_bodies`, and `shell_quotes.py`
    sits at its 3350-line ceiling in `.github/homes.toml`."""
    state = _ScanState(None, len(blanked))
    events = list(_scan(blanked, descend_dq=True, state=state))
    # Detect dq_subst/dq_arith_subst transitions via context stack tracking.
    out = []
    value = []
    tok_start = None
    tok_end = None
    started = False
    prev_dq_depth = 0

    def flush():
        nonlocal started, value, tok_start, tok_end
        if started:
            out.append(("word", "".join(value), tok_start, tok_end))
            started, value, tok_start, tok_end = False, [], None, None

    def char_at(k):
        if 0 <= k < len(events) and events[k][0] == "char":
            return events[k][1]
        return None

    k = 0
    while k < len(events):
        kind, payload, pos, ctx = events[k]
        # Notice entry into a double-quoted $(...) span: _scan doesn't emit `(`.
        in_dq_subst = ctx[0] in ("dq_subst", "dq_arith_subst")
        if in_dq_subst and prev_dq_depth == 0:
            flush()
            out.append(("op", "$(", pos, pos))
            prev_dq_depth = 1
        elif not in_dq_subst and prev_dq_depth > 0 and not (kind == "char" and payload == ")"):
            prev_dq_depth = 0
        if kind in ("quoted", "escape", "run"):
            if not started:
                started, value, tok_start = True, [], pos
            value.append(payload)
            tok_end = pos + len(payload)
        elif kind == "char":
            nxt = char_at(k + 1)
            redirect_amp = payload == "&" and (
                (char_at(k - 1) or "") in ("<", ">") or nxt == ">"
            )
            if payload in " \t" or (
                payload == "\n" and ctx[1] and ctx[0] not in ("subst", "proc_subst", "arith_subst", "dq_subst", "dq_arith_subst")
            ):
                flush()
            elif payload in _WORD_SEPARATORS and not redirect_amp:
                op = payload
                op_start = pos
                end_pos = pos + 1
                prev = char_at(k - 1) if payload == "(" else None
                if payload == "(" and prev in ("$", "<", ">"):
                    if started and value and value[-1] == prev and tok_end == pos:
                        value.pop()
                        if value:
                            tok_end = pos - 1
                        else:
                            started, value, tok_start, tok_end = False, [], None, None
                    op = "$(" if prev == "$" else "<("
                    op_start = pos - 1
                flush()
                if payload == "|" and nxt in ("|", "&"):
                    op, k, end_pos = "|" + nxt, k + 1, pos + 2
                elif payload == "&" and nxt == "&":
                    op, k, end_pos = "&&", k + 1, pos + 2
                elif payload == ";" and nxt in (";", "&"):
                    op, k, end_pos = ";" + nxt, k + 1, pos + 2
                out.append(("op", op, op_start, end_pos))
                if payload == ")" and ctx[0] in ("dq_subst", "dq_arith_subst"):
                    prev_dq_depth = 0
            else:
                if not started:
                    started, value, tok_start = True, [], pos
                value.append(payload)
                tok_end = pos + 1
        k += 1
    flush()
    return out


def _group_pipelines(blanked):
    """Tokenize `blanked` and group commands into pipelines, preserving `<(...)`
    and `$(...)` outer stages intact.

    Returns `(pipelines, pipe_edges, ps_children, subst_children)` where:
    - `pipelines[pidx]` is a list of `{argv, start, end}` stage dicts;
    - `pipe_edges[src_pidx]` is a set of downstream `dst_pidx` from piped compounds;
    - `ps_children[owner_pidx]` lists child pipeline indices inside `<(...)`;
    - `subst_children[owner_pidx]` lists `(owner_sidx, child_pidx)` inside `$(...)`."""
    items = _tokenize_with_spans(blanked)
    pipelines = []
    cur_pipe = []
    cur_ps_kids = []
    cur_subst_kids = []
    cur_words = []
    cur_start = None
    cur_end = None
    at_cmd_start = True
    after_subst_end = None
    # Frames: [closer, pipe_start_idx, kind, saved_outer_state]
    frames = []
    pipe_edges = {}
    ps_children = {}
    subst_children = {}
    closed_pipe_start = None
    piped = False

    def flush_cmd():
        nonlocal cur_words, cur_start, cur_end, at_cmd_start, after_subst_end
        while cur_words:
            kw = cur_words[0]
            if kw in _LEADING_KEYWORDS:
                cur_words = cur_words[1:]
                if kw == "time":
                    if cur_words and cur_words[0] == "-p":
                        cur_words = cur_words[1:]
                    if cur_words and cur_words[0] == "--":
                        cur_words = cur_words[1:]
            elif kw == "function" and len(cur_words) >= 2:
                cur_words = cur_words[2:]
            else:
                break
        if cur_words:
            cur_pipe.append({"argv": cur_words, "start": cur_start, "end": cur_end})
        cur_words = []
        cur_start = None
        cur_end = None
        at_cmd_start = True
        after_subst_end = None

    def finish_pipe():
        nonlocal cur_pipe, cur_ps_kids, cur_subst_kids
        flush_cmd()
        if cur_pipe:
            pidx = len(pipelines)
            if cur_ps_kids:
                ps_children.setdefault(pidx, []).extend(cur_ps_kids)
                cur_ps_kids = []
            if cur_subst_kids:
                subst_children.setdefault(pidx, []).extend(cur_subst_kids)
                cur_subst_kids = []
            if closed_pipe_start is not None:
                for tgt in range(closed_pipe_start, pidx):
                    pipe_edges.setdefault(pidx, set()).add(tgt)
            pipelines.append(cur_pipe)
            cur_pipe = []
            return pidx
        return None

    for kind, val, p_s, p_e in items + [("op", ";", len(blanked), len(blanked))]:
        if kind == "op":
            if val == "<(":
                # Save outer command intact so words after `)` stay in the same stage.
                saved = (cur_pipe, cur_words, cur_start, cur_end, at_cmd_start, cur_ps_kids, cur_subst_kids)
                frames.append([")", len(pipelines), "<(", saved])
                cur_pipe, cur_words, cur_start, cur_end, at_cmd_start, cur_ps_kids, cur_subst_kids = (
                    [], [], None, None, True, [], []
                )
                after_subst_end = None
                closed_pipe_start = None
                continue
            if val == "$(":
                # Save outer command intact so `sudo -u "$(whoami)" bash` stays one stage.
                glued = (
                    bool(cur_words)
                    and cur_end is not None
                    and not any(c in " \t\n" for c in blanked[cur_end:p_s])
                )
                saved = (
                    cur_pipe, cur_words, cur_start, cur_end,
                    at_cmd_start, cur_ps_kids, cur_subst_kids, glued, p_s,
                )
                frames.append([")", len(pipelines), "$(", saved])
                cur_pipe, cur_words, cur_start, cur_end, at_cmd_start, cur_ps_kids, cur_subst_kids = (
                    [], [], None, None, True, [], []
                )
                after_subst_end = None
                closed_pipe_start = None
                continue
            if val == ")" and frames and frames[-1][0] == ")" and frames[-1][2] in ("<(", "$("):
                finish_pipe()
                _cl, p_start, fkind, saved = frames.pop()
                if fkind == "<(":
                    cur_pipe, cur_words, cur_start, cur_end, at_cmd_start, cur_ps_kids, cur_subst_kids = saved
                    cur_ps_kids.extend(range(p_start, len(pipelines)))
                    after_subst_end = None
                else:
                    (
                        cur_pipe, cur_words, cur_start, cur_end,
                        at_cmd_start, cur_ps_kids, cur_subst_kids, glued, op_s,
                    ) = saved
                    owner_sidx = len(cur_pipe)
                    for src in range(p_start, len(pipelines)):
                        cur_subst_kids.append((owner_sidx, src))
                    if glued:
                        cur_words[-1] += "$(…)"
                    else:
                        if cur_start is None:
                            cur_start = op_s
                        cur_words.append("$(…)")
                        at_cmd_start = False
                    cur_end = p_e
                    after_subst_end = p_e
                closed_pipe_start = None
                continue
            flush_cmd()
            if val == "(":
                frames.append([")", len(pipelines), None, None])
                closed_pipe_start = None
            elif val == ")":
                pidx = finish_pipe()
                if frames and frames[-1][0] == ")":
                    _cl, p_start, _is_ps, _saved = frames.pop()
                    closed_pipe_start = p_start
                elif pidx is not None:
                    closed_pipe_start = None
                piped = False
            elif val in _PIPE_OPS:
                pidx = finish_pipe()
                if closed_pipe_start is not None:
                    # Next pipeline gets edges from all pipelines in closed compound.
                    dst = len(pipelines)
                    for src in range(closed_pipe_start, dst):
                        pipe_edges.setdefault(src, set()).add(dst)
                elif pidx is not None:
                    # Standard pipe: next stage joins the same pipeline.
                    cur_pipe = pipelines.pop()
                    cur_ps_kids = ps_children.pop(pidx, [])
                    cur_subst_kids = subst_children.pop(pidx, [])
                closed_pipe_start = None
                piped = True
            else:
                if piped or cur_pipe:
                    finish_pipe()
                closed_pipe_start = None
                piped = False
            at_cmd_start = True
        else:
            if after_subst_end is not None:
                glued = p_s <= after_subst_end or not any(
                    c in " \t\n" for c in blanked[after_subst_end:p_s]
                )
                after_subst_end = None
                if glued and cur_words:
                    cur_words[-1] += val
                    cur_end = max(cur_end, p_e)
                    continue
            if at_cmd_start:
                if val in _COMPOUND_OPENERS:
                    frames.append([_COMPOUND_OPENERS[val], len(pipelines), None, None])
                elif val in _COMPOUND_CLOSERS and frames and frames[-1][0] == val:
                    _cl, p_start, _is_ps, _saved = frames.pop()
                    closed_pipe_start = p_start
                at_cmd_start = val in _LEADING_KEYWORDS
            if cur_start is None:
                cur_start = p_s
            cur_end = p_e
            cur_words.append(val)

    finish_pipe()
    return pipelines, pipe_edges, ps_children, subst_children


def select_heredoc_bodies(raw, opener_triples):
    """Attribute each consumed heredoc body in `opener_triples` to the command
    that opened it, keeping only bodies fed to a stdin-reading shell.

    Returns `(tok_text, neutralized_raw, data_regions, kept)`:
    - when no body is shell-fed: `(None, raw, [(s, e), ...], False)`;
    - when >=1 body is shell-fed: `neutralized_raw` has unbalanced quotes
      neutralized in kept bodies only, `data_regions` holds ONLY the dropped
      bodies' ranges, and `tok_text` is `neutralized_raw` with dropped body
      lines omitted while keeping their terminator lines so consumers that
      re-strip heredocs cannot pair an earlier opener with a later shared
      delimiter."""
    if not opener_triples:
        return None, raw, [], False
    all_regions = [(s, e) for _, s, e in opener_triples]
    blanked = _blank_ranges(raw, all_regions)
    pipelines, pipe_edges, ps_children, subst_children = _group_pipelines(blanked)

    # Map each opener to the innermost owning (pipeline_idx, stage_idx).
    cmd_ranges = []
    for pidx, pipe in enumerate(pipelines):
        for sidx, stage in enumerate(pipe):
            cmd_ranges.append((stage["start"], stage["end"], pidx, sidx))
    cmd_ranges.sort()
    cmd_starts = [r[0] for r in cmd_ranges]

    opener_owner = []
    opener_pipe_set = set()
    for op_start, _s, _e in opener_triples:
        idx = bisect.bisect_right(cmd_starts, op_start) - 1
        found = None
        if idx >= 0:
            j = idx
            while j >= 0:
                c_s, c_e, pidx, sidx = cmd_ranges[j]
                if c_s <= op_start <= c_e:
                    found = (pidx, sidx)
                    break
                j -= 1
            if found is None:
                _c_s, _c_e, pidx, sidx = cmd_ranges[idx]
                found = (pidx, sidx)
        opener_owner.append(found)
        if found is not None:
            opener_pipe_set.add(found[0])

    # Determine which pipelines contain a stdin-reading shell or source.
    shell_stages = {}  # pidx -> list of stage indices where _reads_script_from_stdin is True
    source_pipes = set()
    for pidx, pipe in enumerate(pipelines):
        for sidx, stage in enumerate(pipe):
            argv = stage["argv"]
            if _reads_script_from_stdin(argv):
                shell_stages.setdefault(pidx, []).append(sidx)
            if _is_source_cmd(argv):
                source_pipes.add(pidx)

    # Propagate feeds_shell transitively across pipe_edges, <(...), and $(...).
    feeds_shell = set()
    changed = True
    while changed:
        changed = False
        for src, dsts in pipe_edges.items():
            if src in feeds_shell:
                continue
            stack = list(dsts)
            seen = set()
            while stack:
                d = stack.pop()
                if d in seen:
                    continue
                seen.add(d)
                if d in shell_stages or d in feeds_shell:
                    feeds_shell.add(src)
                    changed = True
                    break
                stack.extend(pipe_edges.get(d, ()))
        for owner_pidx, children in ps_children.items():
            if owner_pidx in shell_stages or owner_pidx in source_pipes or owner_pidx in feeds_shell:
                for ch in children:
                    if ch not in feeds_shell:
                        feeds_shell.add(ch)
                        changed = True
        for owner_pidx, pairs in subst_children.items():
            stages = shell_stages.get(owner_pidx, ())
            owner_feeds = owner_pidx in feeds_shell
            for owner_sidx, child_pidx in pairs:
                if child_pidx not in feeds_shell and (
                    owner_feeds or any(sh_idx >= owner_sidx for sh_idx in stages)
                ):
                    feeds_shell.add(child_pidx)
                    changed = True

    # Rule 4: collect file reads from stage-0 stdin shells and every stage
    # upstream of a stdin shell (including `cat FILE | bash` and compound pipes).
    read_files = set()
    dyn_read = False
    for pidx, pipe in enumerate(pipelines):
        sh_list = shell_stages.get(pidx)
        max_sh = max(sh_list) if sh_list else -1
        for sidx, stage in enumerate(pipe):
            argv = stage["argv"]
            if sidx == 0 and sh_list and 0 in sh_list and pidx not in opener_pipe_set:
                _w, reads, _dw, dr, has_in = _extract_redirects(argv)
                if not has_in or reads or dr:
                    if dr:
                        dyn_read = True
                    read_files.update(reads)
            elif (sidx < max_sh or pidx in feeds_shell) and (pidx not in opener_pipe_set or sidx != max_sh):
                _w, reads, _dw, dr, _has_in = _extract_redirects(argv)
                c_reads, c_dr = _cat_read_files(argv)
                if dr or c_dr:
                    dyn_read = True
                read_files.update(reads)
                read_files.update(c_reads)

    # Rule 4: match pipelines whose file writes feed an unattributed stdin shell.
    if read_files or dyn_read:
        for pidx in opener_pipe_set:
            if pidx in feeds_shell:
                continue
            for stage in pipelines[pidx]:
                writes, _r, dw, _dr, _hi = _extract_redirects(stage["argv"])
                if (dyn_read and (writes or dw)) or dw or (writes & read_files):
                    feeds_shell.add(pidx)
                    break

    keep_flags = []
    for owner in opener_owner:
        if owner is None:
            keep_flags.append(False)
            continue
        pidx, sidx = owner
        if pidx in feeds_shell:
            keep_flags.append(True)
            continue
        # Rule 1: same pipeline has a stdin-reading shell at or after this stage.
        stages = shell_stages.get(pidx, ())
        keep_flags.append(any(sh_idx >= sidx for sh_idx in stages))

    if not any(keep_flags):
        return None, raw, all_regions, False

    neutralized, data_regions = _neutralize_selected(raw, opener_triples, keep_flags)
    if not data_regions:
        return neutralized, neutralized, [], True
    pieces = []
    last = 0
    for s, e in data_regions:
        cut = neutralized.rfind("\n", s, e)
        drop_end = cut + 1 if cut >= 0 else s
        pieces.append(neutralized[last:s])
        last = drop_end
    pieces.append(neutralized[last:])
    return "".join(pieces), neutralized, data_regions, True


def _has_executed_heredoc_span(body_free, depth=0):
    if "<<" not in body_free:
        return False
    if _executed_span_interiors(body_free, regions=[]):
        return True
    if depth >= MAX_WRAPPER_DEPTH:
        return False
    for start, end, in_single in substitution_span_offsets(body_free, []):
        if (
            not in_single
            and end is not None
            and "<<" in body_free[start:end]
            and _has_executed_heredoc_span(body_free[start:end], depth + 1)
        ):
            return True
    return False


def heredoc_scan_text(text):
    """Return `(scan_text, bodies_dropped)` for scanning `text`.

    Drops heredoc bodies as inert data unless a command reads a script from
    stdin (`bash <<'EOF'`, `cat <<'EOF' | sh`, including inside substitutions)
    or an executed substitution feeds a heredoc body into code (`eval "$(cat
    <<'E' …)"`, `bash -c "$(cat <<'E' …)"`, `"$(cat <<'E' …)"`). When only
    some bodies are fed to a stdin shell, data bodies are dropped and kept
    bodies have unbalanced quotes neutralized via `select_heredoc_bodies`."""
    if "<<" not in text:
        return text, False
    opener_triples = []
    body_free = _strip_heredoc(text, openers_out=opener_triples)[0]
    if body_free == text:
        return text, False
    if _has_executed_heredoc_span(body_free):
        return neutralize_unbalanced_bodies(text), False
    if any(
        _reads_script_from_stdin(c) or _is_source_cmd(c)
        for p in command_pipelines(body_free, body_spans=False)
        for c in p
    ):
        tok_text, _neut, _data, kept = select_heredoc_bodies(text, opener_triples)
        if kept:
            return tok_text, False
    return body_free, True


def neutralize_unbalanced_bodies(text, depth=0):
    """`text`, same length, with every `'` and `"` replaced by `_` in each
    consumed heredoc body from the line that opens a quote it never closes
    (nested heredocs first, to `MAX_WRAPPER_DEPTH`). For tokenizing raw text
    with the bodies kept, so a data quote cannot pair with one outside its
    body. The lines before stay as written: bash runs them."""
    if depth >= MAX_WRAPPER_DEPTH:
        return text
    pieces = []
    last = 0
    for start, end in _strip_heredoc(text)[1]:
        cut = text.rfind("\n", start, end)  # the terminator line stays as is
        if cut < 0:
            continue
        body = neutralize_unbalanced_bodies(text[start:cut], depth + 1)
        kept = len(before_open_quote(body))
        body = body[:kept] + body[kept:].replace("'", "_").replace('"', "_")
        pieces.append(text[last:start])
        pieces.append(body)
        last = cut
    pieces.append(text[last:])
    return "".join(pieces)


def before_open_quote(text):
    """`text` up to the start of the line that opens an unclosed quote, or all
    of `text` when every quote closes. The bash-words scanner decides, so an
    apostrophe in a comment or a heredoc body, or an escaped one in `$'…'`,
    opens nothing. Pass the raw command: heredoc bodies are found here.

    The line is a logical one, outside any quote, continuation or parenthesis.
    A quote left open inside backticks is ignored, since bash runs the outer
    command. bash also drops the earlier lines of an unfinished `if`, loop,
    `{` or `&&` list; they are kept here, so a guard can block a command that
    bash would only have refused."""
    if "'" not in text and '"' not in text:
        return text
    line = 0
    state = _ScanState(None, len(text))
    blanked = _blank_ranges(text, _strip_heredoc(text)[1])
    for kind, payload, pos, ctx in _scan(blanked, descend_dq=True, state=state):
        # An unclosed quote is the only quote the scanner yields as a `char`.
        if kind != "char" or ctx[1]:
            continue
        if payload == "\n":
            if ctx[0] is None:
                line = pos + 1
        elif payload in ("'", '"'):
            return text[:line]
    return text
