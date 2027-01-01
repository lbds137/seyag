"""Judge one Bash command for live-checkout-guard.sh.

Decides whether the command's git steps would switch, stash, commit, or
otherwise mutate a live plugin checkout (the rules are in live-checkout-guard.sh's
header). The body is top-level code with no main(): it runs on import, and
its functions read the module globals it assigns, so keep it that way.

One caller imports this module: hooks/lib/checks/live-checkout-guard.py
(the TASK-438 check module), in-process, once per call after popping it
from sys.modules, with the command text written to fd 3 and CWD and
LIVE_ROOTS in the environment — the same shape in both dispatch modes,
since the fork runner and the event bundle load checks through the same
one-loader contract. Being imported (not run as a script or piped through
a heredoc) is what lets CPython cache its bytecode, and every caller runs
`python3 -I`, which keeps
the process cwd (a session's repo) off sys.path on every Python version and
passes run.sh's cache prefix as SYG_PY_CACHE_ARG (-I ignores PYTHONPYCACHEPREFIX).

Contract:
  - input: the command text on fd 3; env CWD (the payload cwd) and LIVE_ROOTS
    (newline-separated live roots, each already a realpath).
  - output: when the command blocks, three lines on stdout: the live root, its
    default branch, and the reason. A block for a held checkout (a pull or
    merge while <live root>/.git/seyag-checkout-hold exists) adds a fourth
    line: the hold's reason, its first line with whitespace collapsed and at
    most 500 characters, or "(no reason recorded)". Otherwise nothing; the
    module exits 0 by sys.exit(0) when there is nothing to judge.
  - fail-open is the caller's job: any exception here exits non-zero with
    stdout empty, and the caller treats that as allow.
  - live mode (TASK-603): a judged subcommand's words arrive expanded from the
    walk state, never split; an unresolvable or IFS-bearing one denies the
    command instead of being dropped.
"""

import os
import posixpath
import re
import shlex
import subprocess
import sys

from open_quote import before_open_quote
from shell_quotes import (
    masked_view,
    strip_redirections,
    unwrap_runners,
)
from shell_state import (
    State,
    TRACKED_ENV,
    apply_dir_builtin,
    expand_home,
    expand_judged_word,
    expand_vars,
    unresolvable_cd_target,
    walk,
)
from worktree_add import parse_worktree_add

cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
payload_cwd = os.environ.get("CWD", "")
live_roots = {
    line.strip()
    for line in os.environ.get("LIVE_ROOTS", "").splitlines()
    if line.strip()
}
# Declared-repos mode (hooks/lib/checks/repo-declaration-guard.py): DECLARED_REPO_IDS
# (newline-separated realpaths of git common dirs) in the env turns the live-root
# judging off and judges `commit` / `push` against that set instead, through the
# same walk and the same repository resolution. Unset = live-checkout mode.
_declared_env = os.environ.get("DECLARED_REPO_IDS")
declared_ids = (
    {line.strip() for line in _declared_env.splitlines() if line.strip()}
    if _declared_env is not None
    else None
)
if declared_ids is not None:
    live_roots = set()
    if not declared_ids:
        sys.exit(0)
elif not live_roots:
    sys.exit(0)

# An unclosed quote: judge the lines bash runs before the one that opens it.
cmd = before_open_quote(cmd)

ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$", re.S)
PREV_BRANCH_RE = re.compile(r"^@\{-[0-9]+\}$")
BUILTIN_RUNNERS = {"builtin", "command"}
LIVE_TRACKED_ENV = set(TRACKED_ENV) | {"SYG_ALLOW_LIVE_CHECKOUT", "SYG_ALLOW_UNDECLARED_REPO"}

GIT_GLOBAL_VALUE_OPTS = {
    "-c",
    "--namespace",
    "--super-prefix",
    "--config-env",
    "--exec-path",
}
TOPLEVEL_SUBST = (
    "$(git rev-parse --show-toplevel)",
    "`git rev-parse --show-toplevel`",
    '"$(git rev-parse --show-toplevel)"',
    '"`git rev-parse --show-toplevel`"',
)
PWD_SUBST = ("$(pwd)", "`pwd`", '"$(pwd)"', '"`pwd`"')

SWITCH_BLOCK_LONG = {"--create", "--force-create", "--detach", "--orphan"}
SWITCH_BLOCK_SHORT = set("cCd")

CHECKOUT_VALUE_OPTS = {
    "--pathspec-from-file",
}
RESTORE_VALUE_OPTS = {
    "--pathspec-from-file",
}
PULL_VALUE_OPTS = {
    "-s",
    "--strategy",
    "-X",
    "--strategy-option",
    "--cleanup",
    "--depth",
    "--deepen",
    "--shallow-since",
    "--shallow-exclude",
    "--negotiation-tip",
    "-o",
    "--server-option",
    "--upload-pack",
    "-j",
    "--jobs",
    "--refmap",
}
ALWAYS_BLOCK_SUBCMDS = {
    "commit",
    "reset",
    "rm",
    "mv",
}
ABORTABLE_SUBCMDS = {
    "merge",
    "rebase",
    "cherry-pick",
    "revert",
    "am",
}
APPLY_SAFE_FLAGS = {"--check", "--stat", "--numstat", "--summary"}
SPARSE_CHECKOUT_BLOCK_SUBCMDS = {"set", "add", "reapply", "init", "disable"}
# Every subcommand judge_subcommand judges: the two sets it tests membership in
# plus the verbs it names itself. Only these get their words expanded from the
# walk state in live mode (TASK-603); any other verb keeps its rest exactly as the
# walk handed it over. The probe's drift check asserts equality with what
# judge_subcommand dispatches on.
JUDGED_SUBCMDS = frozenset(
    ALWAYS_BLOCK_SUBCMDS
    | ABORTABLE_SUBCMDS
    | {
        "switch",
        "checkout",
        "restore",
        "stash",
        "read-tree",
        "update-ref",
        "symbolic-ref",
        "pull",
        "apply",
        "clean",
        "sparse-checkout",
        "bisect",
    }
)

_WT_MEMO = {}
_DEF_BRANCH_MEMO = {}


def is_valid_dir(d):
    return bool(d and d.startswith("/") and posixpath.isdir(d))


def is_in_new_worktree(d, ctx):
    if not d or not d.startswith("/"):
        return False
    norm = posixpath.normpath(d)
    for wt in ctx.new_worktrees:
        if norm == wt or norm.startswith(wt.rstrip("/") + "/"):
            return True
    return False


def is_known_dir(d, ctx):
    return is_valid_dir(d) or is_in_new_worktree(d, ctx)


