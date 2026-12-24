"""Which processes use a folder: the one /proc walk behind lib/proc_scan.sh (safe-worktree-clean, driver-retire).

Usage: python3 -I -B proc_scan.py MODE CALLER_PID PATH...
  use     per process and path, "path NUL pid NUL how NUL" where the process has its cwd, executable or an
          argument inside the path (how: cwd, exe or arg, the first that applies). Arguments of the caller,
          its ancestors and its descendants are skipped: they name folders without using them.
  others  like use, and the caller and its descendants are left out altogether.
  git     "pid NUL" for each git process whose cwd or argument lies inside a path.
The last record is END: output without it is a scan that did not finish, whatever the exit status. Processes
of other users that cannot be read are skipped. Exit 3: /proc cannot be read. A path on a hung mount can block
realpath, so SIGALRM kills the scan after DEADLINE seconds (exit 142) and the caller fails closed — though a
hang stuck in uninterruptible I/O does not take the signal and is not bounded by the deadline.
"""
import os
import signal
import sys

DEADLINE = 30
END = b"\x01end"


def inside(p, root):
    return p == root or p.startswith(root.rstrip("/") + "/")


def proc(d, name, link=False):  # /proc/PID/NAME bytes or link target; None when unreadable
    try:
        if link:
            return os.readlink(f"/proc/{d}/{name}")
        with open(f"/proc/{d}/{name}", "rb") as f:
            return f.read()
    except OSError:
        return None


def ppid(d):
    try:
        return int((proc(d, "stat") or b"").rsplit(b")", 1)[1].split()[1])
    except (IndexError, ValueError):
        return 0


def chain(pid, parents):  # pid and its ancestors, at most 64 deep
    found = []
    while pid > 0 and pid not in found and len(found) < 64:
        found.append(pid)
        pid = parents.get(pid, 0)
    return found


def named(argv, cwd):  # the paths the arguments name, as written and resolved
    found = set()
    for a in argv:
        if "\n" in a or (a.startswith("-") and "=" not in a):
            continue
        text = a.split("=", 1)[1] if a.startswith("-") else a
        if "/" in text:
            joined = os.path.join(cwd, text)
            found |= {os.path.normpath(joined), os.path.realpath(joined)}
    return found


def main():
    signal.alarm(DEADLINE)
    mode, me = sys.argv[1], int(sys.argv[2])
    if mode not in ("use", "others", "git"):
        sys.exit(f"proc_scan: unknown mode {mode}")
    paths = [os.path.realpath(p) for p in sys.argv[3:]]
    try:
        os.readlink("/proc/self/cwd")
        pids = [d for d in os.listdir("/proc") if d.isdigit()]
    except OSError:
        sys.exit(3)
    out = sys.stdout.buffer
    parents = {int(d): ppid(d) for d in pids}
    above = set(chain(me, parents))
    for d in pids:
        pid = int(d)
        cwd, raw = proc(d, "cwd", True), proc(d, "cmdline")
        if cwd is None:
            continue
        argv = [os.fsdecode(a) for a in (raw or b"").split(b"\0") if a]
        if mode == "git":
            prog = os.path.basename(argv[0]) if argv else ""
            if prog == "git" or prog.startswith("git-"):
                words = {os.path.realpath(w) for w in [cwd] + [a for a in argv[1:] if a.startswith("/")]}
                if any(inside(w, p) for w in words for p in paths):
                    out.write(d.encode() + b"\0")
            continue
        below = me in chain(pid, parents)  # the caller itself or a descendant
        if below and mode == "others":
            continue
        exe = proc(d, "exe", True) or ""
        words = set() if below or pid in above else named(argv, cwd)
        for p in paths:
            how = "cwd" if inside(cwd, p) else "exe" if inside(exe, p) else "arg" if any(inside(w, p) for w in words) else ""
            if how:
                out.write(os.fsencode(p) + b"\0" + d.encode() + b"\0" + how.encode() + b"\0")
    out.write(END + b"\0")
    out.flush()


if __name__ == "__main__":
    main()
