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


def _git_run_bytes(d, *args, stdin=None, env=None, literal_pathspecs=False):
    """Run `git [-C d] args` and return `(returncode, stdout_bytes)`, or None
    on launch/timeout error. Keeps stdout undecoded for path names that need
    not be UTF-8."""
    cmd = ["git"]
    if literal_pathspecs:
        cmd.append("--literal-pathspecs")
    cmd += ["-C", d, *args]
    try:
        r = subprocess.run(
            cmd,
            input=stdin, capture_output=True, env={**_git_env(), **(env or {})}, timeout=10,
        )
    except (OSError, ValueError, subprocess.SubprocessError):
        return None
    return r.returncode, r.stdout


def _git_bytes(d, *args, stdin=None, env=None):
    """As `_git_out`, but undecoded: for output holding path names, which need
    not be UTF-8. `stdin` is fed to git; `env` adds to its environment."""
    res = _git_run_bytes(d, *args, stdin=stdin, env=env)
    return res[1] if res is not None and res[0] == 0 else None


def _parse_pathspec(word, eff_dir, wt_top):
    """Parse git pathspec magic on a literal path word into
    `(kind, base_dir, rel_path)` where `kind` is `"path"`, `"exclude"`, or
    `"opaque"` (unsupported or malformed magic — fail closed)."""
    if not word.startswith(":"):
        return "path", eff_dir, word
    if word.startswith(":("):
        end = word.find(")", 2)
        if end < 0:
            return "opaque", None, None
        tokens = [t for t in word[2:end].split(",") if t]
        if "exclude" in tokens:
            return "exclude", None, None
        if any(t not in ("top", "literal", "glob") for t in tokens):
            return "opaque", None, None
        return "path", wt_top if "top" in tokens else eff_dir, word[end + 1:]
    from_top = False
    exclude = False
    i = 1
    while i < len(word) and word[i] in "/!^":
        if word[i] == "/":
            from_top = True
        else:
            exclude = True
        i += 1
    if i < len(word) and word[i] == ":":
        i += 1
    elif i == 1:
        if len(word) > 1 and not word[1].isalnum():
            return "opaque", None, None
        return "path", eff_dir, word
    if exclude:
        return "exclude", None, None
    return "path", wt_top if from_top else eff_dir, word[i:]


def non_dir_ancestor(eff_dir, wt_top, paths):
    """True when some pathspec word has a proper ancestor inside `wt_top`
    (or the path itself when written with trailing `/`, `/.`, or `/..`) that
    exists on disk (`os.lstat`) and is not a real directory (regular file,
    symlink including symlink to a directory, FIFO, etc.).
    Returns None when no definite non-dir ancestor is found but some word uses
    unsupported/malformed pathspec magic or `lstat` fails unexpectedly (fail
    closed to ask). Returns False otherwise."""
    wt_real = os.path.realpath(wt_top)
    wt_norm = posixpath.normpath(wt_top)
    saw_opaque = False
    for word in paths:
        kind, base, rel = _parse_pathspec(word, eff_dir, wt_top)
        if kind == "exclude":
            continue
        if kind == "opaque":
            saw_opaque = True
            continue
        if not rel:
            continue
        trimmed = rel.rstrip("/")
        as_dir = (
            rel.endswith("/")
            or trimmed.endswith("/.")
            or trimmed.endswith("/..")
            or trimmed in (".", "..")
        )
        if rel.startswith("/"):
            joined = posixpath.normpath(rel)
            if joined.startswith(wt_real + "/"):
                rel_from_top = joined[len(wt_real) + 1:]
            elif joined.startswith(wt_norm + "/"):
                rel_from_top = joined[len(wt_norm) + 1:]
            else:
                continue
        else:
            base_real = os.path.realpath(base)
            joined = posixpath.normpath(posixpath.join(base_real, rel))
            if joined.startswith(wt_real + "/"):
                rel_from_top = joined[len(wt_real) + 1:]
            else:
                continue
        parts = [c for c in rel_from_top.split("/") if c]
        to_check = parts if as_dir else parts[:-1]
        cur = wt_real
        for comp in to_check:
            cur = posixpath.join(cur, comp)
            try:
                st = os.lstat(cur)
            except FileNotFoundError:
                break
            except NotADirectoryError:
                return True
            except OSError:
                saw_opaque = True
                break
            if not stat.S_ISDIR(st.st_mode):
                return True
    return None if saw_opaque else False


