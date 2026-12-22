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

A push whose refspec source is only shell expansions, none guaranteed non-empty
(`"$C:refs/heads/b"` with C empty makes git delete b), is denied (TASK-454).
Not for -n/--dry-run, --delete/-d, or a temp-root repo; SYG_FORCE_PUSH_ALLOW does
not excuse it. A deny wins over an ask anywhere in the command.

Imported (not piped) by `force-push-guard.sh` so CPython caches its bytecode.
Runs on import; any exception prints nothing and exits 0.

Contract:
  - input: command text on fd 3; env `CWD` (the payload cwd), `FP_SESSION` (the
    payload session id), `SYG_FORCE_PUSH_ALLOW`, `CLAUDE_JOB_DIR`,
    `SYG_SCRATCH_ROOT`, and the test seam `SYG_FP_TEMP_ROOTS_OVERRIDE`
    (newline-separated roots replacing the temp-root list; empty means none).
  - output: at most one line, a JSON object with an ask or a deny decision;
    nothing otherwise.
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
NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
SPECIAL_PARAMS = frozenset("?@*#!$-")
REQUIRED_SET = re.compile(r"(?:[A-Za-z_][A-Za-z0-9_]*|[0-9]+):\?")  # `${N:?...}`: non-empty or the shell stops
DEFAULT_SET = re.compile(r"(?:[A-Za-z_][A-Za-z0-9_]*|[0-9]+):[-=][^$`]+\Z")  # `${N:-w}` with a literal non-empty w


class Context:
    def __init__(self):
        self.events = []
        self.visited = set()
        self.subst_states = set()
        self.judged = set()
        self.leftovers = []
        self.leftover_mode = False


def parse_push(rest):
    """(forces, dry, refspecs, given_remote, refless, hard, delete) for the words after `git push`.

    given_remote is the positional remote, or None when none was given; hard is
    True when a non-lease force (-f, --force, a +refspec) is present; delete is
    True for --delete or a -d flag, alone or in a short bundle."""
    dry = delete = False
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
            delete = delete or w in ("--delete", "-d")
        elif w.startswith("--"):
            pass
        elif w.startswith("-") and len(w) > 1:
            for j, c in enumerate(w[1:]):
                if c == "f":
                    hard_at = i
                elif c == "n":
                    dry = True
                elif c == "d":
                    delete = refless = True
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
    return forces, dry, refspecs, given_remote, refless, hard, delete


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


def _match_close(s, i, opener, closer):
    """Index just past the bracket closing s[i] (an opener), honouring nesting; None when unclosed.

    Quotes are ignored, so a bracket inside quotes can leave it unclosed or close it early.
    Unclosed: _expansion_at gives None, so the refspec is not a hit; _opens calls the word
    open, so rejoin_substitutions joins the following words and, if it never closes, keeps
    them as they were. Closed early: _expansion_at ends the expansion there and the rest is
    read as more of the source (a literal character means no hit, a ':' ends the source);
    _opens calls the word closed, so no further words are joined."""
    depth = 0
    for j in range(i, len(s)):
        if s[j] == opener:
            depth += 1
        elif s[j] == closer:
            depth -= 1
            if depth == 0:
                return j + 1
    return None


def _guaranteed(body):
    """True when a `${...}` body cannot expand to nothing: `${N:?...}`, or `${N:-w}` / `${N:=w}` with a non-empty w holding no $ or backtick."""
    return REQUIRED_SET.match(body) is not None or DEFAULT_SET.match(body) is not None


def _expansion_at(s, i):
    """(end, guaranteed) for the shell expansion starting at s[i] (a `$` or a backtick), or None."""
    if s[i] == "`":
        j = s.find("`", i + 1)
        return None if j < 0 else (j + 1, False)
    nxt = s[i + 1:i + 2]
    if nxt == "{":
        end = _match_close(s, i + 1, "{", "}")
        return None if end is None else (end, _guaranteed(s[i + 2:end - 1]))
    if nxt == "(":
        end = _match_close(s, i + 1, "(", ")")
        return None if end is None else (end, False)
    name = NAME.match(s, i + 1)
    if name:
        return name.end(), False
    if nxt and (nxt.isdigit() or nxt in SPECIAL_PARAMS):
        return i + 2, False
    return None


