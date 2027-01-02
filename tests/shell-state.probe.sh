#!/bin/bash
# Direct cases for plugins/seyag/hooks/lib/shell_state.py, the shell-state
# machine publish-gate.sh and upstream-submission-guard.sh walk a command line
# with. Both guards' probes pin it end to end; this one pins it directly, so a
# lib change cannot silently move its semantics. Pure machine assertions: no
# gh or network calls; git runs only on the scratch repo for the
# --show-toplevel cases.
# Usage: tests/shell-state.probe.sh   (from anywhere)
# SHELL_STATE_LIB_DIR overrides the library directory (positive-control use).

set -uo pipefail
# Keep the import from dropping a __pycache__ beside the library.
export PYTHONDONTWRITEBYTECODE=1
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
LIB=${SHELL_STATE_LIB_DIR:-$REPO/plugins/seyag/hooks/lib}
TMP=$(mktemp -d) || { echo "FAIL [setup]: mktemp"; exit 1; }
trap 'rm -rf "$TMP"' EXIT
export GIT_CEILING_DIRECTORIES="$TMP"

LIB="$LIB" BASE="$TMP/work" HOME="$TMP/home" python3 - <<'PYEOF'
import os
import subprocess
import sys

sys.path.insert(0, os.environ["LIB"])
from shell_state import (
    MAX_WRAPPER_DEPTH,
    State,
    do_cd,
    do_popd,
    do_pushd,
    expand_judged_word,
    pipelines_of,
    resolve_cd,
    unresolvable_cd_target,
    walk,
)

BASE = os.environ["BASE"]
HOME = os.environ["HOME"]
START = BASE + "/start"  # a start cwd that differs from payload_cwd, so a reset shows
REPO_ROOT = BASE + "/repo"
REPO_SUB = REPO_ROOT + "/sub"
os.makedirs(BASE + "/a", exist_ok=True)
os.makedirs(BASE + "/wt", exist_ok=True)
os.makedirs(START + "/a", exist_ok=True)
os.makedirs(REPO_SUB, exist_ok=True)
subprocess.run(["git", "init", "-q", REPO_ROOT], check=True)
failures = 0


class Ctx:
    def __init__(self):
        self.visited = set()
        self.leftovers = []


def run(text, state=None, depth=0):
    """Walk `text`; return (per-command (name, cwd, env) records, ctx, state)."""
    state = state or State(BASE, payload_cwd=BASE)
    records = []

    def run_command(argv, st, ctx):
        records.append((argv[0],) + (st.cwd, tuple(sorted(st.env.items()))))
        verb = {"cd": do_cd, "pushd": do_pushd, "popd": do_popd}.get(argv[0])
        if verb:
            verb(st, argv[1:])

    ctx = Ctx()
    walk(text, depth, state, ctx, run_command)
    return records, ctx, state


def run_vars(text):
    """Walk `text`; return the (argv-tuple, vars-dict) record per visited command."""
    recs = []
    walk(text, 0, State(BASE, payload_cwd=BASE), Ctx(), lambda a, s, c: recs.append((tuple(a), dict(s.vars))))
    return recs


def cwd_of_last(text, state=None):
    return run(text, state)[0][-1][1]


def check(name, got, want):
    global failures
    if got == want:
        print(f"PASS  {name}")
    else:
        failures += 1
        print(f"FAIL  {name}\n      got:  {got!r}\n      want: {want!r}")


def started():
    return State(START, payload_cwd=BASE)


# --- cd ------------------------------------------------------------------------
check("bare cd goes to $HOME", cwd_of_last("cd; true"), HOME)
check("cd - after a prior cd returns to the oldpwd", cwd_of_last("cd a; cd -; true"), BASE)
check("cd - after two cds returns to the first", cwd_of_last("cd a; cd b; cd -; true"), BASE + "/a")
check("cd - with no prior cd resets to payload_cwd", cwd_of_last("cd -; true", started()), BASE)
check("invalid cd option: the directory stays", cwd_of_last("cd a; cd -z b; true"), BASE + "/a")
check("too many cd arguments: the directory stays", cwd_of_last("cd a; cd b c; true"), BASE + "/a")
check("cd -- <dir> is followed", cwd_of_last("cd -- a; true"), BASE + "/a")
check("cd -P <dir> is followed", cwd_of_last("cd -P a; true"), BASE + "/a")
check("cd to a $-word resets to payload_cwd", cwd_of_last("cd $D; true", started()), BASE)
check("cd to a backtick word resets to payload_cwd", cwd_of_last("cd `f`; true", started()), BASE)
check("cd to a glob word resets to payload_cwd", cwd_of_last("cd a*; true", started()), BASE)
check("cd ~/sub expands to $HOME/sub (no reset)", cwd_of_last("cd ~/sub; true", started()), HOME + "/sub")
check("cd ~ expands to $HOME", cwd_of_last("cd ~; true", started()), HOME)
check("cd ~other with no literal ~other dir resets to payload_cwd", cwd_of_last("cd ~other; true", started()), BASE)
_, _, st = run("cd ~+", started())
check("cd ~+ stays at the current dir, oldpwd set", (st.cwd, st.oldpwd), (START, START))
check("cd ~- after a prior cd returns to the oldpwd", cwd_of_last("cd a; cd ~-; true", started()), START)
# bash: with OLDPWD unset `~-` stays literal and cd fails, changing nothing.
_, _, st = run("cd ~-", started())
check("cd ~- with no prior cd is a known failure: nothing moves", (st.cwd, st.oldpwd), (START, None))
# `cd .` moves nothing but sets OLDPWD (bash does on every successful cd).
check("cd . updates the oldpwd: cd a; cd .; cd - stays in a", cwd_of_last("cd a; cd .; cd -; true", started()), START + "/a")
# bash leaves a ~user word for no such user literal, and cd enters a literal
# directory of that name in the cwd (a crafted repo).
os.makedirs(START + "/~other")
check("cd ~other with a literal ~other dir moves there", cwd_of_last("cd ~other; true", started()), START + "/~other")
del os.environ["HOME"]  # these cases only: bare cd with HOME unset
try:
    # bash: "cd: HOME not set"; the cd fails and touches neither PWD nor OLDPWD.
    _, _, st = run("cd", started())
    check("bare cd with HOME unset is a known failure: nothing moves", (st.cwd, st.oldpwd), (START, None))
    # The failed bare cd leaves OLDPWD at the start, so `cd -` goes back there.
    check("cd a; bare cd with HOME unset; cd - returns to the start", cwd_of_last("cd a; cd; cd -; true", started()), START)
finally:
    os.environ["HOME"] = HOME

# --- pushd / popd ----------------------------------------------------------------
_, _, st = run("pushd a")
check("pushd <dir> moves and stacks the old dir", (st.cwd, st.stack), (BASE + "/a", [BASE]))
_, _, st = run("pushd a; pushd")
check("bare pushd swaps with the stack top", (st.cwd, st.stack), (BASE, [BASE + "/a"]))
_, _, st = run("pushd a; popd", started())
check("popd unwinds to the stacked dir", (st.cwd, st.stack), (START, []))
_, _, st = run("pushd a; pushd b; popd -- ", started())
check("popd -- unwinds one level", (st.cwd, st.stack), (START + "/a", [START]))
check("popd on an empty stack resets to payload_cwd", cwd_of_last("popd; true", started()), BASE)
check("bare pushd on an empty stack resets to payload_cwd", cwd_of_last("pushd; true", started()), BASE)
for flagged in ("pushd -n a", "pushd +1", "pushd a b"):
    _, _, st = run(f"pushd b; {flagged}", started())
    check(f"{flagged} resets to payload_cwd, stack unchanged", (st.cwd, st.stack), (BASE, [START]))
_, _, st = run("cd a; pushd -")
check("pushd - moves to the oldpwd and stacks the old dir", (st.cwd, st.stack), (BASE, [BASE + "/a"]))
# bash: with OLDPWD unset `pushd ~-` fails like `cd ~-` and pushes nothing.
_, _, st = run("pushd ~-; true", started())
check("pushd ~- with no prior cd is a known failure: no move, no stack entry", (st.cwd, st.stack), (START, []))
_, _, st = run("pushd a; popd +1", started())
check("popd +1 resets to payload_cwd, stack unchanged", (st.cwd, st.stack), (BASE, [START]))

# --- State ---------------------------------------------------------------------
s = State("/w/x", {"GH_REPO": "o/r"}, payload_cwd="/w")
s.oldpwd = "/w/old"
s.stack = ["/w/s"]
c = s.copy()
check(
    "State.copy carries cwd/oldpwd/stack/env/payload_cwd",
    (c.cwd, c.oldpwd, c.stack, c.env, c.payload_cwd),
    ("/w/x", "/w/old", ["/w/s"], {"GH_REPO": "o/r"}, "/w"),
)
c.stack.append("/w/t")
c.env["GIT_DIR"] = "g"
check("State.copy is independent of the original", (s.stack, s.env), (["/w/s"], {"GH_REPO": "o/r"}))
s.env["GIT_DIR"] = "/w/.git"
check(
    "State.snapshot is (cwd, sorted env items)",
    s.snapshot(),
    ("/w/x", (("GH_REPO", "o/r"), ("GIT_DIR", "/w/.git"))),
)

# --- resolve_cd / unresolvable_cd_target -------------------------------------------
check("resolve_cd joins and normalizes a relative word", resolve_cd("/w/x", "y/../z"), "/w/x/z")
check("resolve_cd keeps an absolute word", resolve_cd("/w/x", "/abs//p/"), "/abs/p")
check("resolve_cd expands ~/", resolve_cd("/w/x", "~/p"), HOME + "/p")
check(
    "unresolvable_cd_target flags $, backtick and glob characters",
    [unresolvable_cd_target(w) for w in ("$D", "`pwd`", "a*", "a?", "a[b]")],
    [True] * 5,
)
check(
    "unresolvable_cd_target passes literal and ~-words (chdir judges ~-words)",
    [unresolvable_cd_target(w) for w in ("a/b", "../c", "~", "~/d", "~other", "~+", "~-")],
    [False] * 7,
)

# --- pipelines_of ----------------------------------------------------------------
check(
    "pipelines_of splits pipelines into argv lists",
    pipelines_of("echo a | cat; true"),
    ([[["echo", "a"], ["cat"]], [["true"]]], "echo a | cat; true"),
)
check(
    "pipelines_of drops a heredoc body from the scan text",
    pipelines_of("cat <<EOF\nbody $(x)\nEOF\ntrue")[1],
    "cat <<EOF\n\ntrue",
)
check(
    "pipelines_of keeps the body when a shell reads its script from stdin",
    pipelines_of("bash <<EOF\ncd a\nEOF")[1],
    "bash <<EOF\ncd a\nEOF",
)

# A data apostrophe inside a shell-fed body hides no substitution (TASK-152).
_DOC = "cat <<'DOC' >/dev/null\nit's data\nDOC\n"


def gh_walks(text, **kw):
    seen = []
    walk(text, 0, State(BASE, payload_cwd=BASE), Ctx(),
         lambda argv, st, ctx: seen.append(argv), **kw)
    return sum(argv[:3] == ["gh", "pr", "merge"] for argv in seen)


for quoting, line in (("backtick", "x=`gh pr merge 2002`"),
                      ('quoted $( )', 'echo "$(gh pr merge 2002)"')):
    check(
        f"walk sees a {quoting} gh subject after a data apostrophe, skipping single quotes",
        gh_walks("bash <<'EOF'\n" + _DOC + line + "\necho 'y'\nEOF\n",
                 skip_single_quoted_spans=True),
        1,
    )
# Queuing the body's spans a second time loses the quoted form (0 walks, not 1).
_UNQUOTED = "bash <<EOF\n" + _DOC + 'echo "$(gh pr merge 2002)"\nEOF\n'
check("an unquoted-delimiter body's $( ) walks once beside a data apostrophe",
      gh_walks(_UNQUOTED), 1)
check("and once when single-quoted spans are skipped",
      gh_walks(_UNQUOTED, skip_single_quoted_spans=True), 1)

# --- walk order ----------------------------------------------------------------
recs, _, st = run('echo "$(cd a && true)"; true')
check(
    "a $(...) substitution walks before its command, on a state copy",
    [(n, cwd) for n, cwd, _ in recs],
    [("cd", BASE), ("true", BASE + "/a"), ("echo", BASE), ("true", BASE)],
)
check("the substitution's cd does not leak out", st.cwd, BASE)
_, _, st = run('x="$(cd /a && pwd)"')
check('x="$(cd /a && pwd)" does not move the tracked directory', st.cwd, BASE)
recs, _, st = run("bash -c 'cd a; true'; true")
check(
    "a bash -c wrapper's commands run right after its pipeline, on a copy",
    [(n, cwd) for n, cwd, _ in recs],
    [("bash", BASE), ("cd", BASE), ("true", BASE + "/a"), ("true", BASE)],
)
recs, ctx, _ = run('echo "$(printf "%s" x)"')
check(
    "a span that survives into no word lands in ctx.leftovers",
    ([n for n, _, _ in recs], ctx.leftovers),
    (["echo"], [('printf "%s" x', 1)]),
)
recs, ctx, _ = run('echo "$(cd a)"', depth=MAX_WRAPPER_DEPTH - 1)
check(
    "below MAX_WRAPPER_DEPTH a substitution is walked",
    ([n for n, _, _ in recs], ctx.leftovers),
    (["cd", "echo"], []),
)
recs, ctx, _ = run('echo "$(cd a)"; bash -c "cd b"', depth=MAX_WRAPPER_DEPTH)
check(
    "at MAX_WRAPPER_DEPTH a substitution is left over (not walked); wrappers are not walked",
    ([n for n, _, _ in recs], ctx.leftovers),
    (["echo", "bash"], [("cd a", MAX_WRAPPER_DEPTH + 1)]),
)
# --- TASK-200: a span nested in text a shell runs is walked; the verdict is decided once per depth-0 walk ---
def walk_names(text, ctx, depth=0):
    names = []

    def run_command(argv, st, c):
        names.append(argv[0])
        verb = {"cd": do_cd}.get(argv[0])
        if verb:
            verb(st, argv[1:])

    walk(text, depth, State(BASE, payload_cwd=BASE), ctx, run_command)
    return names


check(
    "TASK-200: a span nested in text fed to a shell is walked",
    "cd" in walk_names("bash -c \"$(echo 'x=$(cd a)')\"", Ctx()),
    True,
)
check(
    "TASK-200: a span nested in printed text is not walked",
    "cd" in walk_names("echo \"$(echo 'x=$(cd a)')\"", Ctx()),
    False,
)
leftover_ctx = Ctx()
leftover_names = walk_names("eval \"$(printf \"%s\" 'x=$(cd a)')\"", leftover_ctx)
for leftover_span, leftover_depth in list(leftover_ctx.leftovers):
    leftover_names += walk_names(leftover_span, leftover_ctx, leftover_depth)
check("TASK-200: a leftover replay with the same ctx keeps the verdict", "cd" in leftover_names, True)
shared_ctx = Ctx()
first_names = walk_names("bash -c \"$(echo 'x=$(cd a)')\"", shared_ctx)
second_names = walk_names("echo \"$(echo 'x=$(cd a)')\"", shared_ctx)
check(
    "TASK-200: a new depth-0 walk decides again",
    ("cd" in first_names, "cd" in second_names),
    (True, False),
)

