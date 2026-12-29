"""Direct-push guard for git-hooks/pre-push (TASK-292).

GitHub accepts a push to a ruleset-protected branch from an account with an
admin bypass and prints only "Bypassed rule violations ... Changes must be made
through a pull request", so a session can skip a repo's PR rule without
noticing. This check refuses such a push before it leaves the machine.

It judges what git itself sends: for every pushed ref, git gives the hook
`<local ref> <local sha> <remote ref> <remote sha>`, so no command text is
parsed (wrapper scripts, aliases and variable refspecs are all seen).

Per pushed ref, in this order (cheapest first, no network until needed):
  1. skip: a delete, a ref outside refs/heads/, a branch matching
     SYG_DIRECT_PUSH_SKIP (default `cloud-test/*`), a remote URL that is not
     github.com;
  2. bypass: SYG_ALLOW_DIRECT_PUSH=1 in the environment of the push (the
     caller passes the value it captured BEFORE any config file loaded; a hook
     cannot tell a command prefix from an export, so both count; never read
     from config.toml or .claude/seyag.toml);
  3. fresh-cache fast path (no network, no change-class): if a fresh cached
     rules entry for `(owner, repo, branch)` contains no `pull_request` rule,
     the push passes immediately without running `exempt()`;
  4. exemption (no network): the range being pushed is ledger-only. The push
     must fast-forward the remote tip (a rewind or rewrite is never exempt,
     and neither is a tip missing locally). Every commit in the range must
     pass `change-class ledger` (TASK-295): the `[ledger]` table of
     `.github/change-class.toml` read at the remote tip the server advertised
     (never the pushed commit, the working tree or a local remote-tracking
     ref, so a push cannot exempt itself), which must list `pull_request` in
     `bypass_rules`; with no table or no policy there, a synthetic policy
     from SYG_DIRECT_PUSH_EXEMPT_PATHS (default `backlog/**`). A push that
     creates the branch has no advertised tip to anchor a range or a policy,
     so it is never exempt (it goes to the rules lookup). A merge commit,
     a root commit or more than MAX_COMMITS commits is never exempt. An empty
     range (a fast-forward to the same commit) is exempt;
  5. rules lookup: `gh api --hostname github.com --paginate repos/O/R/rules/branches/B?per_page=100`,
     hit = a rule of type `pull_request`; cached per (repo, branch) for
     SYG_DIRECT_PUSH_CACHE_TTL seconds; on a lookup error an expired entry is
     used; errors are never cached.

Fail direction: rules unreadable (no gh, error, no cache) or an internal crash
BLOCKS when a destination is the remote's default branch and passes with a
one-line note elsewhere.

Known bounds: `git push --dry-run` also runs pre-push and cannot be told apart,
so it is judged too; `--no-verify` skips every pre-push check; classic branch
protection (not a ruleset) is not read; github.com remotes only (host matched
case-insensitively, an optional `www.` accepted).

Usage: prepush_direct.py <buf> <remote> <url> <change-class bin>
Exit: 0 pass (notes on stderr), 1 blocked.
"""

import fnmatch
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.parse

# Run as a script under `python3 -I`, which leaves this folder off sys.path.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import prepush_env  # noqa: E402

ZERO = re.compile(r"^0+$")
MAX_COMMITS = 200
DEFAULT_SKIP = "cloud-test/*"
DEFAULT_EXEMPT = "backlog/**"
DEFAULT_TTL = 600
# Bounds each gh api subprocess whole; all pages of a --paginate run share this one clock.
GH_TIMEOUT = 8
HTTPS = re.compile(
    r"^(?:https?|ssh|git)://(?:[^@/\s]+@)?(?:www\.)?github\.com(?::\d+)?/([^/\s]+)/([^/\s]+?)(?:\.git)?/?$", re.I
)
SCP = re.compile(r"^(?:[^@/\s]+@)?(?:www\.)?github\.com:([^/\s]+)/([^/\s]+?)(?:\.git)?/?$", re.I)


class Unreadable(Exception):
    pass


def note(msg):
    print(f"seyag pre-push: note: {msg}", file=sys.stderr)


def git(*args):
    """CompletedProcess of `git args` (stdout bytes); never raises on a nonzero rc."""
    return subprocess.run(["git", *args], capture_output=True, timeout=30, env=prepush_env.git_env())


def git_out(*args):
    r = git(*args)
    return r.stdout.decode("utf-8", "replace").strip() if r.returncode == 0 else None


