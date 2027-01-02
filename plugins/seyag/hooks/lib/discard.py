"""Judge one Bash command for discard-guard.sh.

Walks the command text in execution order via `shell_state.walk`; each simple
`git` command the walk reaches is judged for a form that can discard
uncommitted work or move a branch (`reset --hard|--merge`, a worktree-touching
`restore`, `clean` without a dry run, `checkout` with `--`, `.`/`:/`, two or more
positionals, `--pathspec-from-file`, `--ours/--theirs`, a single existing non-commit
path, `-f` or `-p`,
`switch --discard-changes|-f`). A hit in a repo that is not excused is the
result: one reason line on stdout, the first hit only. Under `xargs` or
`parallel` the words git gets are not all in the text: every `checkout` there
is the path form and a clean written path does not excuse it.

Excused (nothing printed):
  - the effective dir's git common dir lies under a temp root (the common dir
    decides: a linked worktree under /tmp of a repo elsewhere is not excused),
    unless `--git-dir`, `--work-tree`, GIT_DIR or GIT_WORK_TREE points git
    elsewhere (the clean-path pass below falls to that too);
  - the delegation step-0 heal: `reset --hard` (only that form, to ANY
    ref/commit — the conditions do not pin the reset's target) in a linked
    worktree whose branch matches `SYG_WORKTREE_BRANCH_RE` (default
    `^worktree-agent-`) and whose `git status --porcelain
    --untracked-files=all` is empty, with no hidden change behind it (a
    skip-worktree or assume-unchanged file on disk that differs from git's
    copy or cannot be compared with it); or, when the raw command carries the
    delegation skill's shipped step-0 literal `WT=<abs path>` assignment AND
    the quote-stripped text carries the shipped block's structural skeleton
    before the judged `reset --hard` — the WT_REAL binding line with the
    quoted `$WT` variable as the cd argument, the identity gate immediately
    followed by its `|| { echo …; exit 1; }` abort arm, and no
    `cd`/`pushd`/`-C`/`WT_REAL=`/`WT=` token — nor git's own work-tree
    re-pointers `--work-tree`/`--git-dir`/`GIT_WORK_TREE=`/`GIT_DIR=` —
    between the arm and the block's
    `else`, or between the matching `fi` and the end of the command (the
    `else`…`fi` region is not scanned: a parsed WT is non-empty, so the else
    branch never runs) — and the judged reset joins the allowance: its
    effective tree is the WT path or the payload cwd (the block verifies the
    cwd via its gate and never navigates, so its own reset judges at the
    payload cwd; a judged reset in any third tree — e.g. through a re-pointer
    hidden inside a collapsed wrapper — keeps the ask) — the same conditions
    checked at the WT path, where a failing tree condition denies and the
    deny reason names it (fail closed: a
    non-literal value, a second distinct WT value, a different repo, a dirty
    tree, a wrong branch, any missing or altered skeleton piece, an inert
    gate or a failing git call — this matches the shipped
    structure, it does not simulate bash, so anything not shaped exactly like
    the shipped block asks);
  - a path-scoped `checkout <ref> -- <paths>` or `restore` whose every path
    word is a literal — no `$`, backtick, quote, glob char (`*`, `?`, `[`),
    brace (`{`/`}`, anywhere: bash expands `{a,b}` in every position) or
    leading `~` — and whose
    `git status --porcelain --untracked-files=all [--ignored=matching for a
    non-HEAD/index source] -- <paths>` is empty at hook time (nothing
    staged, unstaged, untracked or — for a ref source — ignored under the
    paths), with the same hidden-change check over the paths. A dirty named
    path or a directory pathspec holding one denies, with the route line (commit or
    snapshot the named paths first, then retry); a variable path word, a
    `--pathspec-from-file` form or a failing git call keeps the ask (TASK-603:
    a subcommand, flag or path word is read resolved from the walk state; one
    that does not resolve asks and names it, and a bound path word denies
    like the unrolled word when it is dirty while a clean one keeps the ask);
    branch-moving forms are untouched, and a single positional is still judged
    as a path — unless it resolves to a commit: a brace-bearing revision such
    as `@{-1}`, `HEAD@{1}` or `X^{}` is literal to bash (brace expansion needs
    a comma or `..`) and passes, while an unresolved refused word (the comma
    brace `e/{a,b}`) still asks;
  - an effective dir that is not a git repo. An unresolvable `cd`/`-C` target
    (or an unknown shell state) is judged in the payload cwd's repo instead.

Imported (not piped) by `discard-guard.sh` so CPython caches its bytecode.
Runs on import; an exception propagates to the importing check module.

Contract:
  - input: command text on fd 3; env `CWD` (the payload cwd) and `DG_SESSION`
    (the payload session id, "" when absent).
  - output: `<verdict>`, a tab, then the reason text (one line, or two when a deny carries a cause or route line); nothing
    otherwise. A deny whose cause is known appends a second line to the
    reason: a cause and route for a dirty tree the delegation step-0 block
    names, a route for a staged or unstaged named path.
"""

import hashlib
import os
import posixpath
import re
import shlex
import stat
import subprocess
import sys
import tempfile

import commit_diff
import scratch_roots
from outbound import unwrap_past_env
from shell_quotes import (
    QUOTED_SPAN,
    strip_comments,
    strip_heredoc_bodies,
    strip_quoted_indexed,
    strip_redirections,
    unwrap_runners,
    wrapped_command_strings,
)
from prose_skip import executed_spans, names_shell
from shell_state import (
    State,
    _IDENT_RE,
    _track_vars,
    bind_loop_header,
    apply_dir_builtin,
    effective_state,
    expand_home,
    expand_judged_word,
    expand_vars,
    pipelines_of,
    unresolvable_cd_target,
    walk,
)

DEFAULT_BRANCH_RE = "^worktree-agent-"
LABEL_MAX = 160
_INFO = {}  # per process: several worlds may ask for the same dir

# A literal word: no variable, command substitution, glob or quote character,
# and no brace (bash expands `{a,b}` everywhere). The known uncovered shell
# expansions are deliberate: a leading `~` expands only at word start and is
# refused separately where path words are read (`paths_verdict`,
# `_single_is_path`); `!` is extglob, off by default, and history expansion is
# off in non-interactive shells (documented boundary, not a fix target).
# Porcelain cannot see skip-worktree or assume-unchanged files
# (`git ls-files -v` marks them), so an empty status — the clean pass here
# and in `step0_heal` — is followed by a `git ls-files -v` check: a file with an
# `S` or lowercase first tag denies when its working copy differs from git's
# copy or cannot be compared with it, because porcelain never reports that
# content and a checkout or restore can still overwrite it.
# Only blind-tagged files present on disk count (`_blind_differs_on_disk`): a
# tagged file absent from disk (a sparse-checkout entry outside the cone) has no
# working copy, so nothing local can be lost.
# Shared by the WT-value check (`_wt_literal`): a WT value carrying a brace or
# tilde cannot be a literal absolute path, so refusing it there stays correct.
_LITERAL_BAD = re.compile(r"[$`*?\[\"'{}]")

# A leading tilde: bash expands it to the home directory at word start (only
# there), so a path word the guard reads as one literal can really name a
# path outside the repo.
_PATH_LEADING_TILDE = re.compile(r"^~")

