"""Git repository inspection and blind-change hashing helpers for `discard.py`.

Stdlib-only helper split out of `plugins/seyag/hooks/lib/discard.py` to keep
that file comfortably under the 1500-line ceiling.

No top-level side effects: importing this module runs nothing.
"""

import hashlib
import os
import posixpath
import stat
import subprocess

_INFO = {}  # per process: several worlds may ask for the same dir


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