def target_overwrites_ignored(wt_top, target):
    """True when `git reset --hard <target>` in a porcelain-clean worktree
    `wt_top` would overwrite an ignored file or directory on disk; False when
    safe, when `target` is None/`HEAD`/`@`, resolves to HEAD's tree, or does
    not resolve to a tree (unknown ref keeps R45 passing and matches git
    failing before touching disk); None when a git call or `lstat` fails
    unexpectedly (fail closed to ask)."""
    if not target or target in ("HEAD", "@"):
        return False
    tgt_res = _git_run_bytes(wt_top, "rev-parse", "--verify", "--quiet", target + "^{tree}")
    if tgt_res is None:
        return None
    if tgt_res[0] != 0:
        return False
    target_tree = tgt_res[1].strip()
    head_res = _git_run_bytes(wt_top, "rev-parse", "--verify", "--quiet", "HEAD^{tree}")
    if head_res is None or head_res[0] != 0:
        return None
    head_tree = head_res[1].strip()
    if head_tree == target_tree:
        return False
    try:
        head_oid = head_tree.decode("ascii")
        target_oid = target_tree.decode("ascii")
    except UnicodeDecodeError:
        return None
    if not head_oid or not target_oid:
        return None
    dt_res = _git_run_bytes(
        wt_top, "diff-tree", "-r", "-z", "--no-renames", "--name-status", head_oid, target_oid,
    )
    if dt_res is None or dt_res[0] != 0:
        return None
    out = dt_res[1]
    if not out:
        return False
    fields = out.split(b"\0")
    if fields and fields[-1] == b"":
        fields.pop()
    added = []
    deleted = set()
    i = 0
    while i < len(fields):
        status = fields[i]
        i += 1
        if status.startswith((b"R", b"C")):
            if i + 1 >= len(fields):
                return None
            old_p, new_p = fields[i], fields[i + 1]
            i += 2
            if status.startswith(b"R"):
                deleted.add(old_p)
            added.append(new_p)
        else:
            if i >= len(fields):
                return None
            p = fields[i]
            i += 1
            if status == b"A":
                added.append(p)
            elif status == b"D":
                deleted.add(p)
    if not added:
        return False
    root = os.fsencode(wt_top)
    anc_cache = {}
    dirs_to_check = []
    for p in added:
        parts = p.split(b"/")
        skip_target = False
        prefix = b""
        for comp in parts[:-1]:
            prefix = comp if not prefix else prefix + b"/" + comp
            cached = anc_cache.get(prefix)
            if cached == "dir":
                continue
            if cached in ("missing", "deleted_nondir"):
                skip_target = True
                break
            try:
                st = os.lstat(os.path.join(root, prefix))
            except FileNotFoundError:
                anc_cache[prefix] = "missing"
                skip_target = True
                break
            except NotADirectoryError:
                return True
            except OSError:
                return None
            if stat.S_ISDIR(st.st_mode):
                anc_cache[prefix] = "dir"
            elif prefix in deleted:
                anc_cache[prefix] = "deleted_nondir"
                skip_target = True
                break
            else:
                return True
        if skip_target:
            continue
        try:
            st = os.lstat(os.path.join(root, p))
        except (FileNotFoundError, NotADirectoryError):
            continue
        except OSError:
            return None
        if stat.S_ISDIR(st.st_mode):
            dirs_to_check.append(p)
        else:
            return True
    if dirs_to_check:
        idx = 0
        while idx < len(dirs_to_check):
            chunk = []
            size = 0
            while idx < len(dirs_to_check) and len(chunk) < 200:
                item = dirs_to_check[idx]
                item_len = len(item) + 1
                if chunk and size + item_len > 64_000:
                    break
                chunk.append(item)
                size += item_len
                idx += 1
            st_res = _git_run_bytes(
                wt_top, "status", "--porcelain", "--untracked-files=all",
                "--ignored=matching", "-z", "--", *chunk, literal_pathspecs=True,
            )
            if st_res is None or st_res[0] != 0:
                return None
            if st_res[1]:
                return True
    return False


def _git_out(d, *args):
    """Raw stdout of `git -C d args` (callers strip or compare it themselves), or None on failure."""
    try:
        r = subprocess.run(["git", "-C", d, *args], capture_output=True, env=_git_env(), timeout=10)
    except (OSError, subprocess.SubprocessError):
        return None
    if r.returncode != 0:
        return None
    return r.stdout.decode("utf-8", "replace")