def _split_source(s):
    """(colon index, guaranteed flags) when s is one or more expansions then ':'; None otherwise."""
    i = 0
    flags = []
    while i < len(s) and s[i] != ":":
        if s[i] not in "$`":
            return None  # a literal character in the source: git rejects it when empty
        hit = _expansion_at(s, i)
        if hit is None:
            return None
        i, guaranteed = hit
        flags.append(guaranteed)
    if i >= len(s) or not flags:
        return None
    return i, flags


def _empty_refspec(spec, state):
    """(src, dst) as written when this refspec's source can expand to nothing, else None."""
    raw = spec[1:] if spec.startswith("+") else spec
    expanded = expand_vars(raw, state)
    got = _split_source(expanded)
    if got is None or not expanded[got[0] + 1:] or any(got[1]):
        return None
    src, dst = expanded[:got[0]], expanded[got[0] + 1:]
    # git refuses ':refs/heads/' and deletes nothing for ':', so a destination that
    # ends in the source after a '/' (or is the source alone) empties with it.
    # Parameter expansions only: two runs of a command substitution can differ.
    repeats = dst.endswith(src) and "$(" not in src and "`" not in src
    head = dst[:len(dst) - len(src)] if repeats else None
    if head is not None and (head == "" or head.endswith("/")):
        return None
    raw_split = _split_source(raw)
    text, colon = (raw, raw_split[0]) if raw_split else (expanded, got[0])
    return text[:colon], text[colon + 1:]


def _opens(word):
    """True when a word holds an unclosed backtick span or an unclosed `$(`."""
    if word.count("`") % 2:
        return True
    return any(_match_close(word, m.start() + 1, "(", ")") is None for m in re.finditer(r"\$\(", word))


def rejoin_substitutions(words):
    """Rejoin the words an unquoted substitution was split into, with single spaces.

    Consecutive words join while the accumulated word is still open; a run that
    never closes keeps its original words."""
    out = []
    i = 0
    while i < len(words):
        acc, j = words[i], i + 1
        while _opens(acc) and j < len(words):
            acc = acc + " " + words[j]
            j += 1
        out.extend([acc] if not _opens(acc) else words[i:j])
        i = j
    return out


def empty_source_hit(rest, state):
    """(src, dst) of the first refspec whose source can push an empty source, else None.

    An explicit delete (--delete, -d) and a dry run are never a hit."""
    words = rejoin_substitutions(rest)
    _, dry, refspecs, _, _, _, delete = parse_push(words)
    if dry or delete:
        return None
    for spec in refspecs:
        hit = _empty_refspec(spec, state)
        if hit:
            return hit
    return None


def empty_reason(label, src, dst):
    dst = dst[len("refs/heads/"):] if dst.startswith("refs/heads/") else dst
    return (
        f"EMPTY-SOURCE PUSH GUARD — '{label}' takes its source from {src[:80]}. "
        f"If that comes out empty, git reads the refspec as ':{dst}' and deletes {dst} on the remote. "
        'Write the source so the shell stops instead: "${C:?}:refs/heads/b"; put a command '
        'substitution in a variable first (C=$(...)), then push "${C:?}:refs/heads/b". '
        "A literal commit id works too. "
        "To delete on purpose, use git push --delete. Off switch: SYG_DISABLE=force-push."
    )


def judge_git(unwrapped, state, payload_cwd, sid):
    base = payload_cwd if state.unknown else state.cwd
    eff_dir, subcmd, rest = commit_diff.parse_git(strip_redirections(unwrapped[1:]), base)
    if subcmd != "push":
        return None
    forces, dry, refspecs, given_remote, refless, hard, _ = parse_push(rest)
    remote = given_remote or "origin"
    eff_dir = expand_home(expand_vars(eff_dir, state))
    d = None if (state.unknown or unresolvable_cd_target(eff_dir)) else eff_dir
    empty = empty_source_hit(rest, state)
    if not empty and (dry or not forces):
        return None
    if d and in_temp(d, sid):
        return None
    if empty:
        return ("deny", empty_reason(("git push " + " ".join(rest))[:LABEL_MAX], *empty))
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
    return ("ask", ("git push " + " ".join(rest))[:LABEL_MAX], named, in_allow)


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

    denies = [e for e in ctx.events if e[0] == "deny"]
    if denies:
        print(json.dumps({
            "hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "permissionDecision": "deny",
                "permissionDecisionReason": denies[0][1],
            }
        }))
    elif ctx.events:
        _, label, named, lease_only = ctx.events[0]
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
