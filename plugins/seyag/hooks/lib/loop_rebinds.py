"""Which names a loop body expands before an UNCONDITIONAL in-body assignment
of the same name — the names shell_state's loop entry binds unknown
(TASK-662).

The walk runs a loop body once on the loop-entry bindings, but from the
second iteration on bash reads what the body's own assignment left, so a
judgment made on the entry value vouches for a value only the first
iteration runs. Counting every in-body assignment, though, over-asks and —
worse — lets an assignment that may never run in this shell (an `&&`/`||`
arm, a subshell, an `if`/`case` branch, a nested loop body, a
function-definition body) stand in the window of a later real rebind and
hide it: a name enters `rebinds` only when a use of it precedes the first
assignment that actually runs in this shell every time its statement is
reached.

An assignment is unconditional iff it is the chain head of its and-or list
(not an `&&`/`||` arm), sits in no conditional compound frame (`if`/`case`
branch, nested loop body, function-definition body, or an `&&`/`||`-arm
`{ }` group; a bare statement-level `{ }` group is transparent), and runs in
this shell (no `( )` subshell, no pipeline stage, no `&`-backgrounded list,
and not inside a `{ }` group a following `|` or `&` sends out of this
shell). Uses are frame- and child-agnostic — a use inside a branch or
subshell still reads the shell's current value — and the real-wrapper gate
stays: a non-builtin runner's argv assigns its child shell, so its uses and
assignments alike are skipped.

Known gaps: `eval`/`source` strings are not parsed (their names are covered
by the eval_like rule's over-count); same-text function calls and
function-call text like `f` appearing as a plain command are not resolved to
their definitions (the def body's interior assignments are already excluded
by the frame rule; the call's words read as uses); arithmetic `for` headers
are unscanned; a compound's condition (`if V=x; then`, a `while` condition)
sits inside its frame, so its assignment stops counting although the
condition runs whenever the compound is reached — a known under-count that
only widens the ask window. This module imports only from shell_quotes and
receives shell_state's helpers as parameters, so neither imports the other.
"""

from shell_quotes import (
    _COMPOUND_CLOSERS,
    _COMPOUND_OPENERS,
    _LEADING_KEYWORDS,
    _Op,
    _REDIRECT_OPERATOR,
    _REDIRECT_WORD,
    strip_redirections,
    unwrap_runners,
)

# shell_quotes' openers table has no `select` and must not grow (its size
# ceiling row is load-bearing for shared consumers), so the loop-entry scan
# keeps its own copy extended with select — a select body is a conditional
# frame exactly like a for body.
_OPENERS = dict(_COMPOUND_OPENERS)
_OPENERS["select"] = "done"

_LOOP_OPENERS = frozenset(("for", "select", "while", "until"))