_, ctx, _ = run("cd a; true")
check(
    "walk records each state it passes through in ctx.visited",
    sorted(ctx.visited),
    [(BASE, ()), (BASE + "/a", ())],
)


def cwds_of(target, text, state=None):
    recs, _, _ = run(text, state)
    return [cwd for name, cwd, _ in recs if name == target]


# --- multi-world walk (and-or, pipelines, compounds, vars, unknown) -------------
check("cd a && true with a existing: one world, a", cwds_of("true", "cd a && true"), [BASE + "/a"])
check(
    "cd missing && true; x: x runs at both, moved last",
    cwds_of("x", "cd missing && true; x"),
    [BASE, BASE + "/missing"],
)
check("false && cd a; x: both", cwds_of("x", "false && cd a; x"), [BASE, BASE + "/a"])
check("false || cd a; x: both", cwds_of("x", "false || cd a; x"), [BASE, BASE + "/a"])
check(
    "cd a || x; y: x at start (throwaway), y at a only",
    (cwds_of("x", "cd a || x; y"), cwds_of("y", "cd a || x; y")),
    ([BASE], [BASE + "/a"]),
)
check("cd a || exit 1; y: y at a only", cwds_of("y", "cd a || exit 1; y"), [BASE + "/a"])
check(
    "cd missing || exit 1; y: y at missing only",
    cwds_of("y", "cd missing || exit 1; y"),
    [BASE + "/missing"],
)
check("cd a & x: both", cwds_of("x", "cd a & x"), [BASE, BASE + "/a"])
check("cd a | x: both", cwds_of("x", "cd a | x"), [BASE, BASE + "/a"])
check("(cd a); x: both", cwds_of("x", "(cd a); x"), [BASE, BASE + "/a"])
check("(cd a && x): x at a only", cwds_of("x", "(cd a && x)"), [BASE + "/a"])
check("{ cd a; }; x: a only", cwds_of("x", "{ cd a; }; x"), [BASE + "/a"])
check("{ cd a; } & x: both", cwds_of("x", "{ cd a; } & x"), [BASE, BASE + "/a"])
check("{ cd a; } | x: both", cwds_of("x", "{ cd a; } | x"), [BASE, BASE + "/a"])
# TASK-659: an unquoted $( ) interior runs in a child shell — its cd (here a
# dead else branch's) must not pin its payload-cwd fallback onto later commands.
_recs_659, _, _ = run(
    'cd wt; WT=wt; if [ -n "$WT" ]; then :; else gd=$(cd "$(f)" && pwd -P); fi; git reset --hard HEAD'
)
check(
    "an unquoted $( ) interior's cd in a dead else branch leaves later commands at the walked directory",
    sorted({cwd for name, cwd, _ in _recs_659 if name == "git"}),
    [BASE + "/wt"],
)
check(
    "if false; then cd a; fi; x: both",
    cwds_of("x", "if false; then cd a; fi; x"),
    [BASE, BASE + "/a"],
)
check("if cd a; then x; fi: x at a only", cwds_of("x", "if cd a; then x; fi"), [BASE + "/a"])
check(
    "if t; then y; else cd a; x; fi: x at a and start",
    cwds_of("x", "if t; then y; else cd a; x; fi"),
    [BASE + "/a", BASE],
)
check(
    "for d in a b; do cd a; done; x: both",
    cwds_of("x", "for d in a b; do cd a; done; x"),
    [BASE, BASE + "/a"],
)
# A one-item `for NAME in ITEM` list binds NAME to ITEM, so a $NAME word in
# the body resolves like its literal spelling; every other list leaves it unknown.
check(
    'for-item binds: cd "$s" in a one-item loop follows the item',
    cwd_of_last('for s in a; do cd "$s"; done; true'),
    BASE + "/a",
)
check(
    "for multi-item list keeps the variable unknown",
    cwd_of_last('for d in a b; do cd "$d"; done; true', started()),
    BASE,
)
check(
    "for item with a command substitution stays unknown",
    cwd_of_last('for s in $(echo a); do cd "$s"; done; true', started()),
    BASE,
)
check(
    "for without in keeps the variable unknown",
    cwd_of_last('for s; do cd "$s"; done; true', started()),
    BASE,
)
check(
    "case k in k) cd a;; esac; x: both",
    cwds_of("x", "case k in k) cd a;; esac; x"),
    [BASE, BASE + "/a"],
)
check(
    "case k in a) cd a;; b) x;; esac: both at clause b",
    cwds_of("x", "case k in a) cd a;; b) x;; esac"),
    [BASE, BASE + "/a"],
)
check(
    "case k in k) cd a; esac; x: both without ;;",
    cwds_of("x", "case k in k) cd a; esac; x"),
    [BASE, BASE + "/a"],
)
check(
    "while f; do cd a; done; x: both",
    cwds_of("x", "while f; do cd a; done; x"),
    [BASE, BASE + "/a"],
)
check("cd a && if: x at a only", cwds_of("x", "cd a && if true; then echo; fi; x"), [BASE + "/a"])
check("cd a && for: x at a only", cwds_of("x", "cd a && for i in 1; do echo; done; x"), [BASE + "/a"])
check('for-item binds: a quoted item is followed', cwd_of_last('for s in "a"; do cd "$s"; done; true'), BASE + "/a")
check("for item with a glob stays unknown", cwd_of_last('for s in a*; do cd "$s"; done; true', started()), BASE)
check("for item naming an earlier variable follows it", cwd_of_last('D=a; for s in $D; do cd "$s"; done; true'), BASE + "/a")
check("for ((...)) is no list header: i keeps the arithmetic value", cwd_of_last('for ((i=0; i<3; i++)); do cd "$i"; done; true', started()), START + "/0")
# Bash brace-expands and word-splits list items (it does neither to an
# assignment value), so an item the walk cannot follow stays unknown.
check("for item with a brace stays unknown", cwd_of_last('for s in {a,b}; do cd "$s"; done; true', started()), BASE)
check('for item quoted "{a,b}" stays unknown too (over-block)', cwd_of_last('for s in "{a,b}"; do cd "$s"; done; true', started()), BASE)
check("for item whose expansion holds a space stays unknown", cwd_of_last('D="2/8 1/1"; for s in $D; do cd "$s"; done; true', started()), BASE)
check('for quoted literal item with a space still binds', cwd_of_last('for s in "a b"; do cd "$s"; done; true', started()), START + "/a b")
# expand_judged_word binds a resolved word by the same IFS rule _loop_item_value
# uses; direct rows for its three outcomes.
_lit_state = State(BASE, payload_cwd=BASE)
_lit_state.vars["lit"] = "x"
check(
    "expand_judged_word: a resolved single word binds its value",
    expand_judged_word("$lit", _lit_state),
    "x",
)
_ifs_state = State(BASE, payload_cwd=BASE)
_ifs_state.vars["d"] = "a b"
check(
    "expand_judged_word: an IFS-bearing expansion is unresolvable",
    expand_judged_word("$d", _ifs_state),
    None,
)
check(
    "expand_judged_word: a literal with a space and no $ stays resolvable",
    expand_judged_word("a b", State(BASE, payload_cwd=BASE)),
    "a b",
)
check("cd a && case: x at a only", cwds_of("x", "cd a && case x in x) echo;; esac; x"), [BASE + "/a"])
check("cd a && while: x at a only", cwds_of("x", "cd a && while false; do :; done; x"), [BASE + "/a"])
check("cd a && { ...; } | cat: x at a only", cwds_of("x", "cd a && { echo; } | cat; x"), [BASE + "/a"])
check(
    "cd missing && if true; then echo; fi; x: both",
    cwds_of("x", "cd missing && if true; then echo; fi; x"),
    [BASE, BASE + "/missing"],
)

os.environ["D"] = "a"
try:
    check("cd $D with D in the environment: followed", cwd_of_last("cd $D; true", started()), START + "/a")
    _, _, st = run("D=$(f); cd $D", started())
    check(
        "D in the environment and D=$(f); cd $D: still reset (mask)",
        (st.cwd, getattr(st, "unknown", None)),
        (BASE, True),
    )
    _, _, st = run("unset D; cd $D", started())
    check("unset D; cd $D: reset", (st.cwd, getattr(st, "unknown", None)), (BASE, True))
    _, _, st = run("cd ${D:-a}", started())
    check("cd ${D:-a}: reset", (st.cwd, getattr(st, "unknown", None)), (BASE, True))
    _, _, st = run('read D; cd "$D"', started())
    check('D in the environment and read D; cd "$D": reset, unknown', (st.cwd, st.unknown), (BASE, True))
    _, _, st = run('D+=x; cd "$D"', started())
    check('D in the environment and D+=x; cd "$D": reset, unknown', (st.cwd, st.unknown), (BASE, True))
    check(
        "mapfile/readarray/printf -v/getopts mask D in the environment",
        [
            (run(f'{cmd}; cd "$D"', started())[2].cwd, run(f'{cmd}; cd "$D"', started())[2].unknown)
            for cmd in ("mapfile -t D", "readarray D", "printf -v D %s b", "getopts a D")
        ],
        [(BASE, True)] * 4,
    )
finally:
    del os.environ["D"]


def end_state(text):
    st = run(text, started())[2]
    return (st.cwd, st.unknown)


# An implicit writer (getopts, alias, hash -p, select) rewrites a tracked
# variable without naming it: the walker must mask it, not keep the old value.
check(
    'getopts writes OPTARG: cd "$OPTARG" after it resets, unknown',
    end_state('OPTARG=a; getopts a: o -a x; cd "$OPTARG"'),
    (BASE, True),
)
check(
    'getopts writes OPTIND: cd "$OPTIND" after it resets, unknown',
    end_state('OPTIND=a; getopts a: o -a x; cd "$OPTIND"'),
    (BASE, True),
)
check(
    'alias NAME=VALUE rewrites BASH_ALIASES: cd "$BASH_ALIASES" resets, unknown',
    end_state('BASH_ALIASES=a; alias 0=b; cd "$BASH_ALIASES"'),
    (BASE, True),
)
check(
    'hash -p rewrites BASH_CMDS: cd "$BASH_CMDS" resets, unknown',
    end_state('BASH_CMDS=a; hash -p /b 0; cd "$BASH_CMDS"'),
    (BASE, True),
)
check(
    'select writes its loop variable: cd "$D" in the loop resets, unknown',
    end_state('D=a; select D in b; do cd "$D"; x; done'),
    (BASE, True),
)
check(
    'select writes REPLY: cd "$REPLY" in the loop resets, unknown',
    end_state('REPLY=a; select D in b; do cd "$REPLY"; x; done'),
    (BASE, True),
)
check(
    "plain hash and bare alias leave tracked BASH_CMDS and BASH_ALIASES alone",
    (
        end_state('BASH_CMDS=a; hash git; cd "$BASH_CMDS"'),
        end_state('BASH_ALIASES=a; alias; cd "$BASH_ALIASES"'),
    ),
    ((START + "/a", False), (START + "/a", False)),
)
check(
    'unalias rewrites BASH_ALIASES: cd "$BASH_ALIASES" resets, unknown',
    end_state('BASH_ALIASES=a; unalias 0; cd "$BASH_ALIASES"'),
    (BASE, True),
)
check(
    'hash -r rewrites BASH_CMDS: cd "$BASH_CMDS" resets, unknown',
    end_state('BASH_CMDS=a; hash -r; cd "$BASH_CMDS"'),
    (BASE, True),
)
check(
    'hash -d rewrites BASH_CMDS: cd "$BASH_CMDS" resets, unknown',
    end_state('BASH_CMDS=a; hash -d git; cd "$BASH_CMDS"'),
    (BASE, True),
)
# Names bash rewrites itself: a tracked value or an environment entry must not
# be the expansion.
check(
    'a tracked _ is bash-written: cd "$_" resets, unknown',
    end_state('_=a; true x; cd "$_"'),
    (BASE, True),
)
# Namerefs (declare/typeset/local -n) can rewrite any variable through an
# alias, so once one is declared all variable expansion is disabled (TASK-498).
check(
    'declare -n r=D; r=b; cd "$D" resets, unknown',
    end_state('D=a; declare -n r=D; r=b; cd "$D"'),
    (BASE, True),
)
check(
    'bare declare -n r; r=D; r=b; cd "$D" resets, unknown',
    end_state('D=a; declare -n r; r=D; r=b; cd "$D"'),
    (BASE, True),
)
check(
    'assignment after declare -n is also untrusted: cd "$D" resets, unknown',
    end_state('declare -n r=D; D=a; r=b; cd "$D"'),
    (BASE, True),
)
check(
    "typeset/local/declare -rn/-xn/-n --/builtin/command/env-prefix -n disable vars",
    [
        end_state(f'D=a; {cmd}; r=b; cd "$D"')
        for cmd in (
            "typeset -n r=D",
            "local -n r=D",
            "declare -rn r=D",
            "declare -xn r=D",
            "declare -n -- r=D",
            "builtin declare -n r=D",
            "command declare -n r=D",
            "FOO=1 declare -n r=D",
        )
    ],
    [(BASE, True)] * 8,
)
os.environ["D"] = "a"
try:
    check(
        'declare -n disables env var fallback: cd "$D" resets, unknown',
        end_state('declare -n r=D; r=b; cd "$D"'),
        (BASE, True),
    )
finally:
    del os.environ["D"]