def worktree_live_root(d):
    """Return the canonical toplevel if `d` is inside a live root's MAIN working
    tree, else None. Declared-repos mode has no live roots: no git fork."""
    if declared_ids is not None or not is_valid_dir(d):
        return None
    if d not in _WT_MEMO:
        root_hit = None
        try:
            r = subprocess.run(
                ["git", "-C", d, "rev-parse", "--show-toplevel", "--git-dir", "--git-common-dir"],
                capture_output=True,
                text=True,
                errors="replace",
                timeout=5,
            )
            if r.returncode == 0:
                lines = [ln.rstrip("\r\n") for ln in r.stdout.splitlines()]
                if len(lines) >= 3 and all(lines[:3]):
                    top, gd, cd = lines[0], lines[1], lines[2]
                    if not gd.startswith("/"):
                        gd = posixpath.join(d, gd)
                    if not cd.startswith("/"):
                        cd = posixpath.join(d, cd)
                    gd_real = os.path.realpath(gd)
                    cd_real = os.path.realpath(cd)
                    top_real = os.path.realpath(top)
                    if gd_real == cd_real and top_real in live_roots:
                        root_hit = top_real
        except Exception:
            root_hit = None
        _WT_MEMO[d] = root_hit
    return _WT_MEMO[d]


def default_branch(root):
    if root not in _DEF_BRANCH_MEMO:
        br = "main"
        try:
            r = subprocess.run(
                ["git", "-C", root, "symbolic-ref", "--short", "refs/remotes/origin/HEAD"],
                capture_output=True,
                text=True,
                errors="replace",
                timeout=5,
            )
            if r.returncode == 0:
                ref = r.stdout.strip()
                if ref.startswith("origin/") and len(ref) > len("origin/"):
                    br = ref[len("origin/") :]
        except Exception:
            pass
        _DEF_BRANCH_MEMO[root] = br
    return _DEF_BRANCH_MEMO[root]


def git_toplevel_of(d):
    if not is_valid_dir(d):
        return None
    try:
        r = subprocess.run(
            ["git", "-C", d, "rev-parse", "--show-toplevel"],
            capture_output=True,
            text=True,
            errors="replace",
            timeout=5,
        )
        if r.returncode == 0:
            top = r.stdout.strip()
            return top if top.startswith("/") else None
    except Exception:
        pass
    return None


def is_commit(eff_dir, rev):
    if not is_valid_dir(eff_dir) or not rev:
        return False
    try:
        r = subprocess.run(
            ["git", "-C", eff_dir, "rev-parse", "--verify", "-q", f"{rev}^{{commit}}"],
            capture_output=True,
            text=True,
            errors="replace",
            timeout=5,
        )
        return r.returncode == 0
    except Exception:
        return False


def is_tracked_or_existing_path(eff_dir, path):
    if not is_valid_dir(eff_dir) or not path:
        return False
    if os.path.lexists(posixpath.join(eff_dir, path)):
        return True
    try:
        r = subprocess.run(
            ["git", "-C", eff_dir, "ls-files", "--error-unmatch", "--", path],
            capture_output=True,
            text=True,
            errors="replace",
            timeout=5,
        )
        return r.returncode == 0
    except Exception:
        return False


def has_remote_branch(eff_dir, branch):
    if not is_valid_dir(eff_dir) or not branch or branch == "HEAD":
        return False
    try:
        r = subprocess.run(
            ["git", "-C", eff_dir, "for-each-ref", "--format=%(refname)", "refs/remotes"],
            capture_output=True,
            text=True,
            errors="replace",
            timeout=5,
        )
        if r.returncode != 0:
            return False
        for line in r.stdout.splitlines():
            parts = line.strip().split("/", 3)
            if len(parts) == 4 and parts[0] == "refs" and parts[1] == "remotes" and parts[3] == branch:
                return True
        return False
    except Exception:
        return False


SCRATCH_REF_RE = re.compile(r"^\$(?:([A-Za-z_][A-Za-z0-9_]*)|\{([A-Za-z_][A-Za-z0-9_]*)\})(/[^$`*?\[]*)?$")
MKTEMP_ASSIGN_FMT = (
    r"(?<![A-Za-z0-9_])%s=([\"']?)"
    r"(?:\$\(\s*mktemp(?:\s+([^()`;|&<>\n]*?))?\s*\)|`\s*mktemp(?:\s+([^()`;|&<>\n]*?))?\s*`)\1"
)
GIT_INIT_VALUE_OPTS = {"-b", "--initial-branch", "--template", "--separate-git-dir", "--object-format", "--ref-format"}
# Value-taking `git clone` options: skipped while scanning positionals so the
# option values are not read as the destination. Covers options newer gits
# accept (--revision, --ref-format) even though this machine's git rejects
# them (the table is consulted before execution, so the skip is load-bearing
# there); --deepen/--negotiation-tip/--sparse-merge stay out (no git takes
# values for those here). A combined short cluster (`-qb dev`) is skipped
# whole, so its value scans as a positional — malformed commands only mis-read.
GIT_CLONE_VALUE_OPTS = {
    "-o",
    "--origin",
    "-b",
    "--branch",
    "-u",
    "--upload-pack",
    "--reference",
    "--reference-if-able",
    "--depth",
    "--shallow-since",
    "--shallow-exclude",
    "-j",
    "--jobs",
    "-c",
    "--config",
    "--template",
    "--separate-git-dir",
    "--filter",
    "--bundle-uri",
    "--server-option",
    "--revision",
    "--ref-format",
}
# A mktemp binding is trusted only in a flat command: the assignment is the first
# statement (or follows only literal assignments), nothing later can rebind the
# name, change scope or run text this walk cannot read. Any such word, anywhere
# outside a plain quoted string, turns the binding off and the target stays
# unknown (a commit through it falls back to the cwd and blocks).
SCRATCH_PREFIX_RE = re.compile(
    r"^\s*(?:(?=[A-Za-z0-9_]*[a-z][A-Za-z0-9_]*=)[A-Za-z_][A-Za-z0-9_]*="
    r"[^\s;&|()`$\"'\\]*[ \t]*(?:;|&&|\n)[ \t\n]*)*$"
)
SCRATCH_UNSAFE_RE = re.compile(
    r"(?:^|[\s;&|(){}])(?:if|then|else|elif|fi|while|until|for|do|done|case|esac|select|function|"
    r"eval|source|exec|trap|wait|read|readonly|declare|typeset|local|export|unset|mapfile|readarray|"
    r"getopts|coproc|alias|bash|sh|zsh|dash|ksh|env|xargs|nohup|time|command|builtin|printf)"
    r"(?=$|[\s;&|(){}])|\|\||[(){}]|(?:^|[\s;&|])\.(?=\s)"
)