def _loop_body_tokens(pieces, p_idx, start):
    """Tokens and operators of the loop body opening at `pieces[p_idx][0][start]`
    from its `do` through the matching `done` (nesting-aware), or None if
    unclosed. A nested loop's opener word, its `do` and its matching `done`
    are retained — the rebind classifier tracks their frames — while the
    nested header's words (the bound name, `in`, the list, operators
    included) are skipped: the header runs before each of the nested loop's
    iterations, so its expansions are not body uses. A `{`/`else`/`elif`
    frame word at head is likewise retained with `head` kept true, so a
    nested loop opener directly after it within one piece still reads as an
    opener (without the skip the nested opener reads plain and the nested
    `done` ends the outer body early). An item spelled `do`
    ends that skip early (the same fails-safe coarseness the bind site
    documents for the outer header); a `done` with no `do` seen reads as a
    plain command word."""
    depth = 1
    seen_do = False
    in_header = False
    body = []
    for i in range(p_idx, len(pieces)):
        piece, op = pieces[i]
        toks = piece[start + 1 :] if i == p_idx else piece
        head = True
        in_time = False
        ended = False
        for tok in toks:
            if in_header:
                if not isinstance(tok, _Op) and tok == "do":
                    in_header = False
                    seen_do = True
                    body.append(tok)
                continue
            if isinstance(tok, _Op):
                head = False
                in_time = False
                body.append(tok)
                continue
            if head:
                if in_time and tok in ("-p", "--"):
                    if tok == "--":
                        in_time = False
                    continue
                in_time = False
                if tok == "time":
                    in_time = True
                    continue
                if tok == "do":
                    seen_do = True
                    body.append(tok)
                    continue
                if tok == "done":
                    if not seen_do:
                        head = False
                    elif depth == 1:
                        ended = True
                        break
                    else:
                        depth -= 1
                        body.append(tok)
                    continue
                if tok in _LOOP_OPENERS:
                    depth += 1
                    body.append(tok)
                    in_header = tok in ("for", "select")
                    continue
                if tok in ("!", "then"):
                    continue
                if tok in ("{", "else", "elif"):
                    # a group/if-else frame word can directly precede a nested
                    # loop opener within one piece; without the skip the
                    # nested opener reads plain and the nested `done` ends the
                    # outer body early. The word is appended (not just
                    # skipped) so the classifier sees the frame it opens.
                    body.append(tok)
                    continue
                head = False
            body.append(tok)
        if ended:
            return body
        if not in_header:
            body.append(op)
    return None


def _body_after_header(body):
    """A for/select body with its header words (NAME, in, the list) sliced
    off: everything from the body's first operator on — or from its first
    `do` word, whichever comes first. The do-cut engages only for a body
    whose first `do` precedes every operator; no reachable body has that
    form today (in-list headers carry the header `;`, and the positional-
    less outer form returns None from `_loop_body_tokens`), so the cut is
    dormant; it is kept for the walk-side positional-less fix (TASK-669:
    flips when fixed). The header runs before
    every iteration, so its expansions are not body uses; a body with no
    operator and no `do` word at all is all header (returns empty), and an
    arithmetic header's parens mark
    their interior child, so nothing in them counts — both fail safe."""
    for i, tok in enumerate(body):
        if isinstance(tok, _Op) or tok == "do":
            return body[i + 1 :]
    return []


