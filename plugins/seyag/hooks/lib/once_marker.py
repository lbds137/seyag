"""Shared once-per-session marker helpers for hook check modules.

Used by:
    hooks/lib/checks/subagent-alias-notice.py   (claim_in_caller_dir)
    hooks/lib/checks/command-rules-guard.py     (claim_file)
    hooks/lib/checks/ask-quiet-hours.py         (claim_file)

Two layouts are supported under `${XDG_STATE_HOME:-$HOME/.local/state}/seyag/<name>`:
- `claim_in_caller_dir`: one directory per caller (`<sid>[.<aid>]`), one marker
  file per key inside it; old sibling caller directories are pruned when a new
  caller directory is created.
- `claim_file`: one flat marker file per caller and notice digest
  (`<sid>[.<aid>].<sha256[:16]>`); old marker files are pruned after a new
  marker file is created.

Never falls back to a relative path or to `os.path.expanduser("~")` (which
reads `/etc/passwd` when `HOME` is unset and resolves to `/` when `HOME=""`).
If `XDG_STATE_HOME` is set to a relative path, or `HOME` is unset/empty or
relative, `state_dir()` returns `None` so callers emit without writing.

No top-level side effects: importing this module runs nothing.
"""

import hashlib
import os
import re
import time

_ID_RE = re.compile(r"[A-Za-z0-9._-]+")


def valid_id(value):
    """True for a bare identifier safe as a single path segment."""
    return (
        isinstance(value, str)
        and value not in (".", "..")
        and _ID_RE.fullmatch(value) is not None
    )


def state_dir(name):
    """Absolute state directory for hook `name`, or None if unavailable.

    Uses `XDG_STATE_HOME` when non-empty (requiring an absolute path; never
    falls back to `HOME` for a relative value), else `$HOME/.local/state` when
    `HOME` is set and absolute. Returns None when neither yields an absolute
    base path or when `name` is not a valid single path segment.
    """
    if not valid_id(name):
        return None
    xdg = os.environ.get("XDG_STATE_HOME", "")
    if xdg:
        base = xdg
        if not os.path.isabs(base):
            return None
    else:
        home = os.environ.get("HOME", "")
        if not home or not os.path.isabs(home):
            return None
        base = os.path.join(home, ".local", "state")
    return os.path.join(base, "seyag", name)


def prune_files(folder, max_age_secs, keep=None):
    """Unlink direct regular files in `folder` (except `keep`) older than
    `max_age_secs`. Never follows symlinks; ignores all OSError."""
    cutoff = time.time() - max_age_secs
    try:
        with os.scandir(folder) as entries:
            for entry in entries:
                try:
                    if entry.name == keep or not entry.is_file(follow_symlinks=False):
                        continue
                    if entry.stat(follow_symlinks=False).st_mtime < cutoff:
                        os.unlink(entry.path)
                except OSError:
                    pass
    except OSError:
        pass


def prune_dirs(parent, max_age_secs, keep=None):
    """Remove sibling directories directly under `parent` (except `keep`) whose
    lstat mtime is older than `max_age_secs`: unlink their direct regular files,
    then rmdir the directory. A directory that holds a subfolder stays (rmdir
    fails with OSError and is ignored). Never follows symlinks; ignores errors."""
    cutoff = time.time() - max_age_secs
    try:
        with os.scandir(parent) as entries:
            for entry in entries:
                try:
                    if entry.name == keep or not entry.is_dir(follow_symlinks=False):
                        continue
                    if entry.stat(follow_symlinks=False).st_mtime >= cutoff:
                        continue
                    with os.scandir(entry.path) as inner:
                        for f in inner:
                            try:
                                if f.is_file(follow_symlinks=False):
                                    os.unlink(f.path)
                            except OSError:
                                pass
                    os.rmdir(entry.path)
                except OSError:
                    pass
    except OSError:
        pass


def claim_in_caller_dir(name, sid, aid, key, max_age_secs=14 * 86400):
    """Create `<state_dir(name)>/<sid>[.<aid>]/<key>` exclusively.

    Returns True when newly claimed (caller should emit), False when it already
    exists (caller should stay silent), or None when no marker can be kept
    (invalid id/key or unusable state dir — caller should emit without one).
    Creating a new caller directory prunes sibling caller directories older
    than `max_age_secs`.
    """
    if not valid_id(sid) or (aid and not valid_id(aid)) or not valid_id(key):
        return None
    parent = state_dir(name)
    if parent is None:
        return None
    caller = sid + ("." + aid if aid else "")
    caller_dir = os.path.join(parent, caller)
    try:
        os.makedirs(parent, exist_ok=True)
    except OSError:
        return None
    try:
        os.makedirs(caller_dir)
    except FileExistsError:
        pass
    except OSError:
        return None
    else:
        prune_dirs(parent, max_age_secs, keep=caller)
    try:
        fd = os.open(os.path.join(caller_dir, key), os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    except FileExistsError:
        return False
    except OSError:
        return None
    os.close(fd)
    return True


def claim_file(name, sid, aid, text, max_age_secs=30 * 86400):
    """Create `<state_dir(name)>/<sid>[.<aid>].<sha256[:16]>` exclusively.

    Returns True when newly claimed (caller should emit), False when it already
    exists (caller should stay silent), or None when no marker can be kept
    (invalid id or unusable state dir — caller should emit without one).
    Creating a new marker file prunes older sibling marker files.
    """
    if not valid_id(sid) or (aid and not valid_id(aid)):
        return None
    folder = state_dir(name)
    if folder is None:
        return None
    digest = hashlib.sha256(text.encode("utf-8", "surrogatepass")).hexdigest()[:16]
    filename = sid + ("." + aid if aid else "") + "." + digest
    try:
        os.makedirs(folder, exist_ok=True)
    except OSError:
        return None
    try:
        fd = os.open(os.path.join(folder, filename), os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    except FileExistsError:
        return False
    except OSError:
        return None
    os.close(fd)
    prune_files(folder, max_age_secs, keep=filename)
    return True
