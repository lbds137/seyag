"""Backlog store lint helper for git-hooks/pre-push.

When any pushed ref updates a range touching `backlog/**` and the pushed commit
contains `backlog/config.yml`, extracts that commit's `backlog/config.yml` and
regular files under `backlog/tasks/` into a temporary directory and runs
`plugins/seyag/bin/backlog-lint --store <tmpdir>`.

Two entrypoints (importable or runnable via CLI):
  - `touched_commits(stdin_bytes, remote)` / `--touched <buf> <remote>`:
    returns/prints `(local_ref, commit)` pairs whose pushed range touches
    `backlog` and whose commit tree holds `backlog/config.yml`.
  - `lint_commits(commits, backlog_lint_bin, project_dir)` /
    `--lint <backlog_lint_bin> <project_dir>`:
    extracts each commit's backlog store and runs `backlog-lint`.

Pure Python 3 stdlib, no top-level side effects, prepush_env.git_env() on every
git call (replace refs and grafts ignored). Never invokes `backlog doctor --fix`.
"""

import os
import re
import shutil
import subprocess
import sys
import tempfile

# Run as a script under `python3 -I`, which leaves this folder off sys.path.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import prepush_env  # noqa: E402

ZERO = re.compile(r"^0+$")
REGULAR_MODES = ("100644", "100755")


class BacklogCheckError(Exception):
    """Raised on malformed pre-push input or unexpected git failures."""


def _git_run(args, stdin=b""):
    try:
        r = subprocess.run(
            ["git", *args],
            input=stdin,
            capture_output=True,
            timeout=120,
            env=prepush_env.git_env(),
        )
    except (OSError, subprocess.SubprocessError) as e:
        raise BacklogCheckError(f"git {args[0]}: {e}") from e
    if r.returncode != 0:
        err = r.stderr.decode("utf-8", "replace").strip().splitlines()
        detail = err[-1] if err else str(r.returncode)
        raise BacklogCheckError(f"git {' '.join(args[:2])} failed: {detail}")
    return r.stdout


def _git_exists(args):
    try:
        r = subprocess.run(
            ["git", *args],
            capture_output=True,
            timeout=30,
            env=prepush_env.git_env(),
        )
    except (OSError, subprocess.SubprocessError) as e:
        raise BacklogCheckError(f"git {args[0]}: {e}") from e
    return r.returncode == 0


def _git_verify_commit(sha):
    try:
        r = subprocess.run(
            ["git", "rev-parse", "--verify", "-q", f"{sha}^{{commit}}"],
            capture_output=True,
            timeout=30,
            env=prepush_env.git_env(),
        )
    except (OSError, subprocess.SubprocessError) as e:
        raise BacklogCheckError(f"git rev-parse: {e}") from e
    if r.returncode != 0:
        return None
    out = r.stdout.decode("utf-8", "replace").strip()
    return out or None


def _parse_stdin(data):
    out = []
    for raw in data.decode("utf-8", "replace").split("\n"):
        if raw.endswith("\r"):
            raw = raw[:-1]
        if not raw:
            continue
        parts = raw.split(" ")
        if len(parts) != 4 or not all(parts):
            raise BacklogCheckError(f"unexpected pre-push input line: {raw[:80]!r}")
        out.append(tuple(parts))
    return out


def touched_commits(stdin_bytes, remote):
    """Return deduplicated `(local_ref, commit)` pairs whose pushed range
    touches `backlog` and whose commit contains `backlog/config.yml`."""
    touched = []
    seen_touched = set()
    no_config = set()
    has_config = set()

    for local_ref, local_sha, _remote_ref, remote_sha in _parse_stdin(stdin_bytes):
        if ZERO.match(local_sha):
            continue
        commit = _git_verify_commit(local_sha)
        if commit is None:
            continue
        if commit in seen_touched or commit in no_config:
            continue
        if commit not in has_config:
            if not _git_exists(["cat-file", "-e", f"{commit}:backlog/config.yml"]):
                no_config.add(commit)
                continue
            has_config.add(commit)

        if not ZERO.match(remote_sha) and _git_exists(["cat-file", "-e", f"{remote_sha}^{{commit}}"]):
            args = ["rev-list", "-n", "1", commit, "--not", remote_sha, "--", "backlog"]
        elif remote:
            args = ["rev-list", "-n", "1", commit, "--not", f"--remotes={remote}", "--", "backlog"]
        else:
            args = ["rev-list", "-n", "1", commit, "--", "backlog"]

        if not _git_run(args).strip():
            continue

        seen_touched.add(commit)
        touched.append((local_ref, commit))

    return touched


