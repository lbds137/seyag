"""Which names a loop body expands before an UNCONDITIONAL in-body assignment
of the same name — the names shell_state's loop entry binds unknown
(TASK-662, PR #1069 review round 1).

The walk runs a loop body once on the loop-entry bindings, but from the
second iteration on bash reads what the body's own assignment left, so a
judgment made on the entry value vouches for a value only the first
iteration runs. Counting every in-body assignment, though, over-asks and —
worse — lets an assignment that may never run in this shell (an `&&`/`||`
arm, a subshell, an `if`/`case` branch, a function-definition body) stand in
the window of a later real rebind and hide it: a name enters `rebinds` only
when a use of it precedes the first assignment that actually runs in this
shell every time its statement is reached.

An assignment is unconditional iff it is the chain head of its and-or list
(not an `&&`/`||` arm), sits in no conditional compound frame (`if`/`case`
branch, nested loop body, function-definition body; a bare `{ }` group is
transparent), and runs in this shell (no `( )` subshell, no pipeline stage,
no `&`-backgrounded list). Uses are frame- and child-agnostic — a use inside
a branch or subshell still reads the shell's current value — and the real-
wrapper gate stays: a non-builtin runner's argv assigns its child shell, so
its uses and assignments alike are skipped.

Known gaps: `eval`/`source` strings are not parsed (their names are covered
by the eval_like rule's over-count); same-text function calls and
function-call text like `f` appearing as a plain command are not resolved to
their definitions (the def body's interior assignments are already excluded
by the frame rule; the call's words read as uses); arithmetic `for` headers
are unscanned. This module imports only from shell_quotes and receives
shell_state's helpers as parameters, so neither imports the other.
"""

from shell_quotes import (
    _COMPOUND_CLOSERS,
    _COMPOUND_OPENERS,
    _LEADING_KEYWORDS,
    _Op,
    strip_redirections,
    unwrap_runners,
)


def _body_after_header(body):
    """A for/select body with its header words (NAME, in, the list) sliced
    off: everything from the body's first operator on. The header runs before
    every iteration, so its expansions are not body uses (F5); a body with no
    operator at all is all header, and an arithmetic header's parens mark
    their interior child, so nothing in them counts — both fail safe."""
    for i, tok in enumerate(body):
        if isinstance(tok, _Op):
            return body[i + 1 :]
    return []


def _body_commands(body):
    """One pass over a loop body's raw tokens: `(argv, chain_head,
    unconditional, child)` per simple command, in body order. `chain_head` is
    False for an `&&`/`||` arm; `unconditional` is False inside an
    `if`/`case`/nested-loop/function-definition frame; `child` is True inside
    a `( )` subshell, a multi-command pipeline stage, or a `&`-backgrounded
    and-or list. Compound frames are tracked over the raw tokens (the parser
    strips leading keywords and merges `&&` arms invisibly, so neither its
    argvs nor their order carries frame or chain position). Closers
    (`fi`/`done`/`esac`/`}`) and function-definition headers are not emitted
    as commands."""
    records = []  # [argv, chain_head, unconditional, child]
    frames = []  # [closer word, conditional]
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
            cur = []

    i = 0
    n = len(body)
    at_cmd_start = True
    while i < n:
        tok = body[i]
        if isinstance(tok, _Op):
            flush()
            if tok in ("|", "|&"):
                piped = True
            else:
                if piped or len(pipe_ids) > 1:
                    for rid in pipe_ids:
                        records[rid][3] = True
                piped = False
                pipe_ids = []
                if tok == "(":
                    frames.append([")", funcdef_pending])
                    funcdef_pending = False
                    list_ids = []
                elif tok == ")":
                    if frames and frames[-1][0] == ")":
                        frames.pop()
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
        if at_cmd_start:
            if w in _COMPOUND_CLOSERS and frames and frames[-1][0] == w:
                frames.pop()
                list_ids = []
                prev_op = None
                i += 1
                continue
            if w in _COMPOUND_OPENERS:
                # a `{` frame is transparent (runs when reached) UNLESS it is
                # the body of a function definition (`f() { ... }` /
                # `function f { ... }`): a def body's assignments never run
                # at the definition, so they must not count
                frames.append([_COMPOUND_OPENERS[w], w != "{" or funcdef_pending])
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
                if kw == "time":
                    if i < n and not isinstance(body[i], _Op) and body[i] == "-p":
                        i += 1
                    if i < n and not isinstance(body[i], _Op) and body[i] == "--":
                        i += 1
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