def _under_live_root(path):
    real = os.path.realpath(path)
    return any(real == r or real.startswith(r.rstrip("/") + "/") for r in live_roots)


def scratch_var_path(step, ctx):
    """A `-C` / `cd`-style step that is `$NAME` or `$NAME/sub` for a NAME that
    this command assigned once from `mktemp -d` (see note_scratch_assignment)
    resolves to a synthetic directory recorded as a new worktree: a fresh
    directory outside every live root, never the live checkout. Returns the
    synthetic path, or None."""
    m = SCRATCH_REF_RE.match(step or "")
    if not m:
        return None
    name = m.group(1) or m.group(2)
    if name not in ctx.scratch_vars:
        return None
    if ".." in (m.group(3) or "").split("/"):
        return None
    synth = posixpath.normpath("/__scratch__/" + name + (m.group(3) or ""))
    ctx.new_worktrees.add("/__scratch__/" + name)
    return synth


def _mktemp_makes_scratch_dir(words, state):
    """True when `mktemp <words>` certainly makes a directory whose parent
    resolves, from literal text, to a writable existing directory outside every
    live root. The words are read the way getopt reads them (a letter that takes
    a value ends its cluster and the rest is the value; an abbreviated or
    unknown long option, `-u`, a second template, a template without three
    trailing X, or a directory in a template under -t / -p / --tmpdir is a form
    that fails or means something else, so it stays unknown). A relative
    template lands in the cwd and an unresolvable one may land anywhere: both
    stay unknown too."""
    is_dir = False
    tmpdir_mode = False
    explicit_tmpdir = False
    p_dirs = []
    templates = []
    i = 0
    while i < len(words):
        w = words[i]
        if w == "--":
            templates.extend(words[i + 1 :])
            break
        if w == "--directory":
            is_dir = True
        elif w == "--quiet":
            pass
        elif w == "--tmpdir":
            tmpdir_mode = True
        elif w.startswith("--tmpdir="):
            tmpdir_mode = True
            explicit_tmpdir = True
            p_dirs.append(w[len("--tmpdir=") :])
        elif w.startswith("--"):
            return False  # an abbreviation (--tmp=) or an option this reader does not know
        elif w.startswith("-") and len(w) > 1:
            j = 1
            while j < len(w):
                c = w[j]
                if c == "d":
                    is_dir = True
                elif c == "q":
                    pass
                elif c == "t":
                    tmpdir_mode = True
                elif c == "p":
                    val = w[j + 1 :]
                    if not val:
                        if i + 1 >= len(words):
                            return False
                        i += 1
                        val = words[i]
                    p_dirs.append(val)
                    break
                else:
                    return False
                j += 1
        else:
            templates.append(w)
        i += 1
    if not is_dir or len(templates) > 1:
        return False
    dir_mode = tmpdir_mode or bool(p_dirs)
    if templates:
        if not re.search(r"XXX$", templates[0]):
            return False  # too few X's: mktemp fails and leaves the name empty
        if re.search(r"\{[^}]*(?:,|\.\.)[^}]*\}", templates[0]) or "~" in templates[0]:
            return False  # brace expansion makes two templates; a quoted ~ is not expanded
        if dir_mode and "/" in templates[0]:
            return False
    # TMPDIR is read from the hook's environment; a command that writes it anywhere
    # makes every TMPDIR-based form unknown. With -t, TMPDIR beats -p.
    uses_tmpdir = tmpdir_mode or not (p_dirs or templates)
    if uses_tmpdir and re.search(r"TMPDIR", cmd):
        return False
    if dir_mode:
        bases = list(p_dirs)
        if tmpdir_mode and not explicit_tmpdir:
            bases.append(os.environ.get("TMPDIR") or "/tmp")
    elif not templates:
        bases = [os.environ.get("TMPDIR") or "/tmp"]
    else:
        if "/" not in templates[0]:
            return False  # lands in the cwd
        bases = [templates[0].rsplit("/", 1)[0] or "/"]
    for raw in bases:
        if "~" in raw:
            return False  # a quoted tilde is not expanded by bash
        val = expand_home(expand_vars(raw, state))
        if not val.startswith("/") or unresolvable_cd_target(val) or _under_live_root(val):
            return False
        if not posixpath.isdir(val) or not os.access(val, os.W_OK | os.X_OK):
            return False  # mktemp would fail and leave the name unset
    return True


def note_scratch_assignment(argv, state, ctx):
    """`NAME=$(mktemp -d ...)` as a whole command, NAME written nowhere else in
    the command text: NAME names a fresh directory outside every live root, so
    `git -C $NAME ...` is not the live checkout. Anything else leaves NAME
    unresolved (and a commit through it keeps falling back to the cwd)."""
    if state.vars_disabled:
        return
    words = strip_redirections(argv)
    if len(words) != 1:
        return
    m = ASSIGN_RE.match(words[0])
    if not m:
        return
    # The walk hands over the assignment with its substitution cut out
    # (`NAME=$`), so the substitution is read from the command text; NAME
    # written exactly once there keeps that read unambiguous.
    name = m.group(1)
    if not re.search(r"[a-z]", name):
        return  # allow-list: every name the shell sets or computes itself is upper case
    sm = re.search(MKTEMP_ASSIGN_FMT % re.escape(name), cmd)
    if not sm:
        return
    inner_text = sm.group(2) if sm.group(2) is not None else (sm.group(3) or "")
    # Flat command only: the assignment leads (after literal assignments), no
    # reference to NAME comes before it, NAME is written once and never as an
    # array element, and no scope-changing or text-running word appears outside
    # the assignment and plain quoted strings.
    if not SCRATCH_PREFIX_RE.match(cmd[: sm.start()]):
        return
    # Only `;`, `&&`, a newline or the end may follow: a lone `&` or `|` runs the
    # assignment in a subshell, so the name would stay empty here.
    if not re.match(r"[ \t]*(?:;|&&|\n|$)", cmd[sm.end() :]):
        return
    name_re = re.escape(name)
    if re.search(r"\$\{?" + name_re + r"(?![A-Za-z0-9_])", cmd[: sm.start()]):
        return
    if len(re.findall(r"(?<![A-Za-z0-9_])" + name_re + r"(?:\[[^\]]*\])?\+?=", cmd)) != 1:
        return
    if re.search(r"(?<![A-Za-z0-9_$])" + name_re + r"\[", cmd):
        return
    # The repo's lexer fills quotes, comments and heredoc bodies, offsets kept.
    masked = masked_view(cmd)
    rest_text = masked[: sm.start()] + " " + masked[sm.end() :]
    rest_text = rest_text.replace("${" + name + "}", "$" + name)
    if SCRATCH_UNSAFE_RE.search(rest_text):
        return
    try:
        inner = shlex.split(inner_text)
    except ValueError:
        return
    if _mktemp_makes_scratch_dir(inner, state):
        ctx.scratch_vars.add(name)


