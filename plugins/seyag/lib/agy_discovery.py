"""Shared native Antigravity (agy) presence-lock discovery and metadata lookup.

Standard library and session_common only; no side effects on import. Used by session-context and
session-stalled via `python3 -I -B`, and by session-log and driver-busy-hours for
`cwd_of_uris` and `slug_of_cwd`.
"""

import fcntl
import json
import os
import re
import shutil
import sqlite3
import stat
import subprocess
import sys
import tempfile
import urllib.parse
from pathlib import Path

from session_common import slug_of

CID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$")
CONTROL_RE = re.compile(r"[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069\u2028\u2029]")  # C0, DEL, C1, the line and paragraph separators, and the bidi set matching _MARKED in hooks/lib/pr_claim_diff.py (conversation titles and paths are untrusted text there too)
WORKTREE_RE = re.compile(r"/\.claude/worktrees/[^/]+/?$")  # a trailing worktree folder of a workspace path
HEADLESS_SUBCMDS = {
    "usage", "models", "agents", "agent", "conversations", "mcp",
    "plugin", "plugins", "acp", "help", "update", "install",
    "changelog", "remote-control", "mic-serve",
}
VALUE_FLAGS = {
    "--add-dir", "--agent", "--conversation", "-r", "--resume", "--effort",
    "-i", "--prompt-interactive", "--input-format", "--json-schema",
    "--log-file", "--mode", "--model", "--output-format", "--print-timeout",
    "--project", "--settings",
}


def _scrub(text):
    """text with each control character replaced by "_", so a folder or an error prints on one line."""
    return CONTROL_RE.sub("_", text)


class PresenceDirUnreadableError(OSError):
    """Raised when an existing presence directory is unreadable or not a directory."""


def load_proc_locks(proc_locks_path="/proc/locks"):
    """Parse FLOCK WRITE entries from proc_locks_path -> {(dev, ino): pid} or None."""
    locks = {}
    try:
        with open(proc_locks_path, "r", encoding="utf-8", errors="replace") as fh:
            raw = fh.read()
    except OSError:
        return None
    if not raw.strip():
        return None
    for line in raw.splitlines():
        parts = line.split()
        if len(parts) >= 6 and parts[1] == "FLOCK" and parts[3] == "WRITE":
            try:
                pid = int(parts[4], 10)
                maj_s, min_s, ino_s = parts[5].split(":")
                dev = os.makedev(int(maj_s, 16), int(min_s, 16))
                ino = int(ino_s, 10)
                locks[(dev, ino)] = pid
            except (ValueError, OSError):
                continue
    return locks


def is_lock_held_flock(lock_path):
    """Return True iff lock_path currently carries an exclusive flock (LOCK_EX)."""
    try:
        fd = os.open(lock_path, os.O_RDONLY)
    except OSError:
        return False
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except BlockingIOError:
            return True
        except OSError:
            return False
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
        except OSError:
            pass
        return False
    finally:
        os.close(fd)


def inspect_proc(pid, proc_root="/proc"):
    """Return (is_agy_proc, is_headless_agy) by inspecting proc_root/<pid>."""
    if pid is None:
        return False, False
    pid_dir = os.path.join(proc_root, str(pid))
    argv = []
    try:
        with open(os.path.join(pid_dir, "cmdline"), "rb") as fh:
            raw = fh.read()
        if raw:
            argv = [p.decode("utf-8", errors="replace") for p in raw.split(b"\x00")]
            if argv and argv[-1] == "":
                argv.pop()
    except OSError:
        pass
    exe_base = ""
    try:
        exe = os.readlink(os.path.join(pid_dir, "exe"))
        if exe.endswith(" (deleted)"):
            exe = exe[:-10]
        exe_base = os.path.basename(exe)
    except OSError:
        pass
    argv0_base = os.path.basename(argv[0]) if argv else ""
    is_agy = argv0_base in ("agy", "antigravity") or exe_base in ("agy", "antigravity")
    if not is_agy:
        return False, False
    args = argv[1:]
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--":
            break
        if a in ("-p", "--print", "--prompt") or a.startswith("--prompt=") or a.startswith("--print="):
            return True, True
        if a in VALUE_FLAGS:
            i += 2
            continue
        if a.startswith("-"):
            i += 1
            continue
        return True, a in HEADLESS_SUBCMDS
    return True, False


