"""Is the seyag git pre-push hook (plugins/seyag/git-hooks/pre-push) the one
git runs for a repository, and is it in force there? One resolution, shared
by the outbound guards (which block the ways past the hook only where it is
in force) and bin/seyag-git-hooks status.

`hooks_state(d)` returns a dict:
  - `repo`: `d` is inside a git repository (one `git rev-parse
    --is-inside-work-tree --git-dir` probe, `_repo_probe`).
  - `value`, `scope`: the effective `core.hooksPath` for `d` and the config
    scope that set it (`git config --show-scope --type=path --get`, so a
    repo-local value overrides the global one, as git itself resolves it);
    both "" when unset.
  - `resolved`: `value` made absolute the way git reads it (a relative path
    is relative to the directory hooks run in: the work tree's top level, or
    the git dir of a bare repo); "" when unset.
  - `active`: `seyag_prepush(resolved)`: `resolved` is this plugin's
    git-hooks directory (`HOOKS_DIR`), or a dispatcher dir (MARKER, written
    by bin/seyag-git-hooks install) whose `plugin-root` holds an executable
    git-hooks/pre-push.
  - `public`: `public_flag(d)`: `git config --type=bool --get
    seyag.publicRepo` prints `true`, or the value is set but is not a
    boolean (fail closed, as git-hooks/pre-push reads it).
  - `bad_aliases`: `alias.<name> <value>` lines of `git config --get-regexp
    '^alias\\.'` whose value holds `--no-v`, `hooksPath`, `HOME=` (so
    `XDG_CONFIG_HOME=` too) or `GIT_CONFIG` (any case), or an `env` word
    followed by any option word (`env -i`, `env -`, `env -u HOME`,
    `env --unset HOME`, …; BAD_ALIAS_ENV): an alias that can push past the
    hook.
  - `enforcing`: `active` and `public` and no `bad_aliases`; the pre-push
    text checks cover only a public repo, so this is when they really guard a
    push.

`direct_push_applies(d)`: the pre-push's OTHER check, the direct-push one,
runs for pushes from `d`: `active`, SYG_DIRECT_PUSH is not `0`, and a remote
URL or pushurl is a github.com repo as lib/prepush_direct.py's `github_repo`
parses it (`has_github_remote(d)`). It covers private repos too;
push-bypass-guard judges by it (`direct_push_judge`, `direct_push_global`).
`git_builtins()` tells it which subcommands cannot be an alias,
`git_alias(d, name)` what an alias holds.

A git that answers with an error reads as "not set", so a doubt never reads as
enforcing. A git that does not answer (a timeout, a start failure, a kill by a
signal) also reads as "not set" here, EXCEPT that `bad_aliases` then reads as
none, which leans toward enforcing; that is why private-term-guard.sh,
session-url-gate.sh and push-bypass-guard.sh block on the record in
lib/git_unanswered.py, which every other caller ignores. In those three guards
SYG_HOOK_GIT_TIMEOUT_SECONDS sets each call's limit (10 s otherwise), also
capped by the time left in the hook's budget. Per-directory answers are cached
for the process (every caller is a short-lived read-only process).

`text_owner_judge(event_cwd, terms_file)`: enforcing AND the global
`seyag.privateTermsFile` names that terms file, so the pre-push checks
pushes of that repo with the same terms wherever they come from — the
condition under which private-term-guard hands its commit-text item over.

No top-level side effects: importing this module runs nothing.
"""

import os
import re
import subprocess

import git_unanswered

