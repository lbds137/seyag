"""Judge one Bash command for push-tree-guard.sh.

Walks the command text in execution order via `shell_state.walk`. Each simple
`git` or `gh` command the walk reaches is one occurrence, and the walker
reaches an occurrence once per possible shell state ("world"). Those world
calls come back to back, so consecutive calls with an identical argv form one
occurrence. An occurrence resolves to one event:
  ("commit", <dir> | None, "git commit")   a `git commit` (None: unknown tree)
  ("push",   <dir>, "git push" | "gh pr create")
                                           a push that is tree-dependent
Worlds that agree on the directory collapse to one event. Worlds that disagree
make the occurrence ambiguous: a commit becomes an unknown-tree commit, and a
push is dropped. A push whose toplevel differs from the payload cwd's is named
by the command itself and is not a hit, unless an earlier commit of the same
command ran in another tree.

The events are judged against the session's stored state: line 1 is the last
commit's toplevel; each following line is one acknowledged pair
`<commit_top>\t<push_top>`, at most MAX_ACKS kept, newest last. A state file
whose second line has no tab (the older format) reads as commit only.

Imported (not piped) by `push-tree-guard.sh` so CPython caches its bytecode.
Runs on import; an exception propagates to the importing check module.

Contract:
  - input: command text on fd 3; env `CWD` (the payload cwd) and `PT_STATE`
    (the state file path, the caller's key already validated).
  - output: at most one line, the first hit; nothing otherwise.
"""

import os
import posixpath
import re
import subprocess
import sys
import tempfile
import time

import commit_diff
from runner_wrap import cmd_prefix, unwrap_past_env
from shell_quotes import (
    strip_redirections,
)
from shell_state import (
    State,
    apply_dir_builtin,
    effective_state,
    expand_home,
    expand_judged_word,
    expand_vars,
    unresolvable_cd_target,
    walk,
)

PRUNE_AGE = 7 * 86400
MAX_ACKS = 8
HEAD_SHAPED = re.compile(r"^(HEAD|@)([~^@].*)?$")
REFLESS_FLAGS = frozenset(("--all", "--branches", "--mirror", "--tags", "--delete", "-d"))
VALUE_OPTS = frozenset(("-o", "--push-option", "--repo", "--receive-pack", "--exec"))
DRY_RUN = frozenset(("-n", "--dry-run"))

_TOPS = {}  # per process: up to MAX_WORLDS worlds may ask for the same cwd


class Context:
    def __init__(self):
        self.groups = []  # one list of per-world candidate events per occurrence
        self.last_key = None
        # Populated by walk() (shell_state.py) and must exist for it; push_tree
        # no longer reads it (replay walks anchor states only).
        self.visited = set()
        self.deferral_states = {}
        self.leftovers = []


def top_info(d):
    """(toplevel, common git dir) of the worktree at `d`, or None."""
    if d not in _TOPS:
        _TOPS[d] = _read_top(d)
    return _TOPS[d]