def parse_lines(path):
    out = []
    with open(path, "rb") as fh:
        for raw in fh.read().decode("utf-8", "replace").split("\n"):
            raw = raw.rstrip("\r")
            if not raw:
                continue
            parts = raw.split(" ")
            if len(parts) != 4 or not all(parts):
                raise ValueError(f"unexpected pre-push input line: {raw[:80]!r}")
            out.append(tuple(parts))
    return out


def github_repo(url):
    for rx in (HTTPS, SCP):
        m = rx.match(url or "")
        if m:
            return m.group(1), m.group(2)
    return None


def default_branches(remote):
    ref = git_out("symbolic-ref", "--short", f"refs/remotes/{remote}/HEAD") if remote else None
    if ref:
        prefix = remote + "/"
        return {ref[len(prefix):] if ref.startswith(prefix) else ref}
    return {"main", "master"}


def globs(value, default):
    raw = default if value is None else value
    return [g for g in re.split(r"[\s,]+", raw) if g]


def skipped(branch):
    return any(fnmatch.fnmatchcase(branch, g) for g in globs(os.environ.get("SYG_DIRECT_PUSH_SKIP"), DEFAULT_SKIP))


# --- rules lookup ------------------------------------------------------------

def cache_path(owner, repo, branch):
    base = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
    key = hashlib.sha1(f"{owner}/{repo}\0{branch}".encode()).hexdigest()
    return os.path.join(base, "seyag", "direct-push", key)


def cache_read(path):
    try:
        with open(path, "r", encoding="utf-8") as fh:
            data = json.load(fh)
        return float(data["t"]), list(data["rules"])
    except (OSError, ValueError, KeyError, TypeError):
        return None


def cache_write(path, rules):
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        fd, tmp = tempfile.mkstemp(prefix=".tmp.", dir=os.path.dirname(path))
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump({"t": time.time(), "rules": rules}, fh)
        os.replace(tmp, path)
    except OSError:
        pass


def fetch_rules(owner, repo, branch):
    gh = os.environ.get("SYG_DIRECT_PUSH_GH") or "gh"
    endpoint = f"repos/{owner}/{repo}/rules/branches/{urllib.parse.quote(branch, safe='/')}?per_page=100"
    # --paginate: gh prints one merged JSON array for a paged list; output that is not one list
    # (unmerged pages) fails the parse below and is refused as unreadable.
    try:
        r = subprocess.run([gh, "api", "--hostname", "github.com", "--paginate", endpoint],
                           capture_output=True, timeout=GH_TIMEOUT)
    except (OSError, subprocess.SubprocessError) as e:
        raise Unreadable(f"gh: {type(e).__name__}") from e
    if r.returncode != 0:
        why = r.stderr.decode("utf-8", "replace").strip().splitlines()
        raise Unreadable("gh api failed" + (f": {why[-1][:120]}" if why else ""))
    try:
        data = json.loads(r.stdout.decode("utf-8", "replace"))
        if not isinstance(data, list):
            raise ValueError("not a list")
        return [
            {"type": str(x.get("type", "")), "source": str(x.get("ruleset_source", "")), "id": x.get("ruleset_id")}
            for x in data
            if isinstance(x, dict)
        ]
    except ValueError as e:
        raise Unreadable(f"gh api returned unreadable JSON ({e})") from e


def _cache_ttl():
    try:
        return float(os.environ.get("SYG_DIRECT_PUSH_CACHE_TTL", DEFAULT_TTL))
    except ValueError:
        return float(DEFAULT_TTL)


def _find_pr_rule(rules):
    for r in rules:
        if r.get("type") == "pull_request":
            return r
    return None


def fresh_cached_rules(owner, repo, branch):
    """The cached rules list if fresh under SYG_DIRECT_PUSH_CACHE_TTL, else None."""
    cached = cache_read(cache_path(owner, repo, branch))
    if cached is not None and time.time() - cached[0] < _cache_ttl():
        return cached[1]
    return None


def pr_rule(owner, repo, branch):
    """The first pull_request rule that applies to the branch, or None. Raises Unreadable."""
    ttl = _cache_ttl()
    path = cache_path(owner, repo, branch)
    cached = cache_read(path)
    if cached is not None and time.time() - cached[0] < ttl:
        rules = cached[1]
    else:
        try:
            rules = fetch_rules(owner, repo, branch)
            cache_write(path, rules)
        except Unreadable as e:
            if cached is None:
                raise
            note(f"could not refresh the rules for {branch} ({e}); using the cached answer from "
                 f"{int(time.time() - cached[0])}s ago.")
            rules = cached[1]
    return _find_pr_rule(rules)


