"""Judge one Bash command for discard-guard.sh.

Walks the command text in execution order via `shell_state.walk`; each simple
`git` command the walk reaches is judged for a form that can discard
uncommitted work or move a branch (`reset --hard|--merge`, a worktree-touching
`restore`, `clean` without a dry run, `checkout` with `--`, `.`/`:/`, two or more
positionals, `--pathspec-from-file`, `--ours/--theirs`, a single existing non-commit
path, `-f` or `-p`,
`switch --discard-changes|-f`). A hit in a repo that is not excused is the
result: one reason line on stdout, the first hit only.

Excused (nothing printed):
  - the effective dir's git common dir lies under a temp root (the common dir
    decides: a linked worktree under /tmp of a repo elsewhere is not excused);
  - the delegation step-0 heal: `reset --hard` (only that form) in a linked
    worktree whose branch matches `SYG_WORKTREE_BRANCH_RE` (default
    `^worktree-agent-`) and whose `git status --porcelain
    --untracked-files=all` is empty; or, when the raw command carries the
    delegation skill's shipped step-0 literal `WT=<abs path>` assignment AND
    the block's identity-gate line (`{ [ -n "$WT_REAL" ] && [ "$(pwd -P)" =
    "$WT_REAL" ]; }`) in the quote-stripped text before the judged `reset
    --hard`, the same conditions checked at the WT path (fail closed: a
    non-literal value, a second distinct WT value, a different repo, a dirty
    tree, a wrong branch, a missing/inert/post-reset gate or a failing git
    call keeps the ask — the gate boxes the reset inside the WT tree by
    construction);
  - a path-scoped `checkout <ref> -- <paths>` or `restore` whose every path
    word is a literal (no `$`, backtick, glob or quote) and whose
    `git status --porcelain --untracked-files=all [--ignored=matching for a
    non-HEAD/index source] -- <paths>` is empty at hook time (nothing
    staged, unstaged, untracked or — for a ref source — ignored under the
    paths). A dirty named path, a
    directory pathspec holding one, a variable path word, a
    `--pathspec-from-file` form or a failing git call keeps the ask;
    branch-moving and single-positional forms are untouched;
  - an effective dir that is not a git repo. An unresolvable `cd`/`-C` target
    (or an unknown shell state) is judged in the payload cwd's repo instead.

Imported (not piped) by `discard-guard.sh` so CPython caches its bytecode.
Runs on import; any exception prints nothing and exits 0.

Contract:
  - input: command text on fd 3; env `CWD` (the payload cwd) and `DG_SESSION`
    (the payload session id, "" when absent).
  - output: at most one line, the reason text; nothing otherwise.
"""

import os
import posixpath
import re
import subprocess
import sys
import tempfile

import commit_diff
import scratch_roots
from shell_quotes import (
    QUOTED_SPAN,
    strip_heredoc_bodies,
    strip_quoted_indexed,
    strip_redirections,
    unwrap_runners,
)
from shell_state import (
    State,
    apply_dir_builtin,
    expand_home,
    expand_vars,
    unresolvable_cd_target,
    walk,
)

DEFAULT_BRANCH_RE = "^worktree-agent-"
LABEL_MAX = 160
_INFO = {}  # per process: several worlds may ask for the same dir

# A literal word: no variable, command substitution, glob or quote character.
_LITERAL_BAD = re.compile(r"[$`*?\[\"']")

# The delegation block's identity gate, as it reads in the quote-stripped view
# (`strip_quoted_indexed` collapses each quoted span — `"$WT_REAL"`, the
# `$(pwd -P)` double-quoted region — into one QUOTED_SPAN placeholder), so the
# gate the shipped block carries is matched structurally: exact token order,
# whitespace-tolerant, nothing else. A gate inside quotes is gone from the view
# and can never match, which is the point: inert text is no protection.
_STEP0_GATE_VIEW = re.compile(
    r"\{\s*\[\s*-n\s+" + re.escape(QUOTED_SPAN) + r"\s*\]\s*&&\s*\[\s*"
    + re.escape(QUOTED_SPAN) + r"\s*=\s*" + re.escape(QUOTED_SPAN) + r"\s*\]\s*;\s*\}"
)
# The judged reset, in the same view: the word `reset` followed by `--hard`.
_RESET_HARD_VIEW = re.compile(r"(?<![\w.-])reset\s+--hard(?![\w-])")