HOOKS_DIR = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                          "..", "..", "git-hooks"))
MARKER = ".seyag-git-hooks"  # in a dispatcher dir bin/seyag-git-hooks wrote
# Alias values that can push past the hook. BAD_ALIAS_PARTS are lowercased
# substrings: `--no-v` (`--no-verify` and its prefixes), `hookspath`,
# `home=` (also `xdg_config_home=`) and `git_config` (GIT_CONFIG_*).
# BAD_ALIAS_ENV covers the env shapes lib/outbound.py's `_push_env_tokens`
# blocks on a push (`env -i`, `env -`, `--ignore-environment` and any
# abbreviation down to `--i`: unambiguous on coreutils before 9.1, while from
# 9.1 the forms shorter than `--ignore-e` are ambiguous and rejected, matched
# there anyway, fail closed; `env -u HOME`, `--unset[=]HOME`
# and its `--u…` abbreviations): `env` (also as the end of a
# longer word, such as `/usr/bin/env`; quotes or a backslash after it
# allowed) followed, after any whitespace, by any option word (`-…`). Any
# env option counts, not only those (fail closed).
BAD_ALIAS_PARTS = ("--no-v", "hookspath", "home=", "git_config")
BAD_ALIAS_ENV = re.compile(r"env[\\'\"]*\s+[\\'\"]*-")


def stable_dir():
    """The dispatcher dir install writes: `$XDG_DATA_HOME` (when absolute,
    else `~/.local/share`) + `/seyag/git-hooks`. bin/seyag-git-hooks computes
    the same path."""
    base = os.environ.get("XDG_DATA_HOME", "")
    if not os.path.isabs(base):
        base = os.path.join(os.path.expanduser("~"), ".local", "share")
    return os.path.join(base, "seyag", "git-hooks")


def dispatcher_root(d):
    """The plugin root a dispatcher dir `d` points at (its `plugin-root`
    file), or None when `d` is not a dispatcher dir (no MARKER)."""
    if not os.path.isfile(os.path.join(d, MARKER)):
        return None
    try:
        with open(os.path.join(d, "plugin-root"), encoding="utf-8") as fh:
            return fh.read().strip() or None
    except OSError:
        return None


def seyag_prepush(d):
    """True when hooks dir `d` runs a seyag pre-push: `d` is this plugin's
    git-hooks dir, or a dispatcher dir whose plugin root has an executable
    git-hooks/pre-push."""
    if os.path.realpath(d) == HOOKS_DIR:
        return os.access(os.path.join(HOOKS_DIR, "pre-push"), os.X_OK)
    root = dispatcher_root(d)
    return bool(root) and os.access(os.path.join(root, "git-hooks", "pre-push"), os.X_OK)


def _git(d, *args):
    argv = ["git", "-C", d, *args]
    if git_unanswered.tripped():  # an earlier call did not answer: skip this one (already recorded)
        return None
    if git_unanswered.spent():  # no time left in the hook's budget: record, do not run
        git_unanswered.note(argv)
        return None
    try:
        r = subprocess.run(argv, capture_output=True, timeout=git_unanswered.timeout(10))
    except (OSError, ValueError, subprocess.SubprocessError):
        git_unanswered.note(argv)
        return None
    if r.returncode < 0:  # killed by a signal: git did not answer
        git_unanswered.note(argv)
        return None
    if r.returncode != 0:
        return None
    return r.stdout.decode("utf-8", "replace").rstrip("\n")


_public = {}


def public_flag(d):
    """True when `d`'s repo is marked public: `seyag.publicRepo` parses as a
    true boolean, or it is set but is not a boolean (fail closed, as
    git-hooks/pre-push and the dispatcher's pre-push stub judge it). Unset,
    or a valid false: False. Cached per directory."""
    if d not in _public:
        if _git(d, "config", "--get", "seyag.publicRepo") is None:
            _public[d] = False
        else:
            parsed = _git(d, "config", "--type=bool", "--get", "seyag.publicRepo")
            _public[d] = parsed is None or parsed == "true"
    return _public[d]


def bad_alias_value(value):
    """An alias `value` (any case) that can push past the hook: it holds one
    of BAD_ALIAS_PARTS or matches BAD_ALIAS_ENV."""
    value = value.lower()
    return any(part in value for part in BAD_ALIAS_PARTS) or bool(BAD_ALIAS_ENV.search(value))


def bad_aliases(d):
    out = _git(d, "config", "--get-regexp", r"^alias\.") or ""
    return [line for line in out.splitlines() if bad_alias_value(line.partition(" ")[2])]


