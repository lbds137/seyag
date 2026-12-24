"""Pre-push warning when a pushed branch's pull request is already merged or closed (TASK-84).

A push that continues a pull request which is MERGED or CLOSED lands commits nobody will
review or merge. For each pushed branch this check asks GitHub for the pull requests whose
head is that branch (`gh api`, state=all) and, when none is open, warns on stderr about the
first one whose head the push continues from: the remote tip git handed the hook is that
PR's head, or the branch was deleted on the remote and the PR head is an ancestor of the
pushed commit. A reused branch name (an old PR head unrelated to the push) and a branch
already pushed past the PR are silent.

It never blocks: every path exits 0. A failed lookup (no gh, a nonzero exit, a timeout,
output that is not a JSON list) prints one note naming the branch and the cause, and no
further branch is looked up in that push. Deletes, tags, refs outside refs/heads/, the
default branches and SYG_DIRECT_PUSH_SKIP branches make no lookup; at most MAX_LOOKUPS
branches are looked up per push, with one note when the rest are not checked.

Known bounds: a pull request opened from a fork into another repo is not found (the lookup
asks the pushed repo); it warns on the first push past the PR's head, not on later ones; it
judges github.com remotes only.

Usage: prepush_pr_state.py <buf> <remote> <url>
Exit: always 0 (a warning or a note goes to stderr).
"""

import json
import os
import subprocess
import sys
import urllib.parse

# Run as a script under `python3 -I`, which leaves this folder off sys.path.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
try:
    import prepush_direct as pd  # noqa: E402 - reuses the direct-push check's parsing and git helpers
except Exception as e:  # noqa: BLE001 - this check never blocks, whatever failed to load
    print(f"seyag pre-push: note: the PR-state check failed internally ({type(e).__name__}); "
          "the push is not checked.", file=sys.stderr)
    sys.exit(0)

MAX_LOOKUPS = 5
GH_TIMEOUT = 5


class Stop(Exception):
    """A lookup that cannot be read; the message is the cause named in the note."""


def lookup(owner, repo, branch):
    """The pull requests whose head is BRANCH in OWNER/REPO, newest first. Raises Stop."""
    head = urllib.parse.quote(f"{owner}:{branch}", safe="")
    endpoint = f"repos/{owner}/{repo}/pulls?head={head}&state=all&per_page=100"
    try:
        r = subprocess.run(["gh", "api", "--hostname", "github.com", endpoint],
                           capture_output=True, timeout=GH_TIMEOUT)
    except FileNotFoundError as e:
        raise Stop("gh is not installed") from e
    except subprocess.TimeoutExpired as e:
        raise Stop(f"gh did not answer within {GH_TIMEOUT} seconds") from e
    except OSError as e:
        raise Stop(f"gh could not run ({type(e).__name__})") from e
    if r.returncode != 0:
        raise Stop(f"gh api exited {r.returncode}")
    try:
        data = json.loads(r.stdout.decode("utf-8", "replace"))
    except ValueError as e:
        raise Stop("gh api printed output that is not JSON") from e
    if not isinstance(data, list):
        raise Stop("gh api did not print a list")
    return [x for x in data if isinstance(x, dict)]


def continued_pr(prs, remote_sha, local_sha):
    """The PR the push continues, or None: no open PR, and the first whose head H matches."""
    if any(pr.get("state") == "open" for pr in prs):
        return None
    deleted = pd.ZERO.match(remote_sha) is not None
    for pr in prs:
        head = (pr.get("head") or {}).get("sha")
        if not isinstance(head, str) or not head:
            continue
        if head == remote_sha:
            return pr
        if deleted and pd.git("merge-base", "--is-ancestor", head, local_sha).returncode == 0:
            return pr
    return None


def warn(pr, branch):
    merged = bool(pr.get("merged_at"))
    state = "merged" if merged else "closed without merging"
    tail = "" if merged else ", or reopen the PR if it was closed by mistake"
    print(f"seyag pre-push: warning: PR #{pr.get('number')} for branch {branch} is already {state} "
          f"({pr.get('html_url') or ''}); this push does not reach the base branch through it. "
          f"Open a new pull request from a fresh branch{tail}. "
          "SYG_PRE_PUSH_PR_STATE=0 turns this warning off.", file=sys.stderr)


def check(buf, remote, url):
    shown = os.environ.get("SYG_DIRECT_PUSH_URL_OVERRIDE") or url
    slug = pd.github_repo(shown)
    if slug is None:
        return  # the direct-push check already notes an unparsable github URL
    owner, repo = slug
    defaults = pd.default_branches(remote)
    lookups = 0
    for _local_ref, local_sha, remote_ref, remote_sha in pd.parse_lines(buf):
        if pd.ZERO.match(local_sha) or not remote_ref.startswith("refs/heads/"):
            continue
        branch = remote_ref[len("refs/heads/"):]
        if branch in defaults or pd.skipped(branch):
            continue
        if lookups == MAX_LOOKUPS:
            pd.note(f"checked the pull requests of the first {MAX_LOOKUPS} pushed branches; "
                    f"the rest were not checked (from {branch}).")
            return
        lookups += 1
        try:
            prs = lookup(owner, repo, branch)
        except Stop as e:
            pd.note(f"could not read the pull requests for {branch} ({e}); "
                    "the other pushed branches are not checked.")
            return
        pr = continued_pr(prs, remote_sha, local_sha)
        if pr is not None:
            warn(pr, branch)


def main(argv):
    if len(argv) < 3:
        print("usage: prepush_pr_state.py <buf> <remote> <url>", file=sys.stderr)
        return 0
    buf, remote, url = argv[:3]
    try:
        check(buf, remote, url)
    except Exception as e:  # noqa: BLE001 - never blocks; the note names the failure
        pd.note(f"the PR-state check failed internally ({type(e).__name__}); the push is not checked.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