class Context:
    def __init__(self):
        self.visited = set()
        self.subst_states = set()
        self.judged = set()
        self.leftovers = []
        self.leftover_mode = False


def _bundle_has(word, ch, value_short=""):
    """True when `word` is a short-flag bundle (`-fd`) holding `ch`; the attached value after a `value_short` flag is not scanned."""
    if not (len(word) > 1 and word[0] == "-" and word[1] != "-"):
        return False
    for c in word[1:]:
        if c == ch:
            return True
        if c in value_short:
            return False
    return False


def _split_flags(rest, value_long=(), value_short=""):
    """(flags, positional, after_dashdash) of git words. A long flag in
    `value_long` and a short flag in `value_short` (last in its bundle) consume
    the next word."""
    flags, positional, after = [], [], []
    i, dashdash = 0, False
    while i < len(rest):
        w = rest[i]
        i += 1
        if dashdash:
            after.append(w)
        elif w == "--":
            dashdash = True
        elif w in value_long:
            flags.append(w)
            i += 1
        elif w.startswith("-") and len(w) > 1:
            flags.append(w)
            if w[1] != "-" and w[-1] in value_short:
                i += 1
        else:
            positional.append(w)
    return flags, positional, after


def _checkout(rest):
    """(form, word) for git `checkout rest`: form "checkout" (always asks),
    "checkout-single" (one positional, `word`, judged against the repo), or None."""
    flags, positional, after = _split_flags(
        rest, ("--orphan", "--conflict", "--pathspec-from-file"), "bB"
    )
    if after:
        return "checkout", None
    for f in flags:
        if f in ("--force", "--patch", "--ours", "--theirs", "--pathspec-from-file"):
            return "checkout", None
        if f.startswith("--pathspec-from-file="):
            return "checkout", None
        if _bundle_has(f, "f", "bB") or _bundle_has(f, "p", "bB"):
            return "checkout", None
    if positional and positional[0] in (".", ":/"):
        return "checkout", None
    if len(positional) >= 2:
        return "checkout", None
    if len(positional) == 1:
        return "checkout-single", positional[0]
    return None, None


def destructive(subcmd, rest):
    """The form name when git `subcmd rest` can discard work, else None."""
    if subcmd == "reset":
        flags, _, _ = _split_flags(rest)
        if "--hard" in flags:
            return "reset-hard"
        if "--merge" in flags:
            return "reset-merge"
        return None
    if subcmd == "restore":
        flags, _, _ = _split_flags(rest, ("--source", "--pathspec-from-file"), "s")
        staged = any(f == "--staged" or _bundle_has(f, "S", "s") for f in flags)
        worktree = any(f == "--worktree" or _bundle_has(f, "W", "s") for f in flags)
        if not staged or worktree:
            return "restore"
        return None
    if subcmd == "clean":
        flags, _, _ = _split_flags(rest, ("-e", "--exclude"), "e")
        if any(f == "--dry-run" or _bundle_has(f, "n", "e") for f in flags):
            return None
        return "clean"
    if subcmd == "checkout":
        return _checkout(rest)[0]
    if subcmd == "switch":
        flags, _, _ = _split_flags(rest, ("--conflict",), "cC")
        if any(f in ("--discard-changes", "--force") or _bundle_has(f, "f", "cC") for f in flags):
            return "switch"
        return None
    return None


def git_info(d):
    """(toplevel, common git dir, git dir), all absolute, of the repo at `d`, or None."""
    if d not in _INFO:
        _INFO[d] = _read_info(d)
    return _INFO[d]


