"""pr-monitor-reminder check module.

The python half of hooks/pr-monitor-reminder.sh (TASK-438 port; the wrapper
keeps only its bash fast-path prefilters and execs this module with the raw
payload). Byte parity with the old wrapper: same rc, stdout, stderr for every
input class. `check(payload_text)` folds the wrapper's scan python (verbatim,
minus its fd-3 read — the command comes from the payload) and its whole
parse-and-emit tail into one call: the seven-line scan result mapping, the
rev resolution, the PR lookup, the seen-file dedup and the reminder JSON. The
external CLI forks stay subprocess forks with identical argv — `git` (branch,
rev, toplevel, sha), `gh pr list` under `timeout`.

stdout is the same JSON the wrapper's `jq -n --arg ctx "$TEXT"` emitted:
pretty-printed (jq's default two-space indent, key order as written, raw
UTF-8, U+007F escaped as \\u007f like jq), one trailing newline. The stderr
timeout note and every fail-open silence carry over byte for byte. Fail-open
everywhere: unparsable payload, no trigger match, a --tags push, no open PR,
an unresolvable branch, an unwritable seen-file — all silence.
"""

import json
import os
import re
import subprocess

import json_fields
from shell_quotes import _words, strip_heredoc_bodies  # noqa: E402  (hooks/lib)

ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
REDIRECT = re.compile(r"^[0-9]*(&>>|&>|>>|>\||>&|>|<<<|<<-|<<|<&|<>|<)")


def literal_ok(v):
    return (
        v != ""
        and "$" not in v
        and "`" not in v
        and "\n" not in v
        and "\r" not in v
        and not v.startswith("~")
    )


def resolve_against(value, base):
    if not literal_ok(value):
        return None
    if os.path.isabs(value):
        return os.path.normpath(value)
    if base:
        return os.path.normpath(os.path.join(base, value))
    return None


def skip_assignments(words):
    i = 0
    while i < len(words) and ASSIGNMENT.match(words[i]):
        i += 1
    return i


def cmd_name(word):
    return word.rsplit("/", 1)[-1]


def sets_gh_repo(seg):
    i = skip_assignments(seg)
    if i == len(seg):
        return any(w.startswith("GH_REPO=") for w in seg[:i])
    cmd = cmd_name(seg[i])
    if cmd == "export":
        return any(w.startswith("GH_REPO=") for w in seg[i + 1 :])
    if cmd in ("declare", "typeset", "readonly"):
        args = seg[i + 1 :]
        j = next((k for k, w in enumerate(args) if w.startswith("GH_REPO=")), None)
        if j is None:
            return False
        # bash 5.3, measured: a `+x` BEFORE the assignment word unexports and a
        # later `-x` in the same command does not re-export it, while flags
        # AFTER the word are inert for the export attribute — but they make
        # declare EXIT 1 (`declare -x V=v +x` exports V and returns 1), so a
        # chained `&&` after such a declare never runs.
        return not any(re.match(r"^\+[A-Za-z]*x[A-Za-z]*$", w) for w in args[:j])
    return False


def parse_git_push(words):
    """None, or {"c_dirs": [...], "push_args": [...]} for a `git ... push`
    segment (its own global options up to and including any -C, scanned;
    anything else is a conservative "no value" skip, matching this hook's
    narrow, habitual-shapes scope)."""
    i = skip_assignments(words)
    if i >= len(words) or cmd_name(words[i]) != "git":
        return None
    j = i + 1
    c_dirs = []
    while j < len(words):
        w = words[j]
        if w == "--":
            j += 1
            break
        if w == "-C":
            if j + 1 < len(words):
                c_dirs.append(words[j + 1])
                j += 2
                continue
            j += 1
            continue
        if w.startswith("-C") and len(w) > 2:
            c_dirs.append(w[2:])
            j += 1
            continue
        if w.startswith("-"):
            j += 1
            continue
        break
    if j >= len(words) or words[j] != "push":
        return None
    return {"c_dirs": c_dirs, "push_args": words[j + 1 :]}