# The delegation block's identity gate, as it reads in the quote-stripped view
# (`strip_quoted_indexed` collapses each quoted span — `"$WT_REAL"`, the
# `$(pwd -P)` double-quoted region — into one QUOTED_SPAN placeholder), so the
# gate the shipped block carries is matched structurally: exact token order,
# whitespace-tolerant, nothing else. All three spans are capture groups and
# value-checked by the matcher: the `-n` side and the `=`'s right side must
# read the shipped `$WT_REAL`, the `=`'s left side the shipped `$(pwd -P)` —
# so an always-true comparison (any other left side) refuses. A gate inside
# quotes is gone from the view and can never match, which is the point: inert
# text is no protection.
_STEP0_GATE_VIEW = re.compile(
    r"\{\s*\[\s*-n\s+(" + re.escape(QUOTED_SPAN) + r")\s*\]\s*&&\s*\[\s*"
    + r"(" + re.escape(QUOTED_SPAN) + r")\s*=\s*(" + re.escape(QUOTED_SPAN)
    + r")\s*\]\s*;\s*\}"
)
# The gate together with its abort arm: the shipped block's gate is
# `…; } || { echo "…"; exit 1; }`. A gate whose failure does not `exit` (no
# arm, `|| true`, a bare `exit 1` without the echo block) must refuse.
_STEP0_GATE_ARM_VIEW = re.compile(
    _STEP0_GATE_VIEW.pattern
    + r"\s*\|\|\s*\{\s*echo\s+" + re.escape(QUOTED_SPAN) + r"\s*;\s*exit\s+1\s*;\s*\}"
)
# The shipped WT_REAL binding line, collapsed: `WT_REAL=$(cd "$WT"
# 2>/dev/null && pwd -P) || WT_REAL=`. The cd argument must be one quoted span
# whose VALUE is `$WT` (the variable the WT= assignment defines) — any other
# binding shape (a plain `$(pwd -P)`, a rebind to a literal or foreign dir, a
# different variable) refuses. The trailing `|| WT_REAL=` empty reset is part
# of the anchor.
_STEP0_BINDING_VIEW = re.compile(
    r"WT_REAL=\$\(cd\s+(" + re.escape(QUOTED_SPAN) + r")[^)]*pwd -P\)\s*\|\|\s*WT_REAL=(?=\s|$)"
)
# The shipped block's if header, collapsed: `if [ -n "$WT" ]; then`. Its one
# quoted span is value-checked `$WT` like the binding's (same mechanism), so
# the dead-else proof rests on the text itself, not an unchecked assumption.
_STEP0_IF_HEADER_VIEW = re.compile(
    r"if\s+\[\s+-n\s+(" + re.escape(QUOTED_SPAN) + r")\s+\]\s*;\s*then"
)
# The judged reset, in the same view: the word `reset` followed by `--hard`.
_RESET_HARD_VIEW = re.compile(r"(?<![\w.-])reset\s+--hard(?![\w-])")
# The block's `else` / `fi` keywords (word-bounded; `fi` must not match inside
# a longer word and `--show-current` must not read as `cd`).
_STEP0_ELSE_KW = re.compile(r"(?<![\w.-])else(?![\w-])")
_STEP0_FI_KW = re.compile(r"(?<![\w.-])fi(?![\w-])")
# Tokens that re-point the cwd, re-bind WT_REAL, or re-point git's own
# work-tree/git-dir between the shipped block's pieces; none may appear in
# the two scanned spans (word-bounded, so `--show-current` never reads as
# `cd` and `WT=` never matches inside a longer word — `WT_REAL=` holds no
# bare `WT=` substring either). The option-shaped git tokens match bare and
# `=`-valued forms alike (`--work-tree=` ends in `=`, outside `[\w-]`);
# global git options must precede the subcommand, so span-B placement covers
# every valid form (a post-subcommand `--work-tree` is a git error, not a
# reset), and `parse_git` resolves only `-C`, so without these the allowance
# would excuse a reset pointed at another tree.
_STEP0_SPAN_BAD = (
    re.compile(r"(?<![\w.-])cd(?![\w-])"),
    re.compile(r"(?<![\w.-])pushd(?![\w-])"),
    re.compile(r"(?<![\w.-])-C(?![\w-])"),
    re.compile(r"(?<![\w.-])WT_REAL="),
    re.compile(r"(?<![\w.-])WT="),
    re.compile(r"(?<![\w.-])--work-tree(?![\w-])"),
    re.compile(r"(?<![\w.-])--git-dir(?![\w-])"),
    re.compile(r"(?<![\w.-])GIT_WORK_TREE="),
    re.compile(r"(?<![\w.-])GIT_DIR="),
)

# The two-command step-0's heal command (the skill's SECOND step-0 command),
# read in the same quote-stripped view as the joined skeleton above. Its
# identity gate is cd-less — `[ -z "$WT" ] || [ "$(pwd -P)" = "$(realpath
# "$WT" 2>/dev/null)" ] || { echo …; exit 1; }` — and the tokenizer (which
# does not descend into `$(…)` inside double quotes) splits the realpath
# substitution's inner quotes, so the WT the gate asserts appears as the
# literal `$WT` between two spans. All four spans are capture groups and
# value-checked by the matcher: `-z`'s span the shipped `$WT`, the `=`'s
# left side the shipped `$(pwd -P)`, and the two spans flanking the literal
# `$WT` the shipped `"$(realpath "` / `" 2>/dev/null)"` — so an always-true
# comparison refuses. The abort arm is required exactly like the joined
# gate's.
_STEP0_HEAL_GATE_ARM_VIEW = re.compile(
    r"\[\s*-z\s+(" + re.escape(QUOTED_SPAN) + r")\s*\]\s*\|\|\s*\[\s*"
    + r"(" + re.escape(QUOTED_SPAN) + r")\s*=\s*(" + re.escape(QUOTED_SPAN)
    + r")\$WT(" + re.escape(QUOTED_SPAN) + r")\s*\]"
    + r"\s*\|\|\s*\{\s*echo\s+" + re.escape(QUOTED_SPAN) + r"\s*;\s*exit\s+1\s*;\s*\}"
)
# The heal command's head_sha binding, with its own abort arm.
_STEP0_HEAL_HEADSHA_VIEW = re.compile(
    r"head_sha=\$\(git\s+rev-parse\s+HEAD\s+2>/dev/null\)\s*\|\|\s*\{\s*echo\s+"
    + re.escape(QUOTED_SPAN) + r"\s*;\s*exit\s+1\s*;\s*\}"
)
# The heal `if` header: `if [ "$head_sha" != "$(git rev-parse --verify -q
# "$REQ^{commit}")" ]; then` — the tokenizer splits the substitution's inner
# quotes the same way, leaving the literal `$REQ^{commit}` between two spans.
_STEP0_HEAL_IF_VIEW = re.compile(
    r"if\s*\[\s*" + re.escape(QUOTED_SPAN) + r"\s*!=\s*" + re.escape(QUOTED_SPAN)
    + r"\$REQ\^\{commit\}" + re.escape(QUOTED_SPAN) + r"\s*\]\s*;\s*then"
)
# The heal if's four conditions, in order, each span value-checked to the
# variable or REQ spelling the shipped command binds.
_STEP0_HEAL_CATFILE_VIEW = re.compile(
    r"git\s+cat-file\s+-e\s+(" + re.escape(QUOTED_SPAN) + r")\s*2>/dev/null"
)
_STEP0_HEAL_STATUS_VIEW = re.compile(
    r"st_out=\$\(git\s+status\s+--porcelain\s+2>/dev/null\)\s*&&\s*\[\s*-z\s+("
    + re.escape(QUOTED_SPAN) + r")\s*\]"
)
_STEP0_HEAL_BRANCH_VIEW = re.compile(
    r"case\s+" + re.escape(QUOTED_SPAN)
    + r"\s+in\s+worktree-agent-\*\)\s*true\s*;;\s*\*\)\s*false\s*;;\s*esac"
)
_STEP0_HEAL_LOG_VIEW = re.compile(
    r"log_out=\$\(git\s+log\s+--oneline\s+(" + re.escape(QUOTED_SPAN)
    + r")\s*2>/dev/null\)\s*&&\s*\[\s*-z\s+(" + re.escape(QUOTED_SPAN) + r")\s*\]"
)
# The heal arm's own reset, argument quoted and value-checked `$REQ`.
_STEP0_HEAL_RESET_VIEW = re.compile(
    _RESET_HARD_VIEW.pattern + r"\s+(" + re.escape(QUOTED_SPAN) + r")"
)
# What (i) above allows as a REQ value: commit-ish characters only — no `$`,
# backtick, parens, separators or quotes, so no command can ride inside the
# assignment the pre-gate rule waves through.
_STEP0_HEAL_REQ_VALUE = re.compile(r"REQ=[0-9A-Za-z_.:+/@~-]*\Z")


