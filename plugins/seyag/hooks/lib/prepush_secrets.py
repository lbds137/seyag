#!/usr/bin/env python3
"""The opt-in secret scan behind git-hooks/pre-push (SYG_PRE_PUSH_SECRET_SCAN):
gitleaks over exactly the commits and tags a push sends.

Usage: prepush_secrets.py <file holding the hook's stdin> <remote> <knob value>
Exit 0 = clean (or nothing to scan); 1 = refused, the reason on stderr.

A scan that did not run never looks like a clean one: gitleaks exits 0 with an
empty report when the git under it fails, so a run counts only when its exit
status, its stderr and its report all agree (`Runner._verdict`). Everything else is
the failure message, never the "blocked" one.

WHAT IS SCANNED: the added lines of every pushed commit (`gitleaks git`), and
the raw commit and tag objects (`gitleaks stdin`): message, identities and extra
headers. Which commits a push sends is prepush_scan's rule (`_commits`). The
gaps are in git-hooks/pre-push's header.

The report's Secret, Match, Message, Author and Email are never printed.
"""

import bisect
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile

# Before prepush_scan is imported (its GIT_ENV copies os.environ then): a grafts
# file must not hide a commit from the rev-list or change a commit's diff. The
# path cannot exist: git opens a plain /dev/null as a grafts file and prints a
# deprecation hint on stderr, which _verdict takes for a failed scan.
NO_GRAFTS = "/dev/null/none"
os.environ["GIT_GRAFT_FILE"] = NO_GRAFTS
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

KNOB = "SYG_PRE_PUSH_SECRET_SCAN"
CHUNK = 1000
MAX_SHOWN = 10
TIMEOUT = 300
FOUND = 42
MAX_CC_PARENTS = 32

# Every pin undoes a git setting that can blind the scan with exit 0 or spoil
# what it reports: log.showRoot=false drops a root commit's diff, color.ui=always
# hides every line from gitleaks' parser, a -diff attribute, a textconv or an
# external diff replaces the text, log.diffMerges changes what a merge shows,
# format.pretty and log.date spoil the commit header, diff.noprefix the paths.
# The prefixes are odd on purpose: gitleaks drops the first folder of every path
# with --no-prefix, and leaves the prefix on a merge's conflict file (_file).
PIN = ("--root --text --no-textconv --no-ext-diff --no-color --diff-merges=remerge "
       "--src-prefix=syg-old/ --dst-prefix=syg-new/ --no-show-signature --pretty=medium "
       "--date=default --no-decorate --no-abbrev-commit --no-notes --submodule=short "
       "--no-relative -O/dev/null --no-walk=unsorted")
PREFIX = re.compile(r"^syg-(?:new|old)/")

# gitleaks stdin skips a whole stream whose first bytes look like a binary file
# (a tar's "ustar" at byte 257, an ISO's mark near 32 K); the first line is
# spaces past every such offset.
FILLER = b" " * 40000 + b"\n"
LINK_HEADER = re.compile(rb"^(?:tree|parent) [0-9a-f]{40,64}$")
TAG_TARGET = re.compile(rb"object ([0-9a-f]+)\ntype (\S+)\n")

DROP_ENV = ("GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX", "GIT_EXTERNAL_DIFF", "GIT_DIFF_OPTS")
DROP_PREFIXES = ("GITLEAKS_", "GIT_TRACE")


class NotRun(Exception):
    """The scan did not run to a verdict; the text is the reason."""


class Stopped(BaseException):
    """A signal asked this process to end."""


def _on_signal(num, _frame):
    raise Stopped(f"stopped by signal {num}")


def _clean(text):
    """`text` with control and other unprintable characters escaped."""
    return "".join(c if c.isprintable() else repr(c)[1:-1] for c in str(text))


def _config(knob, files):
    if knob == "1":
        path = os.path.join(files, "default.toml")
        with open(path, "w", encoding="utf-8") as fh:
            fh.write("[extend]\nuseDefault = true\n")
        return path
    path = os.path.abspath(os.path.expanduser(knob))
    if not os.path.isfile(path) or not os.access(path, os.R_OK):
        raise NotRun(f"the gitleaks config {_clean(path)} is missing or not readable")
    return path


def _binary():
    name = os.environ.get("SYG_PRE_PUSH_SECRET_SCAN_GITLEAKS") or "gitleaks"
    found = shutil.which(name)
    if not found:
        raise NotRun(f"{_clean(name)} is not installed (not on PATH)")
    return os.path.abspath(found)


