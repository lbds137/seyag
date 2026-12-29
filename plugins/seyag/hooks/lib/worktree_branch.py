"""Judge one Bash command for worktree-branch-guard.sh.

Walks the command text in execution order via `shell_state.walk` and lists each
`git worktree add` under `.claude/worktrees/<x>` (or strictly under an agent root
named by `SYG_WORKTREE_ROOTS`, read from `bin/safe-worktree-clean --print-roots`)
that creates a new local branch (either explicitly via `-b`/`-B`, implicitly
from the directory basename when neither `-b`/`-B`, `-d`/`--detach`, nor
`<commit-ish>` is given and no local branch of that name already exists, or
from a remote's branch when `<commit-ish>` names only a remote-tracking ref, in
which case git ignores `-b`/`-B`).

With `SYG_WORKTREE_STEER=1` it also lists every `git worktree add` (any form)
whose target is not strictly under `<main>/.claude/worktrees/`.

Imported (not piped) by `worktree-branch-guard.sh` so CPython caches its
bytecode. Runs on import; any exception prints nothing and exits 0.

Contract:
  - input: command text on fd 3; env `CWD` (the payload cwd).
  - output: one line per judged add, deduplicated in order:
      `<kind>\\t<branch>\\t<resolved path>`
    where `<kind>` is `explicit`, `implied` or `remote`. A `remote` line always
    has five fields: the fourth is empty when the add is not steered, and the
    fifth is the start point (`<remote>/<name>`, or the literal `<remote>/<name>`
    when several remotes have the name). A steer line (only with
    `SYG_WORKTREE_STEER=1`) appends two fields: `<main checkout>\\t<base>`
    (`<base>` is the start point, else the add's commit-ish, else the literal
    `<base>`); its `<kind>` is `none` and `<branch>` is `-` when no branch is
    judged for that add.
"""

import os
import posixpath
import re
import subprocess
import sys