def _safe_rel_path(rel_path):
    if not rel_path or "\x00" in rel_path or rel_path.startswith("/"):
        return False
    parts = rel_path.split("/")
    if any(p in ("", ".", "..") for p in parts):
        return False
    return rel_path == "backlog/config.yml" or (
        len(parts) >= 3 and parts[0] == "backlog" and parts[1] == "tasks"
    )


def _extract_backlog_tree(commit, dest_dir):
    """Extract `<commit>:backlog/config.yml` and regular files under
    `<commit>:backlog/tasks/` into `dest_dir`. Returns True if a regular
    `backlog/config.yml` was extracted, else False."""
    raw = _git_run(
        ["ls-tree", "-r", "-z", "--full-tree", commit, "--", "backlog/config.yml", "backlog/tasks"]
    )
    entries = []
    has_config_blob = False
    tasks_is_non_dir = False

    for rec in raw.split(b"\x00"):
        if not rec:
            continue
        if b"\t" not in rec:
            raise BacklogCheckError(f"git ls-tree: malformed record for {commit[:12]}")
        meta, path_bytes = rec.split(b"\t", 1)
        meta_parts = meta.decode("ascii", "replace").split()
        if len(meta_parts) != 3:
            raise BacklogCheckError(f"git ls-tree: malformed header for {commit[:12]}")
        mode, obj_type, sha = meta_parts
        rel_path = path_bytes.decode("utf-8", "surrogateescape")
        if rel_path == "backlog/tasks":
            tasks_is_non_dir = True
            continue
        # Safely skip symlinks (120000), gitlinks (160000), and non-blob entries.
        if mode not in REGULAR_MODES or obj_type != "blob":
            if rel_path == "backlog/config.yml":
                print(
                    f"seyag pre-push: note: skipping backlog-lint for {commit[:12]} "
                    f"(backlog/config.yml is not a regular file, mode {mode}).",
                    file=sys.stderr,
                )
            continue
        if not _safe_rel_path(rel_path):
            raise BacklogCheckError(f"git ls-tree: unsafe path {rel_path!r} in {commit[:12]}")
        if rel_path == "backlog/config.yml":
            has_config_blob = True
        entries.append((sha, rel_path))

    if not has_config_blob:
        return False

    unique_shas = list(dict.fromkeys(sha for sha, _ in entries))
    batch_in = ("\n".join(unique_shas) + "\n").encode("ascii")
    data = _git_run(["cat-file", "--batch"], stdin=batch_in)

    blobs = {}
    pos = 0
    for sha in unique_shas:
        nl = data.find(b"\n", pos)
        if nl == -1:
            raise BacklogCheckError(f"git cat-file --batch: truncated header for {sha}")
        head = data[pos:nl].decode("utf-8", "replace").split()
        if len(head) != 3 or head[1] != "blob":
            raise BacklogCheckError(f"git cat-file --batch: unexpected header for {sha}")
        try:
            size = int(head[2])
        except ValueError as e:
            raise BacklogCheckError(f"git cat-file --batch: bad size for {sha}") from e
        body_start = nl + 1
        body_end = body_start + size
        if body_end > len(data):
            raise BacklogCheckError(f"git cat-file --batch: truncated body for {sha}")
        blobs[sha] = data[body_start:body_end]
        pos = body_end + 1

    os.makedirs(os.path.join(dest_dir, "backlog"), exist_ok=True)
    if not tasks_is_non_dir:
        os.makedirs(os.path.join(dest_dir, "backlog", "tasks"), exist_ok=True)

    for sha, rel_path in entries:
        target = os.path.join(dest_dir, *rel_path.split("/"))
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "wb") as fh:
            fh.write(blobs[sha])

    return True