def _note_new_repo(path, cur_dir, uncertain, state, ctx):
    """Record `path` as a repository an earlier command in this same shell
    creates, when it lies outside every live root and does not already
    exist non-empty: shared tail of note_git_init and note_git_clone
    (scratch-var, expansion, absolute-or-cwd-join, live-root and
    newness checks)."""
    scratch = scratch_var_path(path, ctx)
    if scratch:
        return
    exp = expand_home(expand_vars(path, state))
    if not exp or unresolvable_cd_target(exp):
        return
    if exp.startswith("/"):
        absp = posixpath.normpath(exp)
    elif not uncertain and is_known_dir(cur_dir, ctx):
        absp = posixpath.normpath(posixpath.join(cur_dir, exp))
    else:
        return
    if _under_live_root(absp):
        return
    if os.path.lexists(absp):
        try:
            if not os.path.isdir(absp) or os.listdir(absp):
                return  # not new: judged as the repository it already is
        except OSError:
            return
    ctx.new_worktrees.add(absp)


def note_git_init(rest, cur_dir, uncertain, state, ctx):
    """`git init [options] <path>`: the path becomes a fresh repository, so a
    later `-C <path>` / `cd <path>` in the same command is judged as that new
    repository, not as the payload cwd, provided it lies outside every live
    root. A bare `git init` (the cwd) and an unresolvable path record nothing."""
    path = None
    i = 0
    while i < len(rest):
        w = rest[i]
        if w in GIT_INIT_VALUE_OPTS:
            i += 2
            continue
        if w == "--":
            path = rest[i + 1] if i + 1 < len(rest) else None
            break
        if w.startswith("-"):
            i += 1
            continue
        path = w
        break
    if not path:
        return
    if declared_ids is not None:
        return  # no live roots here; a re-init of an undeclared repo must not pass
    if any(w == "--separate-git-dir" or w.startswith("--separate-git-dir=") for w in rest):
        return  # the new work tree could point at an existing (live) git dir
    _note_new_repo(path, cur_dir, uncertain, state, ctx)


def note_git_clone(rest, cur_dir, uncertain, state, ctx):
    """`git clone [options] <repo> <dir>`: the last positional is the destination
    directory the clone creates, so a later `-C <dir>` / `cd <dir>` in the same
    command is judged as that new repository, not as the payload cwd, provided it
    lies outside every live root. A one-positional clone (the destination is
    derived from the source's basename, which the walk does not read) records
    nothing; neither does a `--separate-git-dir` clone (its work tree could point
    at an existing, possibly live, git dir) or an unresolvable path (TASK-660)."""
    if declared_ids is not None:
        return  # no live roots here; a commit in an undeclared repo must not pass
    if any(w == "--separate-git-dir" or w.startswith("--separate-git-dir=") for w in rest):
        return
    pos = []
    i = 0
    while i < len(rest):
        w = rest[i]
        if w == "--":
            pos.extend(rest[i + 1 :])
            break
        if w in GIT_CLONE_VALUE_OPTS:
            i += 2
            continue
        if w.startswith("-"):
            i += 1
            continue
        pos.append(w)
        i += 1
    if len(pos) < 2:
        return  # the destination is derived from the source, not spelled
    _note_new_repo(pos[-1], cur_dir, uncertain, state, ctx)


def _flat(word):
    """A raw walk-handed word collapsed to one line: a word holding a
    newline would split the banner's reason line and the tail would be
    parsed as a bogus hold banner (blocks rc 2 throughout)."""
    return " ".join(word.split())


def apply_dir_step(step, cur_dir, uncertain, state, ctx):
    """Apply a `-C <step>` directory change; return `(new_dir, new_uncertain)`.
    An unresolvable or non-existent target (unless equal to or under a recorded
    new linked worktree) marks `uncertain=True` and resets to `payload_cwd`."""
    if step is None:
        return payload_cwd, True
    scratch = scratch_var_path(step, ctx)
    if scratch:
        return scratch, False
    step = expand_vars(step, state)
    step = expand_home(step)
    if step in PWD_SUBST:
        if uncertain or not is_known_dir(cur_dir, ctx):
            return payload_cwd, True
        return cur_dir, False
    if step in TOPLEVEL_SUBST:
        if not uncertain and is_in_new_worktree(cur_dir, ctx):
            return cur_dir, False
        base = payload_cwd if (uncertain or not is_valid_dir(cur_dir)) else cur_dir
        top = git_toplevel_of(base)
        if top and is_valid_dir(top):
            return top, False
        return payload_cwd, True
    if not step or unresolvable_cd_target(step):
        return payload_cwd, True
    if step.startswith("/"):
        cand = posixpath.normpath(step)
        if is_known_dir(cand, ctx):
            return cand, False
        return payload_cwd, True
    if uncertain or not is_known_dir(cur_dir, ctx):
        return payload_cwd, True
    cand = posixpath.normpath(posixpath.join(cur_dir, step))
    if is_known_dir(cand, ctx):
        return cand, False
    return payload_cwd, True


def judge_switch(rest, default_br):
    if "-h" in rest or "--help" in rest:
        return None
    pos = []
    i = 0
    while i < len(rest):
        w = rest[i]
        if w == "--":
            pos.extend(rest[i + 1 :])
            break
        if w.startswith("--"):
            name, _, _ = w.partition("=")
            if name in SWITCH_BLOCK_LONG:
                return f"git switch {name} in live checkout"
            i += 1
            continue
        if w.startswith("-") and w != "-":
            for ch in w[1:]:
                if ch in SWITCH_BLOCK_SHORT:
                    return f"git switch -{ch} in live checkout"
            i += 1
            continue
        pos.append(w)
        i += 1
    if len(pos) == 1 and pos[0] == default_br:
        return None
    target = pos[0] if pos else "(none)"
    return f"git switch to '{_flat(target)}' in live checkout (default branch is '{default_br}')"


