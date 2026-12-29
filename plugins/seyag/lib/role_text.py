"""Text and locking helpers shared by the claude-role verbs: the frontmatter `role:` reader, the
(added|due) tag finders, the filler-bullet test and `role_lock`. bin/claude-role (--migrate, --lint)
and lib/role_write.py import them."""
import contextlib, errno, hashlib, os, re, stat, tempfile, time
try:
    import fcntl
except ImportError:
    fcntl = None

# Shared frontmatter `role:` helper for --migrate and write verbs, matching bin/claude-role's FIELD_AWK_LIB
# semantics: leading spaces/tabs allowed, double-quoted one-pass unescape (\\ \" \n \t \/),
# single-quoted '' -> ', else bare. Returns (idx, indent, role_val) (0-based idx within fm_lines)
# if non-empty after stripping trailing whitespace, else (None, None, "").
def _fm_unescape_dq(s):
    out, i, n = [], 0, len(s)
    esc = {"\\": "\\", '"': '"', "n": "\n", "t": "\t", "/": "/"}
    while i < n:
        c = s[i]
        if c == "\\" and i + 1 < n and s[i + 1] in esc:
            out.append(esc[s[i + 1]])
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)

def _fm_value(raw_val):
    raw_val = raw_val.rstrip(" \t")
    if len(raw_val) >= 2 and raw_val[0] == '"' and raw_val[-1] == '"':
        return _fm_unescape_dq(raw_val[1:-1])
    if len(raw_val) >= 2 and raw_val[0] == "'" and raw_val[-1] == "'":
        return raw_val[1:-1].replace("''", "'")
    return raw_val

def frontmatter_role_info(fm_lines):
    for idx, line in enumerate(fm_lines):
        s = line[:-1] if line.endswith("\r") else line
        m = re.match(r"^([ \t]*)role: *(.*)$", s)
        if m:
            val = _fm_value(m.group(2)).rstrip()
            if val:
                return idx, m.group(1), val
            return None, None, ""
    return None, None, ""

# Shared (added|due) tag finders: a parenthetical is a tag only when whitespace then a digit follows
# the word (prose like "(due diligence)" is not). --lint and --need both read these, so they
# cannot drift. tag_prose_tokens also lists the text-only parentheticals that --need and --next name
# on stderr.
TAG_ADDED_FIND_RE = re.compile(r"\(added\s+\d[^)]*\)", re.IGNORECASE)
TAG_DUE_FIND_RE = re.compile(r"\(due\s+\d[^)]*\)", re.IGNORECASE)
# The trailing run of (added|due) tags on a bullet: what --lint, --need and the bullet comparison strip.
TAG_RUN_RE = re.compile(r"(\s*\((?:added|due) \d{4}-\d{2}-\d{2}\))+\s*$")
def tag_prose_tokens(text, word):
    """(word ...) parentheticals the tag finders do not take as tags: read as text. An unknown word raises KeyError."""
    strict = {"added": TAG_ADDED_FIND_RE, "due": TAG_DUE_FIND_RE}[word]
    loose = re.finditer(r"\(" + word + r"\b[^)]*\)", text, re.IGNORECASE)
    return [m.group(0) for m in loose if not strict.fullmatch(m.group(0))]


def is_filler(line):
    s = line.strip()
    if not s:
        return False
    if s.startswith("- "):
        s = s[2:].strip()
    s = re.sub(r"[_*()]", "", s).strip()
    s = s.rstrip(".").strip()
    return s.lower() in {"none", "nothing", "nothing open", "nothing pending", "-", "—"}


def _lock_dir_candidates():
    dirs = []
    xdg = os.environ.get("XDG_STATE_HOME", "").strip()
    if xdg and os.path.isabs(xdg):
        dirs.append(os.path.join(xdg, "seyag", "role-locks"))
    else:
        home = os.path.expanduser("~")
        if home and os.path.isabs(home):
            dirs.append(os.path.join(home, ".local", "state", "seyag", "role-locks"))
    uid = os.getuid() if hasattr(os, "getuid") else 0
    dirs.append(os.path.join(tempfile.gettempdir(), f"seyag-role-locks-{uid}"))
    return dirs


def _open_lock_fd(path):
    key = os.path.realpath(path)
    digest = hashlib.sha256(key.encode("utf-8", "surrogateescape")).hexdigest()[:24]
    has_uid = hasattr(os, "getuid")
    uid = os.getuid() if has_uid else 0
    open_flags = os.O_RDWR | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0)
    last_err = None
    for lock_dir in _lock_dir_candidates():
        fd = -1
        try:
            os.makedirs(lock_dir, mode=0o700, exist_ok=True)
            st = os.lstat(lock_dir)
            if not stat.S_ISDIR(st.st_mode):
                raise OSError(errno.ENOTDIR, f"lock directory is not a real directory: {lock_dir}")
            if has_uid and st.st_uid != uid:
                raise OSError(errno.EPERM, f"lock directory not owned by current user: {lock_dir}")
            if (st.st_mode & 0o077) != 0:
                os.chmod(lock_dir, 0o700)
            lock_path = os.path.join(lock_dir, f"{digest}.lock")
            if not hasattr(os, "O_NOFOLLOW") and os.path.islink(lock_path):
                raise OSError(errno.ELOOP, f"lock file is a symlink: {lock_path}")
            fd = os.open(lock_path, open_flags, 0o600)
            fst = os.fstat(fd)
            if not stat.S_ISREG(fst.st_mode):
                raise OSError(errno.EPERM, f"lock file is not a regular file: {lock_path}")
            if has_uid and fst.st_uid != uid:
                raise OSError(errno.EPERM, f"lock file not owned by current user: {lock_path}")
            return fd
        except OSError as exc:
            if fd >= 0:
                try:
                    os.close(fd)
                except OSError:
                    pass
            last_err = exc
    raise last_err


@contextlib.contextmanager
def role_lock(path, timeout_s=30.0):
    """Hold an exclusive advisory flock for `path` under the state dir (never inside the role dir).

    The `.lock` file is never unlinked: unlinking races concurrent waiters across distinct inodes.
    """
    fd = _open_lock_fd(path)
    if fcntl is None:
        try:
            yield
        finally:
            os.close(fd)
        return
    deadline = time.monotonic() + max(0.0, float(timeout_s))
    delay = 0.01
    while True:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except InterruptedError:
            continue
        except OSError as exc:
            if exc.errno not in (errno.EACCES, errno.EAGAIN):
                os.close(fd)
                raise
            rem = deadline - time.monotonic()
            if rem <= 0:
                os.close(fd)
                raise TimeoutError(
                    f"timed out waiting for lock on {path} after {timeout_s:g}s"
                ) from None
            time.sleep(min(delay, rem))
            delay = min(delay * 1.5, 0.1)
    try:
        yield
    finally:
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
        except OSError:
            pass
        os.close(fd)