def parse_push_refspec(push_args):
    """`(src, dst)` for a single literal push refspec to a branch destination,
    or `("", "")` for zero or several refspecs, a non-literal refspec,
    `--tags`/`--all`/`--mirror`, any delete form, patterns, or a non-`refs/heads/`
    or `HEAD`/`@` destination; a full `refs/...` source is kept when `dst` is a
    branch name, and a `HEAD`/`@` source keeps only `dst`."""
    args = []
    skip_next = False
    for w in push_args:
        if skip_next:
            skip_next = False
            continue
        m = REDIRECT.match(w)
        if m:
            if m.end() == len(w):
                skip_next = True  # the target is the next word
            continue
        args.append(w)
    if any(opt in args for opt in ("--tags", "--all", "--mirror", "--delete")):
        return "", ""
    opts_with_val = {"-o", "--push-option", "--repo", "--receive-pack", "--exec"}
    has_repo = False
    positional = []
    k = 0
    while k < len(args):
        w = args[k]
        if w in opts_with_val:
            if w == "--repo":
                has_repo = True
            k += 2
            continue
        if w.startswith("--repo="):
            has_repo = True
            k += 1
            continue
        if re.match(r"^-[fnuvqd46]*d[fnuvqd46]*(o.*)?$", w):
            return "", ""
        if re.match(r"^-[fnuvqd46]*o$", w):
            k += 2
            continue
        if w.startswith("-"):
            k += 1
            continue
        positional.append(w)
        k += 1
    if len(positional) == 2:
        refspec = positional[1]
    elif has_repo and len(positional) == 1:
        refspec = positional[0]
    else:
        return "", ""
    if not literal_ok(refspec):
        return "", ""
    refspec = refspec.removeprefix("+")
    if ":" in refspec:
        src, dst = refspec.split(":", 1)
    else:
        src = dst = refspec
    src = src.removeprefix("refs/heads/")
    dst = dst.removeprefix("refs/heads/")
    if (
        not src
        or "*" in src
        or "*" in dst
        or dst.startswith("refs/")
        or dst in ("HEAD", "@")
    ):
        return "", ""
    if src in ("HEAD", "@"):
        src = ""
    return src, dst


GH_CREATE_VAL_LONG = {
    "--assignee",
    "--attach",
    "--base",
    "--body",
    "--body-file",
    "--head",
    "--label",
    "--milestone",
    "--project",
    "--recover",
    "--reviewer",
    "--template",
    "--title",
    "--repo",
}
GH_CREATE_NO_PR_LONG = {"--help", "--dry-run", "--web"}
GH_CREATE_VAL_SHORT = set("aBbFlmprTtHR")
GH_CREATE_BOOL_SHORT = set("defwh")


def parse_gh_pr_create(words):
    i = skip_assignments(words)
    return (
        i + 2 < len(words)
        and cmd_name(words[i]) == "gh"
        and words[i + 1] == "pr"
        and words[i + 2] == "create"
    )


def parse_gh_create_opts(args):
    head = None
    has_repo = False
    no_pr = False
    ok = True

    def set_head(val):
        nonlocal head, ok
        branch = val.rsplit(":", 1)[-1]
        if not literal_ok(val) or not literal_ok(branch):
            ok = False
        head = branch

    k = 0
    while k < len(args):
        w = args[k]
        if w == "--":
            break
        if w.startswith("--"):
            if "=" in w:
                opt, val = w.split("=", 1)
                if opt == "--head":
                    set_head(val)
                elif opt == "--repo":
                    has_repo = True
                elif opt in GH_CREATE_NO_PR_LONG:
                    no_pr = True
                k += 1
            elif w in GH_CREATE_NO_PR_LONG:
                no_pr = True
                k += 1
            elif w in GH_CREATE_VAL_LONG:
                val = args[k + 1] if k + 1 < len(args) else ""
                if w == "--head":
                    set_head(val)
                elif w == "--repo":
                    has_repo = True
                k += 2
            else:
                k += 1
            continue
        if w.startswith("-") and len(w) > 1:
            s = w[1:]
            step = 1
            for idx, ch in enumerate(s):
                if ch in GH_CREATE_BOOL_SHORT:
                    if ch in ("h", "w"):
                        no_pr = True
                    continue
                if ch in GH_CREATE_VAL_SHORT:
                    rest = s[idx + 1 :]
                    if rest:
                        val = rest.removeprefix("=")
                    else:
                        val = args[k + 1] if k + 1 < len(args) else ""
                        step = 2
                    if ch == "H":
                        set_head(val)
                    elif ch == "R":
                        has_repo = True
                    break
                break
            k += step
            continue
        k += 1
    return {
        "head": head,
        "has_repo": has_repo,
        "no_pr": no_pr,
        "ok": ok,
    }