def judge_checkout(rest, default_br, eff_dir):
    if "-h" in rest or "--help" in rest:
        return None
    has_dd = "--" in rest
    before_dd = rest[: rest.index("--")] if has_dd else rest
    pos_before = []
    i = 0
    while i < len(before_dd):
        w = before_dd[i]
        if w.startswith("--"):
            name, eq, _ = w.partition("=")
            if name in ("--detach", "--orphan"):
                return f"git checkout {name} in live checkout"
            if name in CHECKOUT_VALUE_OPTS and not eq:
                i += 2
            else:
                i += 1
            continue
        if w.startswith("-") and w != "-":
            shorts = w[1:]
            for idx, ch in enumerate(shorts):
                if ch in ("b", "B", "d"):
                    return f"git checkout -{ch} in live checkout"
                if f"-{ch}" in CHECKOUT_VALUE_OPTS:
                    if idx == len(shorts) - 1:
                        i += 1
                    break
            i += 1
            continue
        pos_before.append(w)
        i += 1
    if has_dd:
        if not pos_before:
            return None
        if len(pos_before) == 1 and pos_before[0] in (default_br, "HEAD"):
            return None
        ref = pos_before[0]
        return f"git checkout {_flat(ref)} -- <paths> in live checkout (only '{default_br}' or 'HEAD' is allowed)"
    if not pos_before:
        return None
    pos0 = pos_before[0]
    if len(pos_before) == 1 and (pos0 == "-" or PREV_BRANCH_RE.match(pos0)):
        return f"git checkout '{_flat(pos0)}' in live checkout (default branch is '{default_br}')"
    if PREV_BRANCH_RE.match(pos0) and len(pos_before) > 1:
        return f"git checkout {_flat(pos0)} -- <paths> in live checkout (only '{default_br}' or 'HEAD' is allowed)"
    if not is_commit(eff_dir, pos0):
        if (
            len(pos_before) == 1
            and "--no-guess" not in before_dd
            and pos0 != default_br
            and not is_tracked_or_existing_path(eff_dir, pos0)
            and has_remote_branch(eff_dir, pos0)
        ):
            return f"git checkout '{_flat(pos0)}' in live checkout (default branch is '{default_br}')"
        return None
    if len(pos_before) > 1:
        if pos0 in (default_br, "HEAD"):
            return None
        return f"git checkout {_flat(pos0)} -- <paths> in live checkout (only '{default_br}' or 'HEAD' is allowed)"
    if pos0 == default_br:
        return None
    return f"git checkout '{_flat(pos0)}' in live checkout (default branch is '{default_br}')"


def judge_restore(rest, default_br):
    if "-h" in rest or "--help" in rest:
        return None
    before_dd = rest[: rest.index("--")] if "--" in rest else rest
    sources = []
    i = 0
    while i < len(before_dd):
        w = before_dd[i]
        if w.startswith("--"):
            name, eq, val = w.partition("=")
            if name == "--source":
                if eq:
                    sources.append(val)
                    i += 1
                else:
                    sources.append(before_dd[i + 1] if i + 1 < len(before_dd) else "")
                    i += 2
                continue
            if name in RESTORE_VALUE_OPTS and not eq:
                i += 2
            else:
                i += 1
            continue
        if w.startswith("-") and w != "-":
            shorts = w[1:]
            for idx, ch in enumerate(shorts):
                if ch == "s":
                    if idx < len(shorts) - 1:
                        rem = shorts[idx + 1 :]
                        sources.append(rem[1:] if rem.startswith("=") else rem)
                    else:
                        sources.append(before_dd[i + 1] if i + 1 < len(before_dd) else "")
                        i += 1
                    break
                if f"-{ch}" in RESTORE_VALUE_OPTS:
                    if idx == len(shorts) - 1:
                        i += 1
                    break
            i += 1
            continue
        i += 1
    for src in sources:
        if src not in (default_br, "HEAD"):
            return f"git restore --source={_flat(src)} in live checkout (only '{default_br}' or 'HEAD' is allowed)"
    return None


def judge_pull(rest, default_br):
    if "-h" in rest or "--help" in rest:
        return None
    pos = []
    last_ff = None
    i = 0
    while i < len(rest):
        w = rest[i]
        if w == "--":
            pos.extend(rest[i + 1 :])
            break
        if w in ("--ff", "--no-ff", "--ff-only"):
            last_ff = w
            i += 1
            continue
        if w.startswith("--"):
            name, eq, val = w.partition("=")
            if name == "--rebase":
                if not eq or val != "false":
                    return "git pull with --rebase in live checkout"
                i += 1
                continue
            if name in PULL_VALUE_OPTS and not eq:
                i += 2
            else:
                i += 1
            continue
        if w.startswith("-") and w != "-":
            shorts = w[1:]
            for idx, ch in enumerate(shorts):
                if ch == "r":
                    return "git pull with --rebase in live checkout"
                if f"-{ch}" in PULL_VALUE_OPTS:
                    if idx == len(shorts) - 1:
                        i += 1
                    break
            i += 1
            continue
        pos.append(w)
        i += 1
    if last_ff != "--ff-only":
        return "git pull without --ff-only in live checkout"
    if not pos:
        return None
    if pos[0] != "origin":
        return f"git pull --ff-only from '{_flat(pos[0])}' in live checkout (only 'origin' is allowed)"
    if len(pos) == 1 or (len(pos) == 2 and pos[1] == default_br):
        return None
    return f"git pull --ff-only with refspec '{_flat(' '.join(pos[1:]))}' in live checkout (only '{default_br}' is allowed)"


def judge_update_ref(rest):
    if "-h" in rest or "--help" in rest:
        return None
    pos = []
    i = 0
    while i < len(rest):
        w = rest[i]
        if w == "--":
            pos.extend(rest[i + 1 :])
            break
        if w == "--stdin":
            return "git update-ref --stdin in live checkout"
        if w.startswith("--"):
            i += 1
            continue
        if w.startswith("-") and w != "-":
            shorts = w[1:]
            for idx, ch in enumerate(shorts):
                if ch == "m":
                    if idx == len(shorts) - 1:
                        i += 1
                    break
            i += 1
            continue
        pos.append(w)
        i += 1
    if pos and (pos[0] == "HEAD" or pos[0].startswith("refs/heads/")):
        return f"git update-ref {_flat(pos[0])} in live checkout"
    return None


def judge_symbolic_ref(rest):
    if "-h" in rest or "--help" in rest:
        return None
    pos = []
    delete = False
    i = 0
    while i < len(rest):
        w = rest[i]
        if w == "--":
            pos.extend(rest[i + 1 :])
            break
        if w.startswith("--"):
            if w == "--delete":
                delete = True
            i += 1
            continue
        if w.startswith("-") and w != "-":
            shorts = w[1:]
            for idx, ch in enumerate(shorts):
                if ch == "d":
                    delete = True
                if ch == "m":
                    if idx == len(shorts) - 1:
                        i += 1
                    break
            i += 1
            continue
        pos.append(w)
        i += 1
    if pos and pos[0] == "HEAD" and (delete or len(pos) >= 2):
        return "git symbolic-ref HEAD in live checkout"
    return None