check(
    "declare -n disables PWD/OLDPWD/HOME/tilde/pushd - expansion",
    [
        end_state('declare -n r=PWD; r=b; cd "$PWD/a"'),
        end_state("declare -n r=PWD; r=b; cd ~+"),
        end_state("cd a; declare -n r=OLDPWD; r=b; cd -"),
        end_state("cd a; declare -n r=OLDPWD; r=b; cd ~-"),
        end_state("declare -n r=HOME; r=b; cd"),
        end_state("declare -n r=HOME; r=b; cd ~/sub"),
        end_state("cd a; declare -n r=OLDPWD; r=b; pushd -"),
    ],
    [(BASE, True)] * 7,
)
check(
    "non-nameref declare forms keep variable tracking",
    [
        end_state(f'D=a; {cmd}; cd "$D"')
        for cmd in (
            "declare +n r",
            "declare -n",
            "declare -np r",
            "declare -nf r",
            "declare -- -n",
        )
    ],
    [(START + "/a", False)] * 5,
)
check(
    "export -p and readonly -p with operands still assign",
    [
        end_state(f'D=a; {cmd}; cd "$D"')
        for cmd in (
            "export -p D=b",
            "readonly -p D=b",
        )
    ],
    [(START + "/b", False)] * 2,
)
check(
    "unresolvable option words on declare/typeset/local disable vars",
    [
        end_state(f'D=a; {cmd}; r=b; cd "$D"')
        for cmd in (
            'o=-n; declare $o r=D',
            'o=-n; declare "$o" r=D',
            'o=-n; declare ${o} r=D',
            'x="-n r=D"; declare $x',
            'f=n; declare -$f r=D',
            'declare $(printf %s -n) r=D',
            'o=-n; typeset $o r=D',
            'o=-n; local $o r=D',
        )
    ],
    [(BASE, True)] * 8,
)
check(
    "non-option assignment with $ and -- operand keep variable tracking",
    [
        end_state(f'D=a; {cmd}; cd "$D"')
        for cmd in (
            'declare X="$FOO"',
            'declare -- "$o"',
        )
    ],
    [(START + "/a", False)] * 2,
)
_dv_empty = run("declare -n r=D", started())[2]
_dv_env = run(
    "declare -n r=D",
    State(START, {"GIT_DIR": "/safe/.git", "GH_REPO": "own/r"}, payload_cwd=BASE),
)[2]
check(
    "_disable_vars seeds TRACKED_ENV in vars and poisons only present env keys",
    (
        _dv_empty.vars.get("GIT_DIR"),
        _dv_empty.vars.get("GIT_WORK_TREE"),
        "GIT_DIR" in _dv_empty.vars,
        "GIT_WORK_TREE" in _dv_empty.vars,
        _dv_empty.env,
        _dv_env.env,
    ),
    (None, None, True, True, {}, {"GIT_DIR": "$", "GH_REPO": "$"}),
)
check(
    "literal cd after declare -n still follows the literal directory",
    end_state("D=a; declare -n r=D; cd a"),
    (START + "/a", False),
)
_nr_s = State(START, payload_cwd=BASE)
_nr_s.vars_disabled = True
check(
    "State.copy preserves vars_disabled (True and False)",
    (_nr_s.copy().vars_disabled, State(START, payload_cwd=BASE).copy().vars_disabled),
    (True, False),
)
_, _, _nr_st = run("D=a; declare -n r=D", started())
check(
    "walk copies vars_disabled back to caller state",
    getattr(_nr_st, "vars_disabled", None),
    True,
)
check(
    "conditional declare -n explores both worlds",
    cwds_of("x", 'D=a; false || declare -n r=D; r=b; cd "$D"; x', started()),
    # Uncertain reset on the nameref branch keeps START alongside BASE; the
    # non-nameref branch still follows D=a to START/a.
    [START, BASE, START + "/a"],
)
check(
    'command substitution declare -n does not leak out: cd "$D" stays at a',
    end_state('D=a; echo "$(declare -n r=D)"; cd "$D"'),
    (START + "/a", False),
)
check(
    'a tracked BASH_REMATCH is bash-written: cd "$BASH_REMATCH" resets, unknown',
    end_state('BASH_REMATCH=a; cd "$BASH_REMATCH"'),
    (BASE, True),
)
_saved_underscore = os.environ.get("_")
os.environ["_"] = "a"
try:
    check(
        'cd "$_" with _ in the environment: still resets, unknown',
        end_state('cd "$_"'),
        (BASE, True),
    )
finally:
    if _saved_underscore is None:
        del os.environ["_"]
    else:
        os.environ["_"] = _saved_underscore

os.environ["D"] = "env_d"
try:
    check(
        'D in the environment and export D=a; cd "$D"; x: moves to a',
        cwds_of("x", 'export D=a; cd "$D"; x', started()),
        [START + "/a"],
    )
finally:
    del os.environ["D"]

check("D=a; cd $D; x: a", cwds_of("x", "D=a; cd $D; x"), [BASE + "/a"])
check('export D=a; cd "$D"; x: a', cwds_of("x", 'export D=a; cd "$D"; x'), [BASE + "/a"])
check(
    "declare/typeset/local/readonly/export -n/+x D=a; cd $D; x: a",
    [
        cwds_of("x", f'{cmd} D=a; cd "$D"; x')
        for cmd in ("declare", "typeset", "local", "readonly", "export -n", "declare +x")
    ],
    [[BASE + "/a"]] * 6,
)
_, _, st = run("D=$(f); cd $D", started())
check("D=$(f); cd $D: reset, unknown set", (st.cwd, getattr(st, "unknown", None)), (BASE, True))
check("cd $PWD/a: followed", cwd_of_last("cd $PWD/a; true", started()), START + "/a")
check('cd a; cd "$OLDPWD"; x: start', cwds_of("x", 'cd a; cd "$OLDPWD"; x', started()), [START])
check("cd /a: followed", cwd_of_last("cd /a; true", started()), "/a")
_, _, st = run('cd "$(pwd)"', started())
check('cd "$(pwd)": stays at current dir, not unknown or uncertain', (st.cwd, st.unknown, st.uncertain), (START, False, False))
_, _, st = run("cd `pwd`", started())
check("cd `pwd`: stays at current dir, not unknown or uncertain", (st.cwd, st.unknown, st.uncertain), (START, False, False))
for spelling in (
    'cd "$(git rev-parse --show-toplevel)"',
    "cd $(git rev-parse --show-toplevel)",
    'cd "`git rev-parse --show-toplevel`"',
    "cd `git rev-parse --show-toplevel`",
):
    _, _, st = run(spelling, State(REPO_SUB, payload_cwd=BASE))
    check(
        f"{spelling}: from a repo subdirectory moves to the repo root",
        (st.cwd, st.oldpwd, st.unknown, st.uncertain),
        (REPO_ROOT, REPO_SUB, False, False),
    )
_, _, st = run('cd "$(git rev-parse --show-toplevel)"', started())
check(
    'cd "$(git rev-parse --show-toplevel)": outside any repo is unknown',
    (st.cwd, st.oldpwd, st.unknown, st.uncertain),
    (BASE, START, True, True),
)
_, _, st = run("cd `git rev-parse --show-toplevel`", started())
check(
    "cd `git rev-parse --show-toplevel`: outside any repo is unknown",
    (st.cwd, st.oldpwd, st.unknown, st.uncertain),
    (BASE, START, True, True),
)
check(
    "cd miss; x with miss never created: both worlds kept",
    cwds_of("x", "cd miss; x"),
    [BASE, BASE + "/miss"],
)
check(
    "pushd miss; x with miss never created: both worlds kept",
    cwds_of("x", "pushd miss; x"),
    [BASE, BASE + "/miss"],
)
_, _, st = run('cd "$(pwd)/a"', started())
check('cd "$(pwd)/a": joins current dir with the rest', (st.cwd, st.unknown, st.uncertain), (START + "/a", False, False))
_, _, st = run("cd `pwd`/a", started())
check("cd `pwd`/a: joins current dir with the rest", (st.cwd, st.unknown, st.uncertain), (START + "/a", False, False))
_, _, st = run('cd "$(git rev-parse --show-toplevel)/a"', started())
check('cd "$(git rev-parse --show-toplevel)/a": suffix stays unknown', (st.cwd, st.unknown, st.uncertain), (BASE, True, True))
_, _, st = run("cd $NOPE; cd /abs", started())
check("cd $NOPE; cd /abs: unknown clear", (st.cwd, getattr(st, "unknown", None)), ("/abs", False))
_, _, st = run("cd $NOPE; cd sub", started())
check("cd $NOPE; cd sub: unknown set", (st.cwd, getattr(st, "unknown", None)), (BASE + "/sub", True))
worlds_7 = cwds_of(
    "x",
    "false && cd d1; false && cd d2; false && cd d3; false && cd d4; "
    "false && cd d5; false && cd d6; false && cd d7; x",
)
check("7 relative conditional cds: at most 64 worlds, no exception", len(worlds_7), 64)
recs_8, _, st_8 = run(
    "false && cd d1; false && cd d2; false && cd d3; false && cd d4; "
    "false && cd d5; false && cd d6; false && cd d7; false && cd d8; x"
)
x_cwds_8 = [cwd for name, cwd, _ in recs_8 if name == "x"]
deepest_8 = BASE + "/d1/d2/d3/d4/d5/d6/d7/d8"
check(
    "8 conditional relative cds: at most 64 worlds, last record and final state.cwd at deepest path",
    (len(x_cwds_8), recs_8[-1][1], st_8.cwd),
    (64, deepest_8, deepest_8),
)

# --- apply_dir_builtin: only builtin runners reach the dir builtins ------------
from shell_state import apply_dir_builtin

for runner in ("sudo", "env", "nohup"):
    st = State(BASE, payload_cwd=BASE)
    got = (apply_dir_builtin([runner, "cd", BASE + "/a"], st), st.cwd)
    check(f"apply_dir_builtin: {runner} cd leaves the dir (not a builtin runner)", got, (False, BASE))
st = State(BASE, payload_cwd=BASE)
check(
    "apply_dir_builtin: builtin cd moves the dir",
    (apply_dir_builtin(["builtin", "cd", BASE + "/a"], st), st.cwd),
    (True, BASE + "/a"),
)
st = State(BASE, payload_cwd=BASE)
check(
    "apply_dir_builtin: command pushd moves the dir",
    (apply_dir_builtin(["command", "pushd", BASE + "/a"], st), st.cwd),
    (True, BASE + "/a"),
)
check(
    "apply_dir_builtin: command popd moves back",
    (apply_dir_builtin(["command", "popd"], st), st.cwd),
    (True, BASE),
)
check(
    "apply_dir_builtin: a non-directory command is not applied",
    (apply_dir_builtin(["export", "X=1"], st), st.cwd),
    (False, BASE),
)

# --- _unplaced_anchor tiers and deferral_states --------------------------------
# Tier 1: single-piece token containment (r3 PR=$(...) shape).
_, ctx, _ = run("cd a; PR=$(gh pr create --fill)")
check(
    "deferral_states tier 1: single-piece token containment anchors at the owning piece",
    {s[:2] for s in ctx.deferral_states[("gh pr create --fill", 1)]},
    {(BASE + "/a", ())},
)
# Tier 2: multi-piece flattened containment (span itself holds `;`).
_, ctx, _ = run("cd a && PR=$(true; gh pr create --fill) && cd .. && true")
check(
    "deferral_states tier 2: multi-piece flattened containment anchors at the span's first piece",
    {s[:2] for s in ctx.deferral_states[("true; gh pr create --fill", 1)]},
    {(BASE + "/a", ())},
)
# Tier 3: joined-word containment (inner quotes split word tokens).
_, ctx, _ = run('cd a && echo "$(gh pr create --title "a b" --fill)" && cd .. && true')
check(
    "deferral_states tier 3: joined-word containment anchors at the enclosing command piece",
    {s[:2] for s in ctx.deferral_states[('gh pr create --title "a b" --fill', 1)]},
    {(BASE + "/a", ())},
)
# Tier 4: fallback for unplaceable heredoc spans returns union of piece worlds + entry.
_, ctx, _ = run("cd a && cat <<EOF\n$(true)\nEOF")
check(
    "deferral_states tier 4: heredoc fallback returns union of piece worlds plus entry",
    {s[:2] for s in ctx.deferral_states[("true", 1)]},
    {(BASE, ()), (BASE + "/a", ())},
)
# Unknown flag is recorded alongside cwd and env in deferral_states.
_, ctx, _ = run('cd "$NOPE" && cat <<EOF\n$(true)\nEOF', started())
check(
    "deferral_states preserves unknown flag on anchor snapshots",
    (BASE, (), True) in ctx.deferral_states[("true", 1)],
    True,
)

# Direct unit rows for _subseq_indices and _unplaced_anchor tiers.
from shell_state import _Op, _subseq_indices, _unplaced_anchor

check(
    "_subseq_indices: contiguous match found",
    _subseq_indices(["a", "b", "c", "d"], ["b", "c"]),
    [1],
)
check(
    "_subseq_indices: _Op vs plain string does not match",
    (
        _subseq_indices(["a", ";", "b"], ["a", _Op(";"), "b"]),
        _subseq_indices(["a", _Op(";"), "b"], ["a", ";", "b"]),
    ),
    ([], []),
)
check(
    "_subseq_indices: empty sub returns []",
    _subseq_indices(["a", "b"], []),
    [],
)
check(
    "_subseq_indices: sub longer than seq returns []",
    _subseq_indices(["a"], ["a", "b"]),
    [],
)

_w0 = {(BASE, (), False)}
_w1 = {(BASE + "/a", (), False)}
_w2 = {(BASE + "/b", (), False)}
_pieces_t1 = [
    (["cd", "a"], _Op(";"), list(_w0)),
    (["PR=$", _Op("("), "gh", "pr", "create", _Op(")")], _Op(";"), list(_w1)),
    (["cd", "b"], _Op(";"), list(_w2)),
]
check(
    "_unplaced_anchor tier 1: single-piece containment",
    _unplaced_anchor("gh pr create", _pieces_t1, _w0),
    _w1,
)
_pieces_t2 = [
    (["cd", "a"], _Op(";"), list(_w0)),
    (["PR=$", _Op("("), "true"], _Op(";"), list(_w1)),
    (["gh", "pr", "create", _Op(")")], _Op(";"), list(_w2)),
]
check(
    "_unplaced_anchor tier 2: multi-piece flattened stream",
    _unplaced_anchor("true; gh pr create", _pieces_t2, _w0),
    _w1,
)
_pieces_t3 = [
    (["cd", "a"], _Op(";"), list(_w0)),
    (["echo", "$(gh pr create --title a", "b)"], _Op(";"), list(_w1)),
    (["x=`echo", "hello world`"], _Op(";"), list(_w2)),
]
check(
    "_unplaced_anchor tier 3: joined-words (inner quotes and backticks)",
    (
        _unplaced_anchor('gh pr create --title "a b"', _pieces_t3, _w0),
        _unplaced_anchor('echo "hello world"', _pieces_t3, _w0),
    ),
    (_w1, _w2),
)
check(
    "_unplaced_anchor fallback: no match returns entry union all piece worlds",
    _unplaced_anchor("unrelated cmd", _pieces_t1, _w0),
    _w0 | _w1 | _w2,
)

# --- TASK-604: eval / source / . / same-text function calls void tracked env ---
from shell_quotes import _tokens as _sq_tokens

try:
    from shell_state import _collect_functions
except ImportError:
    _collect_functions = None

if _collect_functions is None:
    check("_collect_functions importable", False, True)
else:
    check(
        "_collect_functions recognizes POSIX, keyword, compound, hyphenated, time -p",
        _collect_functions(
            _sq_tokens(
                "f(){ :; }; function g { :; }; { h(){ :; }; }; "
                "if true; then k(){ :; }; fi; set-repo(){ :; }; time -p m(){ :; }"
            )
        ),
        {"f", "g", "h", "k", "set-repo", "m"},
    )
    check(
        "_collect_functions ignores non-function argument positions",
        _collect_functions(_sq_tokens('echo "f()"; echo f ()')),
        set(),
    )


def _walk_env(text):
    """Walk `text` with export/unset tracking for GH_REPO; return (records, final_state)."""
    st = State(BASE, payload_cwd=BASE)
    recs = []

    def _rc(argv, s, _ctx):
        recs.append((argv[0], dict(s.env), dict(s.vars)))
        if argv[0] == "export":
            for a in argv[1:]:
                if "=" in a:
                    k, v = a.split("=", 1)
                    if k == "GH_REPO":
                        s.env[k] = v
        elif argv[0] == "unset":
            for a in argv[1:]:
                s.env.pop(a, None)

    ctx = Ctx()
    walk(text, 0, st, ctx, _rc)
    return recs, st


