"""The lines a commit will carry, and the added lines of commits about to be pushed.

temporal-marker-guard.sh judges the lines of the commit being made;
lib/outbound.py hands both sets to session-url-gate.sh and
private-term-guard.sh as outbound text.

LINES THE COMMIT WILL CARRY (`commit_lines`): added lines of the change the
commit will carry, approximated as the union of
  - `git diff --cached` (staged);
  - for each `git add` (or its alias `git stage`) earlier in the same command
    (`parse_add`): `git diff -- <paths>` plus the full content of the
    untracked files among <paths>; `-A`/`--all` with no path widens to every
    tracked change and every untracked file, `-u`/`--update` to every tracked
    change; an add form not understood (`-p`, `-i`, `-e`,
    `--pathspec-from-file`) falls back to a full `git diff`;
  - `git commit -a`/`--all`: `git diff`; `git commit <pathspec>`/`-o`/`--only`:
    `git diff HEAD -- <pathspec>` (`parse_commit`).
Over-approximating (an unstaged line the commit won't carry) is accepted;
under-approximating the staged set is not. A `git add` run in another
repository than the commit's is ignored. Untracked files over 1 MB are not
read.

PUSHED LINES (`pushed_added_lines`): the added lines of every commit in
`git log -p <sources> --not --remotes`, so commits already on any remote are
not read; at most 4 MiB of log output is read.

NET-NEW FILTERING (`commit_line_groups`, `pushed_line_groups`, `removed_lines`,
`net_added`): pairs each diff group's added entries with its `-` content lines
so `net_added(groups, tokens)` keeps only added lines holding at least one
token not matched one-for-one by the group's removed lines.

Every diff call pins diff.relative, diff.srcPrefix, diff.dstPrefix (and the
related prefix and quoting options) so a repo's own config cannot move the
headers the parser reads. Headers are told apart from content by hunk state.

No top-level side effects: importing this module runs nothing.
"""

from collections import Counter
import os
import signal
import subprocess
import threading

import git_unanswered

COMMIT_VAL_SHORT = set("mFcCt")
COMMIT_VAL_LONG = {
    "--message", "--file", "--reuse-message", "--reedit-message", "--fixup",
    "--squash", "--author", "--date", "--template", "--cleanup",
    "--pathspec-from-file", "--trailer",
}
GIT_VAL_GLOBAL = {"-c", "--git-dir", "--work-tree", "--namespace",
                  "--super-prefix", "--config-env", "--attr-source"}
REPO_OPTS = ("--git-dir", "--work-tree")
REPO_ENV = ("GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR")
CONFIG_READS = frozenset(("--get", "--get-all", "--get-regexp", "--get-urlmatch", "-l", "--list", "get", "list"))
MAX_UNTRACKED_BYTES = 1_000_000
MAX_LOG_BYTES = 4 * 1024 * 1024

DIFF_OPTS = ("--no-color", "--no-ext-diff", "--no-textconv", "-U0")


def _key_matches(key, patterns):
    k = key.lower()
    return any(k == p or (p.endswith(".") and k.startswith(p)) for p in patterns)


def global_repoints(global_args, config_keys=()):
    """True when git global options re-point the repo/work-tree or override
    any config key matching `config_keys`."""
    for i, w in enumerate(global_args):
        if w.partition("=")[0] in REPO_OPTS:
            return True
        if config_keys:
            if w in ("-c", "--config-env") and i + 1 < len(global_args):
                if _key_matches(global_args[i + 1].partition("=")[0], config_keys):
                    return True
            elif w.startswith("--config-env="):
                if _key_matches(w[len("--config-env="):].partition("=")[0], config_keys):
                    return True
    return False


def config_writes_key(rest, config_keys):
    """True when a `git config` argument list writes a key in `config_keys`."""
    return not CONFIG_READS.intersection(rest) and any(
        _key_matches(w.partition("=")[0], config_keys) for w in rest
    )