def _git_env():
    return {k: v for k, v in os.environ.items() if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE")}


def _read_info(d):
    if not d or not posixpath.isdir(d):
        return None
    try:
        r = subprocess.run(
            [
                "git", "-C", d, "rev-parse", "--path-format=absolute",
                "--show-toplevel", "--git-common-dir", "--git-dir",
            ],
            capture_output=True,
            env=_git_env(),
            timeout=5,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0:
        return None
    lines = r.stdout.decode("utf-8", "replace").splitlines()
    if len(lines) != 3 or not all(x.startswith("/") for x in lines):
        return None
    return lines[0], lines[1], lines[2]


def _git_out(d, *args):
    """stdout (stripped of one trailing newline) of `git -C d args`, or None on failure."""
    try:
        r = subprocess.run(["git", "-C", d, *args], capture_output=True, env=_git_env(), timeout=10)
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0:
        return None
    return r.stdout.decode("utf-8", "replace")


def temp_roots(session_id):
    override = os.environ.get("SYG_DISCARD_TEMP_ROOTS_OVERRIDE")
    if override is not None:
        return [os.path.realpath(x) for x in override.split("\n") if x.strip()], False
    roots = [os.path.realpath(tempfile.gettempdir()), os.path.realpath("/tmp")]
    extra, _ = scratch_roots.session_roots(
        os.environ.get("CLAUDE_JOB_DIR", ""), session_id, os.environ.get("SYG_SCRATCH_ROOT", ""), True
    )
    return roots + list(extra), True


def under_temp(common, session_id):
    real = os.path.realpath(common)
    roots, check_harness = temp_roots(session_id)
    for root in roots:
        r = root.rstrip("/")
        if r and (real == r or real.startswith(r + "/")):
            return True
    return check_harness and scratch_roots.harness_scratchpad_root_ok(real)


def step0_heal(form, eff_dir, info):
    """True for a `reset --hard` in a clean linked worktree on an agent branch."""
    if form != "reset-hard":
        return False
    _, common, gitdir = info
    if os.path.realpath(common) == os.path.realpath(gitdir):
        return False
    pattern = os.environ.get("SYG_WORKTREE_BRANCH_RE") or DEFAULT_BRANCH_RE
    try:
        rx = re.compile(pattern)
    except re.error:
        return False
    branch = _git_out(eff_dir, "branch", "--show-current")
    if branch is None or not rx.search(branch.strip()):
        return False
    status = _git_out(eff_dir, "status", "--porcelain", "--untracked-files=all")
    return status is not None and status == ""


def _wt_literal(raw):
    """The literal absolute path of the skill's `WT=<path>` step-0 assignment in
    the raw command text, or None when there is none (or refuse the allowance:
    an unterminated quote, a double-quoted value, more than one distinct WT
    value, a relative path, or a non-literal value)."""
    vals = set()
    for m in re.finditer(r"(?:^|[\s;&|()])WT=(.*)", raw):
        v = m.group(1)
        if v.startswith("'"):
            end = v.find("'", 1)
            if end <= 0:
                return None
            vals.add(v[1:end])
        elif v.startswith('"'):
            return None
        else:
            vals.add(re.split(r"[\s;&|()<>]", v, 1)[0])
    if len(vals) != 1:
        return None
    wt = vals.pop()
    if not wt.startswith("/") or _LITERAL_BAD.search(wt):
        return None
    return wt


def _gate_boxes_reset(raw):
    """True when the raw command text, with quote regions collapsed, carries
    the delegation block's identity gate (`{ [ -n "$WT_REAL" ] && [ "$(pwd
    -P)" = "$WT_REAL" ]; }`) BEFORE the reset --hard occurrence: the gate line
    aborts the block unless `pwd -P` equals the WT realpath, so a raw text
    carrying it boxes the reset inside the WT tree by construction. Fail
    closed: no stripped view, no gate match, no reset-hard match, or the gate
    at or after the reset each refuse the allowance."""
    res = strip_quoted_indexed(strip_heredoc_bodies(raw))
    if res is None:
        return False
    view = res[0]
    gate = _STEP0_GATE_VIEW.search(view)
    if gate is None:
        return False
    reset = _RESET_HARD_VIEW.search(view)
    return reset is not None and gate.start() < reset.start()


def wt_literal_allowance(raw, form, info):
    """True when the raw command carries the delegation skill's shipped step-0
    literal `WT=<abs path>` assignment naming a clean linked worktree on an
    agent branch of the repo being judged, AND the block's identity gate
    (`{ [ -n "$WT_REAL" ] && [ "$(pwd -P)" = "$WT_REAL" ]; }`) appears in the
    quote-stripped text before the judged reset --hard: the gate line makes
    the block abort unless `pwd -P` equals the WT realpath, so the reset is
    boxed inside the WT tree by construction and the owner prompt for the
    sanctioned shape is dropped. A raw text without the gate (or with it
    inert, inside quotes, or after the reset) keeps the ask."""
    if form != "reset-hard" or not raw:
        return False
    wt = _wt_literal(raw)
    if wt is None:
        return False
    if not _gate_boxes_reset(raw):
        return False
    wt_info = git_info(wt)
    if wt_info is None:
        return False
    if os.path.realpath(wt_info[1]) != os.path.realpath(info[1]):
        return False
    return step0_heal("reset-hard", wt, wt_info)


def _paths_of(form, rest):
    """The pathspec words of a path-scoped `checkout`/`restore`, or None when
    the form has no literal path words to check (`--`-less checkout positionals
    may name a branch, and `--pathspec-from-file` names no words here)."""
    if any(w.startswith("--pathspec-from-file") for w in rest):
        return None
    if form == "checkout":
        _, _, after = _split_flags(rest, ("--orphan", "--conflict", "--pathspec-from-file"), "bB")
        return after or None
    if form == "restore":
        _, positional, after = _split_flags(rest, ("--source", "--pathspec-from-file"), "s")
        return (positional + after) or None
    return None


def _checkout_source(rest):
    """The source-ref positional of a path-scoped `checkout <ref> -- <paths>`
    (the first positional; `_paths_of` already splits the flags), or None when
    the form names none (`checkout -- <paths>`: source HEAD/index)."""
    _, positional, _ = _split_flags(rest, ("--orphan", "--conflict", "--pathspec-from-file"), "bB")
    return positional[0] if positional else None


def _restore_source(rest):
    """The `--source=<ref>` / `--source <ref>` / `-s<ref>` value of a
    `restore`, or None when unnamed (bare `restore`: source index)."""
    i = 0
    while i < len(rest):
        w = rest[i]
        i += 1
        if w == "--":
            break
        if w.startswith("--source="):
            return w[len("--source="):]
        if w == "--source":
            return rest[i] if i < len(rest) else None
        if w.startswith("-") and len(w) > 1 and w[1] != "-":
            j = 1
            while j < len(w):
                if w[j] == "s":
                    attached = w[j + 1:]
                    if attached:
                        return attached
                    return rest[i] if i < len(rest) else None
                j += 1
    return None


def _source_is_head_or_index(form, rest):
    """True when the checkout/restore source is HEAD or the index: the bare
    forms, a literal `HEAD` or `@`, or no source named at all. Anything else
    (a branch, a sha, `HEAD~1`) is a ref whose tracked paths may overwrite
    ignored worktree files plain porcelain never shows."""
    src = _checkout_source(rest) if form == "checkout" else _restore_source(rest) if form == "restore" else None
    return src is None or src in ("HEAD", "@")


def paths_clean(eff_dir, rest, form):
    """True when every literal path word of a path-scoped checkout/restore is
    clean against HEAD and the index at hook time (empty porcelain). A
    non-literal path word or a failing git call is not clean (fail closed).
    Config-independent: `--untracked-files=all` so `status.showUntrackedFiles=no`
    cannot hide untracked files, plus `--ignored=matching` when the source is
    a ref other than HEAD or the index — such a ref can overwrite an ignored
    worktree file plain porcelain never shows (an accepted over-ask: ignored
    files under paths the ref would not touch ask too)."""
    paths = _paths_of(form, rest)
    if paths is None:
        return False
    if any(_LITERAL_BAD.search(w) for w in paths):
        return False
    args = ["status", "--porcelain", "--untracked-files=all"]
    if not _source_is_head_or_index(form, rest):
        args.append("--ignored=matching")
    status = _git_out(eff_dir, *args, "--", *paths)
    return status is not None and status == ""


def _single_is_path(eff_dir, word):
    """True when the lone checkout word names an existing path that is not a commit."""
    if "$" in word or "`" in word:
        return False
    if not os.path.lexists(posixpath.join(eff_dir, word)):
        return False
    return _git_out(eff_dir, "rev-parse", "--verify", "--quiet", word + "^{commit}") is None


def judge_git(unwrapped, state, payload_cwd, session_id, raw=""):
    """The reason text for a hit, else None. `raw` is the full command text the
    walk reached this git occurrence in (the step-0 WT-literal allowance scans
    it; the judged words alone cannot carry the block's `WT=` assignment)."""
    args = strip_redirections(unwrapped[1:])
    base = payload_cwd if state.unknown else state.cwd
    eff_dir, subcmd, rest = commit_diff.parse_git(args, base)
    if subcmd is None:
        return None
    form = destructive(subcmd, rest)
    if form is None:
        return None
    eff_dir = expand_home(expand_vars(eff_dir, state))
    if unresolvable_cd_target(eff_dir):
        eff_dir = payload_cwd
    info = git_info(eff_dir)
    if info is None:
        return None
    if form == "checkout-single" and not _single_is_path(eff_dir, _checkout(rest)[1]):
        return None
    if under_temp(info[1], session_id):
        return None
    if step0_heal(form, eff_dir, info):
        return None
    if wt_literal_allowance(raw, form, info):
        return None
    if paths_clean(eff_dir, rest, form):
        return None
    words = " ".join(["git"] + args)
    if len(words) > LABEL_MAX:
        words = words[:LABEL_MAX]
    return (
        f"DISCARD GUARD — '{words}' can discard uncommitted work or move a branch in {info[0]}. "
        "Ask the owner before git reset/restore/clean/checkout of paths. "
        "If the owner already said yes, approve the prompt. "
        "Unstage-only (restore --staged) and reset --soft/--mixed pass; "
        "so do temp-dir fixture repos and the delegation step-0 heal. "
        "Off switch: SYG_DISABLE=discard."
    )


def _main():
    cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
    payload_cwd = os.environ.get("CWD", "")
    session_id = os.environ.get("DG_SESSION", "")

    if strip_quoted_indexed(strip_heredoc_bodies(cmd)) is None:  # unbalanced quotes: fail open
        sys.exit(0)

    def run_command(argv, state, ctx):
        unwrapped, _ = unwrap_runners(argv)
        if not unwrapped:
            return
        if apply_dir_builtin(argv, state):
            if any("$" in a or "`" in a for a in argv):
                ctx.subst_states.add(state.snapshot())
            return
        ctx.subst_states.add(state.snapshot())
        name = unwrapped[0].rsplit("/", 1)[-1].lower()
        if name != "git":
            return
        wkey = (tuple(argv), state.cwd, state.unknown, tuple(sorted(state.env.items())))
        if ctx.leftover_mode:
            if any(k[0] == tuple(argv) for k in ctx.judged):
                return
        else:
            ctx.judged.add(wkey)
        reason = judge_git(unwrapped, state, payload_cwd, session_id, cmd)
        if reason is not None:
            print(reason)
            sys.exit(0)

    ctx = Context()
    walk(cmd, 0, State(payload_cwd, payload_cwd=payload_cwd), ctx, run_command)

    ctx.leftover_mode = True
    states = sorted(ctx.subst_states or ctx.visited)
    done = set()
    while ctx.leftovers:
        span, depth = ctx.leftovers.pop(0)
        if (span, depth) in done:
            continue
        done.add((span, depth))
        for cwd, env in states:
            walk(span, depth, State(cwd, dict(env), payload_cwd), ctx, run_command)


try:
    _main()
except Exception:
    sys.exit(0)