_r, _s = _walk_env("x=1; export GH_REPO=own/x; eval 'export GH_REPO=other/x'")
check(
    "t604: eval voids tracked GH_REPO and vars",
    (_s.env.get("GH_REPO"), _s.vars.get("x")),
    ("$", None),
)
_, _s = _walk_env("export GH_REPO=own/x; . ./env.sh")
check("t604: dot-source voids tracked GH_REPO", _s.env.get("GH_REPO"), "$")
_, _s = _walk_env("f(){ export GH_REPO=other/x; }; export GH_REPO=own/x; f")
check("t604: same-text function call voids tracked GH_REPO", _s.env.get("GH_REPO"), "$")
_r, _ = _walk_env("export GH_REPO=own/x; eval 'false' || probe")
check(
    "t604: eval failure propagates voided GH_REPO into || branch",
    [env.get("GH_REPO") for name, env, _ in _r if name == "probe"],
    ["$"],
)
_, _s = _walk_env("eval 'export GH_REPO=other/x'")
check(
    "t604: eval export GH_REPO without prior export propagates '$'",
    _s.env.get("GH_REPO"),
    "$",
)
_, _s = _walk_env("bash -c 'export GH_REPO=other/x'")
check(
    "t604: bash -c export GH_REPO does not leak into outer state",
    "GH_REPO" in _s.env,
    False,
)
_, _s = _walk_env("eval 'echo hi'")
check(
    "t604: eval without GH_REPO does not create GH_REPO",
    "GH_REPO" in _s.env,
    False,
)
_, _s = _walk_env("export GH_REPO=own/x; env eval 'export GH_REPO=other/x'")
check(
    "t604: non-builtin runner env eval does not void tracked GH_REPO",
    _s.env.get("GH_REPO"),
    "own/x",
)
_r, _ = _walk_env(
    "export GH_REPO=own/x; for i in 1 2; do probe; eval 'export GH_REPO=other/x'; done"
)
check(
    "t604: eval inside for loop voids GH_REPO at loop entry",
    [env.get("GH_REPO") for name, env, _ in _r if name == "probe"],
    ["$"],
)

# --- TASK-614: shell-read / executed heredoc bodies with leftover replay ---
def _walk_sees_gh(text, ctx=None):
    seen = []
    if ctx is None:
        ctx = Ctx()

    def rc(argv, _st, _c):
        if argv and argv[0] == "gh":
            seen.append(argv)

    walk(text, 0, State(BASE, payload_cwd=BASE), ctx, rc)
    while ctx.leftovers:
        span, depth = ctx.leftovers.pop(0)
        walk(span, depth, State(BASE, payload_cwd=BASE), ctx, rc)
    return bool(seen)


for _label, _cmd in (
    ("eval cat heredoc", 'eval "$(cat <<\'E\'\ngh pr merge 2002\nE\n)"'),
    (
        "eval cat heredoc with inner quotes (leftover replay)",
        'eval "$(cat <<\'E\'\necho "hi"\ngh pr merge 2002\nE\n)"',
    ),
    (
        "eval cat heredoc with nested subst",
        'eval "$(cat <<\'E\'\necho "$(gh pr merge 2002)"\nE\n)"',
    ),
    (
        "echo subst eval cat heredoc",
        'echo "$(eval "$(cat <<\'E\'\ngh pr merge 2002\nE\n)")"',
    ),
    (
        "assign subst eval cat heredoc",
        'x=$(eval "$(cat <<\'E\'\ngh pr merge 2002\nE\n)")',
    ),
    (
        "bash -c cat heredoc",
        'bash -c "$(cat <<\'E\'\ngh pr merge 2002\nE\n)"',
    ),
    (
        "bare subst cat heredoc",
        '"$(cat <<\'E\'\ngh pr merge 2002\nE\n)"',
    ),
    (
        "echo subst bash heredoc nested subst",
        'echo "$(bash <<\'S\'\necho "$(gh pr merge 2002)"\nS\n)"',
    ),
    (
        "non-heredoc echo subst eval quoted",
        'echo "$(eval "gh pr merge 2002")"',
    ),
    (
        "non-heredoc eval echo nested subst",
        'eval "$(echo "$(gh pr merge 2002)")"',
    ),
):
    check(f"t614: walk+replay sees gh in {_label}", _walk_sees_gh(_cmd), True)

for _label, _cmd in (
    ("data heredoc cat <<'E'", "cat <<'E'\ngh pr merge 2002\nE\n"),
    ("echo subst cat <<'E'", 'echo "$(cat <<\'E\'\ngh pr merge 2002\nE\n)"'),
    ("git commit -m cat <<'E'", 'git commit -m "$(cat <<\'E\'\ngh pr merge 2002\nE\n)"'),
):
    check(f"t614: walk+replay ignores gh in {_label}", _walk_sees_gh(_cmd), False)

_t614_ctx = Ctx()
_first = _walk_sees_gh('eval "$(cat <<\'E\'\necho "hi"\ngh pr merge 2002\nE\n)"', _t614_ctx)
_second = _walk_sees_gh('echo "$(cat <<\'E\'\ngh pr merge 2002\nE\n)"', _t614_ctx)
check(
    "t614: reused ctx clears keep_bodies_leftovers on new depth-0 walk",
    (_first, _second, _t614_ctx.keep_bodies_leftovers),
    (True, False, set()),
)

# --- loop body rebinds (TASK-662) ---------------------------------------------
# A loop body that expands a name it later assigns runs, from the second
# iteration on, with the value its own assignment left — but the walk's single
# pass judges the use with the loop-entry value forever. The fix binds such
# names unknown at loop entry (over-counting asks); a body that assigns
# before every use replays the same order each iteration and stays judged.
def git_recs(text):
    return [v for a, v in run_vars(text) if a == ("git", "$V", "--hard")]


def _git_dir_recs(text):
    """Walk `text` with GIT_DIR seeded; return the GIT_DIR env value at each git command."""
    st = State(BASE, {"GIT_DIR": "/real/repo"}, payload_cwd=BASE)
    vals = []
    walk(text, 0, st, Ctx(), lambda a, s, c: vals.append(s.env.get("GIT_DIR")) if a and a[0] == "git" else None)
    return vals


check(
    "t662: loop body rebind after use judges unknown at the body stage",
    git_recs("V=log; for i in 1 2; do git $V --hard; V=reset; done"),
    [{"V": None, "i": None}],
)
check(
    "t662: the use before an in-body assignment judges unknown, the use after it replays the assignment",
    git_recs("for i in 1 2; do git $V --hard; V=reset; git $V --hard; done"),
    [{"V": None, "i": None}, {"V": "reset", "i": None}],
)
check(
    "t662: while body rebind judges unknown",
    git_recs("V=log; while :; do git $V --hard; V=reset; done"),
    [{"V": None}],
)
check(
    "t662: assign-before-use keeps the resolved judgment",
    git_recs("for i in 1 2; do V=reset; git $V --hard; done"),
    [{"V": "reset", "i": None}],
)
check(
    "t662: straight-line rebind stays resolved",
    git_recs("V=log; git $V --hard; V=reset; git $V --hard"),
    [{"V": "log"}, {"V": "reset"}],
)
check(
    "t662: a real wrapper's assignment does not trigger",
    git_recs("V=log; for i in 1 2; do git $V --hard; bash -c 'V=reset'; done"),
    [{"V": "log", "i": None}],
)
check(
    "t662: an eval-carried assignment triggers",
    git_recs("for i in 1 2; do git $V --hard; eval 'V=reset'; done"),
    [{"V": None, "i": None}],
)
check(
    "t662: the loop variable's body rebind does not ask (the header re-binds it every iteration)",
    git_recs("for V in 1; do git $V --hard; V=x; done"),
    [{"V": "1"}],
)
_t662_post = run_vars("V=log; for i in 1 2; do git $V --hard; V=reset; done; echo after")
check(
    "t662: post-loop worlds carry unknown and the body-end value",
    (
        [v for a, v in _t662_post if a == ("echo", "after")],
        any(a == ("done",) for a, _ in _t662_post),
    ),
    ([{"V": None, "i": None}, {"V": "reset", "i": None}], False),
)
check(
    "t662: a read-carried in-body assignment triggers",
    git_recs("V=log; for i in 1 2; do git $V --hard; read V; done"),
    [{"V": None, "i": None}],
)
check(
    "t662: an unset-carried in-body assignment triggers",
    git_recs("V=log; for i in 1 2; do git $V --hard; unset V; done"),
    [{"V": None, "i": None}],
)
check(
    "t662: a select body rebind judges unknown",
    git_recs("V=log; select X in a b; do git $V --hard; V=reset; break; done"),
    [{"V": None, "X": None, "REPLY": None}],
)
check(
    "t662: a nested loop's rebind binds unknown at the outer body stage too",
    git_recs("V=log; for i in 1 2; do for j in a b; do git $V --hard; V=reset; done; done"),
    [{"V": None, "i": None, "j": None}],
)
# The arm-world pin: an arm assignment (`true || V=x`) is judged at the use
# as the fork's own world, so an arm-only body keeps the entry value — no
# ask, no entry-null. Green-stable: base and the current tree produce the
# same two worlds. It is not the unconditional-only refinement's
# discriminator (the sets hold only unconditional assignments now, so it
# stays green under every mutation); the `&&`-arm bypass row below pins the
# chain-head rule.
check(
    "t662: a not-taken fork arm's loop-carried assignment keeps the entry value",
    git_recs("V=log; for i in 1 2; do true || V=x; git $V --hard; done"),
    [{"V": "log", "i": None}, {"V": "x", "i": None}],
)