# Config keys that point git at another work tree or config file, and wrapper shells.
DISCARD_CONFIG_KEYS = ("core.worktree", "include.", "includeif.")
_SHELL_PROGS = frozenset(("bash", "sh", "dash", "zsh", "ksh", "ash"))

# The git verbs `destructive()` reads: once the (expanded) subcommand names
# one, every rest word is a judged word too (TASK-603). Keep in sync with
# `destructive()`'s verb branches.
JUDGED_VERBS = frozenset({"reset", "restore", "clean", "checkout", "switch"})


class Context:
    def __init__(self):
        self.visited = set()
        self.subst_states = set()
        self.judged = set()
        self.leftovers = []
        self.leftover_mode = False
        self.config_repointed = False
        self.wrap_depth = 0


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


def _blind_differs_on_disk(cwd, paths=()):
    """True when `git ls-files -v` (over `paths`, or the whole tree when none)
    tags some file `S` or lowercase (skip-worktree / assume-unchanged) AND that
    file is on disk AND it differs from the index, cannot be compared with it,
    or git does not hold its blob (`_blobs_stored`); False when no tagged file
    does; None only when the `ls-files` call fails. A file that equals a stored
    index blob has its content in git. Callers run this on an empty porcelain,
    which still reports a staged change on a tagged file, so that entry is
    HEAD's too, except after `git add -N`: porcelain hides a tagged
    intent-to-add entry that HEAD lacks, but its index id is the empty blob's,
    so a file with any content differs.
    A blind-tagged file absent from disk holds no working copy, so the command
    can lose nothing there: that covers sparse-checkout entries outside the
    cone (with a sparse index, `ls-files` without `--sparse` expands to
    per-file `S` entries, so no collapsed directory entry reaches here).
    `-z` keeps paths unquoted; they are relative to `cwd` and stay bytes, since
    a name decoded with replacement would look absent. Any exception while
    comparing answers True (fail closed)."""
    args = ["ls-files", "-v", "-s", "-z"]
    if paths:
        args += ["--", *paths]
    out = _git_bytes(cwd, *args)
    if out is None:
        return None
    try:
        root = os.path.realpath(os.fsencode(cwd))
        parents = set()
        present = []
        for entry in out.split(b"\0"):
            if not (entry[:1] == b"S" or entry[:1].islower()):
                continue
            meta, _, path = entry.partition(b"\t")
            _, mode, oid, stage = meta.split(b" ")
            # A symlinked ancestor makes the path name a file outside the tree's
            # own directory; a missing parent resolves to the plain path.
            parent = os.path.join(root, os.path.dirname(path))
            if parent not in parents:
                if os.path.realpath(parent) != os.path.normpath(parent):
                    return True
                parents.add(parent)
            full = os.path.join(root, path)
            try:
                st = os.lstat(full)
            except FileNotFoundError:
                continue
            if stage != b"0" or not _mode_matches(st, mode):
                return True
            target = os.readlink(full) if mode == b"120000" else None
            present.append((full, oid, st.st_size if target is None else len(target), target))
        if not present:
            return False
        algo = (_git_bytes(cwd, "rev-parse", "--show-object-format") or b"").strip()
        if algo not in (b"sha1", b"sha256"):
            return True
        if not _blobs_stored(cwd, [(oid, size) for _, oid, size, _ in present]):
            return True
        for full, oid, size, target in present:
            if _worktree_oid(full, size, target, algo.decode()) != oid:
                return True
    except Exception:
        return True
    return False


def _mode_matches(st, mode):
    """True when lstat `st` has the type and owner-exec bit of index `mode`
    (a regular file or a symlink; any other mode, e.g. a gitlink, is False)."""
    if mode == b"120000":
        return stat.S_ISLNK(st.st_mode)
    if mode not in (b"100644", b"100755") or not stat.S_ISREG(st.st_mode):
        return False
    return bool(st.st_mode & 0o100) == (mode == b"100755")


def _blobs_stored(cwd, wanted):
    """True when git holds, for every (oid, size) of `wanted`, a blob of that
    size. A blob git lost or never stored leaves the working file as the only
    copy. One call for all of them; no replace refs, and no lazy fetch, so a
    blob a partial clone lacks counts as missing."""
    out = _git_bytes(
        cwd, "--no-replace-objects", "cat-file", "--batch-check",
        stdin=b"".join(oid + b"\n" for oid, _ in wanted), env={"GIT_NO_LAZY_FETCH": "1"},
    )
    return out is not None and out.splitlines() == [b"%s blob %d" % w for w in wanted]


def _worktree_oid(path, size, target, algo):
    """The blob id (hex bytes) git would give the raw content at `path`: the
    link text `target`, or for a regular file (`target` None) its `size` bytes.
    None when the file's length is no longer `size`. No git filters run, so a
    file a filter rewrites counts as different. Call it only for a path lstat
    reported as a regular file or symlink: opening a FIFO would block. A failing
    read raises (the caller answers "differs")."""
    digest = hashlib.new(algo, b"blob %d\0" % size)
    if target is not None:
        digest.update(target)
        return digest.hexdigest().encode()
    done = 0
    with open(path, "rb") as f:
        while chunk := f.read(1 << 20):
            done += len(chunk)
            if done > size:
                return None
            digest.update(chunk)
    return digest.hexdigest().encode() if done == size else None


def _git_bytes(d, *args, stdin=None, env=None):
    """As `_git_out`, but undecoded: for output holding path names, which need
    not be UTF-8. `stdin` is fed to git; `env` adds to its environment."""
    try:
        r = subprocess.run(
            ["git", "-C", d, *args],
            input=stdin, capture_output=True, env={**_git_env(), **(env or {})}, timeout=10,
        )
    except (OSError, ValueError, subprocess.SubprocessError):
        return None
    return r.stdout if r.returncode == 0 else None


def _git_out(d, *args):
    """Raw stdout of `git -C d args` (callers strip or compare it themselves), or None on failure."""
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


# The dirty-tree cause `judge_git` follows with a route line (`_step0_route_line`).
_DIRTY_CAUSE = "Cause: the WT tree is dirty (git status --porcelain --untracked-files=all is non-empty)."


