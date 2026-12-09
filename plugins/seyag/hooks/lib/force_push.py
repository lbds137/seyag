"""Judge one Bash command for force-push-guard.sh.

Walks the command text in execution order via `shell_state.walk`, like
push_tree.py, so `cd`, `git -C` and chains are followed. Each `git push` the
walk reaches is judged where it runs. A push forces when it carries `-f`,
`--force`, a short-flag bundle holding `f`, an active `--force-with-lease`
(bare or `=...`, not cancelled by a later `--no-force-with-lease`), or a
refspec starting with `+`. `-n`/`--dry-run` is never judged.

A forcing push passes when its repo's common git dir lies under a temp root, or
when every destination branch matches a glob in env SYG_FORCE_PUSH_ALLOW and
none is the remote's default branch. The first other forcing push is the hit.

Imported (not piped) by `force-push-guard.sh` so CPython caches its bytecode.
Runs on import; any exception prints nothing and exits 0.

Contract:
  - input: command text on fd 3; env `CWD` (the payload cwd), `FP_SESSION` (the
    payload session id), `SYG_FORCE_PUSH_ALLOW`, `CLAUDE_JOB_DIR`,
    `SYG_SCRATCH_ROOT`, and the test seam `SYG_FP_TEMP_ROOTS_OVERRIDE`
    (newline-separated roots replacing the temp-root list; empty means none).
  - output: at most one line, a JSON object with the ask decision; nothing
    otherwise.
"""

import fnmatch
import json
import os
import posixpath
import re
import subprocess
import sys
import tempfile