def _body_commands(body):
    """One pass over a loop body's raw tokens: `(argv, chain_head,
    unconditional, child)` per simple command, in body order. `chain_head` is
    False for an `&&`/`||` arm; `unconditional` is False inside an
    `if`/`case`/nested-loop/function-definition frame or an `&&`/`||`-arm
    `{ }` group; `child` is True inside a `( )` subshell, a multi-command
    pipeline stage, a `&`-backgrounded and-or list, or a `{ }` group whose
    closer is followed by `|`, `|&` or `&`. Compound frames are tracked over
    the raw tokens (the parser strips leading keywords and merges `&&` arms
    invisibly, so neither its argvs nor their order carries frame or chain
    position). Closers (`fi`/`done`/`esac`/`}`) and function-definition
    headers are not emitted as commands.

    This pass deliberately does not call shell_quotes' own context walker:
    the two run over incompatible inputs — here, the op-token slices
    `_loop_body_tokens` retained (nested `for`/`select`/`while`/`until`,
    `do`, nested `done` survive in them), there, text-derived token pairs
    whose compound words are stripped and whose `&&` arms merge into one
    pipeline, so frame, chain and child position is unrecoverable from its
    output. A shared helper in shell_quotes is also unavailable while that
    module sits against its size ceiling; if it ever makes room, re-deriving
    this pass there is the reuse to seek."""
    records = []  # [argv, chain_head, unconditional, child]
    frames = []  # [closer word, conditional, flushed record ids, saved enclosing and-or list]
    pending_ids = []  # ids a `}` group flushed; the next `|`/`|&`/`&` marks them child
    funcdef_pending = False  # a def header was seen; its next frame is the body
    prev_op = None
    cur = []
    cur_head = True
    piped = False
    pipe_ids = []  # records in the open pipeline (a multi-stage one is child)
    list_ids = []  # records in the open and-or list (a `&`-ended one is child)

    def flush():
        nonlocal cur
        if cur:
            conditional = any(f[1] for f in frames)
            child = any(f[0] == ")" for f in frames)
            records.append([list(cur), cur_head, conditional, child])
            rid = len(records) - 1
            pipe_ids.append(rid)
            list_ids.append(rid)
            for f in frames:
                f[2].append(rid)
            cur = []

    i = 0
    n = len(body)
    at_cmd_start = True
    while i < n:
        tok = body[i]
        if isinstance(tok, _Op):
            flush()
            if pending_ids:
                if tok in ("|", "|&", "&"):
                    for rid in pending_ids:
                        records[rid][3] = True
                pending_ids = []
            if tok in ("|", "|&"):
                piped = True
            else:
                if piped or len(pipe_ids) > 1:
                    for rid in pipe_ids:
                        records[rid][3] = True
                piped = False
                pipe_ids = []
                if tok == "(":
                    frames.append([")", funcdef_pending, [], list(list_ids)])
                    funcdef_pending = False
                    list_ids = []
                elif tok == ")":
                    if frames and frames[-1][0] == ")":
                        popped = frames.pop()
                        list_ids = popped[3]
                        list_ids.extend(popped[2])
                elif tok == "&":
                    for rid in list_ids:
                        records[rid][3] = True
                    list_ids = []
                elif tok in ("&&", "||"):
                    pass  # prev_op below marks the next command an arm
                else:
                    list_ids = []  # ;, ;;, ;;&: a new and-or list
            prev_op = tok if isinstance(tok, _Op) else None
            at_cmd_start = True
            i += 1
            continue
        w = tok
        # a redirection word is not a command: it must not drop the previous
        # group's pending records before the `|`/`&` that marks them arrives.
        # The classification is shell_quotes' shared pair (strip_redirections'
        # rules): an operator apart from its target and a glued redirect word
        # alike are not commands, so pending survives. The target of an apart
        # operator never reaches this check as its own command — the word
        # loop below consumes operator and target as one command.
        # A redirection directly after a closer (`} > /dev/null`) is emitted
        # as its own inert chain-head record (argv `['>', '/dev/null']`,
        # head=True, cond=False, child=True) — `strip_redirections` leaves it
        # wordless and `track_vars` assigns nothing, so it is harmless; do
        # not assume every record here is a real simple command.
        if not (_REDIRECT_OPERATOR.match(w) or _REDIRECT_WORD.match(w)):
            pending_ids = []  # dropped at the next command word if no op marked them
        if at_cmd_start:
            if w in _COMPOUND_CLOSERS and frames and frames[-1][0] == w:
                popped = frames.pop()
                prev_op = None
                # the enclosing and-or list resumes: the compound's own
                # records rejoin it, so a trailing `&` backgrounds the whole
                # list, the arm head before the compound included. A `}`
                # group's records also stay pending for the next `|`/`&`
                # (fi/done/esac pops do not — their frames are conditional,
                # so the child flag would be redundant there).
                list_ids = popped[3]
                list_ids.extend(popped[2])
                if w == "}":
                    pending_ids = popped[2]
                i += 1
                continue
            if w in _OPENERS:
                # a `{` frame is transparent (runs when reached) UNLESS it is
                # the body of a function definition (`f() { ... }` /
                # `function f { ... }`) or it follows `&&`/`||` (an arm
                # group): a def body's assignments never run at the
                # definition and an arm's may never run in this shell, so
                # neither may count
                frames.append([_OPENERS[w], w != "{" or funcdef_pending or prev_op in ("&&", "||"), [], list(list_ids)])
                funcdef_pending = False
                list_ids = []
                i += 1
                continue  # stays at command start
            if w == "function" and i + 1 < n and not isinstance(body[i + 1], _Op):
                funcdef_pending = True
                i += 2  # `function NAME`
                continue
            if (
                i + 2 < n
                and isinstance(body[i + 1], _Op)
                and body[i + 1] == "("
                and isinstance(body[i + 2], _Op)
                and body[i + 2] == ")"
            ):
                funcdef_pending = True
                i += 3  # `NAME ( )`
                continue
            cur_head = not (prev_op in ("&&", "||"))
            while i < n and not isinstance(body[i], _Op) and body[i] in _LEADING_KEYWORDS:
                kw = body[i]
                i += 1
                if kw in _OPENERS:
                    # an opener eaten among the leading keywords (`do`, `!`,
                    # `time`, `then` before it) still opens its frame —
                    # `_loop_body_tokens` retains these words so the frame
                    # can be seen; the same arm/def-body rule applies
                    frames.append([_OPENERS[kw], kw != "{" or funcdef_pending or prev_op in ("&&", "||"), [], list(list_ids)])
                    funcdef_pending = False
                    list_ids = []
                    continue
                if kw == "time":
                    if i < n and not isinstance(body[i], _Op) and body[i] == "-p":
                        i += 1
                    if i < n and not isinstance(body[i], _Op) and body[i] == "--":
                        i += 1
            if i < n and not isinstance(body[i], _Op) and body[i] in _OPENERS:
                # an opener revealed by the strip loop (`do`, `!`, `then`,
                # `time` eaten before it — the loop-openers among them were
                # handled above) still opens its frame; `_loop_body_tokens`
                # retains these words so the frame can be seen
                frames.append([_OPENERS[body[i]], body[i] != "{" or funcdef_pending or prev_op in ("&&", "||"), [], list(list_ids)])
                funcdef_pending = False
                list_ids = []
                i += 1
                continue  # stays at command start
        while i < n and not isinstance(body[i], _Op):
            cur.append(body[i])
            i += 1
        at_cmd_start = False
    flush()
    if piped or len(pipe_ids) > 1:
        for rid in pipe_ids:
            records[rid][3] = True
    return [tuple(r) for r in records]