def heal_tree_verdict(wt, wt_info):
    """("allow" | "deny" | "ask", cause) for the tree the step-0 WT literal
    names: the tree conditions of the delegation step-0 heal, the `Cause: `
    sentence riding every deny so the caller's deny reason can name the
    failing condition (the cause is None on allow and ask — the ask reason
    text is unchanged). Deny: the tree is the
    main tree (realpath(common) == realpath(gitdir)), its branch is None or
    does not match the branch regex (an empty branch string is a detached
    HEAD), its `git status --porcelain --untracked-files=all` is non-empty,
    or — when that status is empty — `git ls-files -v` (run at the toplevel)
    shows a skip-worktree
    or assume-unchanged file (`S` or a lowercase first tag) that differs from
    git's copy or cannot be compared with it (`_blind_differs_on_disk`), which
    porcelain cannot report. Ask (fail
    closed to the owner, never harden a guess into a deny): the configured
    SYG_WORKTREE_BRANCH_RE fails to compile (config broken, not tree bad),
    or the `git status` or `git ls-files -v` call itself fails (tree
    unobservable). Otherwise —
    linked, agent-branch, clean, no differing blind-tagged file —
    ("allow", None)."""
    _, common, gitdir = wt_info
    if os.path.realpath(common) == os.path.realpath(gitdir):
        return "deny", "Cause: the WT tree is the main tree, not a linked worktree."
    pattern = os.environ.get("SYG_WORKTREE_BRANCH_RE") or DEFAULT_BRANCH_RE
    try:
        rx = re.compile(pattern)
    except re.error:
        return "ask", None
    branch = _git_out(wt, "branch", "--show-current")
    if branch is None:
        return "deny", "Cause: the branch of the WT tree could not be read."
    branch = branch.strip()
    if not rx.search(branch):
        if branch == "":
            return (
                "deny",
                "Cause: the WT tree is on a detached HEAD, and no branch matches SYG_WORKTREE_BRANCH_RE.",
            )
        return (
            "deny",
            "Cause: the WT tree's branch '%s' does not match SYG_WORKTREE_BRANCH_RE." % branch,
        )
    status = _git_out(wt, "status", "--porcelain", "--untracked-files=all")
    if status is None:
        return "ask", None
    if status != "":
        return "deny", _DIRTY_CAUSE
    # `ls-files` lists only under its cwd while `reset --hard` is tree-wide, so
    # the blind check runs at the toplevel, not at a possibly-subdirectory `wt`.
    blind = _blind_differs_on_disk(wt_info[0])
    if blind is None:
        return "ask", None
    if blind:
        return (
            "deny",
            "Cause: the WT tree holds skip-worktree or assume-unchanged files that differ from git's copy "
            "or could not be compared with it (git status cannot report them).",
        )
    return "allow", None


def step0_heal(form, eff_dir, info):
    """True for a `reset --hard` in a clean linked worktree on an agent branch."""
    return form == "reset-hard" and heal_tree_verdict(eff_dir, info)[0] == "allow"


def _wt_literal(raw):
    """The literal absolute path of the skill's `WT=<path>` step-0 assignment in
    the raw command text, or None when there is none (or refuse the allowance:
    an unterminated quote, a double-quoted value, more than one distinct WT
    value, a relative path, a non-literal value, or a non-separator character
    welded to the close quote — bash binds the quoted piece and the suffix
    into ONE word, so `WT='/a'x` names `/ax`, a value the guard never read)."""
    vals = set()
    for m in re.finditer(r"(?:^|[\s;&|()])WT=(.*)", raw):
        v = m.group(1)
        if v.startswith("'"):
            end = v.find("'", 1)
            if end <= 0:
                return None
            rest_after = v[end + 1:]
            if rest_after and rest_after[0] not in " \t\n;&|()<>":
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


def _step0_span_clean(view, start, end):
    """True when view[start:end] holds no token that re-points the cwd, re-binds
    WT_REAL, or re-points git's own tree (`cd`, `pushd`, `-C`, `WT_REAL=`,
    `WT=`, `--work-tree`, `--git-dir`, `GIT_WORK_TREE=`, `GIT_DIR=`),
    word-bounded (the `=`-suffixed and flag tokens match anywhere word-started;
    `cd`/`pushd`/`-C`/`--work-tree`/`--git-dir` are additionally word-ended)."""
    seg = view[start:end]
    return not any(p.search(seg) for p in _STEP0_SPAN_BAD)


def _step0_structure_matches(raw):
    """True when the quote-stripped raw text carries the shipped delegation
    block's structural skeleton, in order, anchored on the WT value: the
    `if [ -n "$WT" ]; then` header (its one quoted span value-checked `$WT`,
    like the binding) opening before the WT_REAL binding line
    (`WT_REAL=$(cd "$WT" … pwd -P) || WT_REAL=` — the cd argument one quoted
    span whose value is exactly `$WT`, not a literal or foreign dir), the
    identity gate immediately followed by its abort arm (`|| { echo …;
    exit 1; }` — a gate whose failure does not exit refuses; the `=` sides
    value-checked `$WT_REAL` / `$(pwd -P)`, so an always-true comparison
    refuses), the block's
    `else` keyword with no `cd`/`pushd`/`-C`/`WT_REAL=`/`WT=` token (nor
    git's own work-tree re-pointers `--work-tree`/`--git-dir`/
    `GIT_WORK_TREE=`/`GIT_DIR=`) between
    the arm and it (span A), a matching `fi`, and no such token between the
    `fi` and the END of the command (span B runs to the end of the view: a
    literal re-pointer anywhere after the block refuses the allowance), with
    the gate before that reset. The reset
    position anchor is the FIRST adjacent-spelled `reset --hard` in the view
    — the shipped block spells its own that way, so the anchor is the
    block's; how many reset forms the whole command may carry is a separate,
    form-level check (`_reset_hard_form_count`, called from
    `wt_literal_verdict`). The `else`…`fi` region itself is NOT scanned:
    the allowance is only considered when `_wt_literal` parsed a non-empty
    absolute WT and the value-checked header proves `[ -n "$WT" ]` is the
    tested condition, so the else branch never runs. Anything else — a
    missing or altered piece, an unclean span, a gate whose failure does not
    abort, a cwd or WT_REAL re-pointed between the gate and the reset —
    refuses the allowance (fail closed: the command asks). This matches the
    shipped structure only; it does not simulate bash, and a bespoke script
    that shadows these shapes differently still asks."""
    body_free = strip_heredoc_bodies(raw)
    # Comments go first: their apostrophes would pair up and hide the code between
    # them, or leave the view unbalanced. bash never reads them.
    res = strip_quoted_indexed(strip_comments(body_free))
    if res is None:
        return False
    view, values = res
    header = _STEP0_IF_HEADER_VIEW.search(view)
    if header is None:
        return False
    if _step0_span_value(view, values, header) != "$WT":
        return False
    binding = _STEP0_BINDING_VIEW.search(view)
    if binding is None or header.start() > binding.start():
        return False
    if _step0_span_value(view, values, binding) != "$WT":
        return False
    arm = _STEP0_GATE_ARM_VIEW.search(view)
    if arm is None or binding.start() > arm.start():
        return False
    if _step0_span_value(view, values, arm, 2) != "$(pwd -P)" or _step0_span_value(
        view, values, arm, 3
    ) != "$WT_REAL":
        return False
    reset = _RESET_HARD_VIEW.search(view)
    if reset is None:
        return False
    if arm.start() >= reset.start():
        return False
    els = _STEP0_ELSE_KW.search(view, arm.end())
    if els is None or not _step0_span_clean(view, arm.end(), els.start()):
        return False
    fi = _STEP0_FI_KW.search(view, els.end())
    if fi is None or fi.start() >= reset.start():
        return False
    return _step0_span_clean(view, fi.end(), len(view))


def _step0_span_value(view, values, match, group=1):
    """The value of the `group`-th quoted span of `match` in the view, or None
    past the end of `values` (a surplus placeholder refuses — fail closed)."""
    idx = view.count(QUOTED_SPAN, 0, match.start(group))
    if idx >= len(values):
        return None
    return values[idx]


def _step0_pregate_assignments_only(pregate):
    """Rule (i) of the heal skeleton's pre-gate check: True when the view
    before the heal gate is nothing but REQ=/WT= assignment lines, comments
    and whitespace (the shipped second command's own preamble — its comments
    are already stripped from the view). Per line, blank or exactly an
    assignment word: `REQ=` with a commit-ish value only (`_STEP0_HEAL_REQ_VALUE`:
    no `$`, parens or separators, so no command can ride inside it) or `WT=`
    with one quoted span or nothing. Anything else on any line refuses."""
    for line in pregate.splitlines():
        s = line.strip()
        if not s:
            continue
        if _STEP0_HEAL_REQ_VALUE.fullmatch(s):
            continue
        if re.fullmatch(r"WT=(%s)?" % re.escape(QUOTED_SPAN), s):
            continue
        return False
    return True