def _scan(cmd, payload_cwd):
    """The structural scan: finds the matched trigger segment (a `git ... push`
    or `gh pr create`), whether it's the create shape, whether that push
    carries `--tags`, the effective directory per the wrapper header's
    priority order, and any explicit single-refspec or standalone-create
    `--head` branch (`push_src`, `push_dst`). None on no match; any internal
    error returns None, matching the fail-open direction."""
    try:
        body = strip_heredoc_bodies(cmd)
        if body is None:
            body = cmd  # unterminated heredoc marker text: fail-open direction

        words = _words(body)
        segments = []
        current = []
        for w in words:
            if w is None:
                if current:
                    segments.append(current)
                current = []
            else:
                current.append(w)
        if current:
            segments.append(current)

        trigger_idx = None
        is_create = False
        trailing_create = False
        has_tags = False
        c_dir = None
        push_src = ""
        push_dst = ""
        repo_env = False
        push = None

        for idx, seg in enumerate(segments):
            if trigger_idx is not None:
                # Anything between the push and the create (a `cd`, `pushd`,
                # `git switch`, another push) or an env prefix on the create
                # could change which branch or repo the create used, so only
                # an immediately following, unprefixed create counts;
                # `--head`/`-H`, `--repo`/`-R`, an earlier segment's `export
                # GH_REPO=`/`declare`/`typeset`/`readonly` (no `+x` before the
                # assignment)/assignment-only `GH_REPO=`, no-PR flags
                # (`--help`/`-h`/`--dry-run`/`--web`/`-w`), and a push `-C`
                # are excluded.
                if (
                    idx == trigger_idx + 1
                    and skip_assignments(seg) == 0
                    and parse_gh_pr_create(seg)
                    and not push["c_dirs"]
                    and not repo_env
                ):
                    opts = parse_gh_create_opts(seg[3:])
                    if (
                        opts["head"] is None
                        and not opts["has_repo"]
                        and not opts["no_pr"]
                        and opts["ok"]
                    ):
                        is_create = True
                        trailing_create = True
                break
            if sets_gh_repo(seg):
                repo_env = True
                continue
            push = parse_git_push(seg)
            if push is not None:
                trigger_idx = idx
                has_tags = "--tags" in push["push_args"]
                push_src, push_dst = parse_push_refspec(push["push_args"])
                cur = payload_cwd
                ok = True
                for d in push["c_dirs"]:
                    resolved = resolve_against(d, cur)
                    if resolved is None:
                        ok = False
                        break
                    cur = resolved
                c_dir = cur if (ok and push["c_dirs"]) else None
                continue
            if parse_gh_pr_create(seg):
                # Standalone `gh pr create`: stay silent on a repo override
                # (`--repo`, `-R`, `GH_REPO=` or an earlier segment's `export
                # GH_REPO=`/`declare`/`typeset`/`readonly` (no `+x` before the
                # assignment)/assignment-only `GH_REPO=`), a no-PR flag
                # (`--help`, `-h`, `--dry-run`, `--web`, `-w`), or a
                # non-literal `--head`/`-H`.
                i = skip_assignments(seg)
                opts = parse_gh_create_opts(seg[i + 3 :])
                if (
                    any(w.startswith("GH_REPO=") for w in seg[:i])
                    or repo_env
                    or opts["has_repo"]
                    or opts["no_pr"]
                    or not opts["ok"]
                ):
                    break
                push_src = push_dst = opts["head"] or ""
                trigger_idx = idx
                is_create = True
                break

        if trigger_idx is None:
            return None

        effective_dir = c_dir

        if effective_dir is None:
            # Priority 2: replay every `cd` before the trigger segment IN
            # ORDER — a `cd` persists across whatever non-cd commands come
            # after it in the same chain (real bash semantics; `echo hi`
            # between two `&&`s does not reset the shell's cwd), so a non-cd
            # segment in between does NOT stop the search. `current` is the
            # best estimate of cwd entering the next segment; `lost` means an
            # unresolvable `cd` (a `$`/backtick/`~` target, or one with flags
            # or more than one word) broke the chain of estimates — a later
            # RELATIVE `cd` can't recover from that, but a later ABSOLUTE `cd`
            # always can, since it does not depend on where the shell was
            # beforehand.
            current = payload_cwd
            lost = False
            for seg in segments[:trigger_idx]:
                i = skip_assignments(seg)
                if not (i < len(seg) and seg[i] == "cd" and len(seg) - i == 2):
                    continue
                target = seg[i + 1]
                if literal_ok(target) and os.path.isabs(target):
                    current = os.path.normpath(target)
                    lost = False
                elif literal_ok(target) and not lost and current:
                    current = os.path.normpath(os.path.join(current, target))
                    lost = False
                else:
                    lost = True
            if not lost:
                effective_dir = current

        if effective_dir is None:
            effective_dir = payload_cwd  # priority 3; priority 4 (the hook
            # process's own cwd) is left to check(), which reads os.getcwd().

        return {
            "is_create": is_create,
            "trailing_create": trailing_create,
            "has_tags": has_tags,
            "dir": effective_dir or "",
            "push_src": push_src,
            "push_dst": push_dst,
        }
    except Exception:
        return None