# --- ledger-only exemption ---------------------------------------------------

def range_commits(local_sha, remote_sha):
    """[(sha, n_parents)] oldest first, or None when the range cannot be built.

    Caller (`exempt`) verifies `remote_sha` is non-zero and present locally so the
    range is only cut from the tip the server advertised.
    """
    out = git_out("rev-list", "--reverse", "--parents", local_sha, "--not", remote_sha)
    if out is None:
        return None
    commits = []
    for line in out.splitlines():
        parts = line.split()
        if parts:
            commits.append((parts[0], len(parts) - 1))
    return commits


def synthetic_policy():
    paths = globs(os.environ.get("SYG_DIRECT_PUSH_EXEMPT_PATHS"), DEFAULT_EXEMPT)
    safe = [p for p in paths if re.fullmatch(r"[A-Za-z0-9._*?/+@ -]+", p)]
    if not safe or len(safe) != len(paths):
        safe = [DEFAULT_EXEMPT]
    body = (
        "version = 1\n[ledger]\n"
        f"paths = {json.dumps(safe)}\n"
        'store_lint = ["true"]\nallow_delete = true\nbypass_rules = ["pull_request"]\n'
    )
    fd, path = tempfile.mkstemp(prefix="seyag-direct-push-", suffix=".toml")
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(body)
    return path


def ledger_verdict(cc_bin, commit, policy_args):
    """(rc, json dict) of `change-class ledger` over one commit against its parent."""
    r = subprocess.run(
        [sys.executable, "-I", "-B", cc_bin, "ledger", "--repo", ".", "--base", f"{commit}^",
         "--head", commit, "--json", *policy_args],
        capture_output=True, timeout=60, env=prepush_env.git_env(),
    )
    try:
        data = json.loads(r.stdout.decode("utf-8", "replace") or "{}")
    except ValueError:
        data = {}
    return r.returncode, data


def exempt(local_sha, remote_sha, cc_bin):
    """(True|False, reason): is every commit being pushed ledger-only under the trusted policy?"""
    # A push that drops commits from the remote tip (a rewind, or a rewrite whose new tip
    # is ledger-only) shows an empty or ledger-only range of ADDED commits, so the range
    # alone cannot exempt it: the remote tip must be an ancestor of what is pushed.
    if ZERO.match(remote_sha):
        return False, "a push that creates the branch has no advertised tip to anchor the range"
    if git("cat-file", "-e", f"{remote_sha}^{{commit}}").returncode != 0:
        return False, "the remote tip is not present locally"
    if git("merge-base", "--is-ancestor", remote_sha, local_sha).returncode != 0:
        return False, "the push is not a fast-forward of the remote tip"
    commits = range_commits(local_sha, remote_sha)
    if commits is None:
        return False, "the pushed range cannot be built"
    if not commits:
        return True, "nothing new to push"
    if len(commits) > MAX_COMMITS:
        return False, f"more than {MAX_COMMITS} commits"
    for sha, parents in commits:
        if parents != 1:
            return False, f"{sha[:12]} is a {'merge' if parents > 1 else 'root'} commit"
    if not os.path.isfile(cc_bin):
        return False, "change-class is missing"
    # Policy trust anchor: only the tip the server advertised (remote_sha, checked present
    # above). A local remote-tracking ref is never trusted: a session can move it, and one
    # left behind by a deleted branch is stale.
    policy_args = None
    first = None
    tmp = None
    try:
        rc, data = ledger_verdict(cc_bin, commits[0][0], ["--policy-ref", remote_sha])
        if rc in (0, 1):
            if "pull_request" not in (data.get("bypass_rules") or []):
                return False, f"the ledger policy at {remote_sha} does not list pull_request in bypass_rules"
            policy_args = ["--policy-ref", remote_sha]
            first = (rc, data)
        elif rc not in (3, 4):
            return False, f"the ledger policy at {remote_sha} is unusable ({data.get('ledger_reason', 'error')})"
        if policy_args is None:
            tmp = synthetic_policy()
            policy_args = ["--policy", tmp]
        for i, (sha, _) in enumerate(commits):
            if i == 0 and first is not None:
                rc, data = first  # the verdict already read for bypass_rules
            else:
                rc, data = ledger_verdict(cc_bin, sha, policy_args)
            if rc != 0:
                return False, f"{sha[:12]}: {data.get('ledger_reason', 'not ledger-only')}"
        return True, "ledger-only"
    finally:
        if tmp:
            try:
                os.unlink(tmp)
            except OSError:
                pass


