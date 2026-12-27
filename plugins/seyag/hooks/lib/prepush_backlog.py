"""Backlog store lint helper for git-hooks/pre-push.

When any pushed ref updates a range touching `backlog/**` and the pushed commit
contains `backlog/config.yml`, extracts that commit's `backlog/config.yml` and
regular files under `backlog/tasks/` into a temporary directory, adds the regular
files under `backlog/completed/` and `backlog/archive/tasks/` only when that
config text mentions `merged` (any case; a superset of "declares Merged", so
every store the lint checks for Merged is covered), and runs
`plugins/seyag/bin/backlog-lint --store <tmpdir>`.

Entrypoints (importable or runnable via CLI):
  - `touched_commits(stdin_bytes, remote)` / `--touched <buf> <remote>`:
    returns/prints `(local_ref, commit)` pairs whose pushed range touches
    `backlog` and whose commit tree holds `backlog/config.yml`.
  - `lint_commits(commits, backlog_lint_bin, project_dir)` /
    `--lint <backlog_lint_bin> <project_dir>`:
    extracts each commit's backlog store and runs `backlog-lint`.
  - `reused_ids(commit, remote)` / `--reused-ids <remote>` (stdin: the
    `--touched` lines): refuses a push that adds a task id the remote's
    integration tip already uses under another file name (TASK-570). The tip
    is refreshed by a fetch only when the commit adds an id.
  - `check_dropped_notes(commit, remote, remote_sha)` / `--dropped-notes
    <remote> <buf>` (stdin: the `--touched` lines): refuses a push that leaves
    a task card with most of its recorded notes gone (TASK-608). Judged against
    one merge base: the pushed ref's old remote sha when it is present locally,
    else the integration tip's. The pool is every new or changed `.md` under
    `backlog/`; a base file the commit holds with the blob the integration tip
    holds at the same path is not judged; no fetch is made.

Pure Python 3 stdlib; the module's one top-level side effect is adding its own
folder to `sys.path` (below) so `prepush_env` imports under `python3 -I`.
prepush_env.git_env() on every git call (replace refs and grafts ignored). Never
invokes `backlog doctor --fix`.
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
# The finished folders: read only when the commit's config mentions merged.
FINISHED_DIRS = ("backlog/completed", "backlog/archive/tasks")
# Where task files live: what the lint is handed, and what the id and notes
# checks read (`.md` names directly in these directories); the finished folders
# are part of the task tree, so TASK_DIRS is derived from FINISHED_DIRS.
TASK_DIRS = ("backlog/tasks", *FINISHED_DIRS)
# The notes check (TASK-608): a card's notes are the text between the section
# markers, or under a `## Implementation Notes`/`## Notes` heading; notes under
# NOTES_MIN_WORDS words are not judged, and the push is refused when the commit
# keeps less than NOTES_KEEP_MIN of the notes' shingles in the changed text.
NOTES_BEGIN = "<!-- SECTION:NOTES:BEGIN -->"
NOTES_END = "<!-- SECTION:NOTES:END -->"
NOTES_HEADINGS = ("implementation notes", "notes")
NOTES_MIN_WORDS = 30
NOTES_SHINGLE = 4
NOTES_KEEP_MIN = 0.5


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
    return rel_path == "backlog/config.yml" or any(
        rel_path.startswith(f"{directory}/") for directory in TASK_DIRS
    )


def _read_blobs(shas):
    """`{sha: bytes}` for the blobs in `shas`, read by one `git cat-file --batch`; an
    empty list reads nothing and runs no git."""
    unique_shas = list(dict.fromkeys(shas))
    if not unique_shas:
        return {}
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
    return blobs


def _extract_backlog_tree(commit, dest_dir):
    """Extract `<commit>:backlog/config.yml` and the regular files under
    `backlog/tasks/` of `<commit>` into `dest_dir`; the regular files under the
    finished folders (`FINISHED_DIRS`) too, but only when the config text mentions
    `merged` (any case). Returns True if a regular `backlog/config.yml` was
    extracted, else False."""
    raw = _git_run(
        ["ls-tree", "-r", "-z", "--full-tree", commit, "--", "backlog/config.yml", *TASK_DIRS]
    )
    entries = []
    finished = []
    config_sha = None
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
        if rel_path in TASK_DIRS:
            continue  # a finished folder that is a file: the lint reads it as missing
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
            config_sha = sha
        if any(rel_path.startswith(f"{directory}/") for directory in FINISHED_DIRS):
            finished.append((sha, rel_path))
        else:
            entries.append((sha, rel_path))

    if not has_config_blob:
        return False

    blobs = _read_blobs(sha for sha, _ in entries)
    # The finished folders are read only when the config text mentions merged (any
    # case): a superset of "declares Merged", so nothing the lint needs is missed. With
    # no finished file there is no second git call.
    if finished and "merged" in blobs[config_sha].decode("utf-8", "replace").casefold():
        blobs.update(_read_blobs(sha for sha, _ in finished))
        entries += finished

    os.makedirs(os.path.join(dest_dir, "backlog"), exist_ok=True)
    if not tasks_is_non_dir:
        os.makedirs(os.path.join(dest_dir, "backlog", "tasks"), exist_ok=True)

    for sha, rel_path in entries:
        target = os.path.join(dest_dir, *rel_path.split("/"))
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "wb") as fh:
            fh.write(blobs[sha])

    return True


FETCH_SECONDS = 20
# (remote, branch) -> whether its fetch worked: one push fetches and notes once.
_FETCH_OUTCOME = {}


def _md_files(rev, directories):
    """`{path: blob sha}` of the regular `.md` files anywhere under
    `directories` at `rev`, read by one `ls-tree -z` call. `_task_files` narrows
    this to the files directly in `TASK_DIRS`; the notes check's pool reads
    every `.md` under `backlog/`. Non-UTF-8 names are decoded with
    surrogateescape."""
    raw = _git_run(["ls-tree", "-r", "-z", "--full-tree", rev, "--", *directories])
    files = {}
    for rec in raw.split(b"\x00"):
        if not rec:
            continue
        if b"\t" not in rec:
            raise BacklogCheckError(f"git ls-tree: malformed record for {rev[:12]}")
        meta, path_bytes = rec.split(b"\t", 1)
        meta_parts = meta.decode("ascii", "replace").split()
        if len(meta_parts) != 3:
            raise BacklogCheckError(f"git ls-tree: malformed header for {rev[:12]}")
        mode, obj_type, sha = meta_parts
        if mode not in REGULAR_MODES or obj_type != "blob":
            continue
        path = path_bytes.decode("utf-8", "surrogateescape")
        if path.endswith(".md") and any(path.startswith(f"{d}/") for d in directories):
            files[path] = sha
    return files


def _task_files(rev):
    """`{path: blob sha}` of the regular `.md` files directly in `TASK_DIRS` at
    `rev`: the judged set of both checks. A file needs no id in its name here;
    only the id check requires one."""
    return {
        p: s for p, s in _md_files(rev, TASK_DIRS).items()
        if p.rpartition("/")[0] in TASK_DIRS
    }


def _backlog_md_files(rev):
    """`{path: blob sha}` of the regular `.md` files anywhere under `backlog/`
    at `rev`: the notes check's pool reads them all, so text that moved out of
    the task folders (a demote to `backlog/drafts/`) still rescues a card's
    notes."""
    return _md_files(rev, ("backlog",))


def _task_records(rev):
    """Task files of `rev` as `(key, id, name, path)`, from `_task_files`. The
    id is read from the file name (the name up to the first " - "), so the tree
    listing is enough and no file is opened; the key is the id without case. A
    file whose `id:` line differs from its name is judged by its name here and
    by its `id:` line in `backlog-lint`."""
    recs = []
    for path, _sha in _task_files(rev).items():
        _directory, _, name = path.rpartition("/")
        tid, sep, _rest = name.partition(" - ")
        if not sep or not tid:
            continue
        recs.append((tid.lower(), tid, name, path))
    return recs


def _was_on_branch(base_sha, tip_sha, name):
    """True when a commit in `base_sha..tip_sha` touched the file `name` in one of
    the task directories: the integration branch held this file and renamed or
    moved it. `--full-history` keeps a file added and renamed inside the range
    behind a merge commit, which the default history simplification would hide."""
    pathspecs = [f":(top,literal){directory}/{name}" for directory in TASK_DIRS]
    out = _git_run(
        ["log", "--full-history", "-1", "--format=%H", f"{base_sha}..{tip_sha}", "--", *pathspecs]
    )
    return bool(out.strip())


def _merge_base(commit, tip_sha):
    try:
        r = subprocess.run(
            ["git", "merge-base", commit, tip_sha],
            capture_output=True,
            timeout=120,
            env=prepush_env.git_env(),
        )
    except (OSError, subprocess.SubprocessError) as e:
        raise BacklogCheckError(f"git merge-base: {e}") from e
    if r.returncode == 1:
        return None  # no common ancestor
    if r.returncode != 0:
        raise BacklogCheckError("git merge-base failed")
    return r.stdout.decode("ascii", "replace").strip() or None


def _integration_tip(remote):
    """`(ref, branch, sha)` of the branch that `refs/remotes/<remote>/HEAD` names
    when that is a symbolic ref which resolves, else `.../main`, else `.../master`;
    None when none does. The branch is never "HEAD", so the fetch refreshes the
    ref that is read."""
    for name in (_default_branch(remote), "main", "master"):
        if name is None:
            continue
        ref = f"refs/remotes/{remote}/{name}"
        sha = _git_verify_commit(ref)
        if sha is None:
            continue
        return ref, name, sha
    return None


def _default_branch(remote):
    """The branch `refs/remotes/<remote>/HEAD` names, or None when it is not a symbolic ref."""
    try:
        r = subprocess.run(
            ["git", "symbolic-ref", "-q", f"refs/remotes/{remote}/HEAD"],
            capture_output=True,
            timeout=30,
            env=prepush_env.git_env(),
        )
    except (OSError, subprocess.SubprocessError) as e:
        raise BacklogCheckError(f"git symbolic-ref: {e}") from e
    prefix = f"refs/remotes/{remote}/"
    target = r.stdout.decode("utf-8", "replace").strip()
    if r.returncode == 0 and target.startswith(prefix):
        return target[len(prefix):]
    return None


def _fetch_outcome(remote, branch):
    """Whether `git fetch` of the branch worked, run once per (remote, branch) per
    push. git itself never asks for a password (`GIT_TERMINAL_PROMPT=0`); ssh may
    still ask on the terminal, inside the 20 second limit."""
    key = (remote, branch)
    if key not in _FETCH_OUTCOME:
        env = prepush_env.git_env()
        env["GIT_TERMINAL_PROMPT"] = "0"
        try:
            r = subprocess.run(
                [
                    "git", "fetch", "-q", "--no-tags", "--no-write-fetch-head",
                    "--no-auto-gc", "--no-recurse-submodules", remote, branch,
                ],
                stdin=subprocess.DEVNULL,
                capture_output=True,
                timeout=FETCH_SECONDS,
                env=env,
            )
            ok = r.returncode == 0
        except (OSError, subprocess.SubprocessError):
            ok = False
        if not ok:
            print(
                f"seyag pre-push: note: could not fetch {remote}; task ids are checked "
                "against the last fetch.",
                file=sys.stderr,
            )
        _FETCH_OUTCOME[key] = ok
    return _FETCH_OUTCOME[key]


def _new_task_records(commit, tip_sha):
    """`(base, records)`: the merge base of the commit and the tip, and the commit's
    task files whose id that base does not hold. `base` is None when there is no
    common ancestor, and then the records are []."""
    base = _merge_base(commit, tip_sha)
    if base is None:
        return None, []
    base_keys = {rec[0] for rec in _task_records(base)}
    return base, [rec for rec in _task_records(commit) if rec[0] not in base_keys]


def check_reused_ids(commit, remote):
    """`(branch, clashes)`: each clash is `(id, mine_path, theirs_path)`, a new id
    the remote's integration tip holds under another file name. The tip is
    refreshed by a fetch only when the commit adds a task id to it, and the tip
    is read again only when that fetch moved it."""
    if not remote:
        return None, []
    tip = _integration_tip(remote)
    if tip is None:
        return None, []
    _ref, branch, tip_sha = tip
    base, new = _new_task_records(commit, tip_sha)
    if not new:
        return branch, []
    if _fetch_outcome(remote, branch):
        tip = _integration_tip(remote)
        if tip is None:
            return None, []
        _ref, branch, fetched_sha = tip
        if fetched_sha != tip_sha:
            tip_sha = fetched_sha
            base, new = _new_task_records(commit, tip_sha)
            if not new:
                return branch, []
    tip_recs = _task_records(tip_sha)
    clashes = []
    for key in dict.fromkeys(rec[0] for rec in new):
        mine = [rec for rec in new if rec[0] == key]
        theirs = [rec for rec in tip_recs if rec[0] == key]
        if not theirs:
            continue
        mine_names = {rec[2] for rec in mine}
        if any(rec[2] in mine_names for rec in theirs):
            continue  # the tip holds this branch's own file name: the same task
        for m in mine:
            if _was_on_branch(base, tip_sha, m[2]):
                continue  # the tip's history held this file name and renamed it: the same task
            for t in theirs:
                clashes.append((m[1], m[3], t[3]))
    return branch, clashes


def reused_ids(commit, remote):
    """`(id, mine, theirs)` file paths for each reused task id; [] when none."""
    return check_reused_ids(commit, remote)[1]


def _notes_text(text):
    """The notes text of a card file: between `<!-- SECTION:NOTES:BEGIN -->` and
    `<!-- SECTION:NOTES:END -->` when both markers are present in that order,
    else the lines under the first `## Implementation Notes` or `## Notes`
    heading up to the next `## ` heading or the end; "" when neither shape is
    there."""
    begin = text.find(NOTES_BEGIN)
    end = text.find(NOTES_END)
    if begin != -1 and end != -1 and begin < end:
        return text[begin + len(NOTES_BEGIN):end]
    under = []
    in_notes = False
    for line in text.splitlines():
        if in_notes:
            if line.startswith("## "):
                break
            under.append(line)
        elif line.startswith("## ") and line[3:].strip().casefold() in NOTES_HEADINGS:
            in_notes = True
    return "\n".join(under)


def _words(text):
    """The lowercased `\\w+` words of `text`."""
    return re.findall(r"\w+", text.lower())


def _shingles(words):
    """The set of runs of `NOTES_SHINGLE` consecutive words."""
    return {
        " ".join(words[i:i + NOTES_SHINGLE])
        for i in range(len(words) - NOTES_SHINGLE + 1)
    }


def _dropped_cards(commit, base, tip_files):
    """`[(id, base_path, kept)]`: the cards of `base` whose notes the commit
    drops. A base file is judged only when its blob sha is not among the
    commit's task-file blob shas — an unchanged file, a move and a retitle all
    keep their blob, so the notes survive — and only when the commit does not
    hold the same path with the blob the integration tip holds there
    (`tip_files` is `_task_files` of the tip, passed in from
    `check_dropped_notes`; None, no tip, skips nothing). Every task file is
    judged, with or without an id in its name. Notes under `NOTES_MIN_WORDS`
    words are not judged. `kept` is the share of the notes' shingles found in
    the whole text of every `.md` under `backlog/` new or changed against the
    base (each file shingled on its own, then unioned), so text that moved out
    of the task folders rescues the card too."""
    base_files = _task_files(base)
    commit_files = _task_files(commit)
    base_md = _backlog_md_files(base)
    commit_md = _backlog_md_files(commit)
    pool = set()
    changed = {p: sha for p, sha in commit_md.items() if base_md.get(p) != sha}
    for blob in _read_blobs(changed.values()).values():
        pool |= _shingles(_words(blob.decode("utf-8", "replace")))
    commit_blobs = set(commit_files.values())
    judged = {}
    for path, sha in base_files.items():
        if sha in commit_blobs:
            continue  # the same blob under any path: unchanged, a move or a retitle, not a drop
        commit_sha = commit_files.get(path)
        if tip_files is not None and commit_sha is not None \
                and commit_sha == tip_files.get(path):
            continue  # the integration tip already holds exactly what the commit holds here
        judged[path] = sha
    dropped = []
    base_blobs = _read_blobs(judged.values())
    for path, sha in judged.items():
        notes = _words(_notes_text(base_blobs[sha].decode("utf-8", "replace")))
        if len(notes) < NOTES_MIN_WORDS:
            continue
        sh = _shingles(notes)
        kept = len(sh & pool) / len(sh)
        if kept < NOTES_KEEP_MIN:
            tid, _, _rest = path.rpartition("/")[2].partition(" - ")
            dropped.append((tid, path, kept))
    return dropped


def check_dropped_notes(commit, remote, remote_sha):
    """`[(id, base_path, kept, base)]`: cards whose recorded notes the pushed
    commit drops, judged against one base — the merge base with `remote_sha`
    (the old sha of the pushed ref on the remote) when it is non-zero and
    present locally, else the merge base with the integration tip of `remote`
    (a ref new to the remote, or an old sha that is not present locally): the
    branch's own old tip sees what its earlier pushes were already allowed to
    do, a bypass included. A base file the commit holds with the blob the
    integration tip holds at the same path is not judged (that state is
    already on the integration branch). No fetch is made; no base at all,
    nothing to judge."""
    tip = _integration_tip(remote) if remote else None
    old = None
    if remote_sha and not ZERO.match(remote_sha):
        old = _git_verify_commit(remote_sha)
    if old is not None:
        base = _merge_base(commit, old)
    elif tip is not None:
        base = _merge_base(commit, tip[2])
    else:
        base = None
    if base is None:
        return []
    tip_files = _task_files(tip[2]) if tip is not None else None
    return [
        (tid, path, kept, base)
        for tid, path, kept in _dropped_cards(commit, base, tip_files)
    ]


def _remote_shas(buf_path):
    """`{local_ref: remote_sha}`: for each line of the pushed-refs buffer (the
    pre-push stdin `_parse_stdin` reads), the first non-zero remote sha of the
    local ref — the tip the remote held for it before the push. A ref pushed to
    several remote refs at once contributes the first non-zero one."""
    with open(buf_path, "rb") as fh:
        data = fh.read()
    out = {}
    for local_ref, _local_sha, _remote_ref, remote_sha in _parse_stdin(data):
        if ZERO.match(remote_sha):
            continue
        out.setdefault(local_ref, remote_sha)
    return out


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

    if len(argv) >= 1 and argv[0] == "--reused-ids":
        remote = argv[1] if len(argv) >= 2 else ""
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
                    "refusing the push (set SYG_PRE_PUSH_TASK_ID_CHECK=0 to bypass this check).",
                    file=sys.stderr,
                )
                return 1
            commits.append((parts[0], parts[1]))
        refused = False
        for local_ref, commit in commits:
            try:
                branch, clashes = check_reused_ids(commit, remote)
            except (OSError, BacklogCheckError) as e:
                print(
                    f"seyag pre-push: internal error ({e}); refusing the push "
                    "(set SYG_PRE_PUSH_TASK_ID_CHECK=0 to bypass this check).",
                    file=sys.stderr,
                )
                return 1
            if clashes:
                refused = True
                print(
                    f"seyag pre-push: blocked: {local_ref} adds a task id that {remote}/{branch} "
                    "already uses:",
                    file=sys.stderr,
                )
                for tid, mine, theirs in clashes:
                    print(f"  {tid}: {mine} and {theirs}", file=sys.stderr)
        if refused:
            print(
                "Give your file a free id (its file name, its `id:` line and any references to it), "
                "commit, and push again. SYG_PRE_PUSH_TASK_ID_CHECK=0 turns this check off.",
                file=sys.stderr,
            )
            return 1
        return 0

    if len(argv) >= 3 and argv[0] == "--dropped-notes":
        remote = argv[1]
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
                    "refusing the push (set SYG_PRE_PUSH_NOTES_CHECK=0 to bypass this check).",
                    file=sys.stderr,
                )
                return 1
            commits.append((parts[0], parts[1]))
        try:
            remote_by_ref = _remote_shas(argv[2])
        except (OSError, BacklogCheckError) as e:
            print(
                f"seyag pre-push: internal error ({e}); refusing the push "
                "(set SYG_PRE_PUSH_NOTES_CHECK=0 to bypass this check).",
                file=sys.stderr,
            )
            return 1
        refused = False
        for local_ref, commit in commits:
            try:
                cards = check_dropped_notes(commit, remote, remote_by_ref.get(local_ref, ""))
            except (OSError, BacklogCheckError) as e:
                print(
                    f"seyag pre-push: internal error ({e}); refusing the push "
                    "(set SYG_PRE_PUSH_NOTES_CHECK=0 to bypass this check).",
                    file=sys.stderr,
                )
                return 1
            if cards:
                refused = True
                print(
                    f"seyag pre-push: blocked: {local_ref} drops most of a task card's notes:",
                    file=sys.stderr,
                )
                for tid, path, kept, base in cards:
                    print(
                        f"  {tid}: {path} keeps {round(kept * 100)}% of its notes "
                        f"(base {base[:12]})",
                        file=sys.stderr,
                    )
        if refused:
            print(
                "`backlog task edit <ID> --notes` replaces a card's notes and `--append-notes` adds "
                "to them; read the old text with `git show <base>:<path>`, restore it in a new "
                "commit, and push again. For a deliberate condense or removal, push again with "
                "SYG_PRE_PUSH_NOTES_CHECK=0.",
                file=sys.stderr,
            )
            return 1
        return 0

    print(
        "usage: prepush_backlog.py --touched <buf> [remote] | --lint <backlog-lint> [project_dir] "
        "| --reused-ids <remote> | --dropped-notes <remote> <buf>",
        file=sys.stderr,
    )
    return 2


if __name__ == "__main__":
    sys.exit(_main(sys.argv[1:]))