def _step0_pregate_joined_intact(view, values, gate_start):
    """Rule (ii) of the heal skeleton's pre-gate check: True when the view
    before the heal gate carries a complete, internally-clean joined
    command-1 skeleton — header, WT_REAL binding, gate arm, else, matching fi
    — scanned the way `_step0_structure_matches` scans them (spans
    value-checked `$WT`, arm→else clean, the else…fi region deliberately not
    scanned) but WITHOUT the fi→END span: the heal skeleton's own span rules
    take over from the fi. This is what lets the fence judged whole keep its
    allowance while a broken command-1 skeleton (a deleted gate, an injected
    cd) keeps the ask — anything else before the gate keeps the ask."""
    pre = view[:gate_start]
    header = _STEP0_IF_HEADER_VIEW.search(pre)
    if header is None:
        return False
    if _step0_span_value(pre, values, header) != "$WT":
        return False
    binding = _STEP0_BINDING_VIEW.search(pre)
    if binding is None or header.start() > binding.start():
        return False
    if _step0_span_value(pre, values, binding) != "$WT":
        return False
    arm = _STEP0_GATE_ARM_VIEW.search(pre)
    if arm is None or binding.start() > arm.start():
        return False
    els = _STEP0_ELSE_KW.search(pre, arm.end())
    if els is None or not _step0_span_clean(pre, arm.end(), els.start()):
        return False
    return _STEP0_FI_KW.search(pre, els.end()) is not None


def _step0_heal_structure_matches(raw):
    """True when the quote-stripped raw text carries the shipped delegation
    skill's SECOND step-0 command (the self-heal) structural skeleton, in
    order: the `REQ=` assignment, the `WT=` literal assignment, the cd-less
    identity gate `[ -z "$WT" ] || [ "$(pwd -P)" = "$(realpath "$WT"
    2>/dev/null)" ] || { echo …; exit 1; }` (abort arm required; all four
    spans value-checked — `$WT`, `$(pwd -P)`, and the shipped
    `"$(realpath "` / `" 2>/dev/null)"` flanking the literal `$WT`, so an
    always-true comparison refuses), the `head_sha=` binding with its own
    abort
    arm, the heal `if` header, the four conditions (cat-file, status,
    branch case, log — each span value-checked), and the heal arm's
    `git reset --hard "$REQ"` (span value-checked), with clean spans between
    every pair of pieces and from the matching `fi` to the END of the view —
    nothing re-points the cwd or re-binds anything between the gate and the
    reset, and nothing does after the block. The region BEFORE the gate must
    be either (i) REQ=/WT= assignments, comments and whitespace only
    (`_step0_pregate_assignments_only` — the shipped second command judged
    alone) or (ii) a complete, internally-clean joined command-1 skeleton
    (`_step0_pregate_joined_intact` — the fence judged whole): a mutated
    command-1 skeleton (a deleted gate, an injected cd) or any other pre-gate
    content refuses the allowance (fail closed: the command asks). The
    tokenizer rules are the joined matcher's: comments and heredoc bodies
    count nothing, an unterminated quote refuses, quoted text is inert."""
    body_free = strip_heredoc_bodies(raw)
    res = strip_quoted_indexed(strip_comments(body_free))
    if res is None:
        return False
    view, values = res
    gate = _STEP0_HEAL_GATE_ARM_VIEW.search(view)
    if gate is None:
        return False
    for grp, want in ((1, "$WT"), (2, "$(pwd -P)"), (3, "$(realpath "), (4, " 2>/dev/null)")):
        if _step0_span_value(view, values, gate, grp) != want:
            return False
    if not (
        _step0_pregate_assignments_only(view[: gate.start()])
        or _step0_pregate_joined_intact(view, values, gate.start())
    ):
        return False
    head = _STEP0_HEAL_HEADSHA_VIEW.search(view, gate.end())
    if head is None or not _step0_span_clean(view, gate.end(), head.start()):
        return False
    ifh = _STEP0_HEAL_IF_VIEW.search(view, head.end())
    if ifh is None or not _step0_span_clean(view, head.end(), ifh.start()):
        return False
    pos = ifh.end()
    for rx, checks in (
        (_STEP0_HEAL_CATFILE_VIEW, ((1, "$REQ^{commit}"),)),
        (_STEP0_HEAL_STATUS_VIEW, ((1, "$st_out"),)),
        (_STEP0_HEAL_BRANCH_VIEW, ()),
        (_STEP0_HEAL_LOG_VIEW, ((1, "$REQ..HEAD"), (2, "$log_out"))),
    ):
        m = rx.search(view, pos)
        if m is None or not _step0_span_clean(view, pos, m.start()):
            return False
        for grp, want in checks:
            if _step0_span_value(view, values, m, grp) != want:
                return False
        pos = m.end()
    reset = _STEP0_HEAL_RESET_VIEW.search(view, pos)
    if reset is None or not _step0_span_clean(view, pos, reset.start()):
        return False
    if _step0_span_value(view, values, reset) != "$REQ":
        return False
    fi = _STEP0_FI_KW.search(view, reset.end())
    if fi is None:
        return False
    if not _step0_span_clean(view, reset.end(), fi.start()):
        return False
    return _step0_span_clean(view, fi.end(), len(view))


def _bare(text):
    """`text` without quotes and backslashes: a span keeps the quotes the tokenizer dropped from its word."""
    return re.sub(r"[\"'\\]", "", text)


_ABSENT = object()  # a name absent from state.vars, as distinct from a None value


def _bind_stage(argv, state):
    """Bind into `state` what one stage's tokens change, as the judgment walk
    binds it (`shell_state._track_vars`: all-assignment stages,
    export/declare/typeset/local/readonly, read, unset — a mixed stage such as
    `V=log git $V --hard` binds nothing, since that prefix only reaches git's
    environment; plus the walk's for/select header rule,
    `bind_loop_header`). Returns the names whose tracked value the stage
    changed. Used by `_scan_reset_hard`, which keeps its own state so the
    count reads what the walker reads.
    A name that was already tracked, or that the hook's own environment
    holds a value for, becomes unknown once the text binds it rather than
    taking the new value: the judgment walk keeps forked worlds (`||` keeps
    the success world; subshells, `&` and case arms merge the entry back)
    and its other world reads the environment, so after a rebinding stage
    the earlier value may still hold in a world that runs a later stage, and
    one linear state cannot hold both — an unreadable word counts,
    over-counting asks and never excuses. An environment value is tested by
    truthiness, `expand_vars`'s own rule: an empty value already leaves the
    word unresolvable. The trade is that a straight-line rebind (`V=reset;
    V=log; git $V --hard`, where bash runs `log`) counts too."""
    if not argv:
        return []
    pre = dict(state.vars)
    _track_vars(argv, state)
    if (
        argv[0] in ("for", "select")
        and len(argv) > 2
        and argv[2] == "in"
        and isinstance(argv[1], str)
        and _IDENT_RE.match(argv[1])
    ):
        items = []
        for t in argv[3:]:
            if t == "do":
                break
            if isinstance(t, str):
                items.append(t)
        bind_loop_header(argv[0], argv[1], items, state)
    changed = [n for n in set(pre) | set(state.vars) if pre.get(n, _ABSENT) != state.vars.get(n, _ABSENT)]
    for n in changed:
        if n in pre or os.environ.get(n):
            state.vars[n] = None
    return changed


