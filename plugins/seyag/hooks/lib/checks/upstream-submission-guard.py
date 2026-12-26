"""upstream-submission-guard check module (TASK-438 cohort 3).

`check(payload_text)` reproduces, byte for byte, what
hooks/upstream-submission-guard.sh decided after its bash prefilters: the
field reads (json_fields.s, the old one-jq reads' semantics), the gh-argument
parse (the per-(group, subcommand) value-flag tables built from gh 2.101.0's
--help, pflag-style short-flag clusters), the submission shapes (create /
comment / review / edit / close|reopen -c / api writes), the target
resolution (explicit -R/GH_REPO values; a `$`/backtick value resolves only
through names name_trust() trusts, anything else stays UNVERIFIABLE;
GitHub URL operands, the endpoint literals, git remotes with gh-resolved
priority — all via lib/upstream_guard_lib.py, shared with the --check
preflight), the
shell-state walk (lib/shell_state.py) that tracks cd/pushd/popd, exports and
prefix assignments in execution order, the leftover-substitution pass judged
against every visited state, and the block banner (the old wrapper's stderr
heredoc, assembled here — KIND/TARGETS/BYPASS/UNVERIFIABLE/VERIFIED were its
five-line python protocol).

This file is ALSO exec'd directly by the wrapper's `--check` preflight
(`python3 -I -B checks/upstream-submission-guard.py --check [<owner/repo>]`):
that mode reads no payload, honors inherited GH_REPO, and keeps the
one-machine-greppable-line stdout contract (PASS / BLOCK … / UNKNOWN …).
The lib import below therefore self-bootstraps hooks/lib onto sys.path when
no loader did — guarded, so under the loaders (cli_runner / event_bundle put
hooks/lib first) it is a no-op and the ordering never changes.

Fail-open everywhere the wrapper failed open: bad JSON, a non-Bash tool, an
empty command, no word-bounded gh mention, no own-owner basis, or any
internal error -> (0, "", ""). The wrapper keeps the --check argv validation
and verdict decoding, the jq/python3 presence guards, the payload jq reads
and the word-bounded gh bash prefilter.
"""

import json
import os
import re
import sys

_LIB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _LIB not in sys.path:
    sys.path.append(_LIB)

import itertools

import json_fields
from shell_quotes import _Op, _tokens, strip_heredoc_bodies, strip_redirections, unwrap_runners
from shell_state import (
    GLOB_CHARS,
    TRACKED_ENV,
    VAR_REF_RE,
    State,
    _ASSIGN_RE,
    _BASH_SET_NAMES,
    apply_dir_builtin,
    effective_state,
    expand_home,
    walk,
)
from upstream_guard_lib import git_remotes_targets, load_own_owners, parse_repo_value

_STANCE_LINES = """\
Before anything goes upstream, check the project's stance on AI-assisted work:
  grep CONTRIBUTING*, README*, CODE_OF_CONDUCT* (and .github/ copies) for
  AI|LLM|machine-generated|Copilot|ChatGPT, and search its issues and
  discussions for "AI".
- Hostile to AI contributions: don't submit. Tell the owner it was skipped
  and why. Never suggest the owner reword or re-file it as their own work.
  A private critical-security report is the ONLY upstream contact: do not
  park "upstreamable later" deferred items — rule them out citing the stance.
- A security vulnerability is the exception: draft a PRIVATE report, openly
  labelled as AI-found, and bring it to the owner to decide and approve.
- Filing an approved draft: once the owner has approved a specific draft, the
  agent may file that exact draft for them (e.g. via a browser tool); filing
  replaces only the click, never the approval.
"""

ASSIGN_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)=(.*)$")

CREATE_PAIRS = {("pr", "create"), ("issue", "create"), ("pr", "new"), ("issue", "new")}
COMMENT_PAIRS = {("pr", "comment"), ("issue", "comment")}
REVIEW_PAIRS = {("pr", "review")}
EDIT_PAIRS = {("pr", "edit"), ("issue", "edit")}
CLOSE_PAIRS = {("pr", "close"), ("issue", "close")}
REOPEN_PAIRS = {("pr", "reopen"), ("issue", "reopen")}
# close/reopen are submissions only when they carry a -c/--comment.
COMMENT_GATED_PAIRS = CLOSE_PAIRS | REOPEN_PAIRS
URL_SCAN_PAIRS = COMMENT_PAIRS | REVIEW_PAIRS | EDIT_PAIRS | COMMENT_GATED_PAIRS