def cmd_prefix(argv, unwrapped):
    """Leading assignment and runner words of `argv` before `unwrapped`."""
    if len(unwrapped) <= len(argv) and argv[len(argv) - len(unwrapped):] == unwrapped:
        return argv[: len(argv) - len(unwrapped)]
    for i, w in enumerate(argv):
        if w in ("-S", "--split-string") or w.startswith("--split-string="):
            return argv[: i + 1]
    return argv[: max(0, len(argv) - len(unwrapped))]


def join_dir(base, p):
    return os.path.normpath(os.path.join(base, os.path.expanduser(p)))


def parse_git(args, base):
    """(dir, subcommand, rest) after git's global options."""
    d, i = base, 0
    while i < len(args):
        a = args[i]
        if a == "-C" and i + 1 < len(args):
            d = join_dir(d, args[i + 1])
            i += 2
        elif a in GIT_VAL_GLOBAL:
            i += 2
        elif a.startswith("-"):
            i += 1
        else:
            return d, a, args[i + 1:]
    return d, None, []


def parse_add(rest):
    paths, all_tracked, untracked, weird, dd = [], False, False, False, False
    for a in rest:
        if dd:
            paths.append(a)
        elif a == "--":
            dd = True
        elif a in ("-A", "--all"):
            all_tracked = untracked = True
        elif a in ("-u", "--update"):
            all_tracked = True
        elif a in ("--patch", "--interactive", "--edit") or a.startswith("--pathspec-from-file"):
            weird = True
        elif a.startswith("--"):
            pass
        elif a.startswith("-") and len(a) > 1:
            for ch in a[1:]:
                if ch == "A":
                    all_tracked = untracked = True
                elif ch == "u":
                    all_tracked = True
                elif ch in "pie":
                    weird = True
        else:
            paths.append(a)
    return {"paths": paths, "all": all_tracked, "untracked": untracked, "weird": weird}


def parse_commit(rest):
    paths, all_, only, dd, i = [], False, False, False, 0
    while i < len(rest):
        a = rest[i]
        if dd:
            paths.append(a)
        elif a == "--":
            dd = True
        elif a == "--all":
            all_ = True
        elif a == "--only":
            only = True
        elif a.startswith("--"):
            if a in COMMIT_VAL_LONG:
                i += 1
        elif a.startswith("-") and len(a) > 1:
            for k, ch in enumerate(a[1:]):
                if ch == "a":
                    all_ = True
                elif ch == "o":
                    only = True
                elif ch in COMMIT_VAL_SHORT:
                    if k == len(a) - 2:
                        i += 1
                    break
                elif ch in "uS":
                    break
        else:
            paths.append(a)
        i += 1
    return {"paths": paths, "all": all_, "only": only}


def _git_argv(d, *args):
    return ["git", "-C", d, "-c", "diff.mnemonicprefix=false",
            "-c", "diff.noprefix=false", "-c", "core.quotepath=false",
            "-c", "diff.relative=false", "-c", "diff.srcPrefix=a/",
            "-c", "diff.dstPrefix=b/", *args]


def git(d, *args):
    argv = _git_argv(d, *args)
    if git_unanswered.tripped():  # an earlier call did not answer: skip this one (already recorded)
        return None
    if git_unanswered.spent():  # no time left in the hook's budget: record, do not run
        git_unanswered.note(argv)
        return None
    try:
        r = subprocess.run(argv, capture_output=True, timeout=git_unanswered.timeout(30))
    except Exception:
        git_unanswered.note(argv)
        return None
    if r.returncode < 0:  # killed by a signal: git did not answer
        git_unanswered.note(argv)
        return None
    if r.returncode != 0:
        return None
    return r.stdout.decode("utf-8", errors="replace")


_top = {}


def reset_top():
    """Clear the toplevel cache: part of the arming member's cross-call-state
    reset (lib/checks/session-url-gate.py owns it; see lib/event_bundle.py)."""
    _top.clear()


def toplevel(d):
    if d not in _top:
        out = git(d, "rev-parse", "--show-toplevel")
        _top[d] = out.strip() if out and out.strip() else None
    return _top[d]