def _hooks_path(d):
    """The `value`, `scope`, `resolved` and `active` entries of `hooks_state`
    for `d`, a directory in a git repo."""
    state = {"value": "", "scope": "", "resolved": "", "active": False}
    out = _git(d, "config", "--show-scope", "--type=path", "--get", "core.hooksPath")
    if not out:
        return state
    scope, _, value = out.partition("\t")
    state["scope"], state["value"] = scope, value
    if not value:
        return state
    if os.path.isabs(value):
        resolved = value
    else:
        base = _git(d, "rev-parse", "--show-toplevel") or _git(d, "rev-parse", "--absolute-git-dir")
        if not base:
            return state
        resolved = os.path.join(base, value)
    state["resolved"] = os.path.normpath(resolved)
    state["active"] = seyag_prepush(resolved)
    return state


def hooks_state(d):
    state = {"repo": False, "value": "", "scope": "", "resolved": "", "active": False,
             "public": False, "bad_aliases": [], "enforcing": False}
    if not _repo_probe(d)[0]:
        return state
    state["repo"] = True
    state["public"] = public_flag(d)
    state["bad_aliases"] = bad_aliases(d)
    state.update(_hooks_path(d))
    state["enforcing"] = state["active"] and state["public"] and not state["bad_aliases"]
    return state


_rev = {}


def _repo_probe(d):
    """(is a repo, inside a work tree) for `d` from ONE `git rev-parse
    --is-inside-work-tree --git-dir`, cached per directory: rc 0 means a
    repository (a bare repo and a .git dir print `false`), and the first line
    `true` means inside a work tree."""
    if d not in _rev:
        out = _git(d, "rev-parse", "--is-inside-work-tree", "--git-dir")
        _rev[d] = (out is not None, (out or "").split("\n", 1)[0].strip() == "true")
    return _rev[d]


def _inside(d):
    return _repo_probe(d)[1]


def public_judge(event_cwd):
    """A cached `is_public(d)`: `public_flag(d)`; a `d` outside any git work
    tree is judged by `event_cwd`'s repo (fail closed on a directory-tracking
    miss). Used by private-term-guard.sh."""
    verdicts = {}

    def is_public(d):
        if d not in verdicts:
            verdicts[d] = public_flag(d) if _inside(d) else public_flag(event_cwd)
        return verdicts[d]

    return is_public


def enforcing_judge(event_cwd):
    """A cached `in_force(d)`: `enforcing(d)`; a `d` outside any git work tree
    is judged by `event_cwd`'s repo, as `public_judge` does. Both outbound
    guards pass it to `prepush_bypasses`."""
    verdicts = {}

    def in_force(d):
        if d not in verdicts:
            verdicts[d] = enforcing(d) if _inside(d) else enforcing(event_cwd)
        return verdicts[d]

    return in_force


_global_terms = []


def _global_terms_is(terms_file):
    """True when the GLOBAL `seyag.privateTermsFile` — besides its env, the
    pre-push's only terms source, and the only one that covers a push from a
    terminal — names `terms_file` (realpaths equal). Cached per process."""
    if not _global_terms:
        want = os.path.realpath(terms_file) if terms_file else ""
        got = _git("/", "config", "--global", "--type=path", "--get",
                   "seyag.privateTermsFile") or ""
        _global_terms.append(bool(want and got)
                             and os.path.realpath(got) == want)
    return _global_terms[0]


def text_owner_judge(event_cwd, terms_file):
    """A cached `owns(d)` for private-term-guard's commit-text hand-over:
    the pre-push ENFORCES for `d` (`enforcing_judge`) and resolves the SAME
    terms the guard read (`_global_terms_is`), so every push of `d`'s commits
    — from a terminal too — is checked with these terms. Only then does the
    guard let the pre-push own the text of a `git commit|tag|notes` there."""
    verdicts = {}
    in_force = enforcing_judge(event_cwd)

    def owns(d):
        if d not in verdicts:
            verdicts[d] = in_force(d) and _global_terms_is(terms_file)
        return verdicts[d]

    return owns


_global = []