# VALUE-TAKING flags per (group, subcommand), as (short, long) with short None
# for a long-only flag. Built from the `--help` output of gh 2.101.0 for every
# subcommand this hook recognizes; any flag NOT listed is a boolean (takes no
# value word). Only needed so a value word is never mistaken for a positional
# operand, and a boolean never swallows one. Per-subcommand because the same
# short flag differs: `pr review -a/-r/-c` are booleans (--approve,
# --request-changes, --comment), `pr create -a/-r` take values.
_PR_CREATE = [
    ("-a", "--assignee"), (None, "--attach"), ("-B", "--base"),
    ("-b", "--body"), ("-F", "--body-file"), ("-H", "--head"),
    ("-l", "--label"), ("-m", "--milestone"), ("-p", "--project"),
    (None, "--recover"), ("-r", "--reviewer"), ("-T", "--template"),
    ("-t", "--title"),
]
_ISSUE_CREATE = [
    ("-a", "--assignee"), (None, "--attach"), (None, "--blocked-by"),
    (None, "--blocking"), ("-b", "--body"), ("-F", "--body-file"),
    ("-l", "--label"), ("-m", "--milestone"), (None, "--parent"),
    ("-p", "--project"), (None, "--recover"), ("-T", "--template"),
    ("-t", "--title"), (None, "--type"),
]
_COMMENT = [(None, "--attach"), ("-b", "--body"), ("-F", "--body-file")]
VALUE_FLAGS = {
    ("pr", "create"): _PR_CREATE,
    ("pr", "new"): _PR_CREATE,
    ("issue", "create"): _ISSUE_CREATE,
    ("issue", "new"): _ISSUE_CREATE,
    ("pr", "comment"): _COMMENT,
    ("issue", "comment"): _COMMENT,
    ("pr", "review"): [("-b", "--body"), ("-F", "--body-file")],
    ("pr", "edit"): [
        (None, "--add-assignee"), (None, "--add-label"),
        (None, "--add-project"), (None, "--add-reviewer"), (None, "--attach"),
        ("-B", "--base"), ("-b", "--body"), ("-F", "--body-file"),
        ("-m", "--milestone"), (None, "--remove-assignee"),
        (None, "--remove-label"), (None, "--remove-project"),
        (None, "--remove-reviewer"), ("-t", "--title"),
    ],
    ("issue", "edit"): [
        (None, "--add-assignee"), (None, "--add-blocked-by"),
        (None, "--add-blocking"), (None, "--add-label"),
        (None, "--add-project"), (None, "--add-sub-issue"), (None, "--attach"),
        ("-b", "--body"), ("-F", "--body-file"), ("-m", "--milestone"),
        (None, "--parent"), (None, "--remove-assignee"),
        (None, "--remove-blocked-by"), (None, "--remove-blocking"),
        (None, "--remove-label"), (None, "--remove-project"),
        (None, "--remove-sub-issue"), ("-t", "--title"), (None, "--type"),
    ],
    ("pr", "close"): [("-c", "--comment")],
    ("issue", "close"): [
        ("-c", "--comment"), (None, "--duplicate-of"), ("-r", "--reason"),
    ],
    ("pr", "reopen"): [("-c", "--comment")],
    ("issue", "reopen"): [("-c", "--comment")],
    ("api",): [
        (None, "--cache"), ("-F", "--field"), ("-H", "--header"),
        (None, "--hostname"), (None, "--input"), ("-q", "--jq"),
        ("-X", "--method"), ("-p", "--preview"), ("-f", "--raw-field"),
        ("-t", "--template"),
    ],
}
# gh's inherited flag, valid before or after the subcommand word (`pr`/`issue`
# persistent flag; accepted anywhere here, as gh has no other `-R`).
INHERITED_VALUE_FLAGS = [("-R", "--repo")]
API_FIELD_FLAGS = {"--field", "--raw-field", "--input"}