import commit_diff
from shell_quotes import (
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
from worktree_add import parse_worktree_add


class Context:
    def __init__(self):
        self.hits = []
        self.seen_hits = set()
        self.visited = set()
        self.subst_states = set()
        self.judged = set()
        self.leftovers = []
        self.leftover_mode = False


def has_worktrees_segment(path):
    segs = [s for s in path.split("/") if s]
    return any(
        segs[i] == ".claude" and segs[i + 1] == "worktrees"
        for i in range(len(segs) - 2)
    )


def _git_env():
    return {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}


def _strictly_under(path, root):
    return bool(root) and path.startswith(root.rstrip("/") + "/") and len(path) > len(root.rstrip("/")) + 1


def _either_under(path, root):
    return _strictly_under(path, root) or _strictly_under(
        os.path.realpath(path), os.path.realpath(root)
    )


_ROOTS_CACHE = {}


def agent_roots(eff_dir):
    """Extra agent roots as [(kind, value)], from `safe-worktree-clean --print-roots`.

    Only when `SYG_WORKTREE_ROOTS` is set and non-empty; a failed or slow call
    means no roots (fail open).
    """
    if not os.environ.get("SYG_WORKTREE_ROOTS"):
        return []
    if not eff_dir or not posixpath.isdir(eff_dir):
        return []
    if eff_dir in _ROOTS_CACHE:
        return _ROOTS_CACHE[eff_dir]
    roots = []
    try:
        plugin = posixpath.dirname(posixpath.dirname(posixpath.dirname(os.path.abspath(__file__))))
        r = subprocess.run(
            [posixpath.join(plugin, "bin", "safe-worktree-clean"), "--print-roots", "--repo", eff_dir],
            capture_output=True,
            env=_git_env(),
            timeout=5,
        )
        if r.returncode == 0:
            for line in os.fsdecode(r.stdout).splitlines():
                kind, _, value = line.partition("\t")
                if kind in ("exact", "re") and value:
                    roots.append((kind, value))
    except Exception:
        roots = []
    _ROOTS_CACHE[eff_dir] = roots
    return roots


def under_agent_root(path, eff_dir):
    for kind, value in agent_roots(eff_dir):
        if kind == "exact":
            if _either_under(path, value):
                return True
            continue
        try:
            if re.search(value, path) or re.search(value, os.path.realpath(path)):
                return True
        except re.error:
            continue
    return False


def steer_main(resolved, eff_dir):
    """Main checkout of the repo at eff_dir when the add at `resolved` should be steered.

    None (allow) when the target is strictly under `<main>/.claude/worktrees/`, the
    main checkout lives under the temp dir, or anything cannot be determined.
    """
    if not eff_dir or not posixpath.isdir(eff_dir):
        return None
    try:
        r = subprocess.run(
            ["git", "-C", eff_dir, "rev-parse", "--path-format=absolute", "--git-common-dir"],
            capture_output=True,
            env=_git_env(),
            timeout=5,
        )
        if r.returncode != 0:
            return None
        common = os.fsdecode(r.stdout).strip()
        if not common.startswith("/") or posixpath.basename(common) != ".git":
            return None
        main = posixpath.dirname(common)
        if not main.startswith("/") or main == "/":
            return None
        import tempfile

        if _either_under(main, tempfile.gettempdir()):
            return None
        if _either_under(resolved, posixpath.join(main, ".claude", "worktrees")):
            return None
        return main
    except Exception:
        return None


def local_branch_exists(eff_dir, branch):
    if not eff_dir or not posixpath.isdir(eff_dir):
        return False
    try:
        env = _git_env()
        r = subprocess.run(
            ["git", "-C", eff_dir, "show-ref", "--verify", "-q", f"refs/heads/{branch}"],
            capture_output=True,
            env=env,
            timeout=5,
        )
        return r.returncode == 0
    except Exception:
        return False


def remote_start_point(eff_dir, name):
    """Tracking ref that git would create local branch `name` from, or None.

    git does this for `worktree add [-b X] <path> <name>` when `name` resolves to no commit and a
    remote has it; `-b X` is then ignored. None unless both were observed (fail open). Several
    remotes with the name: git refuses or `checkout.defaultRemote` picks one, and the branch name
    is the same either way, so the result is `<remote>/<name>`.
    Near neighbour: `has_remote_branch` in `hooks/lib/live_checkout.py` (checks
    whether any remote holds `<branch>` without the non-commit/start-point rules).
    """
    if not name or name == "HEAD" or any(c in name for c in "*?[\\"):
        return None
    if not eff_dir or not posixpath.isdir(eff_dir):
        return None
    try:
        known = subprocess.run(
            ["git", "-C", eff_dir, "rev-parse", "--verify", "-q", "--end-of-options", f"{name}^{{commit}}"],
            capture_output=True,
            env=_git_env(),
            timeout=5,
        )
        if known.returncode != 1:
            return None
        found = subprocess.run(
            ["git", "-C", eff_dir, "for-each-ref", "--format=%(refname:lstrip=2)", f"refs/remotes/*/{name}"],
            capture_output=True,
            env=_git_env(),
            timeout=5,
        )
        if found.returncode != 0:
            return None
        refs = os.fsdecode(found.stdout).split()
    except Exception:
        return None
    if not refs:
        return None
    return refs[0] if len(refs) == 1 else f"<remote>/{name}"


def judged_branch(parsed, resolved, eff_dir, state, remote_name):
    """(kind, branch) of the new branch this add creates, or (None, "") when none is judged."""
    if remote_name:
        return "remote", remote_name
    if parsed["new_branch"]:
        branch = expand_home(expand_vars(parsed["new_branch"], state))
        if not branch or unresolvable_cd_target(branch):
            return None, ""
        return "explicit", branch
    if parsed["detach"] or parsed["commitish"] is not None:
        return None, ""
    branch = posixpath.basename(resolved)
    if not branch or local_branch_exists(eff_dir, branch):
        return None, ""
    return "implied", branch


def judge_git(unwrapped, state, ctx, payload_cwd):
    args = strip_redirections(unwrapped[1:])
    base = payload_cwd if state.unknown else state.cwd
    eff_dir, subcmd, rest = commit_diff.parse_git(args, base)
    if not subcmd or subcmd.lower() != "worktree":
        return
    parsed = parse_worktree_add(rest)
    if parsed is None or parsed["path"] is None:
        return

    eff_dir = expand_home(expand_vars(eff_dir, state))
    raw_path = expand_home(expand_vars(parsed["path"], state))
    if (
        not raw_path
        or unresolvable_cd_target(raw_path)
        or (eff_dir and unresolvable_cd_target(eff_dir))
    ):
        return

    if raw_path.startswith("/"):
        resolved = posixpath.normpath(raw_path)
    elif eff_dir:
        resolved = posixpath.normpath(posixpath.join(eff_dir, raw_path))
    else:
        resolved = posixpath.normpath(raw_path)

    in_roots = has_worktrees_segment(resolved) or under_agent_root(resolved, eff_dir)
    main = None
    if os.environ.get("SYG_WORKTREE_STEER") == "1":
        main = steer_main(resolved, eff_dir)
    if not in_roots and main is None:
        return

    remote_name, start = "", None
    if parsed["commitish"] is not None and not parsed["detach"] and not parsed["orphan"]:
        name = expand_vars(parsed["commitish"], state)
        if not unresolvable_cd_target(name):
            start = remote_start_point(eff_dir, name)
        if start:
            remote_name = name

    kind, branch = None, ""
    if in_roots:
        kind, branch = judged_branch(parsed, resolved, eff_dir, state, remote_name)
    if kind is None and main is None:
        return

    if main is not None:
        item = (kind or "none", branch or "-", resolved, main, start or parsed["commitish"] or "<base>")
    elif kind == "remote":
        item = (kind, branch, resolved, "", start)
    else:
        item = (kind, branch, resolved)
    if item not in ctx.seen_hits:
        ctx.seen_hits.add(item)
        ctx.hits.append(item)


def _main():
    cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
    payload_cwd = os.environ.get("CWD", "")

    def run_command(argv, state, ctx):
        unwrapped, _ = unwrap_runners(argv)
        if not unwrapped:
            return
        if apply_dir_builtin(argv, state):
            if any("$" in a or "`" in a for a in argv):
                ctx.subst_states.add(state.snapshot())
            return
        ctx.subst_states.add(state.snapshot())
        raw_name = unwrapped[0]
        name = raw_name.rsplit("/", 1)[-1].lower()
        if name != "git":
            return
        key = (
            tuple(argv),
            state.cwd,
            state.unknown,
            tuple(sorted(state.env.items())),
        )
        if ctx.leftover_mode:
            if key in ctx.judged:
                return
        else:
            ctx.judged.add(key)
        judge_git(unwrapped, state, ctx, payload_cwd)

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

    for item in ctx.hits:
        print("\t".join(item))


try:
    _main()
except Exception:
    sys.exit(0)