def scan_loop_rebinds(body, skip_names, *, track_vars, var_ref_re, builtin_runners, state_factory):
    """The names `body` expands before its first unconditional assignment of
    the same name, minus `skip_names` (a for/select site passes the
    header-bound names: the header re-binds them every iteration, so a body
    assignment to them never reaches the next iteration's use). `track_vars`,
    `var_ref_re`, `builtin_runners` and `state_factory` come from the caller —
    this module does not import shell_state."""
    used_before = set()
    assigned = set()
    eval_like = False
    for argv, head, in_conditional_frame, child in _body_commands(body):
        unwrapped, info = unwrap_runners(argv)
        if unwrapped and not (set(info["runners"]) <= builtin_runners):
            continue  # a real wrapper (bash -c) assigns its child shell, not this one
        # a pure-assignment argv unwraps to []: `track_vars` reads it below,
        # the same order `track_vars` itself uses (assignments before the
        # runner gate)
        if unwrapped and unwrapped[0] in ("eval", "source", "."):
            eval_like = True  # its string assigns this shell what no scan can read
        for word in strip_redirections(unwrapped):
            for m in var_ref_re.finditer(word):
                name = m.group(1) or m.group(2)
                if name not in assigned:
                    used_before.add(name)
        if head and not in_conditional_frame and not child:
            probe = state_factory(None)
            track_vars(argv, probe)
            assigned |= set(probe.vars)
    rebinds = used_before & assigned
    if eval_like:
        # an unreadable in-body writer makes every use-before-any-
        # unconditional-assignment iteration-dependent; the walk already nulls
        # tracked vars AFTER eval/source, so only the pre-writer uses are the gap
        rebinds |= used_before
    return rebinds - set(skip_names)