def _scan_git_stage(subcmd, rest, state):
    """0 or 1: whether one `git` stage is a `reset-hard` occurrence, its words
    read resolved from `state` (TASK-603 — the same reading `judge_git` gives
    the walk's state, so the count stays the walker's denominator). A stage
    with no subcommand runs nothing. A subcommand that resolves to another
    verb counts nothing (`git log $REF`). A subcommand or rest word that does
    not resolve may be `reset` or `--hard` (a rest word after `reset` can be
    either: `reset HEAD --hard`), so it counts: over-counting asks, and the
    allowance must never under-count a second reset."""
    if subcmd is None:
        return 0
    verb = expand_judged_word(subcmd, state)
    if verb is None:
        return 1
    if verb != "reset":
        return 0
    expanded = []
    for w in rest:
        x = expand_judged_word(w, state)
        if x is None:
            return 1
        expanded.append(x)
    return 1 if destructive(verb, expanded) == "reset-hard" else 0


def _scan_reset_hard(text, shell_fed=None, state=None):
    """The `reset-hard` git occurrences `text` carries, counted occurrence-
    exactly over the same decomposition the judgment walk applies (its
    `_tokens_of` tokenizer, per-stage commands, `wrapped_command_strings`
    wrapper recursion, `substitution_spans` for `$(…)`/backtick spans — the
    `_run_pipeline` recursion sites). Each textual occurrence appears exactly
    once: pipelines and spans come from paren/quote structure, never from
    world forking, and `substitution_spans` returns only outermost spans, so
    nested `$(a $(b))` is scanned once through `a $(b)`. A span the tokenizer
    kept glued into a word is scanned through its content (the walk's
    matched-span recursion); a span it SPLIT into tokens is already counted
    as this level's own commands, so its content is not recursed a second
    time. Recursion is finite:
    every wrapper argument and span content is strictly shorter than its
    text, so no cap is needed (and none may exist: the judgment walk's
    leftover replay judges spans past MAX_WRAPPER_DEPTH too, so capping here
    would under-count and could excuse a deeply wrapped second reset).
    `shell_fed` (None: decided here by `names_shell(text)`) is carried down
    the recursion, so a span nested in text a shell runs is counted too.
    `state` (None: fresh) carries the variables the scanned text binds, in
    stage order, bound exactly as the walk binds them (`_track_vars`, plus
    the walk's for/select header rule: TASK-603, so a variable-carried
    `reset --hard` counts): a stage's git words read resolved from the state
    the stages before it left, a name bound again reading unknown
    (`_bind_stage`). A wrapper's text gets a copy of the state at
    its stage; a substitution span, whose place in the order is not known
    here, gets the state this text STARTED with minus every name whose
    tracked value this text changes (by value diff, so an export, a
    declaration, a read target or a loop binding counts too) — never a later
    value, which could read a real reset as another verb."""
    if shell_fed is None:
        shell_fed = names_shell(text)
    if state is None:
        state = State("", payload_cwd="")
    entry = state.copy()
    rebound = set()
    total = 0
    pipelines, scan_text = pipelines_of(text)
    stage_words = []
    for stages in pipelines:
        for argv in stages:
            stage_words.append((argv, " ".join(argv)))
            rebound.update(_bind_stage(argv, state))
            unwrapped, _ = unwrap_runners(argv)
            if not unwrapped:
                continue
            args = strip_redirections(unwrapped[1:])
            _, subcmd, rest = commit_diff.parse_git(args, "")
            if unwrapped[0].rsplit("/", 1)[-1].lower() == "git":
                total += _scan_git_stage(subcmd, rest, state)
            elif subcmd is not None and destructive(subcmd, rest) == "reset-hard":
                total += 1
            joined = shlex.join(argv)
            for inner in wrapped_command_strings(joined):
                total += _scan_reset_hard(inner, shell_fed, state.copy())
    for name in rebound:
        entry.vars[name] = None
    for span in executed_spans(scan_text, shell_fed):
        # A span glued into a stage word (`X="$(git reset --hard)"`) is judged
        # through its content, like the walk's matched-span recursion; a span
        # the tokenizer SPLIT (`X=$(git reset --hard)` unquoted) is already
        # counted above as this level's own commands — recursing into it too
        # would count one occurrence twice. Compared without quotes, since the
        # tokenizer drops the quotes a span keeps; a false match only over-counts, which asks.
        glued = any(
            _bare(f"$({span})") in _bare(w) or _bare(f"`{span}`") in _bare(w)
            for argv, joined in stage_words
            for w in argv + [joined]
        )
        if glued:
            total += _scan_reset_hard(span, shell_fed, entry.copy())
    return total


def _reset_hard_form_count(raw):
    """How many `reset-hard` git forms a full judgment walk of `raw` judges —
    the count is taken occurrence-exactly by `_scan_reset_hard` over the
    walk's own decomposition, not by replaying the walk: a fresh `walk` visit
    stream cannot yield this number. One occurrence is visited once per
    reaching world (uncertain cd or variable states multiply worlds, and the
    leftover replay re-walks spans), so visits over-count; deduplicating
    visits by argv silently merges two distinct chained occurrences spelled
    identically (the block's own `git reset --hard "$REQ"` chained again,
    after a `cd`, would dedup to one and be excused). What the walker judges
    is still the denominator: any spelling `destructive()` classifies as
    `reset-hard` counts (`reset -q --hard`, `reset HEAD --hard`), a reset
    inside a quoted wrapper (`bash -c`, `eval`) counts, and a reset only
    mentioned in a comment or a heredoc body counts nothing (the tokenizer
    drops both before any command is read)."""
    return _scan_reset_hard(raw)


def wt_literal_verdict(raw, form, info, payload_cwd=""):
    """"allow" | "ask" | "deny" paired with a `Cause: ` sentence on every deny
    (None otherwise) for the raw command against the delegation
    skill's shipped step-0 shape. "allow" when the raw text carries the
    literal `WT=<abs path>` assignment naming a clean linked worktree on an
    agent branch of the repo being judged, AND the quote-stripped text carries
    the shipped step-0 structural skeleton around the command's SINGLE reset
    --hard, in EITHER shipped form: the joined block's skeleton — the
    `if [ -n "$WT" ]; then` header (value-checked `$WT`), the
    WT_REAL binding (cd argument the quoted `$WT` variable), the identity
    gate with its `|| { echo …; exit 1; }` abort arm, and clean spans between
    the arm, the `else`, the matching `fi` and the END of the command — so the
    gate's failure aborts, nothing re-points the cwd or re-binds WT_REAL
    between the gate and the reset or anywhere after the block — OR the
    two-command form's second command (the self-heal), whose skeleton and
    whose pre-gate rule `_step0_heal_structure_matches` pins: the heal
    command re-declares `WT=` and asserts identity via `realpath` without a
    `cd`, judged alone (nothing but REQ=/WT= assignments before its gate) or
    as the fence whole (a complete, clean joined command-1 skeleton before
    the gate). Either skeleton, and a full
    judgment walk of the raw text reaches
    EXACTLY ONE `reset-hard` form, the block's own: the walker judges any
    spelling whose flags hold `--hard` (`reset -q --hard`, `reset HEAD
    --hard`) and recurses into quoted wrappers (`bash -c`, `eval`), so a
    second reset of any shape, in any tree, keeps the ask — and the judged
    reset joins the allowance: its toplevel is the parsed WT path or the
    payload cwd (`payload_cwd`; the block verifies the cwd via its gate and
    never navigates, so its own reset judges at the payload cwd, while a
    judged reset in any third tree — e.g. reached through a re-pointer hidden
    inside a collapsed wrapper — keeps the ask). "deny" when the
    block shape holds but the tree the WT names fails a tree condition
    (`heal_tree_verdict`: unresolvable as a repo, not linked, dirty, holding a
    differing blind-tagged file, or a branch not matching) — the paired cause names the
    failing condition. The tree check runs before the reset-form count, so a
    bad WT tree denies even when a second reset form would otherwise keep the
    ask (pinned by R34). Anything else keeps ("ask", None): this matches the
    shipped structure, it does not simulate bash."""
    if form != "reset-hard" or not raw:
        return "ask", None
    wt = _wt_literal(raw)
    if wt is None:
        return "ask", None
    if not (_step0_structure_matches(raw) or _step0_heal_structure_matches(raw)):
        return "ask", None
    wt_info = git_info(wt)
    if wt_info is None:
        return "deny", "Cause: the WT path does not resolve to a git repository."
    if os.path.realpath(wt_info[1]) != os.path.realpath(info[1]):
        return "deny", "Cause: the WT tree belongs to a different repository."
    if os.path.realpath(info[0]) != os.path.realpath(wt) and os.path.realpath(
        info[0]
    ) != os.path.realpath(payload_cwd):
        return "ask", None
    verdict, cause = heal_tree_verdict(wt, wt_info)
    if verdict == "deny":
        return "deny", cause
    if _reset_hard_form_count(raw) != 1:
        return "ask", None
    return verdict, None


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