def global_install_present():
    """True when the GLOBAL core.hooksPath runs a seyag pre-push: it resolves
    to the stable dispatcher dir (or straight to this plugin's git-hooks dir)
    and `seyag_prepush` holds there. Cached per process. The guards judge
    `git config --global|--system` writes by it, whatever the cwd."""
    if not _global:
        value = _git("/", "config", "--global", "--type=path", "--get", "core.hooksPath") or ""
        _global.append(bool(value) and os.path.isabs(value)
                       and os.path.realpath(value) in (os.path.realpath(stable_dir()), HOOKS_DIR)
                       and seyag_prepush(value))
    return _global[0]


_cache = {}


def enforcing(d):
    """`hooks_state(d)["enforcing"]`, cached per directory."""
    if d not in _cache:
        _cache[d] = hooks_state(d)["enforcing"]
    return _cache[d]


def direct_push_on():
    """The pre-push's direct-push check is not turned off: `SYG_DIRECT_PUSH`
    in this process's environment is anything but `0` (unset and empty count
    as on, as git-hooks/pre-push reads it)."""
    return os.environ.get("SYG_DIRECT_PUSH", "") != "0"


def has_github_remote(d):
    """Some configured remote URL or pushurl of `d` parses as a github.com
    repo by `prepush_direct.github_repo`, the parser the pre-push's direct-push
    check itself uses: a URL it does not parse (an SSH host alias, `github.com`
    in another host's path) is one that check does not judge. Imported here, so
    the callers that never ask pay nothing for it."""
    from prepush_direct import github_repo
    out = _git(d, "config", "-z", "--get-regexp", r"^remote\..*\.(push)?url$") or ""
    return any(github_repo(entry.partition("\n")[2]) is not None for entry in out.split("\0"))


_direct = {}


def direct_push_applies(d):
    """True when the pre-push's direct-push check runs for pushes from `d`:
    `direct_push_on()`, `d` is in a git repo with a github.com remote
    (`has_github_remote`), and the hook is `active` there (`_hooks_path`). Public
    or private, bad aliases or none: that check reads neither, and neither is
    asked. Cached per directory."""
    if d not in _direct:
        _direct[d] = bool(direct_push_on() and _repo_probe(d)[0] and has_github_remote(d)
                          and _hooks_path(d)["active"])
    return _direct[d]


def direct_push_judge(event_cwd):
    """A cached `applies(d)`: `direct_push_applies(d)`; a `d` outside any git
    work tree is judged by `event_cwd`'s repo, as `enforcing_judge` does.
    push-bypass-guard passes it to `prepush_bypasses`."""
    verdicts = {}

    def applies(d):
        if d not in verdicts:
            verdicts[d] = direct_push_applies(d if _inside(d) else event_cwd)
        return verdicts[d]

    return applies


_builtins = []


def git_builtins():
    """The subcommands git runs itself whatever the config: `git
    --list-cmds=builtins`, less the deprecated ones, which git lets an alias
    replace (a git that rejects the `deprecated` list has none). Empty when the
    list cannot be read, so a caller that asks "is this a builtin" fails
    closed. Cached per process."""
    if not _builtins:
        listed = _git("/", "--list-cmds=builtins") or ""
        replaceable = (_git("/", "--list-cmds=deprecated") or "") if listed else ""
        _builtins.append(frozenset(listed.split()) - frozenset(replaceable.split()))
    return _builtins[0]


def git_alias(d, name):
    """The configured value of `alias.<name>` for a git command run in `d`, as
    this process's environment sees the config. None when it is not set, when
    git does not answer, or when the other form, `alias.<name>.command`, is set
    too (which of the two git runs is not worked out)."""
    value = _git(d, "config", "--get", "alias." + name)
    if value is None or _git(d, "config", "--get", "alias." + name + ".command") is not None:
        return None
    return value


def direct_push_global():
    """push-bypass-guard's judge for `git config --global|--system` writes:
    `global_install_present()` and `direct_push_on()`, whatever the cwd and
    its remotes."""
    return direct_push_on() and global_install_present()