import commit_diff
import scratch_roots
from shell_quotes import (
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

REFLESS_FLAGS = frozenset(("--all", "--branches", "--mirror", "--tags", "--delete", "-d"))
VALUE_OPTS = frozenset(("-o", "--push-option", "--repo", "--receive-pack", "--exec"))
DRY_RUN = frozenset(("-n", "--dry-run"))
HEAD_ONLY = frozenset(("HEAD", "@"))
SHA_SHAPED = re.compile(r"^[0-9a-fA-F]{7,40}$")
LABEL_MAX = 160
UNRESOLVED = "an unresolved branch"


class Context:
    def __init__(self):
        self.events = []
        self.visited = set()
        self.subst_states = set()
        self.judged = set()
        self.leftovers = []
        self.leftover_mode = False


def parse_push(rest):
    """(forces, dry, refspecs, given_remote, refless, hard) for the words after `git push`.

    given_remote is the positional remote, or None when none was given; hard is
    True when a non-lease force (-f, --force, a +refspec) is present."""
    dry = False
    hard_at = nohard_at = lease_at = nolease_at = -1
    refless = False
    positional = []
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
        elif w in DRY_RUN:
            dry = True
        elif w in ("-f", "--force"):
            hard_at = i
        elif w == "--no-force":
            nohard_at = i
        elif w == "--force-with-lease" or w.startswith("--force-with-lease="):
            lease_at = i
        elif w == "--no-force-with-lease":
            nolease_at = i
        elif w in REFLESS_FLAGS:
            refless = True
        elif w.startswith("--"):
            pass
        elif w.startswith("-") and len(w) > 1:
            for j, c in enumerate(w[1:]):
                if c == "f":
                    hard_at = i
                elif c == "n":
                    dry = True
                elif c == "o":
                    if j == len(w) - 2:
                        i += 1  # `-o` last in the bundle: its value is the next word
                    break  # otherwise the rest of the word is -o's attached value
        else:
            positional.append(w)
    given_remote = positional[0] if positional else None
    refspecs = positional[1:]
    plus = any(r.startswith("+") for r in refspecs)
    hard = hard_at > nohard_at or plus
    forces = hard or lease_at > nolease_at
    return forces, dry, refspecs, given_remote, refless, hard


def _git(d, *args):
    """stdout (stripped) of `git -C d args`, or None on any failure."""
    if not d or not posixpath.isdir(d):
        return None
    env = {k: v for k, v in os.environ.items() if k not in ("GIT_DIR", "GIT_WORK_TREE")}
    try:
        r = subprocess.run(["git", "-C", d, *args], capture_output=True, env=env, timeout=5)
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0:
        return None
    return r.stdout.decode("utf-8", "replace").strip()


def temp_roots(sid):
    override = os.environ.get("SYG_FP_TEMP_ROOTS_OVERRIDE")
    if override is not None:
        return [os.path.realpath(p) for p in override.split("\n") if p]
    roots = [os.path.realpath(tempfile.gettempdir()), os.path.realpath("/tmp")]
    sroots, _ = scratch_roots.session_roots(
        os.environ.get("CLAUDE_JOB_DIR", ""), sid, os.environ.get("SYG_SCRATCH_ROOT", ""), True
    )
    return roots + list(sroots)


def in_temp(d, sid):
    """True when the git common dir of `d` lies under a temp root."""
    common = _git(d, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if not common or not common.startswith("/"):
        return False
    common = os.path.realpath(common)
    for root in temp_roots(sid):
        r = root.rstrip("/")
        if r and (common == r or common.startswith(r + "/")):
            return True
    if os.environ.get("SYG_FP_TEMP_ROOTS_OVERRIDE") is None:
        return scratch_roots.harness_scratchpad_root_ok(common)
    return False


def dest_of(spec, current):
    """The destination branch of one refspec, or None when it cannot be resolved."""
    s = spec[1:] if spec.startswith("+") else spec
    src, sep, dst = s.partition(":")
    if not sep:
        if src in HEAD_ONLY:
            dst = current or ""
        elif SHA_SHAPED.match(src):
            return None
        else:
            dst = src
    if dst.startswith("refs/heads/"):
        dst = dst[len("refs/heads/"):]
    if not dst or "$" in dst or "`" in dst:
        return None
    return dst


def default_branches(d, remote):
    ref = _git(d, "symbolic-ref", "--short", f"refs/remotes/{remote}/HEAD")
    if ref:
        prefix = remote + "/"
        return {ref[len(prefix):] if ref.startswith(prefix) else ref}
    return {"main", "master"}


def allowed(dests, d, remote):
    """True when every destination resolves, matches SYG_FORCE_PUSH_ALLOW, and none is a default branch."""
    globs = [g for g in re.split(r"[\s,]+", os.environ.get("SYG_FORCE_PUSH_ALLOW", "")) if g]
    if not globs or not dests or d is None or any(x is None for x in dests):
        return False
    defaults = default_branches(d, remote)
    for b in dests:
        if b in defaults or not any(fnmatch.fnmatchcase(b, g) for g in globs):
            return False
    return True


def push_dest(d, given_remote):
    """(remote, destination branch) of a no-refspec push; the branch is None when unresolved."""
    remote = given_remote or "origin"
    cur = _git(d, "branch", "--show-current")
    if not cur:
        return remote, None
    if _git(d, "config", "--get", "push.default") in ("matching", "nothing"):
        return remote, None
    push_remote = _git(d, "for-each-ref", "--format=%(push:remotename)", "refs/heads/" + cur) or "origin"
    if given_remote is not None and given_remote != push_remote:
        return given_remote, None
    # A remote.<name>.push refspec needs no special case: @{push} applies it.
    full = _git(d, "rev-parse", "--symbolic-full-name", "@{push}")
    prefix = f"refs/remotes/{push_remote}/"
    if full and full.startswith(prefix) and len(full) > len(prefix):
        return push_remote, full[len(prefix):]
    return push_remote, None


def judge_git(unwrapped, state, payload_cwd, sid):
    base = payload_cwd if state.unknown else state.cwd
    eff_dir, subcmd, rest = commit_diff.parse_git(strip_redirections(unwrapped[1:]), base)
    if subcmd != "push":
        return None
    forces, dry, refspecs, given_remote, refless, hard = parse_push(rest)
    remote = given_remote or "origin"
    if dry or not forces:
        return None
    eff_dir = expand_home(expand_vars(eff_dir, state))
    d = None if (state.unknown or unresolvable_cd_target(eff_dir)) else eff_dir
    if d and in_temp(d, sid):
        return None
    current = None
    if refspecs:
        if any(r.lstrip("+") in HEAD_ONLY or r.lstrip("+").split(":", 1)[0] in HEAD_ONLY for r in refspecs):
            current = _git(d, "branch", "--show-current") or None
        dests = [dest_of(r, current) for r in refspecs]
    elif refless:
        dests = [None]
    else:
        remote, dest = push_dest(d, given_remote)
        dests = [dest]
    # Any value but ""/"any" (a typo included) is lease mode: the safe reading.
    lease_mode = os.environ.get("SYG_FORCE_PUSH_ALLOW_MODE", "any").strip().lower() not in ("", "any")
    in_allow = allowed(dests, d, remote)
    if in_allow and not (lease_mode and hard):
        return None
    named = [x for x in dests if x is not None]
    if any(x is None for x in dests):
        named.append(UNRESOLVED)
    return ("git push " + " ".join(rest))[:LABEL_MAX], named, in_allow


def reason(label, named, lease_only=False):
    clause = (
        "SYG_FORCE_PUSH_ALLOW_MODE=lease: only --force-with-lease passes on allowed branches. "
        if lease_only
        else ""
    )
    return (
        f"FORCE-PUSH GUARD — '{label}' rewrites remote history on {', '.join(named)}. "
        "Core rule: ask before git push --force. Prefer fixup-push (proves the rewrite, "
        "pushes with a pinned lease). A project that sanctions force pushes to its own "
        "branches lists them in SYG_FORCE_PUSH_ALLOW (globs; the default branch is never "
        f"allowed). {clause}Off switch: SYG_DISABLE=force-push."
    )


def _main():
    cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
    payload_cwd = os.environ.get("CWD", "")
    sid = os.environ.get("FP_SESSION", "")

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
        if unwrapped[0].rsplit("/", 1)[-1].lower() != "git":
            return
        wkey = (tuple(argv), state.cwd, state.unknown, tuple(sorted(state.env.items())))
        if ctx.leftover_mode:
            if any(k[0] == tuple(argv) for k in ctx.judged):
                return
        else:
            ctx.judged.add(wkey)
        ev = judge_git(unwrapped, state, payload_cwd, sid)
        if ev is not None:
            ctx.events.append(ev)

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

    if ctx.events:
        label, named, lease_only = ctx.events[0]
        print(json.dumps({
            "hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "permissionDecision": "ask",
                "permissionDecisionReason": reason(label, named, lease_only),
            }
        }))


try:
    _main()
except Exception:
    sys.exit(0)