def judge_clean(rest):
    if "-h" in rest or "--help" in rest:
        return None
    before_dd = rest[: rest.index("--")] if "--" in rest else rest
    i = 0
    while i < len(before_dd):
        w = before_dd[i]
        if w == "--dry-run":
            return None
        if w.startswith("--"):
            name, eq, _ = w.partition("=")
            if name == "--exclude" and not eq:
                i += 2
            else:
                i += 1
            continue
        if w.startswith("-") and w != "-":
            shorts = w[1:]
            for idx, ch in enumerate(shorts):
                if ch == "n":
                    return None
                if ch == "e":
                    if idx == len(shorts) - 1:
                        i += 1
                    break
            i += 1
            continue
        i += 1
    return "git clean in live checkout"


def repo_identity(git_args):
    """(common-dir realpath, toplevel or "") of the repository `git <git_args>`
    resolves, or None when it is not a repository (or git fails)."""
    try:
        r = subprocess.run(
            ["git", *git_args, "rev-parse", "--path-format=absolute", "--git-common-dir", "--show-toplevel"],
            capture_output=True,
            text=True,
            errors="replace",
            timeout=5,
        )
        lines = r.stdout.splitlines()
        # A bare repo (or --git-dir with no work tree) prints the common dir
        # only, or fails on --show-toplevel: take the identity from line 1.
        if not lines or not lines[0].startswith("/"):
            return None
        ident = os.path.realpath(lines[0])
        top = os.path.realpath(lines[1]) if len(lines) > 1 and lines[1].startswith("/") else ""
        return ident, top
    except Exception:
        return None


def is_dry_run(subcmd, rest):
    before_dd = rest[: rest.index("--")] if "--" in rest else rest
    for w in before_dd:
        if w == "--dry-run":
            return True
        # `push -n` is the short form; `commit -n` is --no-verify, not a dry run.
        if subcmd == "push" and w.startswith("-") and not w.startswith("--") and "n" in w[1:]:
            return True
    return False


def judge_declared(subcmd, rest, has_git_dir, gd_expanded, gd_unexpanded, cur_dir, uncertain, start_dir, ctx):
    """Declared-repos mode: record a block when a `commit` / `push` resolves to a
    repository outside `declared_ids`; every unresolvable shape allows."""
    if subcmd not in ("commit", "push") or "-h" in rest or "--help" in rest:
        return
    if is_dry_run(subcmd, rest):
        return
    if has_git_dir:
        # An absolute --git-dir does not depend on the walked directory, so an
        # uncertain cd before it still leaves the target certain.
        if gd_unexpanded or (uncertain and not gd_expanded.startswith("/")):
            return
        gd_path = gd_expanded if gd_expanded.startswith("/") else posixpath.join(cur_dir, gd_expanded)
        if not posixpath.isdir(gd_path):
            return
        found = repo_identity(["--git-dir=" + gd_path])
    else:
        if uncertain or is_in_new_worktree(start_dir, ctx) or not is_valid_dir(start_dir):
            return
        found = repo_identity(["-C", start_dir])
    if not found:
        return
    ident, top = found
    if ident in declared_ids:
        return
    ctx.blocking.append((top or ident, "", f"git {subcmd} in a repository not on the declared list"))


HOLD_FILE = "seyag-checkout-hold"
HOLD_REASON_MAX = 500
NO_HOLD_REASON = "(no reason recorded)"


def hold_reason(path):
    """The hold's reason for the fourth output line: the marker's first line,
    whitespace collapsed, at most 500 characters; empty or unreadable marker
    gives NO_HOLD_REASON."""
    try:
        with open(path, "rb") as fh:
            first = fh.readline()
    except OSError:
        return NO_HOLD_REASON
    text = " ".join(first.decode("utf-8", "replace").split())[:HOLD_REASON_MAX]
    return text or NO_HOLD_REASON


def hold_exempt(subcmd, rest):
    """A help request is never a pull into the checkout; a merge that aborts or
    quits (before any `--`) does not move its files either."""
    if "-h" in rest or "--help" in rest:
        return True
    if subcmd == "merge":
        before_dd = rest[: rest.index("--")] if "--" in rest else rest
        return "--abort" in before_dd or "--quit" in before_dd
    return False


def judge_subcommand(subcmd, rest, default_br, eff_dir):
    if subcmd == "switch":
        return judge_switch(rest, default_br)
    if subcmd == "checkout":
        return judge_checkout(rest, default_br, eff_dir)
    if subcmd == "restore":
        return judge_restore(rest, default_br)
    if subcmd == "stash":
        if "-h" in rest or "--help" in rest:
            return None
        if rest and rest[0] in ("list", "show"):
            return None
        return "git stash in live checkout"
    if subcmd in ALWAYS_BLOCK_SUBCMDS:
        if "-h" in rest or "--help" in rest:
            return None
        return f"git {subcmd} in live checkout"
    if subcmd in ABORTABLE_SUBCMDS:
        if "-h" in rest or "--help" in rest:
            return None
        before_dd = rest[: rest.index("--")] if "--" in rest else rest
        if "--abort" in before_dd or "--quit" in before_dd:
            return None
        return f"git {subcmd} in live checkout"
    if subcmd == "read-tree":
        if "-h" in rest or "--help" in rest:
            return None
        before_dd = rest[: rest.index("--")] if "--" in rest else rest
        for w in before_dd:
            if w.startswith("-") and not w.startswith("--") and ("u" in w[1:] or "m" in w[1:]):
                return "git read-tree with -u/-m in live checkout"
        return None
    if subcmd == "update-ref":
        return judge_update_ref(rest)
    if subcmd == "symbolic-ref":
        return judge_symbolic_ref(rest)
    if subcmd == "pull":
        return judge_pull(rest, default_br)
    if subcmd == "apply":
        if "-h" in rest or "--help" in rest:
            return None
        before_dd = rest[: rest.index("--")] if "--" in rest else rest
        if (
            "--apply" not in before_dd
            and "--index" not in before_dd
            and any(w in APPLY_SAFE_FLAGS for w in before_dd)
        ):
            return None
        return "git apply in live checkout"
    if subcmd == "clean":
        return judge_clean(rest)
    if subcmd == "sparse-checkout":
        if "-h" in rest or "--help" in rest:
            return None
        before_dd = rest[: rest.index("--")] if "--" in rest else rest
        first_pos = next((w for w in before_dd if not w.startswith("-")), None)
        if first_pos in SPARSE_CHECKOUT_BLOCK_SUBCMDS:
            return f"git sparse-checkout {_flat(first_pos)} in live checkout"
        return None
    if subcmd == "bisect":
        if "-h" in rest or "--help" in rest:
            return None
        first_pos = next((w for w in rest if not w.startswith("-")), None)
        if first_pos == "start":
            return "git bisect start in live checkout"
        return None
    return None