def lint_commits(commits, backlog_lint_bin, project_dir):
    """Run `backlog-lint --store <tmpdir>` for each `(local_ref, commit)`.
    Returns 0 when all pass, 1 when any fail or error."""
    failed = False
    for local_ref, commit in commits:
        try:
            tmpdir = tempfile.mkdtemp(prefix="seyag-prepush-backlog-")
        except OSError as e:
            print(
                f"seyag pre-push: internal error (mktemp: {e}); refusing the push "
                "(set SYG_PRE_PUSH_BACKLOG_LINT=0 to bypass this check).",
                file=sys.stderr,
            )
            return 1
        try:
            try:
                extracted = _extract_backlog_tree(commit, tmpdir)
            except (OSError, BacklogCheckError) as e:
                print(
                    f"seyag pre-push: internal error ({e}); refusing the push "
                    "(set SYG_PRE_PUSH_BACKLOG_LINT=0 to bypass this check).",
                    file=sys.stderr,
                )
                return 1
            if not extracted:
                continue

            env = dict(os.environ)
            if project_dir:
                env["CLAUDE_PROJECT_DIR"] = project_dir
            try:
                proc = subprocess.run(
                    [sys.executable, "-I", "-B", backlog_lint_bin, "--store", tmpdir],
                    capture_output=True,
                    text=True,
                    errors="replace",
                    env=env,
                    timeout=120,
                )
            except (OSError, subprocess.SubprocessError) as e:
                print(
                    f"seyag pre-push: internal error (backlog-lint: {e}); refusing the push "
                    "(set SYG_PRE_PUSH_BACKLOG_LINT=0 to bypass this check).",
                    file=sys.stderr,
                )
                return 1

            if proc.returncode != 0:
                failed = True
                print(
                    f"seyag pre-push: blocked: backlog-lint failed for {local_ref} ({commit[:12]}):",
                    file=sys.stderr,
                )
                out = proc.stdout.rstrip("\n")
                err = proc.stderr.rstrip("\n")
                if out:
                    print(out, file=sys.stderr)
                if err:
                    print(err, file=sys.stderr)
        finally:
            shutil.rmtree(tmpdir, ignore_errors=True)

    if failed:
        print(
            "Fix the backlog/tasks/ findings or store error above (on duplicate IDs, keep the first-pushed "
            "file and renumber the newer branch's file by hand — never run `backlog doctor --fix` "
            "automatically, as its heuristic can renumber the already-pushed task), commit, and "
            "push again (set SYG_PRE_PUSH_BACKLOG_LINT=0 to disable this check).",
            file=sys.stderr,
        )
        return 1
    return 0


def _main(argv):
    if len(argv) >= 2 and argv[0] == "--touched":
        buf_path = argv[1]
        remote = argv[2] if len(argv) >= 3 else ""
        try:
            with open(buf_path, "rb") as fh:
                data = fh.read()
            pairs = touched_commits(data, remote)
        except (OSError, BacklogCheckError) as e:
            print(
                f"seyag pre-push: internal error ({e}); refusing the push "
                "(set SYG_PRE_PUSH_BACKLOG_LINT=0 to bypass this check).",
                file=sys.stderr,
            )
            return 1
        for local_ref, commit in pairs:
            print(f"{local_ref} {commit}")
        return 0

    if len(argv) >= 2 and argv[0] == "--lint":
        backlog_lint_bin = argv[1]
        project_dir = argv[2] if len(argv) >= 3 else "/dev/null"
        commits = []
        for raw in sys.stdin.read().split("\n"):
            if raw.endswith("\r"):
                raw = raw[:-1]
            if not raw:
                continue
            parts = raw.split(" ")
            if len(parts) != 2 or not all(parts):
                print(
                    f"seyag pre-push: internal error (unexpected touched line: {raw[:80]!r}); "
                    "refusing the push (set SYG_PRE_PUSH_BACKLOG_LINT=0 to bypass this check).",
                    file=sys.stderr,
                )
                return 1
            commits.append((parts[0], parts[1]))
        return lint_commits(commits, backlog_lint_bin, project_dir)

    print(
        "usage: prepush_backlog.py --touched <buf> [remote] | --lint <backlog-lint> [project_dir]",
        file=sys.stderr,
    )
    return 2


if __name__ == "__main__":
    sys.exit(_main(sys.argv[1:]))