def paths_verdict(eff_dir, rest, form):
    """"clean" | "dirty" | "opaque" for a path-scoped checkout/restore.
    "clean" when every literal path word of the form is clean against HEAD
    and the index at hook time (empty porcelain). A path word is literal only
    when it holds no `$`, backtick, quote, glob char (`*`, `?`, `[`), brace
    (`{`/`}` anywhere — bash expands `{a,b}` and the unexpanded word would
    match no pathspec) and does not start with `~` (tilde expands at word
    start; a mid-word `~` does not, and `!` extglob is off by default with
    history expansion off non-interactive — documented boundary). "opaque"
    when the form has no literal path words to check (`_paths_of` None), any
    path word is non-literal, or the git call fails (fail closed to the
    owner's judgment). "dirty" when the literal paths hold any porcelain
    content (staged, unstaged, untracked or — for a ref source — ignored),
    or — when the porcelain status is EMPTY — when `git ls-files -v` shows a
    skip-worktree or assume-unchanged file under them (tag `S` or a lowercase
    first letter) that differs from git's copy or cannot be compared with it
    (`_blind_differs_on_disk`): porcelain cannot report such a file's
    working-copy content, and the checkout or restore would overwrite it
    unasked.
    Config-independent: `--untracked-files=all` so `status.showUntrackedFiles=no`
    cannot hide untracked files, plus `--ignored=matching` when the source is
    a ref other than HEAD or the index — such a ref can overwrite an ignored
    worktree file plain porcelain never shows (a known over-deny for ignored
    files under paths the ref would not touch; whether it is accepted is
    parked with the owner)."""
    return _paths_porcelain(eff_dir, rest, form)[0]


def _paths_porcelain(eff_dir, rest, form):
    """(verdict, porcelain) for a path-scoped checkout/restore: the verdict is
    `paths_verdict`'s; the porcelain is the status text it judged, or None in
    the "opaque" cases (no literal path words, or a failing git call).
    `judge_git` calls this once and reads the porcelain again for a dirty
    deny's route line (`_has_tracked_change`)."""
    paths = _paths_of(form, rest)
    if paths is None:
        return "opaque", None
    if any(_LITERAL_BAD.search(w) or _PATH_LEADING_TILDE.search(w) for w in paths):
        return "opaque", None
    args = ["status", "--porcelain", "--untracked-files=all"]
    if not _source_is_head_or_index(form, rest):
        args.append("--ignored=matching")
    status = _git_out(eff_dir, *args, "--", *paths)
    if status is None:
        return "opaque", None
    if status == "":
        blind = _blind_differs_on_disk(eff_dir, paths)
        if blind is None:
            return "opaque", None
        if blind:
            return "dirty", status
    return ("clean" if status == "" else "dirty"), status


def _has_tracked_change(status):
    """True when porcelain `status` holds at least one staged or unstaged
    entry. Untracked (`??`) and ignored (`!!`) entries do not count: for those
    alone there is nothing to commit or snapshot, so the deny carries no route
    line (the over-deny on untracked-only paths is a separate question)."""
    return any(len(line) > 2 and line[:2] not in ("??", "!!") for line in status.splitlines())


# The shipped block's own clean precondition, in the same `&&` chain as its
# reset: the reset is unreachable while the tree is dirty only when the text
# carries it, so the deny's route line claims that only for text that does.
_STEP0_CLEAN_PRECONDITION = 'git status --porcelain 2>/dev/null) && [ -z "$st_out" ]'
_STEP0_CLEAN_ROUTE = "- the self-heal's reset is unreachable while the tree is dirty"


def _step0_route_line(wt, raw):
    """The route line for a step-0 deny whose cause is `_DIRTY_CAUSE`: the
    dirty path count and how to proceed. Called only after `heal_tree_verdict`
    named that cause, so it re-checks nothing; a status read that fails or
    comes back empty (the tree changed since) drops the count, not the route.
    Never raises: this runs on the deny path, where an exception would fail
    the whole guard open."""
    status = _git_out(wt, "status", "--porcelain", "--untracked-files=all") if wt else None
    count = " (%d path(s) dirty)" % len(status.splitlines()) if status else ""
    line = "route: commit or clean the unit worktree%s, then rerun the step-0 self-heal command (the second step-0 command)" % count
    if _STEP0_CLEAN_PRECONDITION in raw:
        line += " " + _STEP0_CLEAN_ROUTE
    return line


def _word_resolves_commit(eff_dir, word):
    """True when git resolves `word` to a commit in `eff_dir`
    (`rev-parse --verify --quiet '<word>^{commit}'` exits 0). Any failure —
    non-zero, missing git, subprocess error — answers False (the caller then
    keeps the hit; fail closed)."""
    return _git_out(eff_dir, "rev-parse", "--verify", "--quiet", word + "^{commit}") is not None


def _single_is_path(eff_dir, word):
    """True when the lone checkout word must be judged as a path hit: it
    names an existing path that is not a commit, OR it carries a brace
    (`{`/`}` anywhere), a leading tilde, or any other character the literal
    path-word check refuses (`_LITERAL_BAD`: the glob characters `*`, `?`,
    `[`, and quotes) that bash can expand into real paths the unexpanded
    `lexists` test cannot see. A refused word that RESOLVES to a commit is a
    revision, not a path — bash brace expansion needs a comma or `..`, so
    `@{-1}`, `HEAD@{1}` and `X^{}` are literal revisions bash never expands,
    and they answer False (excused); an unresolved refused word (the comma
    brace `e/{a,b}`) answers True (hit — fail closed, consistent with
    `paths_verdict`'s literalism). Called with a word `judge_git` already
    read resolved (TASK-603); a word that did not resolve never reaches
    here — it asks."""
    # Unreachable from judge_git since TASK-603 (an unresolved word asks before
    # this call); kept for a direct caller passing a raw word.
    if "$" in word or "`" in word:
        return False
    if _LITERAL_BAD.search(word) or _PATH_LEADING_TILDE.search(word):
        return not _word_resolves_commit(eff_dir, word)
    if not os.path.lexists(posixpath.join(eff_dir, word)):
        return False
    return _git_out(eff_dir, "rev-parse", "--verify", "--quiet", word + "^{commit}") is None


def _is_discard_env(name):
    return name in commit_diff.REPO_ENV or name.startswith("GIT_CONFIG")


def _prefix_repointed(argv, unwrapped):
    prefix = commit_diff.cmd_prefix(argv, unwrapped)
    return any(w.startswith("GIT_CONFIG") or ("=" in w and w.partition("=")[0].rstrip("+") in commit_diff.REPO_ENV) for w in prefix)


def env_repointed(argv, unwrapped, state):
    """True when a repo/config env var is assigned on this command or earlier."""
    for name in list(state.vars):
        if _is_discard_env(name):
            state.env[name] = state.vars[name] or ""
    if state.vars_disabled:
        state.env.setdefault("GIT_DIR", "")
    return _prefix_repointed(argv, unwrapped) or any(_is_discard_env(k) for k in state.env) or any(
        w.startswith("GIT_CONFIG") or ("=" in w and w.partition("=")[0].rstrip("+") in commit_diff.REPO_ENV) for w in argv
    )