def _compile_table(entries):
    entries = INHERITED_VALUE_FLAGS + entries
    return ({s: l for s, l in entries if s}, {l for _, l in entries})


FLAG_TABLES = {key: _compile_table(v) for key, v in VALUE_FLAGS.items()}
DEFAULT_FLAG_TABLE = _compile_table([])

ENDPOINT_RE = re.compile(
    r"^(?:https://api\.github\.com/)?/?repos/([^/]+)/([^/?]+)/(?:"
    r"issues|pulls|security-advisories|commits/[^/?]+/comments|comments"
    r")(?:[/?].*)?$"
)

# http or https, an optional `www.`, the host in any case (owner/repo keep
# their case for display).
GITHUB_URL_RE = re.compile(
    r"^https?://(?i:(?:www\.)?github\.com)/([^/]+)/([^/]+)/(?:pull|issues)/\d+"
)


def flag_table(operands):
    """The (short→long, value-long set) table for the subcommand known so
    far: `api` once the first operand is `api`, `(group, sub)` once both
    words are in; before that, only the inherited flags."""
    if operands and operands[0] == "api":
        key = ("api",)
    elif len(operands) >= 2:
        key = (operands[0], operands[1])
    else:
        key = None
    return FLAG_TABLES.get(key, DEFAULT_FLAG_TABLE)


def parse_gh_args(words):
    """words = argv[1:] of a (post-unwrap) gh invocation. Returns
    (repo_flag_value, operands, method, has_field, has_comment), where
    has_field/has_comment mean a VALUE-taking --field-family/--comment flag
    of the current subcommand's table was given."""
    repo_flag = None
    operands = []
    method = None
    has_field = False
    has_comment = False

    def record(long_name, value):
        nonlocal repo_flag, method, has_field, has_comment
        if long_name == "--repo":
            repo_flag = value
        elif long_name == "--method":
            method = value
        elif long_name in API_FIELD_FLAGS:
            has_field = True
        elif long_name == "--comment":
            has_comment = True

    i = 0
    n = len(words)
    while i < n:
        w = words[i]
        if w == "--":
            operands.extend(words[i + 1:])
            break
        shorts, value_longs = flag_table(operands)
        if w.startswith("--"):
            name, eq, val = w.partition("=")
            if name in value_longs:
                if eq:
                    record(name, val)
                    i += 1
                else:
                    record(name, words[i + 1] if i + 1 < n else None)
                    i += 2
            else:
                i += 1  # a boolean long flag (or unknown): no value word
            continue
        if w.startswith("-") and len(w) > 1:
            # A short-flag cluster, read like gh's flag library (pflag):
            # booleans may be clustered (`-de`); the first value flag takes
            # the rest of the word (`-cbye`, `-c=bye`) or else the next word.
            consumed_next = False
            j = 1
            while j < len(w):
                short = "-" + w[j]
                rest = w[j + 1:]
                if rest.startswith("="):
                    if short in shorts:
                        record(shorts[short], rest[1:])
                    break
                if short in shorts:
                    if rest:
                        record(shorts[short], rest)
                    else:
                        record(shorts[short], words[i + 1] if i + 1 < n else None)
                        consumed_next = True
                    break
                j += 1  # a boolean short flag: keep reading the cluster
            i += 2 if consumed_next else 1
            continue
        operands.append(w)
        i += 1
    return repo_flag, operands, method, has_field, has_comment


def scan_github_urls(operands):
    urls = []
    for op in operands:
        m = GITHUB_URL_RE.match(op)
        if m:
            urls.append((m.group(1), m.group(2)))
    return urls