def added_lines(diff_text):
    """(path, line) for each added line; headers are told apart from content
    by hunk state, so an added line that reads `++ x` is not a header."""
    out, path, in_header = [], None, False
    for ln in diff_text.split("\n"):
        if ln.startswith("diff --git "):
            in_header, path = True, None
        elif in_header and ln.startswith("+++ "):
            p = ln[4:].split("\t")[0]
            path = p[2:] if p.startswith("b/") else None
        elif ln.startswith("@@"):
            in_header = False
        elif not in_header and path and ln.startswith("+"):
            out.append((path, ln[1:]))
    return out


def removed_lines(diff_text):
    """Line text for each removed line; headers (`--- a/...`) come before `@@`
    and are excluded by hunk state."""
    out, in_header = [], True
    for ln in diff_text.split("\n"):
        if ln.startswith("diff --git "):
            in_header = True
        elif ln.startswith("@@"):
            in_header = False
        elif not in_header and ln.startswith("-"):
            out.append(ln[1:])
    return out


def net_added(groups, tokens):
    """Added entries from `groups` (each `(added_pairs, removed_texts)`) whose
    line (`entry[-1]`) holds at least one token from `tokens(line)` not matched
    one-for-one by `removed_texts` in the same group."""
    out = []
    for added, removed in groups:
        rem = Counter(t for r in removed for t in tokens(r))
        for entry in added:
            new = False
            for t in tokens(entry[-1]):
                if rem[t] > 0:
                    rem[t] -= 1
                else:
                    new = True
            if new:
                out.append(entry)
    return out


def untracked_files(d, top, paths):
    args = ["ls-files", "--others", "--exclude-standard", "--full-name"]
    if paths:
        args += ["--", *paths]
    out = git(d, *args)
    res = []
    for p in (out or "").split("\n"):
        if not p:
            continue
        try:
            with open(os.path.join(top, p), "rb") as fh:
                data = fh.read(MAX_UNTRACKED_BYTES + 1)
        except OSError:
            continue
        if len(data) > MAX_UNTRACKED_BYTES:
            continue
        for line in data.decode("utf-8", errors="replace").split("\n"):
            res.append((p, line))
    return res


def _diff_group(diff_text):
    text = diff_text or ""
    return added_lines(text), removed_lines(text)


def commit_line_groups(d, spec, adds):
    """List of `(added_pairs, removed_texts)` groups for the commit run in `d`:
    one group per diff call, plus untracked-file groups with nothing removed."""
    top = toplevel(d)
    if not top:
        return []
    groups = [_diff_group(git(d, "diff", "--cached", *DIFF_OPTS))]
    for ad in adds:
        if toplevel(ad["dir"]) != top:
            continue
        if ad["weird"] or (ad["all"] and not ad["paths"]):
            groups.append(_diff_group(git(d, "diff", *DIFF_OPTS)))
            if ad["untracked"] or ad["weird"]:
                groups.append((untracked_files(d, top, []), []))
        else:
            if ad["paths"]:
                groups.append(_diff_group(git(
                    ad["dir"], "diff", *DIFF_OPTS, "--", *ad["paths"])))
                groups.append((untracked_files(ad["dir"], top, ad["paths"]), []))
    if spec["all"]:
        groups.append(_diff_group(git(d, "diff", *DIFF_OPTS)))
    if spec["paths"] or spec["only"]:
        if spec["paths"]:
            groups.append(_diff_group(git(
                d, "diff", "HEAD", *DIFF_OPTS, "--", *spec["paths"])))
    return groups


def commit_lines(d, spec, adds):
    """(path, line) for each line the commit run in `d` will carry. `spec` is
    `parse_commit`'s result; `adds` the `parse_add` results of earlier
    `git add`s in the same command, each with its "dir"."""
    return [pair for added, _removed in commit_line_groups(d, spec, adds)
            for pair in added]