def _git_stdout(dir_path, args):
    """`git -C <dir> <args>`'s trailing-newline-stripped stdout, or "" — the
    old `OUT=$(git … 2>/dev/null || echo "")` command substitutions."""
    try:
        proc = subprocess.run(["git", "-C", dir_path] + args, capture_output=True)
    except (OSError, subprocess.SubprocessError):
        return ""
    if proc.returncode != 0:
        return ""
    return os.fsdecode(proc.stdout).rstrip("\n")


def _git_ok(dir_path, args):
    """Whether `git -C <dir> <args>` exits 0 — for checks whose wrapper tested
    the exit status of a quiet git command (`show-ref --verify -q` prints
    nothing when the ref exists, so stdout cannot carry the answer)."""
    try:
        proc = subprocess.run(["git", "-C", dir_path] + args, capture_output=True)
    except (OSError, subprocess.SubprocessError):
        return False
    return proc.returncode == 0


def _dict(value):
    return value if isinstance(value, dict) else {}


def _emit(text):
    """The wrapper's `jq -n --arg ctx "$TEXT"` line: pretty two-space indent,
    key order as written, raw UTF-8, jq's U+007F escape, one trailing
    newline. Lone surrogates become U+FFFD first, the way jq's --arg
    substituted them."""
    text = json_fields.normalize_surrogates(text)
    out = json.dumps(
        {"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": text}},
        indent=2, ensure_ascii=False,
    ).replace("\x7f", "\\u007f")
    return out + "\n"