def gh_submission(unwrapped_argv):
    """Return a dict describing the submission, or None (not a submission)."""
    words = unwrapped_argv[1:]
    repo_flag, operands, method, has_field, has_comment = parse_gh_args(words)
    if not operands:
        return None
    head = operands[0]
    if head in ("pr", "issue") and len(operands) >= 2:
        pair = (head, operands[1])
        if pair in CREATE_PAIRS:
            return {
                "api": False, "kind": f"gh {head} {operands[1]}",
                "repo_flag": repo_flag, "url_targets": [],
            }
        if pair in URL_SCAN_PAIRS:
            if pair in COMMENT_GATED_PAIRS and not has_comment:
                return None  # a bare close/reopen has no content to submit
            return {
                "api": False, "kind": f"gh {head} {operands[1]}",
                "repo_flag": repo_flag,
                "url_targets": scan_github_urls(operands[2:]),
            }
        return None
    if head == "api":
        if len(operands) < 2:
            return None
        endpoint = operands[1]
        m = ENDPOINT_RE.match(endpoint)
        if not m:
            return None
        owner, repo = m.group(1), m.group(2)
        explicit_method = method.upper() if method else None
        if explicit_method:
            is_write = explicit_method in ("POST", "PATCH", "PUT")
        else:
            is_write = has_field
        if not is_write:
            return None
        meth_label = explicit_method or "POST"
        return {
            "api": True, "kind": f"gh api {meth_label} {endpoint}",
            "repo_flag": None, "endpoint_owner": owner, "endpoint_repo": repo,
            "url_targets": [],
        }
    return None


# A -R/--repo/GH_REPO value the hook cannot read: a `$`/backtick form that
# name_trust() does not vouch for, an expansion that leaves a `$`, backtick,
# whitespace or glob behind, or a value that doesn't parse. gh never consults
# the remotes once such a value is given, so it is judged as a target of its
# own — never owned, never bypassable.
UNVERIFIABLE = ("\0unverifiable", "\0unverifiable")
UNVERIFIABLE_DISPLAY = "an unverifiable -R/--repo/GH_REPO value"
MAX_TARGET_COMBINATIONS = 64

# Words whose presence anywhere in the command can change a name without the
# literal write showing up as the name's one mention: they run text the walk
# never reads (eval, source/.), trap it, define a function or run another
# shell. A for-list is also void after one of these control words.
_TRUST_VOIDERS = frozenset({
    "eval", "source", ".", "trap", "function",
    "bash", "sh", "zsh", "dash", "ksh",
})
_TRUST_SPECIAL_NAMES = frozenset({"REPLY", "MAPFILE", "OPTARG", "OPTIND", "PWD", "OLDPWD"})
_FOR_BARRIERS = frozenset({"&&", "||", "if", "while", "until", "case", "elif", "else"})


def _literal(word):
    """A word the walk and a for-list may trust: non-empty, and no `$`,
    backtick, `{`, glob character, or leading `~`."""
    return (
        bool(word) and not any(c in word for c in "$`{")
        and not any(c in GLOB_CHARS for c in word) and not word.startswith("~")
    )


# The voiders that run in THIS shell, so can also re-export an already exported
# GH_REPO (a child shell cannot write its parent's environment).
_SAME_SHELL_VOIDERS = frozenset({"eval", "source", ".", "trap", "function"})


def _voided(tokens, voiders):
    """True when a word (or its basename) is in `voiders`, or the command
    defines a function."""
    return any(
        not isinstance(t, _Op) and (t in voiders or t.rsplit("/", 1)[-1] in voiders)
        for t in tokens
    ) or any(
        isinstance(a, _Op) and isinstance(b, _Op) and a == "(" and b == ")"
        for a, b in zip(tokens, tokens[1:])
    )