def _log_patch(d, src):
    """At most MAX_LOG_BYTES of `git log -p <src> --not --remotes`, or ""."""
    argv = _git_argv(d, "log", "-p", "--format=%x01%h%x02%s", *DIFF_OPTS,
                     src, "--not", "--remotes")
    if git_unanswered.tripped():  # an earlier call did not answer: skip this one (already recorded)
        return ""
    if git_unanswered.spent():  # no time left in the hook's budget: record, do not run
        git_unanswered.note(argv)
        return ""
    armed = git_unanswered.armed()
    try:
        # Armed, git runs in its own process group so a kill ends it and its
        # children; unarmed it starts exactly as it always did. Accepted
        # residual: if an outer harness sends SIGKILL directly to Python
        # (bypassing `finally`), the start_new_session child runs in its own
        # process group and is not reaped by that outer kill (it finishes or
        # exits once its pipe closes), while the hook still fails closed via
        # hooks.json onFailure: "block" / run.sh rc 124/137.
        p = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                             start_new_session=armed)
    except (OSError, ValueError):
        git_unanswered.note(argv)
        return ""

    def kill():
        if armed:
            try:
                os.killpg(p.pid, signal.SIGKILL)
                return
            except OSError:
                pass
        p.kill()

    # Armed, the read is bounded: a timer kills a git that has not finished by
    # then (the guards block on the record). Unarmed it has no bound, as before.
    fired = threading.Event()
    timer = None
    if armed:
        def expire():
            fired.set()
            kill()
        timer = threading.Timer(git_unanswered.timeout(30), expire)
        timer.daemon = True
        timer.start()
    data = b""
    done = False
    try:
        data = p.stdout.read(MAX_LOG_BYTES)
        done = True
    finally:
        if timer is not None:
            timer.cancel()
        if not armed:
            if p.poll() is None:
                p.kill()
        elif not done or len(data) >= MAX_LOG_BYTES:
            # The read was cut short (a deadline or another interruption) or hit
            # the cap (the documented 4 MiB gap): nothing is left to wait for, so
            # this kill is ours, not a git that did not answer.
            kill()
        else:
            try:
                p.wait(timeout=5)
            except subprocess.SubprocessError:
                git_unanswered.note(argv)  # EOF but no exit within 5 s
                kill()
            else:
                if p.returncode is not None and p.returncode < 0 and not fired.is_set():
                    git_unanswered.note(argv)  # killed by a signal: git did not answer
        if fired.is_set():
            git_unanswered.note(argv)
        p.stdout.close()
        try:
            p.wait(timeout=5)
        except subprocess.SubprocessError:
            pass
    return data.decode("utf-8", errors="replace")


def pushed_line_groups(directory, sources):
    """`(added_entries, removed_texts)` per commit reachable from `sources` and
    on no remote (a commit reached from several sources is read once); each
    added entry is `(sha_short, subject, path, line)`."""
    groups, seen = [], set()
    for src in dict.fromkeys(sources):
        sha = subject = path = None
        added = removed = None
        skip, in_header = False, True
        for ln in _log_patch(directory, src).split("\n"):
            if ln.startswith("\x01"):
                parts = ln[1:].split("\x02", 1)
                sha = parts[0]
                subject = parts[1] if len(parts) > 1 else ""
                skip = sha in seen
                seen.add(sha)
                path, in_header = None, True
                if not skip:
                    added, removed = [], []
                    groups.append((added, removed))
            elif skip or sha is None:
                continue
            elif ln.startswith("diff --git "):
                in_header, path = True, None
            elif in_header and ln.startswith("+++ "):
                p = ln[4:].split("\t")[0]
                path = p[2:] if p.startswith("b/") else None
            elif ln.startswith("@@"):
                in_header = False
            elif not in_header and path and ln.startswith("+"):
                added.append((sha, subject, path, ln[1:]))
            elif not in_header and ln.startswith("-"):
                removed.append(ln[1:])
    return groups


def pushed_added_lines(directory, sources):
    """(sha_short, subject, path, line) for each added line of every commit
    reachable from `sources` and on no remote; a commit reached from several
    sources is read once."""
    return [entry for added, _removed in pushed_line_groups(directory, sources)
            for entry in added]