def do_export(state, args, declare):
    """`export [-n] NAME=V…`, `declare`/`typeset [-x|+x] NAME=V…`."""
    exporting = not declare
    unexport = False
    i = 0
    while i < len(args) and args[i][:1] in ("-", "+") and len(args[i]) > 1:
        opt = args[i]
        i += 1
        if opt == "--":
            break
        letters = opt[1:]
        if "f" in letters:
            return
        if opt.startswith("+"):
            if declare and "x" in letters:
                unexport = True
        elif declare:
            if "x" in letters:
                exporting = True
        elif "n" in letters:
            unexport = True
    if exporting and state.vars_disabled and args[i:]:
        for k in TRACKED_ENV:
            state.env[k] = "$"
    for w in args[i:]:
        m = ASSIGN_RE.match(w)
        name = m.group(1) if m else w
        if name not in LIVE_TRACKED_ENV:
            continue
        if unexport:
            state.env.pop(name, None)
        elif exporting and m:
            state.env[name] = "$" if state.vars_disabled else m.group(2)
        elif exporting and (state.vars_disabled or name in state.vars):
            state.env[name] = (
                "$"
                if state.vars_disabled or state.vars[name] is None
                else state.vars[name]
            )


def do_unset(state, args):
    i = 0
    while i < len(args) and args[i].startswith("-"):
        opt = args[i]
        i += 1
        if opt == "--":
            break
        if "f" in opt[1:]:
            return
    for w in args[i:]:
        state.env.pop(w, None)


def apply_runner_chdirs(prefix_words, cur_dir, uncertain, state, ctx):
    """Apply `env -C <dir>` / `env --chdir=<dir>` steps in the runner prefix;
    any other runner chdir (`sudo -D`) marks the directory uncertain."""
    i = 0
    while i < len(prefix_words):
        w = prefix_words[i]
        if w in ("-C", "--chdir"):
            step = prefix_words[i + 1] if i + 1 < len(prefix_words) else None
            cur_dir, uncertain = apply_dir_step(step, cur_dir, uncertain, state, ctx)
            i += 2
            continue
        if w.startswith("--chdir="):
            cur_dir, uncertain = apply_dir_step(w[len("--chdir=") :], cur_dir, uncertain, state, ctx)
            i += 1
            continue
        if w.startswith("-C") and len(w) > 2 and not w.startswith("--"):
            cur_dir, uncertain = apply_dir_step(w[2:], cur_dir, uncertain, state, ctx)
            i += 1
            continue
        if w == "-D" or w.startswith("--chdir"):
            return payload_cwd, True
        i += 1
    return cur_dir, uncertain


def record_worktree_add(rest, eff_dir, state, ctx):
    """When `rest` is `add [options] <path> [<commit-ish>]`, resolve `<path>`
    against `eff_dir` and record it in `ctx.new_worktrees` if the path does not
    yet exist or is an empty directory."""
    parsed = parse_worktree_add(rest)
    if not parsed or not parsed["path"]:
        return
    wt_raw = parsed["path"]
    wt_exp = expand_home(expand_vars(wt_raw, state))
    if not wt_exp or unresolvable_cd_target(wt_exp):
        return
    if wt_exp.startswith("/"):
        wt_abs = posixpath.normpath(wt_exp)
    elif eff_dir and eff_dir.startswith("/"):
        wt_abs = posixpath.normpath(posixpath.join(eff_dir, wt_exp))
    else:
        return
    if os.path.lexists(wt_abs):
        try:
            if not os.path.isdir(wt_abs) or os.listdir(wt_abs):
                return
        except OSError:
            return
    for cand in (wt_abs, posixpath.normpath(os.path.realpath(wt_abs))):
        if not any(r == cand or r.startswith(cand.rstrip("/") + "/") for r in live_roots):
            ctx.new_worktrees.add(cand)


class Context:
    def __init__(self):
        self.scratch_vars = set()
        self.blocking = []
        self.visited = set()
        self.subst_states = set()
        self.judged = set()
        self.leftovers = []
        self.leftover_mode = False
        self.new_worktrees = set()