def name_trust(tokens, name):
    """Whether a -R/--repo/GH_REPO `$name` reference may be resolved, and how.

    Trusted only when the whole top-level command writes `name` exactly once,
    by a literal `name=value` assignment (returns "walk": the walk's value
    counts) or a literal for-list item (returns the list of items), and the
    command has no eval, source, `.`, trap, function definition or nested
    shell anywhere. Returns None for everything else: the name stays
    unresolved and the target blocks. A name assembled at run time from
    pieces (`read "$a$b"`) is outside this rule.

    tokens are `_tokens(strip_heredoc_bodies(command))` of the top-level
    command. A mention is counted in each word's first whitespace-delimited
    chunk, after `$name`/`${name}` reads are blanked out.
    """
    if name in _BASH_SET_NAMES or name in _TRUST_SPECIAL_NAMES:
        return None
    words = [t for t in tokens if not isinstance(t, _Op)]
    if _voided(tokens, _TRUST_VOIDERS):
        return None
    if any(t == "IFS" or t.startswith("IFS=") for t in words):
        return None

    esc = re.escape(name)
    mention_re = re.compile(
        r"(?:^-v|(?<![A-Za-z0-9_./-]))" + esc + r"(?![A-Za-z0-9_./-])"
    )
    read_re = re.compile(r"\$(?:" + esc + r"(?![A-Za-z0-9_])|\{" + esc + r"\})")
    count = 0
    mention_word = None
    for t in words:
        chunk = (t.split() or [""])[0]
        n = len(list(mention_re.finditer(read_re.sub(" ", chunk))))
        if n:
            count += n
            mention_word = t
    if count != 1:
        return None

    m = _ASSIGN_RE.match(mention_word)
    if m and m.group(1) == name and not m.group(2) and _literal(m.group(3)):
        return "walk"

    for k, t in enumerate(tokens):
        if isinstance(t, _Op) or t != name or k < 1 or k + 1 >= len(tokens):
            continue
        if tokens[k - 1] != "for" or tokens[k + 1] != "in":
            continue
        if any(tok in _FOR_BARRIERS for tok in tokens[: k - 1]):
            return None
        items = []
        for item in tokens[k + 2:]:
            if isinstance(item, _Op) or item == "do":
                break
            items.append(item)
        if items and all(_literal(i) for i in items):
            return items
        return None
    return None


def explicit_targets(value, state, tokens):
    """The targets a -R/--repo/GH_REPO value names, as a list: [] when unset
    or empty (gh then falls back to the remotes, as the empty `-R ""` does),
    [UNVERIFIABLE] when it can't be read, else one (owner, repo) per
    resolution. A value holding `$` or a backtick resolves each referenced
    name through name_trust() against the walk's state (a "walk" name must
    hold a value; a for-list name must have been reached by the walk). The
    combinations are the product over those names; more than
    MAX_TARGET_COMBINATIONS is UNVERIFIABLE, and so is any resolved value that
    still holds a `$`, a backtick, whitespace (bash word-splits an unquoted
    expansion) or a glob character (it pathname-expands)."""
    if not value:
        return []
    if "$" not in value and "`" not in value:
        return [parse_repo_value(value) or UNVERIFIABLE]
    names = []
    for m in VAR_REF_RE.finditer(value):
        name = m.group(1) or m.group(2)
        if name not in names:
            names.append(name)
    choices = []
    for name in names:
        trust = name_trust(tokens, name)
        if trust is None:
            return [UNVERIFIABLE]
        if trust == "walk":
            current = state.vars.get(name)
            if not current:
                return [UNVERIFIABLE]
            choices.append([current])
        else:
            if name not in state.vars:
                return [UNVERIFIABLE]
            choices.append(trust)
    combos = 1
    for c in choices:
        combos *= len(c)
    if combos > MAX_TARGET_COMBINATIONS:
        return [UNVERIFIABLE]
    targets = []
    for combo in itertools.product(*choices):
        bound = dict(zip(names, combo))
        resolved = VAR_REF_RE.sub(
            lambda m: bound[m.group(1) or m.group(2)], value
        )
        if (
            "$" in resolved or "`" in resolved
            or any(c in " \t\n" for c in resolved)
            or any(c in GLOB_CHARS for c in resolved)
        ):
            targets.append(UNVERIFIABLE)
        else:
            targets.append(parse_repo_value(resolved) or UNVERIFIABLE)
    return targets


# Runner prefixes that still run the shell builtin: `builtin cd x`, `command cd x`.
BUILTIN_RUNNERS = {"builtin", "command"}


def do_export(state, args, declare):
    """`export [-n] NAME=V…`, `declare`/`typeset [-x|+x] NAME=V…`."""
    exporting = not declare
    unexport = False
    i = 0
    while i < len(args) and args[i][:1] in ("-", "+") and len(args[i]) > 1:
        opt = args[i]
        i += 1
        if opt == "--":
            break
        letters = opt[1:]
        if "f" in letters:
            return  # functions, not variables
        if opt.startswith("+"):
            if declare and "x" in letters:
                unexport = True
        elif declare:
            if "x" in letters:
                exporting = True
        elif "n" in letters:
            unexport = True  # export -n
    for w in args[i:]:
        m = ASSIGN_RE.match(w)
        name = m.group(1) if m else w
        if name not in TRACKED_ENV:
            continue
        if unexport:
            state.env.pop(name, None)
        elif exporting and m:
            state.env[name] = m.group(2)