def open_agy_db(db_path):
    """Open conversation_summaries.db read-only without mutating the source directory."""
    try:
        p = Path(db_path).resolve()
    except OSError:
        return None, None
    if not p.is_file():
        return None, None
    wal = Path(str(p) + "-wal")
    shm = Path(str(p) + "-shm")
    if wal.exists() and shm.exists():
        return sqlite3.connect(p.as_uri() + "?mode=ro", uri=True, timeout=2.0), None
    if wal.exists():
        try:
            wal_size = wal.stat().st_size
        except OSError:
            wal_size = 0
        if wal_size > 0:
            # Copy db + non-empty -wal to a temp dir so SQLite never writes -shm beside the
            # source DB. A concurrent writer checkpointing mid-copy can produce a torn copy;
            # callers catch sqlite3.Error and degrade to lock-only metadata.
            tmp = tempfile.TemporaryDirectory()
            try:
                dst = os.path.join(tmp.name, p.name)
                shutil.copyfile(p, dst)
                shutil.copyfile(wal, dst + "-wal")
                return sqlite3.connect(dst, timeout=2.0), tmp
            except BaseException:
                tmp.cleanup()
                raise
    return sqlite3.connect(p.as_uri() + "?immutable=1", uri=True, timeout=2.0), None


def query_db_metadata(summaries_db, cids):
    """Query conversation_parents and conversation_summaries in 500-item chunks."""
    child_ids = set()
    db_rows = {}
    if not cids:
        return child_ids, db_rows
    con, tmp_dir = None, None
    try:
        con, tmp_dir = open_agy_db(summaries_db)
    except (sqlite3.Error, OSError):
        return child_ids, db_rows
    if con is None:
        return child_ids, db_rows
    try:
        try:
            for i in range(0, len(cids), 500):
                chunk = cids[i:i + 500]
                ph = ",".join("?" for _ in chunk)
                for r in con.execute(
                    f"SELECT conversation_id FROM conversation_parents WHERE conversation_id IN ({ph})",
                    chunk,
                ):
                    if isinstance(r[0], str) and r[0]:
                        child_ids.add(r[0])
        except sqlite3.Error:
            pass
        try:
            cols = {r[1] for r in con.execute("PRAGMA table_info(conversation_summaries)")}
            if "conversation_id" in cols:
                wanted = [
                    c for c in (
                        "conversation_id",
                        "workspace_uris",
                        "status",
                        "parent_conversation_id",
                        "nesting_depth",
                        "killed",
                    )
                    if c in cols
                ]
                col_sql = ", ".join(wanted)
                for i in range(0, len(cids), 500):
                    chunk = cids[i:i + 500]
                    ph = ",".join("?" for _ in chunk)
                    for r in con.execute(
                        f"SELECT {col_sql} FROM conversation_summaries WHERE conversation_id IN ({ph})",
                        chunk,
                    ):
                        row = {c: r[idx] for idx, c in enumerate(wanted)}
                        rcid = row.get("conversation_id")
                        if isinstance(rcid, str) and rcid:
                            db_rows[rcid] = row
        except sqlite3.Error:
            pass
    finally:
        con.close()
        if tmp_dir is not None:
            tmp_dir.cleanup()
    return child_ids, db_rows


def cwd_of_uris(raw_uris):
    """Extract the preferred workspace directory path from workspace_uris."""
    if not raw_uris:
        return ""
    uris = raw_uris
    if isinstance(raw_uris, str):
        try:
            uris = json.loads(raw_uris)
        except (ValueError, RecursionError):  # RecursionError: text nested too deep
            return ""
    if not isinstance(uris, list):
        return ""
    fallback_git = ""
    for item in uris:
        if not isinstance(item, str) or not item:
            continue
        if item.startswith("file://"):
            try:
                parsed = urllib.parse.urlparse(item)
            except ValueError:
                continue
            if parsed.netloc not in ("", "localhost"):
                continue
            path = urllib.parse.unquote(parsed.path)
        elif item.startswith("/"):
            path = item
        else:
            continue
        norm = path.rstrip("/")
        if not norm:
            continue
        if norm.endswith("/.git"):
            if not fallback_git:
                fallback_git = os.path.dirname(norm)
        else:
            return norm
    return fallback_git


def slug_of_cwd(cwd):
    """The project-folder slug of a workspace path: a trailing worktree folder is dropped, then every character
    other than an ASCII letter or digit becomes "-". "" for an empty cwd."""
    if not cwd:
        return ""
    return slug_of(WORKTREE_RE.sub("", cwd))