def judge_git(argv, unwrapped, info, state, ctx):
    prefix_len = max(0, len(argv) - len(unwrapped))
    prefix = argv[:prefix_len]
    env = dict(state.env)
    p_idx = 0
    while p_idx < len(prefix):
        pw = prefix[p_idx]
        if pw == "-u" and p_idx + 1 < len(prefix):
            env.pop(prefix[p_idx + 1], None)
            p_idx += 2
            continue
        if pw.startswith("--unset="):
            env.pop(pw[len("--unset=") :], None)
            p_idx += 1
            continue
        m = ASSIGN_RE.match(pw)
        if m and m.group(1) in LIVE_TRACKED_ENV:
            env[m.group(1)] = m.group(2)
        p_idx += 1

    bypass_name = "SYG_ALLOW_UNDECLARED_REPO" if declared_ids is not None else "SYG_ALLOW_LIVE_CHECKOUT"
    if env.get(bypass_name) == "1":
        return

    cur_dir = state.cwd
    uncertain = state.unknown or not is_known_dir(cur_dir, ctx)
    if uncertain:
        cur_dir = payload_cwd
        # Declared-repos mode fails open on an uncertain walk (an unresolved
        # `cd $VAR` must not pin the target to the payload cwd); a later
        # absolute -C / env -C step can still make the directory certain.
        uncertain = True if declared_ids is not None else not is_known_dir(cur_dir, ctx)

    if info.get("chdir"):
        cur_dir, uncertain = apply_runner_chdirs(prefix, cur_dir, uncertain, state, ctx)

    has_work_tree = "GIT_WORK_TREE" in env
    work_tree_val = env.get("GIT_WORK_TREE")
    has_git_dir = "GIT_DIR" in env
    git_dir_val = env.get("GIT_DIR")

    words = unwrapped[:1] + strip_redirections(unwrapped[1:])
    args = words[1:]
    i = 0
    subcmd = None
    rest = []
    while i < len(args):
        w = args[i]
        if w == "--":
            break
        if not w.startswith("-") or w == "-":
            subcmd = w.lower()
            rest = args[i + 1 :]
            break
        if w == "-C":
            step = args[i + 1] if i + 1 < len(args) else None
            cur_dir, uncertain = apply_dir_step(step, cur_dir, uncertain, state, ctx)
            i += 2
            continue
        if w.startswith("-C") and len(w) > 2:
            cur_dir, uncertain = apply_dir_step(w[2:], cur_dir, uncertain, state, ctx)
            i += 1
            continue
        if w == "--work-tree":
            has_work_tree = True
            work_tree_val = args[i + 1] if i + 1 < len(args) else None
            i += 2
            continue
        if w.startswith("--work-tree="):
            has_work_tree = True
            work_tree_val = w[len("--work-tree=") :]
            i += 1
            continue
        if w == "--git-dir":
            has_git_dir = True
            git_dir_val = args[i + 1] if i + 1 < len(args) else None
            i += 2
            continue
        if w.startswith("--git-dir="):
            has_git_dir = True
            git_dir_val = w[len("--git-dir=") :]
            i += 1
            continue
        if w in GIT_GLOBAL_VALUE_OPTS:
            i += 2
            continue
        if w.startswith("-c") and len(w) > 2 and not w.startswith("--"):
            i += 1
            continue
        if w in ("-h", "--help", "-v", "--version"):
            return
        i += 1

    if not subcmd:
        return

    gd_expanded = expand_home(expand_vars(git_dir_val, state)) if git_dir_val is not None else None
    gd_unexpanded = has_git_dir and (not gd_expanded or unresolvable_cd_target(gd_expanded))

    start_dir = payload_cwd if (uncertain or not is_known_dir(cur_dir, ctx)) else cur_dir

    if has_git_dir:
        if gd_unexpanded or (not gd_expanded.startswith("/") and (uncertain or not is_known_dir(cur_dir, ctx))):
            repo_dir = payload_cwd
            repo_live_root = None if is_in_new_worktree(repo_dir, ctx) else worktree_live_root(repo_dir)
        else:
            gd_path = gd_expanded if gd_expanded.startswith("/") else posixpath.join(cur_dir, gd_expanded)
            gd_real = os.path.realpath(gd_path)
            repo_live_root = None
            for r in sorted(live_roots):
                if gd_real == os.path.realpath(posixpath.join(r, ".git")):
                    repo_live_root = r
                    break
    else:
        repo_live_root = None if is_in_new_worktree(start_dir, ctx) else worktree_live_root(start_dir)

    wt_live_root = None
    wt_eff_dir = start_dir
    if has_work_tree:
        wt_dir, wt_uncertain = apply_dir_step(work_tree_val, cur_dir, uncertain, state, ctx)
        if gd_unexpanded:
            wt_uncertain = True
        wt_eff_dir = payload_cwd if (wt_uncertain or not is_known_dir(wt_dir, ctx)) else wt_dir
        if not is_in_new_worktree(wt_eff_dir, ctx):
            wt_live_root = worktree_live_root(wt_eff_dir)

    if subcmd == "worktree":
        base_dir = wt_eff_dir if has_work_tree else (payload_cwd if gd_unexpanded else start_dir)
        record_worktree_add(rest, base_dir, state, ctx)
    if subcmd == "init" and not has_git_dir and not has_work_tree:
        note_git_init(rest, cur_dir, uncertain, state, ctx)
    if subcmd == "clone" and not has_git_dir and not has_work_tree:
        note_git_clone(rest, cur_dir, uncertain, state, ctx)

    if declared_ids is not None:
        judge_declared(subcmd, rest, has_git_dir, gd_expanded, gd_unexpanded, cur_dir, uncertain, start_dir, ctx)
        return

    live_root = repo_live_root or wt_live_root
    if not live_root:
        return

    # Pathspecs resolve against the directory git starts in; keep it when the
    # repository was discovered from there and no other work tree is named.
    eff_dir = start_dir if (repo_live_root and not has_git_dir and not has_work_tree) else live_root
    def_br = default_branch(live_root)
    # TASK-603: a judged subcommand's `$`-words are read resolved from the walk
    # state (a resolution replaces the word as ONE word, never split). This judge
    # passes an emptied positional list (checkout, pull, update-ref, ...), so a
    # word the helper cannot resolve is never dropped silently: it denies instead.
    dropped = None
    if subcmd in JUDGED_SUBCMDS:
        expanded = []
        for w in rest:
            resolved = expand_judged_word(w, state)
            if resolved is None:
                # The first raw word that did not resolve names the deny.
                dropped = w if dropped is None else dropped
            else:
                expanded.append(resolved)
        rest = expanded
    if subcmd in ("pull", "merge") and not hold_exempt(subcmd, rest):
        hold = os.path.join(live_root, ".git", HOLD_FILE)
        if os.path.exists(hold):
            ctx.blocking.append((live_root, def_br, f"git {subcmd} in a held live checkout", hold_reason(hold)))
            return
    if dropped is not None:
        ctx.blocking.append((live_root, def_br, f"git {subcmd} with an unresolvable word in live checkout ('{_flat(dropped)}')"))
        return
    reason = judge_subcommand(subcmd, rest, def_br, eff_dir)
    if reason:
        ctx.blocking.append((live_root, def_br, reason))


# After a mktemp binding, every later command must be one of these (judged on the
# argv the walk produces, so quoting or escaping a word cannot hide it): anything
# else could rebind or unset the name, and the binding is dropped.
SCRATCH_SAFE_COMMANDS = {"git", "mktemp", "echo", "cd", "pwd", "true", "false", ":", "test", "ls"}


def run_command(argv, state, ctx):
    bound_before = len(ctx.scratch_vars)
    note_scratch_assignment(argv, state, ctx)
    if ctx.scratch_vars and len(ctx.scratch_vars) == bound_before:
        head = argv[0].rsplit("/", 1)[-1] if argv else ""
        if head not in SCRATCH_SAFE_COMMANDS:
            ctx.scratch_vars.clear()
    unwrapped, info = unwrap_runners(argv)
    if not unwrapped:
        return
    if apply_dir_builtin(argv, state):
        if any("$" in a or "`" in a for a in argv):
            ctx.subst_states.add(state.snapshot())
        return
    raw_name = unwrapped[0]
    if set(info["runners"]) <= BUILTIN_RUNNERS:
        b_args = strip_redirections(unwrapped[1:])
        if raw_name in ("export", "declare", "typeset"):
            do_export(state, b_args, declare=raw_name != "export")
            ctx.subst_states.add(state.snapshot())
            return
        if raw_name == "unset":
            do_unset(state, b_args)
            ctx.subst_states.add(state.snapshot())
            return
    ctx.subst_states.add(state.snapshot())
    name = raw_name.rsplit("/", 1)[-1].lower()
    if name != "git":
        return
    key = (
        tuple(argv),
        state.cwd,
        state.unknown,
        tuple(sorted(state.env.items())),
        frozenset(ctx.new_worktrees),
    )
    if ctx.leftover_mode:
        if key in ctx.judged:
            return
    else:
        ctx.judged.add(key)
    judge_git(argv, unwrapped, info, state, ctx)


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

if not ctx.blocking:
    sys.exit(0)

first = ctx.blocking[0]
root, def_br, reason = first[:3]
print(root)
print(def_br)
print(reason)
if len(first) > 3:
    print(first[3])