def do_unset(state, args):
    i = 0
    while i < len(args) and args[i].startswith("-"):
        opt = args[i]
        i += 1
        if opt == "--":
            break
        if "f" in opt[1:]:
            return  # unset -f: functions
    for w in args[i:]:
        state.env.pop(w, None)


def usable_git_path(value):
    """A GIT_DIR/GIT_WORK_TREE value the hook can hand to git, else None (a
    `$`/backtick value is resolved only at run time; the directory's own repo
    is read instead)."""
    if not value or "$" in value or "`" in value:
        return None
    return expand_home(value)


class Context:
    def __init__(self):
        self.blocking = []  # (kind, {display owner/repo}, unverifiable?)
        # Populated by walk() (shell_state.py) and must exist for it; this
        # guard no longer reads it (replay walks anchor states only).
        self.visited = set()
        self.deferral_states = {}  # (span, depth) -> {(cwd, env, unknown)} at anchor
        self.leftovers = []  # (span, depth) not placed at a command
        self.tokens = []  # the top-level command's tokens, for name_trust()


def judge(argv, unwrapped, state, ctx, own_owners):
    # GH_REPO / GIT_DIR / GIT_WORK_TREE / SYG_UPSTREAM_CHECKED in THIS
    # command's own prefix: the words unwrap_runners consumed off the front
    # (assignments and runner names, including `env VAR=v gh ...`), read
    # before they were stripped; a prefix value beats an exported one.
    prefix = argv[: max(0, len(argv) - len(unwrapped))]
    env = dict(state.env)
    bypass_values = set()
    for w in prefix:
        m = ASSIGN_RE.match(w)
        if not m:
            continue
        key, val = m.group(1), m.group(2)
        if key in TRACKED_ENV:
            env[key] = val
        elif key == "SYG_UPSTREAM_CHECKED":
            bypass_values.add(val.lower())

    sub = gh_submission(unwrapped)
    if sub is None:
        return

    def remotes():
        return git_remotes_targets(
            state.cwd, usable_git_path(env.get("GIT_DIR")),
            usable_git_path(env.get("GIT_WORK_TREE")),
        )

    gh_repos = explicit_targets(env.get("GH_REPO"), state, ctx.tokens)
    if (
        "GH_REPO" in state.env
        and not any(w.startswith("GH_REPO=") for w in prefix)
        and _voided(ctx.tokens, _SAME_SHELL_VOIDERS)
    ):
        gh_repos = [UNVERIFIABLE]
    if sub["api"]:
        o, r = sub["endpoint_owner"], sub["endpoint_repo"]
        o_ph, r_ph = o == "{owner}", r == "{repo}"
        if not o_ph and not r_ph:
            targets = [(o, r)]  # a literal endpoint: gh ignores GH_REPO
        elif UNVERIFIABLE in gh_repos:
            targets = [UNVERIFIABLE]
        else:
            bases = gh_repos or remotes()
            if bases:
                targets = [(b[0] if o_ph else o, b[1] if r_ph else r) for b in bases]
            elif not o_ph:
                targets = [(o, r)]  # the owner is literal; shown as `o/{repo}`
            else:
                targets = []
    else:
        explicit = (
            explicit_targets(sub["repo_flag"], state, ctx.tokens)
            if sub["repo_flag"] else gh_repos
        )
        targets = explicit + sub["url_targets"]
        if not targets:
            targets = remotes()

    non_own = {}
    unverifiable = False
    for t in targets:
        if t == UNVERIFIABLE:
            unverifiable = True
            continue
        o, r = t
        if not o or not r or o.lower() in own_owners:
            continue
        non_own[f"{o.lower()}/{r.lower()}"] = f"{o}/{r}"
    if not non_own and not unverifiable:
        return
    if not unverifiable and set(non_own) <= bypass_values:
        return
    ctx.blocking.append((sub["kind"], set(non_own.values()), unverifiable))