def folder_of(cwd, cache=None):
    """Resolve main-checkout folder name for cwd (mapping worktrees to their repo)."""
    if not cwd:
        return ""
    store = {} if cache is None else cache
    if cwd in store:
        return store[cwd]
    stripped = WORKTREE_RE.sub("", cwd)
    result = None
    if os.path.isdir(cwd):
        try:
            res = subprocess.run(
                ["git", "-C", cwd, "rev-parse", "--path-format=absolute", "--git-common-dir"],
                capture_output=True,
                text=True,
                timeout=2.0,
            )
            if res.returncode == 0:
                common = res.stdout.strip().rstrip("/")
                if common and os.path.basename(common) == ".git":
                    result = os.path.basename(os.path.dirname(common))
        except (OSError, subprocess.SubprocessError):
            pass
    if result is None:
        result = os.path.basename(stripped.rstrip("/"))
    store[cwd] = result
    return result


def _is_root_row(row):
    """A summary row of a root session: no nesting depth, no parent, not killed."""
    depth = row.get("nesting_depth")
    depth_num = depth if isinstance(depth, (int, float)) and not isinstance(depth, bool) else 0
    parent_cid = row.get("parent_conversation_id")
    parent_str = parent_cid.strip() if isinstance(parent_cid, str) else ""
    return depth_num <= 0 and parent_str == "" and not bool(row.get("killed"))


def filter_root_locks(live_locks, child_ids, db_rows):
    """Drop child/subagent/killed/in-process-child locks, keeping root sessions."""
    summarized_pids = set()
    for cid, pid, _is_agy in live_locks:
        if pid is None or cid in child_ids or cid not in db_rows:
            continue
        if _is_root_row(db_rows[cid]):
            summarized_pids.add(pid)

    roots = []
    for cid, pid, is_agy in live_locks:
        if cid in child_ids:
            continue
        if cid in db_rows:
            if not _is_root_row(db_rows[cid]):
                continue
        else:
            if pid is not None and pid in summarized_pids:
                continue
        roots.append((cid, pid, is_agy))
    return roots


def discover_agy_sessions(presence_dir, summaries_db, *, proc_locks_path="/proc/locks", proc_root="/proc"):
    """Discover live root agy sessions from held presence locks and summaries DB."""
    if not os.path.lexists(presence_dir):
        return []
    if not (os.path.isdir(presence_dir) and os.access(presence_dir, os.R_OK | os.X_OK)):
        raise PresenceDirUnreadableError(presence_dir)
    try:
        names = sorted(os.listdir(presence_dir))
    except OSError as exc:
        raise PresenceDirUnreadableError(presence_dir) from exc

    proc_locks = load_proc_locks(proc_locks_path)
    live_locks = []
    for name in names:
        if not name.endswith(".lock"):
            continue
        cid = name[:-5]
        if not CID_RE.fullmatch(cid):
            continue
        lock_path = os.path.join(presence_dir, name)
        try:
            st = os.stat(lock_path)
        except OSError:
            continue
        if not stat.S_ISREG(st.st_mode):
            continue
        key = (st.st_dev, st.st_ino)
        if proc_locks is not None and key in proc_locks:
            held = True
            pid = proc_locks[key]
        else:
            # Either /proc/locks is unavailable or (st_dev, st_ino) did not match
            # (e.g. btrfs subvolumes, overlayfs, PID namespaces): fall back to flock.
            # This fallback also runs on every stale lock file. Its probe holds a shared lock for
            # microseconds, so an agy that takes its lock without waiting in that window would fail.
            # Accepted: without the fallback, a held lock whose device number differs in /proc/locks
            # is missed.
            held = is_lock_held_flock(lock_path)
            pid = None
        if not held:
            continue
        is_agy, is_headless = inspect_proc(pid, proc_root=proc_root)
        if is_headless:
            continue
        live_locks.append((cid, pid, is_agy))

    if not live_locks:
        return []

    cids = [cid for cid, _, _ in live_locks]
    child_ids, db_rows = query_db_metadata(summaries_db, cids)
    roots = filter_root_locks(live_locks, child_ids, db_rows)

    folder_cache = {}
    sessions = []
    for cid, pid, is_agy in roots:
        # One session that raises (say, a summary row too deep to parse) is skipped; the rest stay listed
        try:
            row = db_rows.get(cid, {})
            cwd = cwd_of_uris(row.get("workspace_uris"))
            if not cwd and pid is not None and is_agy:
                try:
                    cwd = os.readlink(os.path.join(proc_root, str(pid), "cwd"))
                except OSError:
                    cwd = ""
            folder = _scrub(folder_of(cwd, cache=folder_cache))
            name = f"agy:{folder}" if folder else f"agy:{cid[:8]}"
            sessions.append({
                "cid": cid,
                "pid": pid,
                "is_agy": is_agy,
                "row": row,
                "cwd": cwd,
                "folder": folder,
                "name": name,
            })
        except Exception as exc:
            skipped = _scrub(f"{cid}: {exc}")
            print(f"agy_discovery: skipping session {skipped}", file=sys.stderr)
    return sessions