def judge_git(unwrapped, state, payload_cwd, session_id, raw="", fanout=False, repointed=False, ctx=None):
    """The (verdict, reason) pair for a hit — verdict "ask" or "deny" — else
    None. `raw` is the full command text the
    walk reached this git occurrence in (the step-0 WT-literal verdict scans
    it; the judged words alone cannot carry the block's `WT=` assignment).
    `fanout`: git runs under xargs or parallel, which append words the text
    does not show (stdin, an arg file, `:::` inputs). Those words can be
    paths, so every `checkout` is then the path form, and no checkout or
    restore passes as clean on its written path words alone.
    `repointed` (`env_repointed`), like --git-dir or --work-tree on the
    command: git acts on another tree than `eff_dir`, so neither a temp-root
    `eff_dir` nor paths that are clean there excuse it.
    TASK-603: the subcommand word, and — once it names a `JUDGED_VERBS` verb —
    every rest word, is read resolved from the walk state
    (`shell_state.expand_judged_word`: one word, never split). A word that
    does not resolve asks and names it: the guard cannot read what git runs.
    A path word that was variable-carried and resolves to a CLEAN path keeps
    the ask it always had (nothing that asks today goes silent); one that
    resolves to a dirty path denies like the unrolled form."""
    args = strip_redirections(unwrapped[1:])
    base = payload_cwd if state.unknown else state.cwd
    eff_dir, subcmd, rest = commit_diff.parse_git(args, base)
    if subcmd is None:
        return None
    global_args = args[: len(args) - len(rest) - 1]
    verb = expand_judged_word(subcmd, state)
    if verb == "config" and ctx is not None:
        if commit_diff.config_writes_key([expand_vars(w, state) for w in rest], DISCARD_CONFIG_KEYS):
            ctx.config_repointed = True
        return None
    form = None
    dropped = None
    carried = False
    if verb is None:
        dropped = subcmd
    elif verb in JUDGED_VERBS:
        expanded = []
        for w in rest:
            resolved = expand_judged_word(w, state)
            if resolved is None:
                # the first raw word that did not resolve names the ask
                dropped = dropped if dropped is not None else w
            else:
                expanded.append(resolved)
            carried = carried or "$" in w or "`" in w
        if dropped is None:
            rest = expanded
            form = destructive(verb, rest)
    if fanout and verb == "checkout":
        form = "checkout"
    if form is None and dropped is None:
        return None
    eff_dir = expand_home(expand_vars(eff_dir, state))
    if unresolvable_cd_target(eff_dir):
        eff_dir = payload_cwd
    repointed = repointed or commit_diff.global_repoints(global_args, DISCARD_CONFIG_KEYS)
    info = git_info(eff_dir)
    if info is None and not repointed:
        return None
    if info is not None and not repointed and under_temp(info[1], session_id):
        return None
    if dropped is not None:
        # an unreadable word gets no step-0 allowance and no path verdict
        wt_v, wt_cause, pv, porcelain = "ask", None, "opaque", None
    else:
        if not repointed and form == "checkout-single" and not _single_is_path(eff_dir, _checkout(rest)[1]):
            return None
        if not repointed and step0_heal(form, eff_dir, info):
            return None
        wt_v, wt_cause = ("ask", None) if repointed else wt_literal_verdict(raw, form, info, payload_cwd)
        if wt_v == "allow":
            return None
        pv, porcelain = _paths_porcelain(eff_dir, rest, form) if info is not None else ("opaque", None)
        if pv == "clean" and (fanout or repointed or carried):
            pv = "opaque"
    if pv == "clean":
        return None
    words = " ".join(["git"] + args)
    if len(words) > LABEL_MAX:
        words = words[:LABEL_MAX]
    if wt_v == "deny" or pv == "dirty":
        # a deny has no prompt behind it, so it must not tell the reader to approve one
        advice = [
            "Refused: there is no prompt to approve. Deal with the work or condition this protects "
            "(commit or copy it elsewhere, or fix the named cause), then retry.",
        ]
    else:
        advice = [
            "Ask the owner before git reset/restore/clean/checkout of paths.",
            "If the owner already said yes, approve the prompt.",
        ]
    target = info[0] if info is not None else "a re-pointed repository"
    sentences = [
        f"DISCARD GUARD — '{words}' can discard uncommitted work or move a branch in {target}.",
        *advice,
        "Unstage-only (restore --staged) and reset --soft/--mixed pass; "
        "so do temp-dir fixture repos and the delegation step-0 heal.",
    ]
    if wt_v == "deny" and wt_cause:
        sentences.append(wt_cause)
    if dropped is not None:
        sentences.append(f"Cause: the judged word '{dropped[:LABEL_MAX]}' does not resolve, so the git words it carries cannot be read.")
    sentences.append("Off switch: SYG_DISABLE=discard.")
    reason = " ".join(sentences)
    if wt_v == "deny":
        if wt_cause == _DIRTY_CAUSE:
            reason += "\n" + _step0_route_line(_wt_literal(raw), raw)
        return ("deny", reason)
    if pv == "dirty":
        if porcelain and _has_tracked_change(porcelain):
            reason += "\nroute: commit or snapshot the named paths first, then retry"
        return ("deny", reason)
    return ("ask", reason)


def _main():
    cmd = os.fsdecode(open(3, "rb").read()).removesuffix("\n")
    payload_cwd = os.environ.get("CWD", "")
    session_id = os.environ.get("DG_SESSION", "")

    def run_command(argv, state, ctx):
        for k in list(state.vars):
            if _is_discard_env(k): state.env[k] = state.vars[k] or ""
        if state.vars_disabled: state.env.setdefault("GIT_DIR", "")
        unwrapped, runner = unwrap_past_env(argv)
        if not unwrapped: return
        if apply_dir_builtin(argv, state):
            if any("$" in a or "`" in a for a in argv): ctx.subst_states.add(state.snapshot())
            return
        eff_state = effective_state(state, runner)
        ctx.subst_states.add(eff_state.snapshot())
        name = unwrapped[0].rsplit("/", 1)[-1].lower()
        if name != "git":
            pref = _prefix_repointed(argv, unwrapped)
            if pref or runner.get("chdir"):
                inners = wrapped_command_strings(shlex.join(unwrapped))
                if inners:
                    child = eff_state.copy()
                    if pref: child.env.setdefault("GIT_DIR", "")
                    if ctx.wrap_depth < 8:
                        ctx.wrap_depth += 1
                        try:
                            for inner in inners: walk(inner, 1, child.copy(), ctx, run_command)
                        finally: ctx.wrap_depth -= 1
                    else:
                        ctx.subst_states.add(child.snapshot())
                        ctx.leftovers.extend((inner, 8) for inner in inners)
                elif pref and name in _SHELL_PROGS:
                    state.env.setdefault("GIT_DIR", "")
            return
        repointed = env_repointed(argv, unwrapped, eff_state) or ctx.config_repointed or (runner.get("chdir") and eff_state.unknown)
        wkey = (tuple(argv), eff_state.cwd, eff_state.unknown, tuple(sorted(eff_state.env.items())), tuple(sorted(eff_state.vars.items())))
        if ctx.leftover_mode:
            if wkey in ctx.judged: return
        else: ctx.judged.add(wkey)
        hit = judge_git(unwrapped, eff_state, payload_cwd, session_id, cmd, runner["fanout"], repointed, ctx)
        if hit is not None:
            print(hit[0] + "\t" + hit[1])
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


# No catch-all around the walk: an error here means the command was not
# judged, and the importing check module lets it reach the runner, which
# blocks for a fail-closed hook and allows otherwise (lib/fail_closed.py).
_main()
