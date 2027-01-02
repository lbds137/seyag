"""Judge one Bash command for force-push-guard.sh.

Walks the command text in execution order via `shell_state.walk`, like
push_tree.py, so `cd`, `git -C` and chains are followed. Each `git push` the
walk reaches is judged where it runs. A push forces when it carries `-f`,
`--force`, a short-flag bundle holding `f`, an active `--force-with-lease`
(bare or `=...`, not cancelled by a later `--no-force-with-lease`), or a
refspec starting with `+`. `-n`/`--dry-run` is never judged.

A forcing push passes when its repo's common git dir lies under a temp root and
so does every directory its remote's push URLs name (a clone in a temp dir whose
remote is another host, or a directory outside the temp roots, is judged like
any other repo: see `remote_in_temp`; so is a push that `--git-dir`,
`--work-tree`, a GIT_DIR-like variable or a swapped config can send elsewhere:
see `env_elsewhere`), or
when every destination branch matches a glob in env SYG_FORCE_PUSH_ALLOW and
none is the remote's default branch. The first other forcing push is the hit.

A push whose refspec source is only shell expansions, none guaranteed non-empty
(`"$C:refs/heads/b"` with C empty makes git delete b), is denied (TASK-454).
Not for -n/--dry-run, --delete/-d, or a temp-root repo; SYG_FORCE_PUSH_ALLOW does
not excuse it. A deny wins over an ask anywhere in the command.

Imported (not piped) by `force-push-guard.sh` so CPython caches its bytecode.
Runs on import; an exception propagates to the importing check module.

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
import shlex
import subprocess
import sys
import tempfile

import commit_diff
import scratch_roots
from outbound import PUSH_ENV_KEYS, _push_env_tokens, unwrap_past_env
from shell_quotes import (
    strip_redirections,
    wrapped_command_strings,
)
from shell_state import (
    State,
    apply_dir_builtin,
    effective_state,
    expand_home,
    expand_vars,
    unresolvable_cd_target,
    walk,
)

REFLESS_FLAGS = frozenset(("--all", "--branches", "--mirror", "--tags", "--delete", "-d"))
VALUE_OPTS = frozenset(("-o", "--push-option", "--repo", "--receive-pack", "--exec"))
# Config keys that decide where a push goes, or pull in a file that can.
REMOTE_KEYS = ("remote.", "url.", "branch.", "include.", "includeif.")
_SHELL_PROGS = frozenset(("bash", "sh", "dash", "zsh", "ksh", "ash"))
REMOTE_VALUE_OPTS = frozenset(("-t", "-m", "--track", "--master"))  # `remote add` options that take a word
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
        self.remote_urls = {}  # remote name -> URLs set earlier in the same command
        self.remote_unknown = False  # an edit of remotes the walk does not follow
        self.wrap_depth = 0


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


def _under_temp(path, sid):
    path = os.path.realpath(path)
    for root in temp_roots(sid):
        r = root.rstrip("/")
        if r and (path == r or path.startswith(r + "/")):
            return True
    if os.environ.get("SYG_FP_TEMP_ROOTS_OVERRIDE") is None:
        return scratch_roots.harness_scratchpad_root_ok(path)
    return False


def in_temp(d, sid):
    """True when the git common dir of `d` lies under a temp root."""
    common = _git(d, "rev-parse", "--path-format=absolute", "--git-common-dir")
    if not common or not common.startswith("/"):
        return False
    return _under_temp(common, sid)


def note_remote_edit(subcmd, rest, ctx):
    """Record what a `git remote` or `git config` the walk reached does to push URLs.

    The repo's config is read at hook time, before the command runs, so a remote
    the same command adds or re-points is not in it yet. `remote add` and
    `remote set-url` are followed (name -> URL); any other edit of a remote's
    name or of the remote/url/branch config keys is marked as not followed."""
    if subcmd == "config":
        if commit_diff.config_writes_key(rest, REMOTE_KEYS):
            ctx.remote_unknown = True
        return
    if subcmd != "remote" or not rest:
        return
    words = [w for w in rest[1:] if not w.startswith("-")]
    if rest[0] in ("add", "set-url"):
        if len(words) < 2 or REMOTE_VALUE_OPTS.intersection(rest):
            ctx.remote_unknown = True
        else:
            ctx.remote_urls.setdefault(words[0], []).append(words[1])
    elif rest[0] == "rename":
        ctx.remote_unknown = True


def _repo_option(rest):
    for i, w in enumerate(rest):
        if w == "--":
            break
        if w == "--repo" and i + 1 < len(rest):
            return rest[i + 1]
        if w.startswith("--repo="):
            return w[len("--repo="):]
    return None


def _local_dirs(url, d, top):
    """The directories a push URL can name on this machine, or None when it names another host."""
    if url.startswith("file://"):
        url = url[len("file://"):]
        if url.startswith("localhost/"):
            url = url[len("localhost"):]
        return [url] if url.startswith("/") else None
    if "://" in url or ":" in url.split("/", 1)[0]:
        return None  # a transport, a remote helper, or scp-like host:path
    if url.startswith("/"):
        return [url]
    return [posixpath.join(b, url) for b in {d, top} if b]


def remote_in_temp(d, global_args, rest, given_remote, state, sid, ctx):
    """True when every place this push can write is a directory under a temp root.

    A repo under a temp root is no excuse by itself: a clone made there still
    pushes to wherever its remote points. The remote is the positional one,
    else `--repo`, else the branch's push remote, else origin; its push URLs
    come from the repo's config plus any `remote add`/`set-url` earlier in the
    same command. A word that is no remote is the URL or path git would use; a
    bare name with no such directory reaches nothing. Anything that can
    re-point the push out of sight (an unfollowed edit, a config override on
    the command, an unexpanded word) is not excused."""
    if ctx.remote_unknown or commit_diff.global_repoints(global_args, REMOTE_KEYS):
        return False
    word = given_remote if given_remote is not None else _repo_option(rest)
    if word is None:
        cur = _git(d, "branch", "--show-current")
        word = (cur and _git(d, "for-each-ref", "--format=%(push:remotename)", "refs/heads/" + cur)) or "origin"
    word = expand_home(expand_vars(word, state))
    if "$" in word or "`" in word:
        return False
    urls = [u for u in (_git(d, "remote", "get-url", "--push", "--all", word) or "").split("\n") if u]
    urls += ctx.remote_urls.get(word, [])
    if not urls:
        if "/" not in word and ":" not in word and not posixpath.isdir(posixpath.join(d, word)):
            return True
        urls = [_git(d, "ls-remote", "--get-url", word) or word]
    top = _git(d, "rev-parse", "--show-toplevel")
    for url in urls:
        dirs = _local_dirs(url, d, top)
        if not dirs or not all(_under_temp(p, sid) for p in dirs):
            return False
    return True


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


def _repo_env_name(name):
    """True for a variable that points git at another repo or another config."""
    return name in commit_diff.REPO_ENV or name in PUSH_ENV_KEYS or name.startswith("GIT_CONFIG")


def note_repo_env(state):
    """Copy the names `_repo_env_name` knows from the variables this command
    assigned (`state.vars`, which the walk fills) into `state.env`, which a
    leftover span's replay keeps. An unknown value counts too."""
    for name, value in state.vars.items():
        if _repo_env_name(name):
            state.env[name] = value or ""
    if state.vars_disabled:
        state.env.setdefault("GIT_DIR", "")