def _read_top(d):
    if not d or not posixpath.isdir(d):
        return None
    env = {k: v for k, v in os.environ.items() if k not in commit_diff.REPO_ENV}
    try:
        r = subprocess.run(
            [
                "git", "-C", d, "rev-parse", "--path-format=absolute",
                "--show-toplevel", "--git-common-dir",
            ],
            capture_output=True,
            env=env,
            timeout=5,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0:
        return None
    lines = r.stdout.decode("utf-8", "replace").splitlines()
    if len(lines) != 2 or not all(x.startswith("/") for x in lines):
        return None
    return lines[0], lines[1]


def push_tree_dependent(rest):
    """True when a `git push` with these words publishes the HEAD of its tree.
    The words arrive already expanded: each `$`-word was resolved to one word
    from the walk state, or dropped (TASK-603)."""
    if any(w in DRY_RUN for w in rest):
        return False
    flags, positional = set(), []
    dashdash = False
    i = 0
    while i < len(rest):
        w = rest[i]
        i += 1
        if dashdash:
            positional.append(w)
        elif w == "--":
            dashdash = True
        elif w in VALUE_OPTS:
            i += 1
        elif w.startswith("-"):
            flags.add(w)
        else:
            positional.append(w)
    refspecs = positional[1:]
    for r in refspecs:
        src = r[1:] if r.startswith("+") else r
        if HEAD_SHAPED.match(src.split(":", 1)[0]):
            return True
    if refspecs:
        return False
    return not (flags & REFLESS_FLAGS)


def judge_git(unwrapped, state, payload_cwd, repointed=False):
    base = payload_cwd if state.unknown else state.cwd
    args = strip_redirections(unwrapped[1:])
    eff_dir, subcmd, rest = commit_diff.parse_git(args, base)
    global_args = args[: len(args) - len(rest) - 1] if subcmd is not None else args
    repointed = repointed or commit_diff.global_repoints(global_args)
    # A `$`-word is judged as the one word the walk resolves it to, never split;
    # unresolvable or IFS-bearing, it drops out (shell_state.expand_judged_word,
    # TASK-603). A push that loses its refspec that way judges refless.
    rest = [r for w in rest if (r := expand_judged_word(w, state)) is not None]
    eff_dir = expand_home(expand_vars(eff_dir, state))
    unresolvable = unresolvable_cd_target(eff_dir)
    if subcmd == "commit" and "--dry-run" not in rest:
        if state.unknown or unresolvable or repointed:
            return ("commit", None, "git commit")
        return ("commit", eff_dir, "git commit")
    if subcmd == "push" and not state.unknown and not unresolvable and not repointed:
        if push_tree_dependent(rest):
            return ("push", eff_dir, "git push")
    return None


def judge_gh(unwrapped, state):
    if state.unknown or unwrapped[1:3] != ["pr", "create"]:
        return None
    for w in unwrapped[3:]:
        if w in ("--head", "-H") or w.startswith("--head=") or w.startswith("-H"):
            return None
    return ("push", state.cwd, "gh pr create")


def _main():
    cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
    payload_cwd = os.environ.get("CWD", "")
    state_path = os.environ.get("PT_STATE", "")

    def run_command(argv, state, ctx):
        # Propagate exported REPO_ENV keys (e.g. GIT_COMMON_DIR) before early
        # exits so deferred heredoc openers snapshot them into deferral_states.
        for k in commit_diff.REPO_ENV:
            if k in state.vars:
                state.env[k] = state.vars[k] or ""
        # A call whose argv differs from the previous call's starts a new
        # occurrence; identical consecutive calls (git push; git push) stay one
        # occurrence.
        key = tuple(argv)
        if key != ctx.last_key or not ctx.groups:
            ctx.groups.append([])
            ctx.last_key = key
        unwrapped, info = unwrap_past_env(argv)
        if not unwrapped:
            return
        if apply_dir_builtin(argv, state):
            return
        name = unwrapped[0].rsplit("/", 1)[-1].lower()
        if name not in ("git", "gh"):
            return
        eff_state = effective_state(state, info)
        if name == "git":
            prefix = cmd_prefix(argv, unwrapped)
            repointed = any(k in commit_diff.REPO_ENV for k in eff_state.env) or any(
                "=" in w and w.partition("=")[0].rstrip("+") in commit_diff.REPO_ENV for w in prefix
            )
            ev = judge_git(unwrapped, eff_state, payload_cwd, repointed)
        else:
            ev = judge_gh(unwrapped, eff_state)
        if ev is not None:
            ctx.groups[-1].append(ev)

    ctx = Context()
    walk(cmd, 0, State(payload_cwd, payload_cwd=payload_cwd), ctx, run_command)

    done = set()
    while ctx.leftovers:
        span, depth = ctx.leftovers.pop(0)
        if (span, depth) in done:
            continue
        done.add((span, depth))
        anchors = sorted(ctx.deferral_states.get((span, depth), set()))
        if len(anchors) <= 1:
            for cwd, env, unknown in anchors:
                st = State(cwd, dict(env), payload_cwd)
                st.unknown = unknown
                ctx.last_key = None
                walk(span, depth, st, ctx, run_command)
        else:
            # Per-anchor walks split argv-key groups across anchors, so
            # disagreement folds to one unknown-tree commit (the replay-side
            # equivalent of the main walk's grouping); identical slices stay concrete.
            # A push inside a heredoc body after any cd is dropped as ambiguous
            # when the anchor worlds disagree (the documented resolve() push rule
            # showing through; TASK-595's opener-piece anchoring closes it).
            slices = []
            for cwd, env, unknown in anchors:
                start = len(ctx.groups)
                ctx.last_key = None
                st = State(cwd, dict(env), payload_cwd)
                st.unknown = unknown
                walk(span, depth, st, ctx, run_command)
                slices.append(ctx.groups[start:])
                del ctx.groups[start:]
            if slices and all(s == slices[0] for s in slices[1:]):
                ctx.groups.extend(slices[0])
            elif any(e[0] == "commit" for s in slices for g in s for e in g):
                ctx.groups.append([("commit", None, "git commit")])

    if ctx.groups and state_path:
        judge(ctx.groups, state_path, payload_cwd)


def resolve(groups):
    """One event per occurrence, in order: worlds that agree on the directory
    collapse; disagreeing worlds make a commit unknown-tree and drop a push."""
    events = []
    for cands in groups:
        if not cands:
            continue
        dirs = {d for _, d, _ in cands}
        if len(dirs) == 1:
            events.append(cands[0])
        elif cands[0][0] == "commit":
            events.append(("commit", None, cands[0][2]))
    return events


def read_state(path):
    """(commit_top, acks) from the state file; a missing file is ("", []); None
    when the file exists but cannot be read. acks is a list of (commit, push)."""
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            lines = f.read().split("\n")
    except FileNotFoundError:
        return "", []
    except OSError:
        return None
    commit = lines[0].rstrip("\r")
    rest = [ln.rstrip("\r") for ln in lines[1:] if ln]
    if any("\t" not in ln for ln in rest):
        return commit, []
    acks = []
    for ln in rest:
        c, _, p = ln.partition("\t")
        acks.append((c, p))
    return commit, acks[-MAX_ACKS:]


def write_state(path, commit_top, acks):
    d = os.path.dirname(path)
    os.makedirs(d, exist_ok=True)
    cutoff = time.time() - PRUNE_AGE
    try:
        for entry in os.scandir(d):
            try:
                if entry.is_file(follow_symlinks=False) and entry.stat(follow_symlinks=False).st_mtime < cutoff:
                    os.unlink(entry.path)
            except OSError:
                pass
    except OSError:
        pass
    text = commit_top + "\n" + "".join(f"{c}\t{p}\n" for c, p in acks)
    fd, tmp_path = tempfile.mkstemp(prefix=".tmp.", dir=d)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        os.replace(tmp_path, path)
    except BaseException:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def judge(groups, state_path, payload_cwd):
    stored = read_state(state_path)
    if stored is None:
        return
    stored_commit, stored_acks = stored
    acked = set(stored_acks)
    sim = stored_commit
    committed_here = False  # `sim` was set by a commit in this command
    home = top_info(payload_cwd)
    hits = []
    for kind, d, label in resolve(groups):
        if kind == "commit":
            info = top_info(d) if d else None
            sim = info[0] if info else ""
            committed_here = True
            continue
        info = top_info(d)
        if info is None:
            continue
        top, common = info
        if not sim or top == sim or (sim, top) in acked:
            continue
        # A push outside the payload cwd's tree is named by the command itself:
        # the shell did not drift there. Not a hit, and nothing is acknowledged.
        # A command that also made the commit, in another tree, is still judged.
        if not committed_here and (home is None or home[0] != top):
            continue
        cinfo = top_info(sim)
        if cinfo is None or cinfo[1] != common:
            continue
        if not any(h[1] == sim and h[2] == top for h in hits):
            hits.append((label, sim, top))
    if hits:
        # The command will not run: the record stays, the pairs are acknowledged.
        commit = stored_commit
        acks = (list(stored_acks) + [(h[1], h[2]) for h in hits])[-MAX_ACKS:]
    else:
        commit = sim
        acks = list(stored_acks)
    if (commit, acks) == (stored_commit, stored_acks):
        return
    try:
        write_state(state_path, commit, acks)
    except OSError:
        return
    if hits:
        print("\t".join(hits[0]))


# No catch-all around the walk: an error here means the command was not
# judged, and the importing check module lets it reach the runner, which
# blocks for a fail-closed hook and allows otherwise (lib/fail_closed.py).
_main()