def run_command(argv, state, ctx, own_owners):
    unwrapped, info = unwrap_runners(argv)
    if not unwrapped:
        return
    if apply_dir_builtin(argv, state):
        return
    name = unwrapped[0]
    if set(info["runners"]) <= BUILTIN_RUNNERS:
        args = strip_redirections(unwrapped[1:])
        if name in ("export", "declare", "typeset"):
            do_export(state, args, declare=name != "export")
            return
        if name == "unset":
            do_unset(state, args)
            return
    if name.rsplit("/", 1)[-1] != "gh":
        return
    judge(argv, unwrapped, effective_state(state, info), ctx, own_owners)


def _fields(payload_text):
    """(tool_name, command, cwd), or None wherever the old jq reads exited
    non-zero (invalid JSON, a top-level non-object, a non-null non-object
    tool_input) — check() fails open on None. `// empty` maps null and false
    to ""; the cwd read's `|| CWD=""` failure branch lands on None too, and
    an absent .cwd is "" like the old `// empty`."""
    try:
        payload = json.loads(payload_text)
    except ValueError:
        return None
    payload = json_fields.normalize_surrogates(payload)
    if not isinstance(payload, dict):
        return None
    tool_input = payload.get("tool_input")
    if tool_input is not None and not isinstance(tool_input, dict):
        return None
    command = tool_input.get("command") if isinstance(tool_input, dict) else None
    if command is None or command is False:
        command = ""
    tool_name = payload.get("tool_name")
    if tool_name is None or tool_name is False:
        tool_name = ""
    cwd = payload.get("cwd")
    if cwd is None or cwd is False:
        cwd = ""
    return json_fields.s(tool_name), json_fields.s(command), json_fields.s(cwd)


# The word-bounded gh mention the wrapper's bash prefilter requires — same
# shape in python so the module called directly (bundle member) skips the
# walk for the same commands the wrapper skipped the python spawn for.
_GH_MENTION_RE = re.compile(r"(^|[^A-Za-z0-9_.-])gh([^A-Za-z0-9_-]|$)", re.ASCII)


def check(payload_text):
    allow = (0, "", "")
    fields = _fields(payload_text)
    if fields is None:
        return allow
    tool_name, cmd, cwd = fields
    if tool_name != "Bash" or not cmd:
        return allow
    if not _GH_MENTION_RE.search(cmd):
        return allow

    own_owners = load_own_owners()
    if not own_owners:
        # Can't judge any target as "not own" — fail open for the whole command.
        return allow

    payload_cwd = cwd or "."

    ctx = Context()
    ctx.tokens = _tokens(strip_heredoc_bodies(cmd))
    walk(cmd, 0, State(payload_cwd, payload_cwd=payload_cwd), ctx,
         lambda argv, state, c: run_command(argv, state, c, own_owners))

    # Replay deferred substitution spans only from the deferral anchor states
    # recorded when the walk deferred them.
    done = set()
    while ctx.leftovers:
        span, depth = ctx.leftovers.pop(0)
        if (span, depth) in done:
            continue
        done.add((span, depth))
        anchors = ctx.deferral_states.get((span, depth), set())
        for state_cwd, state_env, state_unknown in sorted(anchors):
            st = State(state_cwd, dict(state_env), payload_cwd)
            st.unknown = state_unknown
            walk(span, depth, st, ctx,
                 lambda argv, state, c: run_command(argv, state, c, own_owners))

    if not ctx.blocking:
        return allow

    kinds = sorted({k for k, _, _ in ctx.blocking})
    kind_label = kinds[0] if len(kinds) == 1 else "gh command"
    all_non_own = set()
    any_unverifiable = False
    for _, disp, unv in ctx.blocking:
        all_non_own |= disp
        any_unverifiable = any_unverifiable or unv
    targets_sorted = sorted(all_non_own)
    bypass_prefix = " ".join(f"SYG_UPSTREAM_CHECKED={t}" for t in targets_sorted)
    shown = targets_sorted + ([UNVERIFIABLE_DISPLAY] if any_unverifiable else [])

    # The old wrapper's stderr heredoc, line for line (its $KIND/$TARGETS went
    # through `sed -n Np` of the five-line protocol; here the same values feed
    # the text directly). An empty bypass prefix falls back to the placeholder
    # line, exactly as the wrapper's `[ -n ... ] ||` default did.
    if not bypass_prefix:
        bypass_prefix = "SYG_UPSTREAM_CHECKED=<owner/repo>"
    text = (
        "UPSTREAM SUBMISSION GUARD — " + " ".join(kind_label.split())
        + " would reach a repo the owner doesn't own: "
        + " ".join(", ".join(shown).split()) + "\n"
        + _STANCE_LINES
        + "- Stance checked and fine: record the check in the project's notes, then\n"
        "  re-run with the prefix on the gh command itself:\n"
        "    " + bypass_prefix + " gh …\n"
    )
    if any_unverifiable:
        text += (
            "The -R/--repo/GH_REPO value can't be read from the command text (a variable,\n"
            "a substitution or an unparsable form), and gh won't fall back to the remotes:\n"
            "re-run with the literal owner/repo so it can be judged (the bypass then works).\n"
        )
    if targets_sorted:
        text += (
            "If " + ", ".join(targets_sorted) + " is really your own fork's parent by accident, pass\n"
            "-R <your-owner>/<repo> (or run `gh repo set-default`) so gh targets your fork.\n"
        )
    return (2, "", text)