def _prefix_elsewhere(argv, unwrapped):
    """True when `argv`'s prefix before `unwrapped` carries a repo/config override."""
    prefix = commit_diff.cmd_prefix(argv, unwrapped)
    return (
        any(w.startswith("GIT_CONFIG") for w in prefix)
        or any("=" in w and w.partition("=")[0].rstrip("+") in commit_diff.REPO_ENV for w in prefix)
        or bool(_push_env_tokens(prefix))
    )


def env_elsewhere(argv, unwrapped, state):
    """True when a variable on the push or set earlier in the command can point
    git at another repo or config than the directory shows, `env -i` and
    `env -u HOME` included."""
    return (
        _prefix_elsewhere(argv, unwrapped)
        or any(w.startswith("GIT_CONFIG") for w in argv)
        or any("=" in w and w.partition("=")[0].rstrip("+") in commit_diff.REPO_ENV for w in argv)
        or any(_repo_env_name(k) for k in state.env)
    )


def judge_git(unwrapped, state, payload_cwd, sid, ctx=None, elsewhere=False):
    """The event for one git command, or None. `elsewhere` (`env_elsewhere`)
    drops the temp-root excuse, as --git-dir and --work-tree do: the temp
    directory is then not the repo or config the push uses."""
    ctx = ctx or Context()
    base = payload_cwd if state.unknown else state.cwd
    args = strip_redirections(unwrapped[1:])
    eff_dir, subcmd, rest = commit_diff.parse_git(args, base)
    if subcmd != "push":
        note_remote_edit(subcmd, rest, ctx)
        return None
    forces, dry, refspecs, given_remote, refless, hard, _ = parse_push(rest)
    remote = given_remote or "origin"
    eff_dir = expand_home(expand_vars(eff_dir, state))
    d = None if (state.unknown or unresolvable_cd_target(eff_dir)) else eff_dir
    empty = empty_source_hit(rest, state)
    if not empty and (dry or not forces):
        return None
    global_args = args[: len(args) - len(rest) - 1]
    elsewhere = elsewhere or commit_diff.global_repoints(global_args)
    if d and not elsewhere and in_temp(d, sid):
        if remote_in_temp(d, global_args, rest, given_remote, state, sid, ctx):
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

    def run_command(argv, state, ctx):
        note_repo_env(state)
        unwrapped, info = unwrap_past_env(argv)
        if not unwrapped:
            return
        if apply_dir_builtin(argv, state):
            if any("$" in a or "`" in a for a in argv):
                ctx.subst_states.add(state.snapshot())
            return
        eff_state = effective_state(state, info)
        ctx.subst_states.add(eff_state.snapshot())
        prog = unwrapped[0].rsplit("/", 1)[-1].lower()
        if prog != "git":
            pref = _prefix_elsewhere(argv, unwrapped)
            if pref or info.get("chdir"):
                inners = wrapped_command_strings(shlex.join(unwrapped))
                if inners:
                    child = eff_state.copy()
                    if pref:
                        child.env.setdefault("GIT_DIR", "")
                    if ctx.wrap_depth < 8:
                        ctx.wrap_depth += 1
                        try:
                            for inner in inners:
                                walk(inner, 1, child.copy(), ctx, run_command)
                        finally:
                            ctx.wrap_depth -= 1
                    else:
                        ctx.subst_states.add(child.snapshot())
                        for inner in inners:
                            ctx.leftovers.append((inner, 8))
                elif pref and prog in _SHELL_PROGS:
                    state.env.setdefault("GIT_DIR", "")
            return
        wkey = (tuple(argv), eff_state.cwd, eff_state.unknown, tuple(sorted(eff_state.env.items())))
        if ctx.leftover_mode:
            if wkey in ctx.judged:
                return
        else:
            ctx.judged.add(wkey)
        elsewhere = env_elsewhere(argv, unwrapped, eff_state)
        ev = judge_git(unwrapped, eff_state, payload_cwd, sid, ctx, elsewhere)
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


# No catch-all around the walk: an error here means the command was not
# judged, and the importing check module lets it reach the runner, which
# blocks for a fail-closed hook and allows otherwise (lib/fail_closed.py).
_main()
