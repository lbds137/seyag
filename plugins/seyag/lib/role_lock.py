"""Exclusive advisory directory lock for role-file writers (shared by role_write.py and --migrate)."""
import contextlib, errno, os, time
try:
    import fcntl
except ImportError:
    fcntl = None


@contextlib.contextmanager
def role_lock(path, timeout_s=30.0):
    """Hold an exclusive advisory flock on the canonical parent directory of `path`.

    Every writer that can modify `path` already shares its real parent directory, regardless of
    `XDG_STATE_HOME`, `HOME` or `TMPDIR`, and locking the directory fd creates no `.lock` files.
    """
    lock_dir = os.path.dirname(os.path.realpath(path))
    fd = os.open(lock_dir, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
    if fcntl is None:
        # Accepted on non-POSIX platforms without fcntl: proceed unlocked rather than failing every write.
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