# --- --check preflight (the wrapper execs this file directly) ----------------
# The judgment the old wrapper's --check heredoc ran, verbatim in shape: a
# target argument parses and is judged alone; without one, inherited GH_REPO
# (the env the later gh publish runs in) else the cwd's remotes decide. A
# missing own-owner basis or an unparsable target fails CLOSED here, unlike
# the hook's fail-open, and the stdout contract is ONE control-char-free line.
_CTRL_RE = re.compile(r"[\x00-\x1f\x7f]")


def _check_preflight(target_arg):
    if _CTRL_RE.search(target_arg):
        print("UNKNOWN target holds a control character")
        return 1

    # Fail-closed, unlike the hook's fail-open in check(): --check is a
    # deliberate ask for a judgment, and a missing basis is not a pass.
    own_owners = load_own_owners()
    if not own_owners:
        print("UNKNOWN no own-owner basis (hosts.yml user or SYG_OWN_OWNERS unset)")
        return 1

    if target_arg:
        parsed = parse_repo_value(target_arg)
        if not parsed:
            print(f"UNKNOWN target does not parse as owner/repo: {target_arg}")
            return 1
        targets = [parsed]
    else:
        gh_repo = os.environ.get("GH_REPO", "").strip()
        if gh_repo:
            parsed = parse_repo_value(gh_repo)
            if not parsed:
                print("UNKNOWN GH_REPO is set but does not parse as owner/repo")
                return 1
            targets = [parsed]
        else:
            # The same candidate/gh-resolved resolution the hook uses: every
            # GitHub candidate judged, gh-resolved priority included. A failed
            # git read lands here too, as UNKNOWN (fail-closed).
            targets = git_remotes_targets(os.getcwd())
            if not targets:
                print("UNKNOWN no GH_REPO and no parsable GitHub remote in the cwd")
                return 1

    # Uniform control-char gate on every judged target, remote-derived
    # included: a hostile target fails the whole preflight, it is never
    # skipped.
    if any(_CTRL_RE.search(o) or _CTRL_RE.search(r) for o, r in targets):
        print("UNKNOWN target holds a control character")
        return 1

    non_own = sorted(
        {f"{o.lower()}/{r.lower()}" for o, r in targets
         if o and r and o.lower() not in own_owners}
    )
    if non_own:
        print("BLOCK " + ", ".join(non_own))
    else:
        print("PASS")
    return 1 if non_own else 0


if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] != "--check":
        print("UNKNOWN internal error: the preflight could not run")
        sys.exit(1)
    sys.exit(_check_preflight(sys.argv[2] if len(sys.argv) > 2 else ""))