# --- Only UNCONDITIONAL assignments count and
# close the window — an assignment that may never run in this shell (an
# and-or arm, a subshell, an if branch, a function-definition body) must not
# hide a later real rebind behind it, or the body's judged use silently
# passes while iteration 2 runs the rebound value.
check(
    "t662: an &&-arm assignment before the use does not hide the rebind",
    git_recs("V=log; for i in 1 2; do false && V=status; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t662: a subshell assignment before the use does not hide the rebind",
    git_recs("V=log; for i in 1 2; do (V=status); git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t662: an if-branch assignment before the use does not hide the rebind",
    git_recs("V=log; for i in 1 2; do if [ -n \"$Z\" ]; then V=status; fi; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
# The classifier must SEE a nested loop's frame: without the retained
# while/for/select/do/done words the nested body's assignment reads
# unconditional and hides the later real rebind behind it. The nested
# header's words (bound name, in, the list) are skipped, not emitted — they
# run before each of the nested loop's iterations, so they are not body uses.
check(
    "t662: a nested while's body assignment does not hide the rebind",
    git_recs("V=log; for i in 1 2; do while false; do V=status; done; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
# A nested while/until's condition is a body-region use, not a header —
# uses are frame-agnostic, so the condition's expansions count; the header
# skip is for/select-only (a while/until has no header list). The uniform
# skip missed the condition's use at the OUTER scan level; this shape's
# judged record still reads the entry-null on either form because the
# nested while site's own rebind scan sees its condition (the caller's
# slice consumes the `while` opener, so the header skip never fires there)
# and binds V at the nested entry on both forms — the row pins the walk's
# records and the outer-scan fix stands on the scan's own rebinds.
check(
    "t662: a use in a nested while's condition counts (the header skip is for/select-only)",
    git_recs("V=log; for i in 1 2; do while git $V --hard; do V=reset; done; V=other; done"),
    [{"V": None, "i": None}],
)
# With an empty nested body, the uniform header skip reads the record at the
# entry value: the outer scan misses the condition's use, and the empty nested
# body rebinds nothing, so no bind nulls V before the condition is judged.
# With the skip scoped to for/select, the condition's use reaches the outer
# scan and the entry-null lands — this row discriminates the skip's scope.
check(
    "t662: an empty nested body leaves the condition's use to the outer scan (the skip's scope shows)",
    git_recs("V=log; for i in 1 2; do while git $V --hard; do :; done; V=other; done"),
    [{"V": None, "i": None}],
)
check(
    "t662: a nested for's body assignment does not hide the rebind (its header name gains no None world)",
    git_recs("V=log; for i in 1 2; do for j in $EMPTY; do V=status; done; git $V --hard; V=reset; done"),
    # the scan itself rebinds only V (j never enters rebinds); the j: None in
    # the records is the walk's own binding of the nested header name, there
    # at base too
    [{"V": None, "i": None, "j": None}, {"V": "status", "i": None, "j": None}],
)
check(
    "t662: a nested select's body assignment does not hide the rebind (its header names gain no None world)",
    git_recs("V=log; for i in 1 2; do select j in a b; do V=status; break; done; git $V --hard; V=reset; done"),
    # same: the scan rebinds only V; j/REPLY come from the walk's select entry
    [{"V": None, "i": None, "j": None, "REPLY": None}, {"V": "status", "i": None, "j": None, "REPLY": None}],
)
# This row discriminates the local select map: with `select` opening its
# frame, the body's assignment stays frame-conditional and only the loop's
# trailing unconditional assignment rebinds; without the map the opener
# merges with the retained `do` into one argv track_vars does not read, the
# assignment is collected, and the window closes silently. The j/REPLY None
# entries are the walk's own select binding, there at base too.
check(
    "t662: a select body's post-break assignment does not hide the rebind (the select map keeps the window open)",
    git_recs("V=log; for i in 1 2; do select j in a b; do break; V=status; done; git $V --hard; V=reset; done"),
    [{"V": None, "i": None, "j": None, "REPLY": None}, {"V": "status", "i": None, "j": None, "REPLY": None}],
)
# An arm group's FIRST command is already suppressed by the chain-head rule;
# the hole is its SECOND command (after the interior `;`, chain-head again),
# which needs the arm context to propagate into the `{` frame. A group's
# flushed records go pending at its `}`: the next `|`, `|&` or `&` marks them
# child, so a piped or backgrounded group cannot hide a rebind either.
# Both the scan and the walk now fork worlds across braced and-or arms
# (TASK-672): the loop header carries the entry-null and the use judges both
# the bypassed entry-null world and the braced-arm world.
_t662_n8 = run_vars("V=log; for i in 1 2; do false && { V=status; V=other; }; git $V --hard; V=reset; done")
check(
    "t662: an arm group's second assignment does not hide the rebind (TASK-672)",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_n8),
        [v for a, v in _t662_n8 if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": "other", "i": None}],
    ),
)
check(
    "t662: a piped group's assignment does not hide the rebind",
    git_recs("V=log; for i in 1 2; do { V=status; } | cat; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t662: a backgrounded group's assignment does not hide the rebind",
    git_recs("V=log; for i in 1 2; do { V=status; } & git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
# A redirection after the group's `}` is a word to the classifier; without a
# redirect carve-out it clears the group's pending records before the `|`
# or `&` arrives, and the group's assignment reads unconditional again. Both
# the scan and the walk skip redirections after `}` so the child fork lands
# at the use.
_t662_rpipe = run_vars("V=log; for i in 1 2; do { V=status; } >/dev/null | cat; git $V --hard; V=reset; done")
check(
    "t662: a redirected piped group's assignment does not hide the rebind",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_rpipe),
        [v for a, v in _t662_rpipe if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": "status", "i": None}],
    ),
)
_t662_rbg = run_vars("V=log; for i in 1 2; do { V=status; } 2>&1 & git $V --hard; V=reset; done")
check(
    "t662: a redirected backgrounded group's assignment does not hide the rebind",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_rbg),
        [v for a, v in _t662_rbg if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": "status", "i": None}],
    ),
)
# A `}` pop restores the enclosing and-or list entry so a trailing `&`
# backgrounds the whole list, group records included, and forks worlds at
# the use.
_t662_abg = run_vars("V=log; for i in 1 2; do { V=status; } && : & git $V --hard; V=reset; done")
check(
    "t662: an and-or list backgrounded after a group's arm forks worlds at the use",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_abg),
        [v for a, v in _t662_abg if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": "status", "i": None}],
    ),
)
# A compound opener resets the open and-or list; carrying the enclosing
# `list_entry` on the compound frame and restoring it at the pop keeps an
# arm head BEFORE the compound in the enclosing list so a trailing `&`
# forks worlds at the use. One row per opener kind.
_t662_f1a = run_vars("V=log; for i in 1 2; do V=status && { :; } & git $V --hard; V=reset; done")
check(
    "t662: an arm head before a braced group stays in the enclosing and-or list the trailing & backgrounds",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_f1a),
        [v for a, v in _t662_f1a if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": "status", "i": None}],
    ),
)
_t662_f1b = run_vars("V=log; for i in 1 2; do V=status && if :; then :; fi & git $V --hard; V=reset; done")
check(
    "t662: an arm head before an if compound stays in the enclosing and-or list the trailing & backgrounds",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_f1b),
        [v for a, v in _t662_f1b if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": "status", "i": None}],
    ),
)
_t662_f1c = run_vars("V=log; for i in 1 2; do V=status && case x in x) : ;; esac & git $V --hard; V=reset; done")
check(
    "t662: an arm head before a case compound stays in the enclosing and-or list the trailing & backgrounds",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_f1c),
        [v for a, v in _t662_f1c if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": "status", "i": None}],
    ),
)
_t662_f1d = run_vars("V=log; for i in 1 2; do V=status && for j in a; do :; done & git $V --hard; V=reset; done")
check(
    "t662: an arm head before a nested for stays in the enclosing and-or list the trailing & backgrounds",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_f1d),
        [v for a, v in _t662_f1d if a == ("git", "$V", "--hard")],
    ),
    (
        # the j: 'a' in the post-list world is the walk's own binding of the
        # nested header name to its item value
        False,
        [{"V": None, "i": None}, {"V": "status", "i": None, "j": "a"}],
    ),
)
_t662_f1e = run_vars("V=log; for i in 1 2; do V=status && ( : ) & git $V --hard; V=reset; done")
check(
    "t662: an arm head before a subshell stays in the enclosing and-or list the trailing & backgrounds",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_f1e),
        [v for a, v in _t662_f1e if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": "status", "i": None}],
    ),
)
# Redirect spellings the glued-word shape does not cover: spaced target,
# `&>`, multiple redirects before `|&`, spaced `&>`, spaced fd-dup `2>& 1`,
# and nested-for header shadowing / parenthesized case pattern / 3-arm list.
_t662_rspace = run_vars("V=log; for i in 1 2; do { V=status; } > /dev/null | cat; git $V --hard; V=reset; done")
check(
    "t662: a spaced redirect target after a group forks worlds at the use",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_rspace),
        [v for a, v in _t662_rspace if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": "status", "i": None}],
    ),
)
_t662_amp = run_vars("V=log; for i in 1 2; do { V=status; } &>/dev/null & git $V --hard; V=reset; done")
check(
    "t662: an &> redirect after a group forks worlds at the use",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_amp),
        [v for a, v in _t662_amp if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": "status", "i": None}],
    ),
)
check(
    "t674: multiple redirects before |& after a group fork worlds at the use",
    git_recs("V=log; for i in 1 2; do { V=status; } >/dev/null 2>&1 |& cat; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t674: spaced &> redirect before & after a group forks worlds at the use",
    git_recs("V=log; for i in 1 2; do { V=status; } &> /dev/null & git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t674: spaced fd-dup redirect 2>& 1 before & after a group forks worlds at the use",
    git_recs("V=log; for i in 1 2; do { V=status; } 2>& 1 & git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t674: backgrounded list with nested for rebinding V keeps pre-list parent state",
    git_recs("V=log; for i in 1 2; do V=status && for V in a; do :; done & git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "a", "i": None}],
)
check(
    "t674: backgrounded list with parenthesized case pattern forks worlds at the use",
    git_recs("V=log; for i in 1 2; do V=status && case x in (x) : ;; esac & git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t674: three-arm backgrounded list with braced middle arm forks worlds at the use",
    git_recs("V=log; for i in 1 2; do V=status && { :; } && : & git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
# Negative-direction controls: plain redirected groups and non-backgrounded
# compound and-or lists run in the current shell and must NOT falsely fork.
check(
    "t674: plain redirected group does not falsely fork",
    git_recs("V=log; for i in 1 2; do { V=status; } >/dev/null; git $V --hard; V=reset; done"),
    [{"V": "status", "i": None}],
)
check(
    "t674: plain spaced-redirect group does not falsely fork",
    git_recs("V=log; for i in 1 2; do { V=status; } > /dev/null; git $V --hard; V=reset; done"),
    [{"V": "status", "i": None}],
)
check(
    "t674: non-backgrounded list with braced group does not falsely fork",
    git_recs("V=log; for i in 1 2; do V=status && { :; }; git $V --hard; V=reset; done"),
    [{"V": "status", "i": None}],
)
check(
    "t674: non-backgrounded list with subshell does not falsely fork",
    git_recs("V=log; for i in 1 2; do V=status && ( : ); git $V --hard; V=reset; done"),
    [{"V": "status", "i": None}],
)
check(
    "t674: non-backgrounded list with if compound does not falsely fork",
    git_recs("V=log; for i in 1 2; do V=status && if :; then :; fi; git $V --hard; V=reset; done"),
    [{"V": "status", "i": None}],
)
# Conservative: bash runs || with V=reset only on brace_or/if_or/case_or (matching sub_or below).
check(
    "t674: brace group followed by || keeps post-group worlds",
    git_recs("V=status; { V=reset; false; } || git $V --hard"),
    [{"V": "status"}, {"V": "reset"}],
)
check(
    "t674: if compound followed by || keeps post-compound worlds",
    git_recs("V=status; if :; then V=reset; false; fi || git $V --hard"),
    [{"V": "status"}, {"V": "reset"}],
)
check(
    "t674: for loop followed by || keeps post-loop worlds",
    git_recs("V=status; for i in 1; do V=reset; false; done || git $V --hard"),
    [{"V": "status", "i": "1"}, {"V": "reset", "i": "1"}],
)
check(
    "t674: case compound followed by || keeps post-compound worlds",
    git_recs("V=status; case x in x) V=reset; false ;; esac || git $V --hard"),
    [{"V": "status"}, {"V": "reset"}],
)
# Bash prints status here; walk conservatively merges entry + worlds for non-subst (, preserving pre-PR behavior.
check(
    "t674: subshell followed by || keeps conservative post-subshell worlds",
    git_recs("V=status; ( V=reset; false ) || git $V --hard"),
    [{"V": "status"}, {"V": "reset"}],
)
check(
    "t674: backgrounded list after if compound forks worlds at the use",
    git_recs("V=log; for i in 1 2; do V=status && if :; then :; fi && : & git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t674: backgrounded list of subshells forks worlds at the use",
    git_recs("V=log; for i in 1 2; do (V=status) && (V=other) & git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}, {"V": "other", "i": None}],
)
check(
    "t674: nested if closer inside backgrounded group forks worlds at the use",
    git_recs("V=log; for i in 1 2; do { if :; then V=status; fi; } & git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
# #1082 carried lows: additional _next_after_redirs redirect forms before a pipe.
check(
    "t674: here-string redirect before | after a group forks worlds at the use",
    git_recs("V=log; for i in 1 2; do { V=status; } <<< x | cat; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t674: >& redirect before | after a group forks worlds at the use",
    git_recs("V=log; for i in 1 2; do { V=status; } >& /dev/null | cat; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t674: input redirect before | after a group forks worlds at the use",
    git_recs("V=log; for i in 1 2; do { V=status; } < /dev/null | cat; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
# TASK-672: fork and preserve bypassed and-or arm worlds across braced groups,
# subshells, and other compound commands.
check(
    "t672: || braced arm forks bypassed and arm worlds",
    git_recs("V=log; for i in 1 2; do true || { V=status; V=other; }; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "other", "i": None}],
)
# Conservative: _exit_arm adds the &&-arm's post-group world (V=other) to F so a failing group keeps it across && V=third.
check(
    "t672: chained && after braced arm preserves bypassed, arm-fail, and chain worlds",
    git_recs("V=log; for i in 1 2; do false && { V=status; V=other; } && V=third; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "other", "i": None}, {"V": "third", "i": None}],
)
check(
    "t672: chained || after braced arm preserves bypassed, arm-succeed, and fallback worlds",
    git_recs("V=log; for i in 1 2; do true || { V=status; V=other; } || V=third; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "other", "i": None}, {"V": "third", "i": None}],
)
check(
    "t672: compound failure in && braced arm propagates into ||",
    git_recs("V=log; true && { V=reset; false; } || git $V --hard"),
    [{"V": "log"}, {"V": "reset"}],
)
# V=init succeeds with F=[], so saved_F is empty; _exit_arm seeds F with V=reset so && V=status cannot erase the failing group's V=reset.
check(
    "t672: compound failure in && braced arm propagates into trailing &&",
    git_recs("V=log; V=init && { V=reset; false; } && V=status; git $V --hard"),
    [{"V": "reset"}, {"V": "status"}],
)
# On ||->||, _exit_arm sets F to the ||-arm's own worlds (V=reset) because a succeeding left side skips both || arms.
check(
    "t672: compound failure in || braced arm propagates into trailing ||",
    git_recs("V=log; false || { V=reset; false; } || git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t672: redirected && braced arm forks worlds at the use",
    git_recs("V=log; for i in 1 2; do false && { V=status; V=other; } >/dev/null; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "other", "i": None}],
)
check(
    "t672: redirected || braced arm forks worlds at the use",
    git_recs("V=log; for i in 1 2; do true || { V=status; V=other; } >/dev/null; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "other", "i": None}],
)
check(
    "t672: negated && braced arm forks worlds at the use",
    git_recs("V=log; for i in 1 2; do false && ! { V=status; V=other; }; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "other", "i": None}],
)
check(
    "t672: time-prefixed && braced arm forks worlds at the use",
    git_recs("V=log; for i in 1 2; do false && time -p { V=status; V=other; }; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "other", "i": None}],
)
check(
    "t672: nested braced group inside && arm forks worlds at the use",
    git_recs("V=log; for i in 1 2; do false && { { V=status; }; V=other; }; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "other", "i": None}],
)
# Conservative: _exit_arm on the first && group preserves V=a in F in case the first group exits non-zero before the second && group.
check(
    "t672: consecutive && braced arms preserve bypassed and intermediate worlds",
    git_recs("V=log; false && { V=a; } && { V=b; V=c; }; git $V --hard"),
    [{"V": "log"}, {"V": "a"}, {"V": "c"}],
)
check(
    "t672: && subshell arm chained with && preserves bypassed and subshell worlds",
    git_recs("V=log; for i in 1 2; do false && ( V=status ) && V=third; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}, {"V": "third", "i": None}],
)
check(
    "t672: || subshell arm chained with || preserves bypassed and subshell worlds",
    git_recs("V=log; for i in 1 2; do true || ( V=status ) || V=third; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}, {"V": "third", "i": None}],
)
check(
    "t672: for-loop && arm preserves bypassed outer variable before header binding",
    git_recs("V=log; false && for V in a; do :; done; git $V --hard"),
    [{"V": "log"}, {"V": "a"}],
)
check(
    "t672: cd missing && braced arm preserves bypassed BASE cwd",
    cwds_of("x", f"cd missing && {{ cd {BASE}/a; cd {BASE}/wt; }}; x"),
    [BASE, BASE + "/wt"],
)
# Negative-direction TASK-672 controls: non-arm groups, empty-F && arms, and throwaway || arms must not falsely fork.
check(
    "t672: plain braced group in loop does not falsely fork",
    git_recs("V=log; for i in 1 2; do { V=status; V=other; }; git $V --hard; V=reset; done"),
    [{"V": "other", "i": None}],
)
check(
    "t672: assignment && braced group (F=[]) in loop does not falsely fork",
    git_recs("V=log; for i in 1 2; do V=init && { V=status; V=other; }; git $V --hard; V=reset; done"),
    [{"V": "other", "i": None}],
)
check(
    "t672: cd existing && braced group (F=[]) stays in existing dir",
    cwds_of("x", "cd a && { V=status; V=other; }; x"),
    [BASE + "/a"],
)
check(
    "t672: cd existing || braced group (throwaway ||) judges interior at wt and keeps y at a",
    (
        cwds_of("x", "cd a || { cd wt; x; }; y"),
        cwds_of("y", "cd a || { cd wt; x; }; y"),
    ),
    ([BASE + "/wt"], [BASE + "/a"]),
)
# A nested loop opener directly after a `{`/`else`/`elif` frame word (same
# piece, no operator between) must not truncate the outer body scan: the
# frame word is retained and `head` stays true across it, so the nested
# opener still reads as an opener and the nested `done` closes only the
# nested loop. Without that, the nested `done` ends the OUTER body early and
# the use, the rebind and an env write after it all drop out of the scan.
_t662_brace = run_vars("V=log; for i in 1 2; do { for j in a; do :; done; }; git $V --hard; V=reset; done")
check(
    "t662: a nested loop opened after a { group is retained to the outer body's end",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_brace),
        [v for a, v in _t662_brace if a == ("git", "$V", "--hard")],
    ),
    (
        # the j: 'a' in the git view is the walk's own binding of the nested
        # header name to its item value, there once the entry-null lands
        False,
        [{"V": None, "i": None, "j": "a"}],
    ),
)
_t662_else = run_vars("V=log; for i in 1 2; do if false; then :; else while false; do :; done; fi; git $V --hard; V=reset; done")
check(
    "t662: a nested loop opened after else is retained to the outer body's end",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_else),
        [v for a, v in _t662_else if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}],
    ),
)
check(
    "t662: a nested loop opened after a { group's env write voids tracked env at the outer loop entry",
    _git_dir_recs("V=log; for i in 1 2; do { for j in a; do :; done; }; export GIT_DIR=/other; git status; done"),
    ["$"],
)
# Round 7 (TASK-662 R6): the frame-word skips became one command-position
# rule — the next word sits at command position at the body start, after ANY
# operator (pieces are not split at pipes, so a pipeline stage head is a
# command position) and after a frame word (`{`/`then`/`else`/`elif`/`do`/
# `!`/`time`/`function`; a `function` head keeps the NAME word at command
# position too). A nested loop opener in a piped stage head, a `function`
# definition body or a `time`-piped stage therefore still pushes depth and
# its `done` closes only the nested loop. Without the rule the opener reads
# plain, the nested `done` ends the OUTER body early, and the scan truncates
# before the use and the rebind — the hook was SILENT on these shapes while
# bash rebinds on iteration 2 (red at the pre-fix head: the for and git
# views both judged the stale `log`).
_t662_pwhile = run_vars("V=log; for i in 1 2; do printf x | while read l; do :; done; git $V --hard; V=reset; done")
check(
    "t662: a nested loop opened in a piped stage head is retained to the outer body's end (TASK-662 R6)",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_pwhile),
        [v for a, v in _t662_pwhile if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        # the l: None is the walk's own binding of the piped read's header
        # name, there once the entry-null lands
        [{"V": None, "i": None}, {"V": None, "i": None, "l": None}],
    ),
)
_t662_lsfiles = run_vars("V=log; for i in 1 2; do git ls-files | while read f; do :; done; git $V --hard; V=reset; done")
check(
    "t662: the realistic ls-files | while spelling is retained to the outer body's end (TASK-662 R6)",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_lsfiles),
        [v for a, v in _t662_lsfiles if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        # the f: None is the walk's own binding of the piped read's header
        # name, there once the entry-null lands
        [{"V": None, "i": None}, {"V": None, "i": None, "f": None}],
    ),
)
_t662_funcdef = run_vars("V=log; for i in 1 2; do function f { for j in a; do :; done; }; git $V --hard; V=reset; done")
check(
    "t662: a nested loop opened in a function definition body is retained to the outer body's end (TASK-662 R6)",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_funcdef),
        [v for a, v in _t662_funcdef if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        # the walk restores outer state when `function f { … }` closes (TASK-670),
        # so git sees one record with the outer loop-entry vars (no `j` leak)
        [{"V": None, "i": None}],
    ),
)
_t662_timepipe = run_vars("V=log; for i in 1 2; do time printf x | while read l; do :; done; git $V --hard; V=reset; done")
check(
    "t662: a nested loop opened in a time-piped stage head is retained to the outer body's end (TASK-662 R6)",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_timepipe),
        [v for a, v in _t662_timepipe if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        # the l: None is the walk's own binding of the piped read's header
        # name, there once the entry-null lands
        [{"V": None, "i": None}, {"V": None, "i": None, "l": None}],
    ),
)
# Green-stable guards over the same rule (err-safe at the pre-fix head too —
# the entry-null landed there by another route): the judged records pin the
# ask side, so the command-position rule must not open a silent pass on
# these shapes. Every frame the rule keeps command position across — a
# subshell, a case arm, a two-level nest, a select body, an if-then arm —
# keeps its nested `done` closing only the nested loop.
_t662_subshell = run_vars("V=log; for i in 1 2; do ( for j in a; do :; done ); git $V --hard; V=reset; done")
check(
    "t662: a nested loop opened in a subshell stays retained to the outer body's end (TASK-662 R6)",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_subshell),
        [v for a, v in _t662_subshell if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        # the j: 'a' in the git view is the walk's own binding of the nested
        # header name to its item value, there once the entry-null lands
        [{"V": None, "i": None}, {"V": None, "i": None, "j": "a"}],
    ),
)
_t662_casearm = run_vars("V=log; for i in 1 2; do case x in a) for j in a; do :; done;; esac; git $V --hard; V=reset; done")
check(
    "t662: a nested loop opened in a case arm stays retained to the outer body's end (TASK-662 R6)",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_casearm),
        [v for a, v in _t662_casearm if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": None, "i": None, "j": "a"}],
    ),
)
_t662_twolevel = run_vars("V=log; for i in 1 2; do for j in 1; do for k in a; do :; done; done; git $V --hard; V=reset; done")
check(
    "t662: a two-level nested loop stays retained to the outer body's end (TASK-662 R6)",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_twolevel),
        [v for a, v in _t662_twolevel if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        # the j/k entries are the walk's own bindings of the nested header
        # names to their item values, there once the entry-null lands
        [{"V": None, "i": None, "j": "1"}, {"V": None, "i": None, "j": "1", "k": "a"}],
    ),
)
_t662_selarm = run_vars("V=log; for i in 1 2; do select v in a; do break; done; git $V --hard; V=reset; done")
check(
    "t662: a nested select body stays retained to the outer body's end (TASK-662 R6)",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_selarm),
        [v for a, v in _t662_selarm if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        # one git record: the walk's select entry binds v/REPLY and the break
        # ends the select's first pass — pinned as the walk emits them today
        [{"V": None, "i": None, "v": None, "REPLY": None}],
    ),
)
_t662_ifthen = run_vars("V=log; for i in 1 2; do if true; then for j in a; do :; done; fi; git $V --hard; V=reset; done")
check(
    "t662: a nested loop opened after then stays retained to the outer body's end (TASK-662 R6)",
    (
        any(a[0] in ("for", "select", "done") for a, _ in _t662_ifthen),
        [v for a, v in _t662_ifthen if a == ("git", "$V", "--hard")],
    ),
    (
        False,
        [{"V": None, "i": None}, {"V": None, "i": None, "j": "a"}],
    ),
)
# TASK-669: positional-less `for i do ...` un-glues its body command, scans
# rebinds across its body, and emits zero phantom `for`/`done` records.
_t662_pos_do = run_vars("V=log; for i do git $V --hard; V=reset; done")
check(
    "t662: a positional-less for body un-glues git and nulls rebinds (TASK-669)",
    (
        [v for a, v in _t662_pos_do if a == ("git", "$V", "--hard")],
        any(a[0] in ("for", "select", "done") for a, _ in _t662_pos_do),
    ),
    ([{"V": None, "i": None}], False),
)
# A nested for/select's retained form glues its header words onto its first
# body command (the header's `;` is skipped), so the env-writes scan reads
# that command as the keyword `for`/`select` and misses its env write — the
# tracked env survives resolved into the next iteration.
check(
    "t662: a nested for body's env write voids tracked env at the outer loop entry",
    _git_dir_recs("V=log; for i in 1 2; do git reset --hard; for j in a; do export GIT_DIR=/other; done; done"),
    ["$"],
)
check(
    "t662: a nested select body's env write voids tracked env at the outer loop entry",
    _git_dir_recs("V=log; for i in 1 2; do git reset --hard; select j in a; do export GIT_DIR=/other; done; done"),
    ["$"],
)
# Green at the pre-fix head (verified): a SINGLE command in an arm group
# stays uncollected under either guard alone — the chain head or the arm
# frame's inheritance (each is sufficient on its own) — so this row pins
# that the frame's presence does not disturb the suppression: it must still
# ask.
check(
    "t662: an arm group's single assignment stays hidden behind the chain head",
    git_recs("V=log; for i in 1 2; do false && { V=status; }; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
# TASK-669: nested for headers and closing `done` no longer emit phantom records.
check(
    "t662: the nested for header and done emit no phantom records (TASK-669)",
    [v for a, v in run_vars("V=log; for i in 1 2; do for j in $EMPTY; do V=status; done; git $V --hard; V=reset; done") if a in (("for", "j", "in", "$EMPTY"), ("done",))],
    [],
)
# Walk-level pins for function-definition bodies live in the TASK-670 block
# below (TASK-670 fixed the walk-side leak so function bodies no longer
# apply to outer state).
# The for/select header's words (NAME, in, the list) are not body uses: a
# header expansion plus a body assign-before-use keeps the value resolved —
# the header re-binds the list every iteration, so the entry value is stable.
# (The judged record cannot see the old false entry-null — the body's own
# V=x re-binds before the use and masks it — so the row above is a
# green-stable guard; the row below pins the entry value the false null used
# to blank, and it was RED at the pre-fix head.)
check(
    "t662: a header-list expansion is not a body use (assign-before-use stays resolved)",
    git_recs("V=0; for i in $V; do V=x; git $V --hard; done"),
    [{"V": "x", "i": "0"}],
)
_t662_hdr_after = run_vars("V=0; for i in $V; do V=x; git $V --hard; done; echo after")
check(
    "t662: a header-list expansion does not false-null the loop-entry value",
    (
        [v for a, v in _t662_hdr_after if a == ("echo", "after")],
        any(a == ("done",) for a, _ in _t662_hdr_after),
    ),
    ([{"V": "0", "i": "0"}, {"V": "x", "i": "0"}], False),
)
# Classifier-level pins for `scan_loop_rebinds` on function-definition frames
# (TASK-670 added walk-level pins below now that walk() isolates function
# bodies from outer state).
try:
    from loop_rebinds import _loop_body_tokens as _t662_lbt, scan_loop_rebinds as _t662_slr
    from shell_state import (
        _BUILTIN_RUNNERS as _t662_br,
        _Op as _t662_op,
        VAR_REF_RE as _t662_vr,
        _is_mapfile_callback_argv as _t662_iel,
        _tokens_of as _t662_to,
        _track_vars as _t662_tv,
    )
except ImportError:  # pre-module tree: nothing to pin
    _t662_slr = None
if _t662_slr is not None:
    check(
        "t662: a function-definition body's assignment does not close a rebind window",
        sorted(_t662_slr(
            _t662_to("f() { V=status; }; git $V --hard; V=reset")[0], (),
            track_vars=_t662_tv, var_ref_re=_t662_vr,
            builtin_runners=_t662_br, state_factory=State,
            is_eval_like=_t662_iel,
        )),
        ["V"],
    )
    # The same property, third def spelling: `function NAME ( )`. Before the
    # `function` branch consumed the optional parens, the `(` `)` pair opened
    # a bogus subshell frame that cleared funcdef_pending, so the def body's
    # `{` came out transparent and its assignment closed the window (red at
    # the pre-fix head: rebinds []). The `function NAME` spelling takes no
    # row of its own: its classifier output already matched this property at
    # the pre-fix head (skip-2 reaches the `{` with funcdef_pending intact),
    # so a row pinning it could never go red — the M-R7a revert canary
    # leaves it green by design.
    check(
        "t662: a function-definition body's assignment does not close a rebind window (function NAME ( ) spelling)",
        sorted(_t662_slr(
            _t662_to("function f ( ) { V=status; }; git $V --hard; V=reset")[0], (),
            track_vars=_t662_tv, var_ref_re=_t662_vr,
            builtin_runners=_t662_br, state_factory=State,
            is_eval_like=_t662_iel,
        )),
        ["V"],
    )
    # A direct row for the `_widest_done_tail` fallback, which had zero
    # discriminating rows (the round-6 honesty note): on a synthetic piece
    # list whose body scan meets a `done` before any `do` (the ambiguous
    # case-pattern shape), the body ends at the LAST `done` the remaining
    # pieces hold — here in the second piece — and keeps nothing after it.
    # With the fallback disabled the body stands at its ambiguous early end
    # (`[';', 'do']`) and the row goes red (mutation M-R7b).
    check(
        "t662: a done-before-do body end widens through the LAST done (_widest_done_tail)",
        _t662_lbt(
            [
                (["for", "done", _t662_op(";"), "do", "done", _t662_op(";"), "echo", "mid", _t662_op(";"), "done"], _t662_op(";")),
                (["echo", "b", _t662_op(";"), "done", _t662_op(";"), "echo", "c"], _t662_op(";")),
            ],
            0,
            0,
        ),
        [";", "do", ";", "echo", "mid", ";", "done", ";", "echo", "b", ";", "done"],
    )

# --- TASK-670: function-definition body isolation & func_env call-site voiding ---
_t670_basic = run_vars("f() { V=status; }; git $V --hard")
check(
    "t670: f() { V=status; }; git $V --hard does not leak V or emit f",
    (
        [v for a, v in _t670_basic if a == ("git", "$V", "--hard")],
        any(a == ("f",) for a, _ in _t670_basic),
    ),
    ([{}], False),
)
check(
    "t670: V=reset; f() { V=status; }; git $V --hard keeps outer V",
    git_recs("V=reset; f() { V=status; }; git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: function def inside for loop does not mask loop rebind null",
    git_recs("V=log; for i in 1 2; do f() { V=status; }; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}],
)
check(
    "t670: function f { ... } does not leak V",
    git_recs("function f { V=status; }; git $V --hard"),
    [{}],
)
check(
    "t670: function f() { ... } does not leak V",
    git_recs("function f() { V=status; }; git $V --hard"),
    [{}],
)
check(
    "t670: newline-separated f()\\n{ ... } does not leak V",
    git_recs("f()\n{\n  V=status\n}\ngit $V --hard"),
    [{}],
)
check(
    "t670: newline-separated function f\\n{ ... } does not leak V",
    git_recs("function f\n{\n  V=status\n}\ngit $V --hard"),
    [{}],
)
check(
    "t670: f() ( V=status ) subshell body keeps outer V",
    git_recs("V=reset; f() ( V=status ); git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: function f ( V=status ) subshell body keeps outer V",
    git_recs("V=reset; function f ( V=status ); git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: function f () ( V=status ) subshell body keeps outer V",
    git_recs("V=reset; function f () ( V=status ); git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: f() if compound body keeps outer V",
    git_recs("V=reset; f() if true; then V=status; fi; git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: f() for compound body keeps outer V without leaking loop var",
    git_recs("V=reset; f() for x in a; do V=status; done; git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: f() while compound body keeps outer V",
    git_recs("V=reset; f() while false; do V=status; done; git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: f() case compound body keeps outer V",
    git_recs("V=reset; f() case x in x) V=status;; esac; git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: false && f() { ... } arm preserves outer V",
    git_recs("V=reset; false && f() { V=status; }; git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: f() { ... } && git preserves outer V",
    git_recs("V=reset; f() { V=status; } && git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: f() { ...; false; } || git preserves outer V",
    git_recs("V=reset; f() { V=status; false; } || git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: redirected f() { ... } >/dev/null && git preserves outer V",
    git_recs("V=reset; f() { V=status; } >/dev/null && git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: exit inside uncalled function body does not kill outer state",
    git_recs("V=reset; f() { exit 1; }; git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: return inside uncalled function body does not kill outer state",
    git_recs("V=reset; f() { return 0; }; git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: nested function definitions restore outer V",
    git_recs("V=reset; f() { g() { V=inner; }; V=outer; }; git $V --hard"),
    [{"V": "reset"}],
)
check(
    "t670: non-funcdef control x=(); { V=status; } still applies V",
    git_recs("x=(); { V=status; }; git $V --hard"),
    [{"x": None, "V": "status"}],
)
check(
    "t670: non-funcdef control a[0]=(); { V=status; } still applies V",
    git_recs("a[0]=(); { V=status; }; git $V --hard"),
    [{"V": "status"}],
)
check(
    "t670: unconsumed f() [[ -n $V ]]; { V=status; } does not swallow later brace group",
    git_recs("f() [[ -n $V ]]; { V=status; }; git $V --hard"),
    [{"V": "status"}],
)
check(
    "t670: cd inside uncalled function body does not move outer cwd",
    cwd_of_last("f() { cd /tmp; }; pwd"),
    BASE,
)
_t670_nr_recs, _t670_nr_st = _walk_env("V=status; f() { declare -n ref=V; }; git $V --hard")
check(
    "t670: declare -n inside uncalled function body does not disable outer vars",
    (_t670_nr_st.vars_disabled, [v for n, _, v in _t670_nr_recs if n == "git"]),
    (False, [{"V": "status"}]),
)
_t670_env_keep, _ = _walk_env("export GH_REPO=own/x; f() { :; }; gh pr create")
check(
    "t670: uncalled empty function preserves outer GH_REPO",
    [e.get("GH_REPO") for n, e, _ in _t670_env_keep if n == "gh"],
    ["own/x"],
)
_t670_env_uncalled, _ = _walk_env("f() { export GH_REPO=other/x; }; gh pr create")
check(
    "t670: uncalled function export does not leak GH_REPO",
    [e.get("GH_REPO") for n, e, _ in _t670_env_uncalled if n == "gh"],
    [None],
)
_t670_env_called, _ = _walk_env("f() { export GH_REPO=other/x; }; f; gh pr create")
check(
    "t670: calling function that exports GH_REPO without prior outer export voids GH_REPO",
    [e.get("GH_REPO") for n, e, _ in _t670_env_called if n == "gh"],
    ["$"],
)
_t670_env_trans, _ = _walk_env("g() { export GH_REPO=other/x; }; f() { g; }; f; gh pr create")
check(
    "t670: transitive function call propagates GH_REPO voiding",
    [e.get("GH_REPO") for n, e, _ in _t670_env_trans if n == "gh"],
    ["$"],
)
check(
    "t670: calling function still voids outer tracked var V",
    git_recs("V=status; f() { V=reset; }; f; git $V --hard"),
    [{"V": None}],
)
_t670_env_loop, _ = _walk_env("f() { export GH_REPO=other/x; }; for i in 1 2; do gh pr create; f; done")
check(
    "t670: function call in loop body voids GH_REPO at loop entry via func_env",
    [e.get("GH_REPO") for n, e, _ in _t670_env_loop if n == "gh"],
    ["$"],
)
check(
    "t670: uncalled eval inside function body does not void outer V",
    git_recs('V=reset; f() { eval "V=status"; }; git $V --hard'),
    [{"V": "reset"}],
)
_t670_caller_before, _ = _walk_env("f() { g; }; g() { export GH_REPO=other/x; }; f; gh pr create")
check(
    "t670: caller defined before callee still voids GH_REPO transitively",
    [e.get("GH_REPO") for n, e, _ in _t670_caller_before if n == "gh"],
    ["$"],
)
_t670_mutual_rec, _ = _walk_env("f() { g; }; g() { f; export GH_REPO=other/x; }; f; gh pr create")
check(
    "t670: mutual recursion terminates and voids GH_REPO",
    [e.get("GH_REPO") for n, e, _ in _t670_mutual_rec if n == "gh"],
    ["$"],
)
_t670_eval_called, _ = _walk_env("eval 'f() { export GH_REPO=other/x; }'; f; gh pr create")
check(
    "t670: eval-defined function voids GH_REPO when called",
    [e.get("GH_REPO") for n, e, _ in _t670_eval_called if n == "gh"],
    ["$"],
)
_t670_eval_uncalled, _ = _walk_env("eval 'f() { export GH_REPO=other/x; }'; gh pr create")
check(
    "t670: uncalled eval-defined function does not leak GH_REPO",
    [e.get("GH_REPO") for n, e, _ in _t670_eval_uncalled if n == "gh"],
    [None],
)
check(
    "t670: calling eval-defined function voids outer tracked var V",
    git_recs("V=status; eval 'f() { V=reset; }'; f; git $V --hard"),
    [{"V": None}],
)
_t670_caller_eval_callee, _ = _walk_env("f() { g; }; eval 'g() { export GH_REPO=other/x; }'; f; gh pr create")
check(
    "t670: caller defined before eval-defined callee voids GH_REPO",
    [e.get("GH_REPO") for n, e, _ in _t670_caller_eval_callee if n == "gh"],
    ["$"],
)
_t670_dyn_loop, _ = _walk_env("f() { export GH_REPO=other/x; }; for i in 1 2; do gh pr create; c=f; $c; done")
check(
    "t670: dynamic command call in loop conservatively voids func_env keys",
    [e.get("GH_REPO") for n, e, _ in _t670_dyn_loop if n == "gh"],
    ["$"],
)
_t670_bash_c_neg, _ = _walk_env("bash -c 'f() { export GH_REPO=other/x; }'; f; gh pr create")
check(
    "t670: bash -c subshell function def does not merge into outer shell",
    [e.get("GH_REPO") for n, e, _ in _t670_bash_c_neg if n == "gh"],
    [None],
)

# Carried lows from #1083 (green-stable coverage pins):
# #1083 low #1: pins current EOF behavior on malformed unclosed '&& {' syntax
# (not intended semantics; a future fix restoring open arm frames may flip this).
check(
    "t1083-low1: unclosed &&-arm brace at EOF leaves arm-only state (current syntax pin)",
    run("V=reset; false && { V=status")[2].vars,
    {"V": "status"},
)
# #1083 low #2: green-stable coverage pins for `func_name_pending` in
# `shell_walk_helpers._apply_loop_entry` (`function for` / `function done`).
if _t662_slr is not None:
    from shell_walk_helpers import _apply_loop_entry as _t1083_ale
    from shell_quotes import _tokens as _t1083_toks
    for _t1083_kw in ("for", "done"):
        _t1083_st = State(BASE, {"GIT_DIR": "/real/repo"}, payload_cwd=BASE)
        _t1083_ale(
            _t1083_toks(f"function {_t1083_kw} {{ export GIT_DIR=/other; }}"),
            [_t1083_st], [], [], [], frozenset(),
            track_vars=_t662_tv, var_ref_re=_t662_vr, state_factory=State,
        )
        check(
            f"t1083-low2: _apply_loop_entry retains function {_t1083_kw} env write",
            _t1083_st.env.get("GIT_DIR"),
            "$",
        )
    check(
        "t1083-low2: function for inside loop body voids GIT_DIR via _git_dir_recs (green-stable pin)",
        _git_dir_recs("V=log; for i in 1 2; do git reset --hard; function for { export GIT_DIR=/other; }; done"),
        ["$"],
    )

# --- TASK-669: no phantom headers/closers, positional-less loops, case keyword patterns, in-loop funcdefs ---
def _argvs_of(text):
    return [a for a, _ in run_vars(text)]


# Part 1: zero phantom records for for/select headers and done/fi/esac closers.
check(
    "t669-p1: for-in emits only body commands (no for/done)",
    _argvs_of("for i in $V; do echo $i; done"),
    [("echo", "$i")],
)
check(
    "t669-p1: select-in emits only body commands (no select/done)",
    _argvs_of("select i in a b; do echo $i; done"),
    [("echo", "$i")],
)
check(
    "t669-p1: positional for i; do emits only body commands",
    _argvs_of("for i; do echo $i; done"),
    [("echo", "$i")],
)
check(
    "t669-p1: newline positional for i\\ndo emits only body commands",
    _argvs_of("for i\ndo echo $i; done"),
    [("echo", "$i")],
)
check(
    "t669-p1: arithmetic for emits no for/done phantom records",
    any(a and a[0] in ("for", "done") for a in _argvs_of("for ((i=0; i<2; i++)); do echo $i; done")),
    False,
)
check(
    "t669-p1: while emits no done phantom record",
    _argvs_of("while true; do echo a; done"),
    [("true",), ("echo", "a")],
)
check(
    "t669-p1: if emits no fi phantom record",
    _argvs_of("if true; then echo a; fi"),
    [("true",), ("echo", "a")],
)
check(
    "t669-p1: done | cat still runs cat without phantom done",
    _argvs_of("for i in a; do echo $i; done | cat"),
    [("echo", "$i"), ("cat",)],
)
check(
    "t669-p1: for header substitution is still judged",
    ("git", "reset", "--hard") in _argvs_of('for i in "$(git reset --hard)"; do echo $i; done'),
    True,
)
check(
    "t669-p1: for header substitution runs on pre-loop V (allow direction)",
    [v for a, v in run_vars('V=log; for i in "$(git $V --hard)"; do echo $V; V=reset; done') if a == ("git", "$V", "--hard")],
    [{"V": "log"}],
)
check(
    "t669-p1: done || cd b preserves both a and b worlds",
    set(cwds_of("x", "for i in a; do cd a; done || cd b; x")) >= {BASE + "/a", BASE + "/b"},
    True,
)
check(
    "t669-p1: for i in do; do binds i='do' (not positional-less)",
    [v for a, v in run_vars("for i in do; do echo $i; done") if a == ("echo", "$i")],
    [{"i": "do"}],
)

# Part 2: positional-less `for NAME do` and `select NAME do`.
check(
    "t669-p2: set -- a; for i do git reset --hard; done un-glues git",
    ("git", "reset", "--hard") in _argvs_of("set -- a; for i do git reset --hard; done")
    and not any(a and a[0] in ("for", "done") for a in _argvs_of("set -- a; for i do git reset --hard; done")),
    True,
)
check(
    "t669-p2: set -- a; select i do git reset --hard; done un-glues git",
    ("git", "reset", "--hard") in _argvs_of("set -- a; select i do git reset --hard; done")
    and not any(a and a[0] in ("select", "done") for a in _argvs_of("set -- a; select i do git reset --hard; done")),
    True,
)
check(
    "t669-p2: positional-less for do rebind nulls V",
    git_recs("V=log; for i do git $V --hard; V=reset; done"),
    [{"V": None, "i": None}],
)
check(
    "t669-p2: positional-less for do without rebind keeps V='log' (allow direction)",
    git_recs("V=log; for i do git $V --hard; done"),
    [{"V": "log", "i": None}],
)
check(
    "t669-p2: positional-less for do env write voids GIT_DIR",
    _git_dir_recs("V=log; for i do git status; export GIT_DIR=/other; done"),
    ["$"],
)
check(
    "t669-p2: positional-less for do followed by compound opener if",
    ("git", "reset", "--hard") in _argvs_of("for i do if true; then git reset --hard; fi; done"),
    True,
)
check(
    "t669-p2: nested positional-less for i do for j do",
    ("git", "reset", "--hard") in _argvs_of("for i do for j do git reset --hard; done; done"),
    True,
)
check(
    "t669-p2: positional-less for do followed by subshell",
    git_recs("V=log; for i do ( V=status ); git $V --hard; done"),
    [{"V": "log", "i": None}, {"V": "status", "i": None}],
)

# Part 3: case keyword patterns (`done)`, `for)`, `(done)`, `a|done)`, `;&`, `;;&`).
_t669_cdone = run_vars("V=log; for i in 1 2; do case $x in a) :;; done) :;; esac; git $V --hard; V=reset; done; echo after")
check(
    "t669-p3: case done) pattern keeps outer loop rebind, post-loop worlds, and emits no done command",
    (
        [v for a, v in _t669_cdone if a == ("git", "$V", "--hard")],
        [v for a, v in _t669_cdone if a == ("echo", "after")],
        any(a and a[0] in ("done", "esac") for a, _ in _t669_cdone),
    ),
    (
        [{"V": None, "i": None}],
        [{"V": None, "i": None}, {"V": "reset", "i": None}],
        False,
    ),
)
check(
    "t669-p3: case for) pattern keeps outer loop rebind",
    git_recs("V=log; for i in 1 2; do case $x in a) :;; for) :;; esac; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}],
)
check(
    "t669-p3: case (done) / (for) / (esac) patterns keep outer loop rebind",
    git_recs("V=log; for i in 1 2; do case $x in (done) :;; (for) :;; (esac) :;; esac; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}],
)
check(
    "t669-p3: case a|done) pattern keeps outer loop rebind",
    git_recs("V=log; for i in 1 2; do case $x in a|done) :;; esac; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}],
)
check(
    "t669-p3: case ;& and ;;& terminators before done)/for) keep outer loop rebind",
    git_recs("V=log; for i in 1 2; do case $x in a) :;& done) :;;& for) :;; esac; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}],
)
check(
    "t669-p3: case done) without rebind keeps V='log' (allow direction)",
    git_recs("V=log; for i in 1 2; do case $x in a) :;; done) :;; esac; git $V --hard; done"),
    [{"V": "log", "i": None}],
)
check(
    "t669-p3: substitution inside case pattern is still judged",
    ("git", "reset", "--hard") in _argvs_of("case $x in a) :;; $(git reset --hard)) :;; esac"),
    True,
)
check(
    "t669-p3-r3: case in in esac does not drop trailing command",
    _argvs_of("case in in esac; echo after"),
    [("echo", "after")],
)
check(
    "t669-p3-r3: case \"in\" in esac does not drop trailing command",
    _argvs_of('case "in" in esac; echo after'),
    [("echo", "after")],
)
check(
    "t669-p3-r3: case $(echo x)in in esac handles glued subject and emits sub + trailing",
    ("echo", "after") in _argvs_of("case $(echo x)in in esac; echo after")
    and ("echo", "x") in _argvs_of("case $(echo x)in in esac; echo after"),
    True,
)
check(
    "t669-p3-r3: case in in (a) echo body;; esac judges arm body",
    _argvs_of("case in in (a) echo body;; esac"),
    [("echo", "body")],
)
check(
    "t669-p3-r3: malformed case in; echo after fails closed and judges trailing command",
    ("echo", "after") in _argvs_of("case in; echo after"),
    True,
)
check(
    "t669-p3-r3: case in in esac inside loop keeps rebind null",
    git_recs("V=log; for i in 1 2; do case in in esac; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}],
)
check(
    "t669-p3-r3: case in in done) pattern inside loop keeps rebind null",
    git_recs("V=log; for i in 1 2; do case in in done) :;; esac; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}],
)
check(
    "t669-low6: fi || cd b preserves both a and b worlds",
    set(cwds_of("x", "if true; then cd a; fi || cd b; x")) >= {BASE + "/a", BASE + "/b"},
    True,
)
check(
    "t669-low6: esac || cd b preserves both a and b worlds",
    set(cwds_of("x", "case $k in a) cd a;; esac || cd b; x")) >= {BASE + "/a", BASE + "/b"},
    True,
)
check(
    "t669-low6: arm-path done || cd b preserves both a and b worlds",
    set(cwds_of("x", "true && for i in a; do cd a; done || cd b; x")) >= {BASE + "/a", BASE + "/b"},
    True,
)
check(
    "t669-low6: function-def closer with || keeps outer cwd",
    cwds_of("x", "f() for i in a; do cd a; done || cd b; x"),
    [BASE],
)
check(
    "t669-low6: done >/dev/null preserves redirect stage without phantom done",
    _argvs_of("for i in a; do echo $i; done >/dev/null"),
    [("echo", "$i"), (">/dev/null",)],
)
check(
    "t669-low6: empty case $x in esac emits trailing command only",
    _argvs_of("case $x in esac; echo after"),
    [("echo", "after")],
)
check(
    "t669-low6: nested-paren pattern substitution is judged",
    ("echo", "hi") in _argvs_of("case $x in $(echo $(echo hi))) echo arm;; esac"),
    True,
)
check(
    "t669-low6: case subject substitution is judged",
    ("echo", "sub") in _argvs_of('case "$(echo sub)" in a) :;; esac'),
    True,
)

# Part 4: in-loop function-definition header recognition in loop_rebinds._body_commands.
if _t662_slr is not None:
    from loop_rebinds import (
        _CMD_POSITION_WORDS as _t669_cpw,
        _body_after_header as _t669_bah,
        _body_commands as _t669_bc,
    )
    from shell_quotes import _PIPE_OPS as _t669_pipe_ops

    def _t669_pieces(text):
        toks = _t662_to(text)[0]
        ps, cur = [], []
        for t in toks:
            if isinstance(t, _t662_op) and t not in _t669_pipe_ops:
                ps.append((cur, t))
                cur = []
            else:
                cur.append(t)
        if cur:
            ps.append((cur, _t662_op(";")))
        return ps

    for _t669_label, _t669_def in (
        ("f() { ... }", "f() { V=status; };"),
        ("function f() { ... }", "function f() { V=status; };"),
        ("function f { ... }", "function f { V=status; };"),
    ):
        _t669_body = _t669_bah(_t662_lbt(_t669_pieces(f"for i in 1 2; do {_t669_def} git $V --hard; V=reset; done"), 0, 0))
        _t669_cmds = _t669_bc(_t669_body)
        _t669_reb = sorted(_t662_slr(
            _t669_body, {"i"},
            track_vars=_t662_tv, var_ref_re=_t662_vr,
            builtin_runners=_t662_br, state_factory=State,
            is_eval_like=_t662_iel,
        ))
        check(
            f"t669-p4: in-loop {_t669_label} marks body conditional, drops def header, and rebinds V",
            (
                _t669_reb,
                any(argv == ["V=status"] and cond for argv, _h, cond, _c in _t669_cmds),
                any(argv and argv[0] in ("f", "function") for argv, *_ in _t669_cmds),
            ),
            (["V"], True, False),
        )
    _t669_allow_body = _t669_bah(_t662_lbt(_t669_pieces("for i in 1 2; do f() { V=status; }; V=status; git $V --hard; V=reset; done"), 0, 0))
    check(
        "t669-p4: in-loop funcdef followed by unconditional V=status before use keeps rebinds empty (allow direction)",
        sorted(_t662_slr(
            _t669_allow_body, {"i"},
            track_vars=_t662_tv, var_ref_re=_t662_vr,
            builtin_runners=_t662_br, state_factory=State,
            is_eval_like=_t662_iel,
        )),
        [],
    )
    # Carried low #1069 #2: _CMD_POSITION_WORDS membership pin.
    check(
        "t1069-low2: _CMD_POSITION_WORDS contains all expected command-position frame words",
        {"{", "then", "else", "elif", "do", "!", "time", "function"} <= _t669_cpw,
        True,
    )

# Carried low #1085 #4: nested function defined in body called outside & redefinition accumulation.
_t1085_nested, _ = _walk_env("f() { g() { export GH_REPO=other/x; }; }; f; g; gh pr create")
check(
    "t1085-low4: nested function defined in body and called outside voids GH_REPO",
    [e.get("GH_REPO") for n, e, _ in _t1085_nested if n == "gh"],
    ["$"],
)
_t1085_redef, _ = _walk_env("f() { export GH_REPO=x; }; f() { :; }; f; gh pr create")
check(
    "t1085-low4: redefined function accumulates earlier GH_REPO export (fail-closed)",
    [e.get("GH_REPO") for n, e, _ in _t1085_redef if n == "gh"],
    ["$"],
)

# --- TASK-530: mapfile/readarray -C callbacks void tracked vars and env ---
_, _t530_s = _walk_env("D=a; export GH_REPO=own/x; mapfile -c1 -C export arr")
check(
    "t530: mapfile -c1 -C export arr voids tracked D and GH_REPO",
    (_t530_s.env.get("GH_REPO"), _t530_s.vars.get("D"), end_state('D=a; mapfile -c1 -C export arr; cd "$D"')),
    ("$", None, (BASE, True)),
)
_t530_spellings = (
    "mapfile -c1 -Cexport arr",
    "mapfile -tC export arr",
    "mapfile -tCexport arr",
    "mapfile -C export arr",
    "readarray -c1 -C export arr",
    "readarray -Cexport arr",
    "builtin mapfile -C export arr",
    "command readarray -C export arr",
)
check(
    "t530: mapfile/readarray -C option spellings void tracked D and GH_REPO",
    [
        (
            _walk_env(f"D=a; export GH_REPO=own/x; {c}")[1].env.get("GH_REPO"),
            _walk_env(f"D=a; export GH_REPO=own/x; {c}")[1].vars.get("D"),
            end_state(f'D=a; {c}; cd "$D"'),
        )
        for c in _t530_spellings
    ],
    [("$", None, (BASE, True))] * len(_t530_spellings),
)
_t530_var_cases = (
    'C=mapfile; D=a; $C -C export arr; cd "$D"',
    'OPT=-C; D=a; mapfile "$OPT" export arr; cd "$D"',
    'OPT=-C; D=a; mapfile "$OPT" export OPT; cd "$D"',
    'OPT="-c1 -C"; D=a; mapfile $OPT export arr; cd "$D"',
    'D=a; mapfile -"$F" export arr; cd "$D"',
)
check(
    "t530: variable-held mapfile command/options void tracked D",
    [end_state(c) for c in _t530_var_cases],
    [(BASE, True)] * len(_t530_var_cases),
)
_t530_fail_r, _ = _walk_env('export GH_REPO=own/x; D=a; mapfile -c1 -C export arr || { probe; cd "$D"; }')
check(
    "t530: mapfile -C failure arm propagates voided GH_REPO and D",
    (
        [e.get("GH_REPO") for n, e, _ in _t530_fail_r if n == "probe"],
        end_state('export GH_REPO=own/x; D=a; mapfile -c1 -C export arr || { probe; cd "$D"; }'),
    ),
    (["$"], (BASE, True)),
)
_t530_loop_r, _ = _walk_env("export GH_REPO=own/x; for i in 1 2; do probe; mapfile -c1 -C export arr; done")
check(
    "t530: mapfile -C inside for loop voids GH_REPO at loop entry",
    [e.get("GH_REPO") for n, e, _ in _t530_loop_r if n == "probe"],
    ["$"],
)
check(
    "t530: mapfile -C inside for loop voids tracked V at loop entry",
    git_recs("V=status; for i in 1 2; do git $V --hard; mapfile -c1 -C export arr; done"),
    [{"V": None, "i": None}],
)
from shell_state import expand_vars as _t530_expand_vars
_t530_saved_v = os.environ.get("V")
os.environ["V"] = "status"
try:
    _t530_env_v = []
    walk(
        "for i in 1 2; do git $V --hard; mapfile -c1 -C export arr; done",
        0,
        State(BASE, payload_cwd=BASE),
        Ctx(),
        lambda a, s, _c: _t530_env_v.append((dict(s.vars), _t530_expand_vars("$V", s)))
        if tuple(a) == ("git", "$V", "--hard")
        else None,
    )
    check(
        "t530: mapfile -C inside for loop masks env-only V via is_eval_like",
        _t530_env_v,
        [({"i": None, "V": None}, "$V")],
    )
finally:
    if _t530_saved_v is None:
        del os.environ["V"]
    else:
        os.environ["V"] = _t530_saved_v
_t530_non_cb = (
    "mapfile -dC arr",
    "mapfile -d C arr",
    "mapfile -d -C arr",
    "mapfile -d '' arr",
    "mapfile -d ' ' arr",
    "mapfile arr -C export",
    "mapfile -- -C arr",
    "mapfile -c1 -t arr",
    "readarray -n 5 arr",
    "env mapfile -c1 -C export arr",
)
check(
    "t530: non-callback mapfile/readarray forms preserve D and GH_REPO",
    [
        (
            _walk_env(f"D=a; export GH_REPO=own/x; {c}")[1].env.get("GH_REPO"),
            _walk_env(f"D=a; export GH_REPO=own/x; {c}")[1].vars.get("D"),
            end_state(f'D=a; {c}; cd "$D"'),
        )
        for c in _t530_non_cb
    ],
    [("own/x", "a", (START + "/a", False))] * len(_t530_non_cb),
)
_t530_r2_resolved = (
    'N=5; mapfile -c"$N" arr',
    'N=5; mapfile -n "$N" arr',
    'ARR=myarr; mapfile -t "$ARR"',
)
check(
    "t530-r2: resolved mapfile value-slot and operand vars preserve D and GH_REPO",
    [
        (
            _walk_env(f"D=a; export GH_REPO=own/x; {c}")[1].env.get("GH_REPO"),
            _walk_env(f"D=a; export GH_REPO=own/x; {c}")[1].vars.get("D"),
            end_state(f'D=a; {c}; cd "$D"'),
        )
        for c in _t530_r2_resolved
    ],
    [("own/x", "a", (START + "/a", False))] * len(_t530_r2_resolved),
)
_t530_r2_val_cases = (
    'N="1 -C eval"; D=a; mapfile -n $N arr; cd "$D"',
    'N="1 -C eval"; D=a; mapfile -n$N arr; cd "$D"',
    'D=a; mapfile -n "$N" arr; cd "$D"',
    'D=a; mapfile -c"$N" arr; cd "$D"',
)
check(
    "t530-r2: value-slot IFS split and unresolved $ void tracked D",
    [end_state(c) for c in _t530_r2_val_cases],
    [(BASE, True)] * len(_t530_r2_val_cases),
)
_t530_r2_operand_cases = (
    'D=a; mapfile "$F" export arr; cd "$D"',
    'D=a; mapfile -t "$ARR"; cd "$D"',
)
check(
    "t530-r2: unresolvable pre--- operand voids tracked D",
    [end_state(c) for c in _t530_r2_operand_cases],
    [(BASE, True)] * len(_t530_r2_operand_cases),
)
_t530_r2_loop_gh = (
    'export GH_REPO=own/x; OPT=-C; for i in 1 2; do probe; mapfile "$OPT" export arr; done',
    'export GH_REPO=own/x; OPT="-c1 -C"; for i in 1 2; do probe; mapfile $OPT export arr; done',
)
check(
    "t530-r2: variable-held mapfile option inside for loop voids GH_REPO",
    [
        [e.get("GH_REPO") for n, e, _ in _walk_env(c)[0] if n == "probe"]
        for c in _t530_r2_loop_gh
    ],
    [["$"]] * len(_t530_r2_loop_gh),
)
check(
    "t530-r2: variable-held mapfile option inside for loop voids tracked V",
    git_recs('V=status; OPT=-C; for i in 1 2; do git $V --hard; mapfile "$OPT" export arr; done'),
    [{"V": None, "OPT": None, "i": None}],
)
_t530_r2_saved_v = os.environ.get("V")
os.environ["V"] = "status"
try:
    _t530_r2_env_v = []
    walk(
        'for i in 1 2; do git $V --hard; mapfile "$OPT" export arr; done',
        0,
        State(BASE, payload_cwd=BASE),
        Ctx(),
        lambda a, s, _c: _t530_r2_env_v.append((dict(s.vars), _t530_expand_vars("$V", s)))
        if tuple(a) == ("git", "$V", "--hard")
        else None,
    )
    check(
        "t530-r2: variable-held mapfile option inside for loop masks env-only V",
        _t530_r2_env_v,
        [({"i": None, "OPT": None, "V": None}, "$V")],
    )
finally:
    if _t530_r2_saved_v is None:
        del os.environ["V"]
    else:
        os.environ["V"] = _t530_r2_saved_v
_t530_r2_saved_d = os.environ.get("D")
os.environ["D"] = "a"
try:
    _t530_r2_env_d = (
        end_state('mapfile "$OPT" D; cd "$D"'),
        end_state('mapfile "$OPT" export D; cd "$D"'),
        end_state('ARR=D; D=a; mapfile -t "$ARR"; cd "$D"'),
    )
    check(
        "t530-r2: unresolvable mapfile option masks env-only array D and resolved array name",
        _t530_r2_env_d,
        ((BASE, True), (BASE, True), (BASE, True)),
    )
finally:
    if _t530_r2_saved_d is None:
        del os.environ["D"]
    else:
        os.environ["D"] = _t530_r2_saved_d
if _t662_slr is not None:
    _t530_r2_saved_opt = os.environ.get("OPT")
    os.environ["OPT"] = "-d"
    try:
        check(
            "t530-r2: scan_loop_rebinds probe ignores os.environ when parsing mapfile options",
            sorted(_t662_slr(
                _t662_to('mapfile "$OPT" V; echo "$V"')[0], {"OPT"},
                track_vars=_t662_tv, var_ref_re=_t662_vr,
                builtin_runners=_t662_br, state_factory=State,
                is_eval_like=_t662_iel,
            )),
            [],
        )
    finally:
        if _t530_r2_saved_opt is None:
            del os.environ["OPT"]
        else:
            os.environ["OPT"] = _t530_r2_saved_opt
check(
    "t530: re-assignment after mapfile -C is still tracked",
    end_state('D=a; mapfile -c1 -C export arr; D=b; cd "$D"'),
    (START + "/b", False),
)

# Carried low #1087 #1 / #1089 #1: immediate-close case discriminates S/F on funcdef and ||.
check(
    "t1087-low1: immediate-close case discriminates S/F on funcdef and ||",
    (
        cwds_of("x", "cd a; case x in esac || cd b; x"),
        cwds_of("x", "cd missing && f() case x in esac || x"),
        cwds_of("x", "cd a && f() case x in esac || cd b; x"),
    ),
    (
        [BASE + "/a", BASE + "/a/b"],
        [BASE, BASE + "/missing"],
        [BASE + "/a", BASE + "/a/b"],
    ),
)

# Carried low #1087 #3: multi-line case inside loop.
check(
    "t1087-low3: multi-line case inside loop nulls V on arm rebind",
    git_recs("V=status; for i in 1 2; do case $x in\n  a) V=status;;\nesac; git $V --hard; V=reset; done"),
    [{"V": None, "i": None}, {"V": "status", "i": None}],
)
check(
    "t1087-low3: multi-line case inside loop with unconditional V=status before git allows status",
    git_recs("V=reset; for i in 1 2; do case $x in\n  a) V=log;;\nesac; V=status; git $V --hard; V=reset; done"),
    [{"V": "status", "i": None}],
)

# TASK-605: shared State.judgment_key(argv, *extra).
_t605_a = State(BASE, {"GH_REPO": "a/b", "GIT_DIR": "/r"}, payload_cwd=BASE)
_t605_a.vars = {"A": "1", "B": "2"}
_t605_b = State(BASE, {"GIT_DIR": "/r", "GH_REPO": "a/b"}, payload_cwd=BASE)
_t605_b.vars = {"B": "2", "A": "1"}
check(
    "t605: judgment_key equal across env and vars insertion order",
    _t605_a.judgment_key(["git", "status"]),
    _t605_b.judgment_key(["git", "status"]),
)

_t605_base = State(BASE, {"GH_REPO": "a/b", "GIT_DIR": "/r"}, payload_cwd=BASE)
_t605_base.vars = {"V": "reset"}
_t605_base_key = _t605_base.judgment_key(["git", "status"])
_t605_cwd = _t605_base.copy()
_t605_cwd.cwd = START
_t605_unk = _t605_base.copy()
_t605_unk.unknown = True
_t605_env = _t605_base.copy()
_t605_env.env["GH_REPO"] = "c/d"
_t605_vars = _t605_base.copy()
_t605_vars.vars["V"] = "log"
_t605_vd = _t605_base.copy()
_t605_vd.vars_disabled = True
_t605_wt_a = _t605_base.judgment_key(["git", "status"], frozenset({"wt-a"}))
_t605_wt_b = _t605_base.judgment_key(["git", "status"], frozenset({"wt-b"}))
check(
    "t605: judgment_key distinguishes every component and appends extra",
    (
        len(_t605_base_key),
        _t605_base.judgment_key(["git", "reset"]) != _t605_base_key,
        _t605_cwd.judgment_key(["git", "status"]) != _t605_base_key,
        _t605_unk.judgment_key(["git", "status"]) != _t605_base_key,
        _t605_env.judgment_key(["git", "status"]) != _t605_base_key,
        _t605_vars.judgment_key(["git", "status"]) != _t605_base_key,
        _t605_vd.judgment_key(["git", "status"]) != _t605_base_key,
        _t605_wt_a != _t605_base_key,
        _t605_wt_b != _t605_base_key,
        _t605_wt_a != _t605_wt_b,
        _t605_wt_a[-1] == frozenset({"wt-a"}),
    ),
    (6, True, True, True, True, True, True, True, True, True, True),
)

print("---")
if failures:
    print(f"{failures} shell-state case(s) failed")
    sys.exit(1)
print("all shell-state cases passed")
PYEOF
exit $?