def check(payload_text):
    """(rc, stdout, stderr); rc is always 0 — PostToolUse advisory, the
    reminder rides stdout as additionalContext JSON, silence otherwise."""
    allow = (0, "", "")
    try:
        payload = json.loads(payload_text)
    except Exception:
        return allow
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return allow
    tool_input = _dict(payload.get("tool_input"))
    if json_fields.s(payload.get("tool_name")) != "Bash":
        return allow
    cmd = json_fields.s(tool_input.get("command"))
    if not cmd:
        return allow
    # The wrapper's cheap grep pre-filter, byte-parity: per line (grep's ^/$
    # anchors), C-locale blank class, re.ASCII.
    if not any(
        re.search(r"(^|[ \t\r\f\v&|;(`])(git|gh)([ \t\r\f\v]|$)", line, re.ASCII)
        for line in cmd.split("\n")
    ):
        return allow

    scan = _scan(cmd, json_fields.s(payload.get("cwd")) or None)
    if scan is None or scan["has_tags"]:
        return allow  # no trigger match, or a --tags push (no PR association)

    d = scan["dir"] or os.getcwd()  # priority 4: the hook process's own cwd

    branch = _git_stdout(d, ["rev-parse", "--abbrev-ref", "HEAD"])

    push_src = scan["push_src"]
    push_dst = scan["push_dst"]
    if push_src and _git_ok(d, ["show-ref", "--verify", "-q", "refs/heads/" + push_src]):
        rev = "refs/heads/" + push_src
    elif push_src:
        rev = _git_stdout(d, ["rev-parse", "--verify", "-q", push_src + "^{commit}"])
        if not rev:
            return allow
    elif branch and branch != "HEAD":
        rev = "refs/heads/" + branch
    else:
        rev = "HEAD"

    pr_branch = push_dst or branch

    # A trailing `gh pr create` opened the checked-out branch's PR, so its URL
    # applies only when the push's destination is that branch (or empty).
    is_create = scan["is_create"]
    if scan["trailing_create"] and push_dst and push_dst != branch:
        is_create = False

    pr_num = ""

    # `gh pr create` (standalone, or the trailing create the scan loop
    # accepts) returns the PR URL on stdout — parsing it avoids the replication
    # lag a `gh pr list` lookup hits immediately after creation.
    if is_create:
        tool_response = _dict(payload.get("tool_response"))
        tool_result = _dict(payload.get("tool_result"))
        # jq's `A // B // C // empty`: the first alternative that is not
        # null/false; a non-string value renders as jq -r's compact JSON.
        chosen = None
        for value in (tool_response.get("stdout"), tool_result.get("stdout"),
                      tool_response.get("output")):
            if value is not None and value is not False:
                chosen = value
                break
        output = json_fields.s(chosen)
        m = re.search(r"pull/[0-9]+", output)
        if m:
            pr_num = re.search(r"[0-9]+$", m.group(0)).group(0)

    # Fallback (the primary path for `git push`): resolve the PR from the
    # effective directory's current branch. Bounded at 2s by default, or
    # SYG_PR_MONITOR_GH_TIMEOUT seconds (a positive integer; anything else
    # means 2; clamped at 30): an unbounded `gh` here would stall the whole
    # PostToolUse hook on a network hang. A timeout kill (exit 124) gets its
    # own stderr note, same fail-open direction.
    gh_timeout = 2
    raw_timeout = os.environ.get("SYG_PR_MONITOR_GH_TIMEOUT", "")
    if re.fullmatch(r"[1-9][0-9]*", raw_timeout):
        gh_timeout = min(int(raw_timeout), 30)
    if not pr_num:
        if not pr_branch:
            return allow
        try:
            proc = subprocess.run(
                ["timeout", str(gh_timeout), "gh", "pr", "list", "--head", pr_branch,
                 "--state", "open", "--json", "number", "--jq", ".[0].number"],
                cwd=d, capture_output=True)
        except (OSError, subprocess.SubprocessError):
            return allow
        if proc.returncode == 124:
            return (0, "", "pr-monitor-reminder: gh pr list timed out after "
                    + str(gh_timeout) + "s; skipping this reminder\n")
        pr_num = os.fsdecode(proc.stdout).rstrip("\n")

    if not pr_num or pr_num == "null":
        return allow

    toplevel = _git_stdout(d, ["rev-parse", "--show-toplevel"])
    if not toplevel:
        return allow

    # Dedup per (repo toplevel, PR, head SHA) so one push prints once. /tmp
    # (or the runtime dir) is bounded naturally by reboot/session churn.
    sha = _git_stdout(toplevel, ["rev-parse", rev]) or "nosha-%d" % os.getpid()
    key = toplevel + ":" + pr_num + ":" + sha
    seen_file = os.environ.get("SYG_PR_MONITOR_SEEN_FILE") or (
        (os.environ.get("XDG_RUNTIME_DIR") or "/tmp")
        + "/.claude_pr_monitor_seen.%d" % os.getuid())
    key_bytes = (key + "\n").encode("utf-8", "surrogateescape")
    try:
        with open(seen_file, "rb") as f:
            if key_bytes in (line + b"\n" for line in f.read().splitlines()):
                return allow
    except OSError:
        pass
    try:
        with open(seen_file, "ab") as f:
            f.write(key_bytes)
    except OSError:
        return allow
    try:
        os.chmod(seen_file, 0o600)
    except OSError:
        pass

    # Single-quoted for the printed command: a literal path, safe even if it
    # holds a space or other shell metacharacter, with any embedded single
    # quote itself escaped the standard way.
    def q(value):
        return "'" + value.replace("'", "'\\''") + "'"

    q_toplevel = q(toplevel)
    q_rev = q(rev)

    # The `$(git rev-parse …)` below is printed UNRESOLVED, on purpose — copy
    # the line verbatim except for the already-resolved, single-quoted
    # toplevel path. The rev is the pushed source branch (`refs/heads/<src>`),
    # else the source's commit SHA resolved at hook time (non-branch sources),
    # else the checked-out branch (`refs/heads/<branch>`) so a later `git
    # switch` cannot change what it resolves to; detached HEAD falls back to
    # HEAD. Hand-transcribing a SHA has failed repeatedly, and the substitution
    # resolves the SHA when the watcher actually runs rather than at arm time,
    # closing that window entirely. The toplevel path is baked in as a literal
    # because it's already known now.
    #
    # The command `cd`s into the toplevel FIRST, rather than only anchoring the
    # `--sha` substitution's own `git rev-parse`: pr-ci-wait itself has no
    # `-C`/`--cwd` flag, so its gh api calls, its `git cat-file -e` existence
    # check, and its `.github/workflows` review auto-detect all resolve against
    # whatever directory the watcher happens to run the whole command from —
    # which is this hook's own premise NOT to trust. `cd`-ing the whole command
    # anchors all of them at once.
    text = (
        "PR WATCH REMINDER — push detected on PR #" + pr_num + " (" + toplevel + ")\n"
        "\n"
        "Watch CI + reviews for this push via ONE of the two paths below, chosen by\n"
        "whether your own toolset includes the Monitor tool (with ToolSearch to load\n"
        "it). If a watcher for PR #" + pr_num + " from an earlier push is still running —\n"
        "a Monitor or a background pr-ci-wait task — TaskStop it first: one watcher\n"
        "per PR.\n"
        "\n"
        "PATH A — your toolset includes Monitor:\n"
        "1. Monitor is a deferred tool: load it first with ToolSearch\n"
        "   (query: \"select:Monitor\") before calling it.\n"
        "2. Arm it: description \"CI + reviews for PR #" + pr_num + "\", timeout_ms: 1800000,\n"
        "   persistent: false (deliberately NOT true — a forgotten session-length\n"
        "   watcher cannot be cleaned up), and this command exactly, substitution\n"
        "   included — do NOT resolve the SHA yourself and paste the result:\n"
        "\n"
        "     cd " + q_toplevel + " && pr-ci-wait " + pr_num + " --sha $(git rev-parse " + q_rev + ")\n"
        "\n"
        "3. When it fires, read which sentinel printed: CI_COMPLETE (released),\n"
        "   CI_GATE_TIMEOUT, CI_GATE_STARTUP_FAILURE, CI_GATE_REVIEW_MISSING,\n"
        "   CI_GATE_AUTOMERGE_SKIPPED — or none at all, meaning the Monitor's own\n"
        "   timeout fired first; re-arm.\n"
        "   Then fetch reviews (three different endpoints; conversation comments,\n"
        "   inline code-review comments, and review summaries are NOT the same thing):\n"
        "     gh pr view " + pr_num + " --comments\n"
        "     gh api repos/{owner}/{repo}/pulls/" + pr_num + "/reviews\n"
        "     gh api repos/{owner}/{repo}/pulls/" + pr_num + "/comments\n"
        "   Report CI state and new review findings together, in one message.\n"
        "\n"
        "PATH B — reduced toolset (no Monitor/ToolSearch): watch via the Bash tool's\n"
        "BACKGROUND mode (run_in_background — a foreground Bash call is killed at its\n"
        "10-minute cap, while a background task may run 30+ minutes).\n"
        "1. Arm it with this command exactly, substitution included — do NOT resolve\n"
        "   the SHA yourself and paste the result:\n"
        "\n"
        "     cd " + q_toplevel + " && pr-ci-wait " + pr_num + " --sha $(git rev-parse " + q_rev + ")\n"
        "\n"
        "   There is no persistent flag here; the same guard applies — one watcher\n"
        "   per PR (stop the stale one first: TaskStop with its task id), and act\n"
        "   on the sentinel as soon as the task exits instead of leaving it armed.\n"
        "2. When the task completes, read which sentinel printed in its task output:\n"
        "   CI_COMPLETE (released), CI_GATE_TIMEOUT, CI_GATE_STARTUP_FAILURE,\n"
        "   CI_GATE_REVIEW_MISSING, CI_GATE_AUTOMERGE_SKIPPED — or none at all; re-arm.\n"
        "   Then fetch reviews (three different endpoints; conversation comments,\n"
        "   inline code-review comments, and review summaries are NOT the same thing):\n"
        "     gh pr view " + pr_num + " --comments\n"
        "     gh api repos/{owner}/{repo}/pulls/" + pr_num + "/reviews\n"
        "     gh api repos/{owner}/{repo}/pulls/" + pr_num + "/comments\n"
        "   Report CI state and new review findings together, in one message.\n"
        "\n"
        "Either path: never wait on a hand-written `sleep`/`gh` poll loop — that\n"
        "is exactly what arming the watcher replaces."
    )
    # The skill names pr-open and pr-closeout, yet most PRs are still opened with
    # a direct `gh pr create`; a hand-made create is pointed at both tools here.
    if is_create:
        text += (
            "\n"
            "\n"
            "This PR was opened by hand. In your own repo, `pr-open` runs the PR body checks first,\n"
            "creates the PR and prints the watch command. After the merge, `pr-closeout " + pr_num + "` lists\n"
            "what is left to close (dry run; --apply does it)."
        )
    return (0, _emit(text), "")