class Runner:
    """Runs gitleaks from an empty directory, so no .gitleaks.toml or
    .gitleaksignore of the repo is found; config, reports and stdin live beside it."""

    def __init__(self, base, knob, git_dir):
        self.empty = os.path.join(base, "empty")
        self.files = os.path.join(base, "files")
        os.mkdir(self.empty)
        os.mkdir(self.files)
        self.config = _config(knob, self.files)
        self.binary = _binary()
        self.runs = 0
        self.env = {k: v for k, v in os.environ.items()
                    if k not in DROP_ENV and not k.startswith(DROP_PREFIXES)}
        self.env.update(GIT_DIR=git_dir, GIT_NO_REPLACE_OBJECTS="1", GIT_GRAFT_FILE=NO_GRAFTS)

    def run(self, mode, extra=(), stdin=None):
        """The findings of one gitleaks run, or NotRun."""
        self.runs += 1
        report = os.path.join(self.files, f"report-{self.runs}.json")
        argv = [self.binary, mode, "--no-banner", "--no-color", "--redact", "-l", "error",
                "--exit-code", str(FOUND), "--ignore-gitleaks-allow", "-c", self.config,
                "--report-format", "json", "--report-path", report, *extra]
        # Its own process group, so a timeout or a signal also ends the git under it.
        proc = subprocess.Popen(argv, cwd=self.empty, env=self.env, start_new_session=True,
                                stdin=subprocess.PIPE if stdin is not None else subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        try:
            _, err = proc.communicate(stdin, timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            raise NotRun(f"gitleaks took over {TIMEOUT} s") from None
        finally:
            if proc.returncode is None:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except OSError:
                    pass
                proc.wait()
        return self._verdict(proc.returncode, err, report)

    @staticmethod
    def _verdict(status, err, report):
        said = err.decode("utf-8", "replace").strip().splitlines()
        if err:
            raise NotRun(f"gitleaks said: {_clean(said[-1])[:300]}" if said
                         else "gitleaks wrote blank lines on stderr")
        if status not in (0, FOUND):
            raise NotRun(f"gitleaks ended with exit status {status}")
        try:
            with open(report, "rb") as fh:
                found = json.load(fh)
        except (OSError, ValueError):
            raise NotRun("gitleaks left no report that can be read") from None
        if not isinstance(found, list) or not all(isinstance(f, dict) for f in found):
            raise NotRun("the gitleaks report is not a list of findings")
        if found and status == 0:
            raise NotRun("gitleaks gave exit 0 with a report that is not empty")
        if not found and status == FOUND:
            raise NotRun(f"gitleaks gave exit {FOUND} with an empty report")
        return found


def _pushed(scan, data, remote):
    """(commits, tags) this push sends, each once, in push order."""
    commits, tags = {}, {}
    for local_ref, local_sha, _remote_ref, remote_sha in scan._parse_stdin(data):
        if scan.ZERO.match(local_sha):
            continue
        kind, sha = scan._object_type(local_sha), local_sha
        while kind == "tag" and sha not in tags:
            tags[sha] = True
            target = TAG_TARGET.match(scan._run(["cat-file", "tag", sha]))
            if not target:
                raise NotRun(f"tag {sha[:12]} cannot be read")
            sha, kind = target.group(1).decode(), target.group(2).decode()
        peeled = scan._peeled_type(local_sha)
        if peeled in ("tree", "blob"):
            raise NotRun(f"{_clean(local_ref)} is a {peeled}, and a pushed tree or blob is not scanned")
        for sha in scan._commits(local_sha, remote, remote_sha):
            commits[sha] = True
    return list(commits), list(tags)


def _bodies(scan, shas):
    """(sha, raw object) for each sha, from one `git cat-file --batch`."""
    data = scan._run(["cat-file", "--batch"], ("\n".join(shas) + "\n").encode())
    pos = 0
    for sha in shas:
        nl = data.index(b"\n", pos)
        head = data[pos:nl].split()
        if len(head) != 3 or head[1] not in (b"commit", b"tag"):
            raise NotRun(f"git cat-file gave an unexpected header for {sha[:12]}")
        end = nl + 1 + int(head[2])
        yield sha, data[nl + 1:end]
        pos = end + 1


def _check_octopus(scan, sha, parents):
    """gitleaks shows nothing for a merge of more than two parents, and git says
    so only on stdout. Such a merge passes only when `git diff-tree --cc` proves it
    adds nothing of its own; that proof fails at 64 parents (git prints nothing even
    for an added line), so a merge past MAX_CC_PARENTS is always refused."""
    if parents <= 2:
        return
    if parents > MAX_CC_PARENTS:
        why = f"merges {parents} parents, more than the {MAX_CC_PARENTS} this check can judge"
    elif scan._run(["diff-tree", "--no-commit-id", "--cc", "-p", "-r", "--text", "--no-ext-diff",
                    "--no-textconv", "--no-color", "--no-relative", sha]):
        why = "merges more than two parents and adds changes of its own, which gitleaks cannot scan"
    else:
        return
    raise NotRun(f"commit {sha[:12]} {why} (redo it as two-parent merges, or look it over and "
                 f"set {KNOB}=0 for this one push)")


def _messages(scan, commits, tags):
    """The stream for `gitleaks stdin` and its line map: (first line, first
    message line, "commit" or "tag", sha) per object, in line order."""
    parts, spans, line = [FILLER], [], 2
    for sha, body in _bodies(scan, commits + tags):
        head, _, message = body.partition(b"\n\n")
        lines = head.split(b"\n")
        kept = [ln for ln in lines if not LINK_HEADER.match(ln)]
        is_commit = len(spans) < len(commits)
        if is_commit:
            _check_octopus(scan, sha, sum(ln.startswith(b"parent ") for ln in lines))
        text = b"\n".join(kept) + b"\n\n" + message
        text += b"\n" if text.endswith(b"\n") else b"\n\n"
        spans.append((line, line + len(kept) + 1, "commit" if is_commit else "tag", sha))
        parts.append(text)
        line += text.count(b"\n")
    return b"".join(parts), spans, line


def _line(finding):
    line = finding.get("StartLine")
    if not isinstance(line, int):
        raise NotRun("a gitleaks finding has no line number")
    return line


def _file(name):
    return _clean(PREFIX.sub("", str(name)))


def scan_push(data, remote, knob, base):
    """The hit lines of this push (empty = clean)."""
    import prepush_scan as scan  # here, so a failure to load it is caught too

    commits, tags = _pushed(scan, data, remote)
    if not commits and not tags:
        return []
    stream, spans, end = _messages(scan, commits, tags)
    git_dir = scan._run(["rev-parse", "--absolute-git-dir"]).decode("utf-8", "surrogateescape")
    runner = Runner(base, knob, git_dir.removesuffix("\n"))
    hits = []
    for i in range(0, len(commits), CHUNK):
        opts = " ".join([PIN, *commits[i:i + CHUNK]])
        for f in runner.run("git", ["--log-opts", opts, "."]):
            hits.append(f"  commit {_clean(f.get('Commit'))[:12]} {_file(f.get('File'))}:{_line(f)}"
                        f" (rule {_clean(f.get('RuleID'))})")
    starts = [s[0] for s in spans]
    for f in runner.run("stdin", stdin=stream):
        at = _line(f)
        if not 2 <= at < end:
            raise NotRun(f"gitleaks named line {at}, outside the messages it was given")
        _, first, kind, sha = spans[bisect.bisect_right(starts, at) - 1]
        where = f"message line {at - first + 1}" if at >= first else "header"
        hits.append(f"  {kind} {sha[:12]} {where} (rule {_clean(f.get('RuleID'))})")
    return hits


def _refuse(reason):
    print(f"seyag pre-push: secret scan did not run: {reason}; refusing the push ({KNOB} is set).",
          file=sys.stderr)
    return 1


def main(argv):
    base = None
    try:
        for num in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(num, _on_signal)
        buf, remote, knob = argv
        with open(buf, "rb") as fh:
            data = fh.read()
        base = tempfile.mkdtemp(prefix="seyag-secrets.")
        hits = scan_push(data, remote, knob, base)
    except (Exception, Stopped) as e:  # anything unforeseen too: fail closed
        return _refuse(_clean(e) or type(e).__name__)
    finally:
        if base:
            shutil.rmtree(base, ignore_errors=True)
    if not hits:
        return 0
    print("seyag pre-push: blocked: gitleaks found what looks like a secret in what this push sends:",
          file=sys.stderr)
    for h in hits[:MAX_SHOWN]:
        print(h, file=sys.stderr)
    if len(hits) > MAX_SHOWN:
        print(f"  ... and {len(hits) - MAX_SHOWN} more", file=sys.stderr)
    print("Amend or rebase so that no pushed commit holds it (a later commit that removes it is not "
          "enough; recreate a tag), and rotate the key if it was real. For a false positive, point "
          f"{KNOB} at your own gitleaks config that extends the defaults and allowlists it; an in-repo "
          ".gitleaks.toml, .gitleaksignore or gitleaks:allow does not count.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