# --- judging ----------------------------------------------------------------

BYPASS_HELP = (
    "Open a pull request instead. Only on the owner's word: SYG_ALLOW_DIRECT_PUSH=1 in the "
    "environment of this push (a ledger-only push passes by itself: SYG_DIRECT_PUSH_EXEMPT_PATHS "
    "or a [ledger] table in .github/change-class.toml; scratch branches: SYG_DIRECT_PUSH_SKIP; "
    "SYG_DIRECT_PUSH=0 turns the check off)."
)


def judge(entries, remote, url, cc_bin):
    """Block messages for the pushed refs (a note goes straight to stderr)."""
    blocks = []
    shown = os.environ.get("SYG_DIRECT_PUSH_URL_OVERRIDE") or url
    slug = github_repo(shown)
    if slug is None:
        # git-hooks/pre-push only runs this check for a URL containing github.com, so the test
        # below also holds for a direct caller that skips that gate.
        if "github" in (shown or "").lower():
            note("the remote URL names github but does not parse as github.com/OWNER/REPO (an SSH host "
                 "alias or another URL shape?); the push is not checked.")
        return blocks
    owner, repo = slug
    defaults = None
    for _local_ref, local_sha, remote_ref, remote_sha in entries:
        if ZERO.match(local_sha) or not remote_ref.startswith("refs/heads/"):
            continue
        branch = remote_ref[len("refs/heads/"):]
        if skipped(branch):
            continue
        if os.environ.get("SYG_ALLOW_DIRECT_PUSH") == "1":
            continue
        fresh = fresh_cached_rules(owner, repo, branch)
        if fresh is not None and _find_pr_rule(fresh) is None:
            continue
        ok, _why = exempt(local_sha, remote_sha, cc_bin)
        if ok:
            continue
        if fresh is not None:
            rule = _find_pr_rule(fresh)
        else:
            try:
                rule = pr_rule(owner, repo, branch)
            except Unreadable as e:
                if defaults is None:
                    defaults = default_branches(remote)
                if branch in defaults:
                    blocks.append(
                        f"blocked: could not read the branch rules for {branch} of {owner}/{repo} ({e}), and "
                        f"{branch} is the default branch, where a missing pull-request rule is the one thing "
                        f"this check cannot assume. {BYPASS_HELP}"
                    )
                else:
                    note(f"could not read the branch rules for {branch} of {owner}/{repo} ({e}); the push is not checked.")
                continue
        if rule is not None:
            blocks.append(
                f"blocked: a direct push to {branch} of {owner}/{repo}: its rules require a pull request "
                f"(ruleset {rule.get('source') or '?'} #{rule.get('id')}). GitHub accepts this push silently "
                f"from an account with an admin bypass, so it is refused here. {BYPASS_HELP}"
            )
    return blocks


def crash_split(buf, remote, why):
    """An internal error: block a push to a default branch, pass elsewhere with a note."""
    try:
        entries = parse_lines(buf)
        defaults = default_branches(remote)
    except Exception:
        entries, defaults = [], {"main", "master"}
    if os.environ.get("SYG_ALLOW_DIRECT_PUSH") == "1":
        return 0
    for _l, local_sha, remote_ref, _r in entries:
        if not ZERO.match(local_sha) and remote_ref.startswith("refs/heads/") \
                and remote_ref[len("refs/heads/"):] in defaults:
            print(f"seyag pre-push: blocked: the direct-push check failed internally ({why}) and this push "
                  f"updates the default branch. {BYPASS_HELP}", file=sys.stderr)
            return 1
    note(f"the direct-push check failed internally ({why}); the push is not checked.")
    return 0


def main(argv):
    if len(argv) < 4:
        print("usage: prepush_direct.py <buf> <remote> <url> <change-class bin>", file=sys.stderr)
        return 2
    buf, remote, url, cc_bin = argv[:4]
    if os.environ.get("SYG_DIRECT_PUSH", "1") == "0":
        return 0
    try:
        entries = parse_lines(buf)
        blocks = judge(entries, remote, url, cc_bin)
    except Exception as e:  # noqa: BLE001 - the split below is the fail direction
        return crash_split(buf, remote, type(e).__name__)
    for b in blocks:
        print(f"seyag pre-push: {b}", file=sys.stderr)
    return 1 if blocks else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
