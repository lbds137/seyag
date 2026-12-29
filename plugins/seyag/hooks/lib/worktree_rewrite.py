"""Safe single-command branch-name rewrite for worktree-branch-guard (TASK-621).

Rewrites a single denied top-level `git worktree add` (`explicit` or `implied`)
to use a branch name matching `SYG_WORKTREE_BRANCH_RE`, leaving every other
character of the command intact. Returns None whenever anything is ambiguous,
compound, dynamic, collides with an existing local branch, or may be referenced
elsewhere in the same command chain.

No top-level side effects; never imports `worktree_branch` (which runs on
import and reads fd 3).
"""

import os
import posixpath
import re
import subprocess
from dataclasses import dataclass

import commit_diff
from shell_quotes import _strip_heredoc, heredoc_openers
from shell_state import (
    State,
    apply_dir_builtin,
    expand_home,
    expand_vars,
    unresolvable_cd_target,
)

_REWRITE_MAX_CHARS = 100000
_SAFE_REF_RE = re.compile(r"^[A-Za-z0-9._/-]+$")
_ASSIGN_WORD_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\+?=")
_REDIR_PREFIX_RE = re.compile(r"^(?:[0-9]+|\{[A-Za-z_][A-Za-z0-9_]*\})$")

_COMPOUND_OPEN = frozenset({"if", "for", "select", "while", "until", "function"})
_COMPOUND_CLOSE = frozenset({"fi", "done"})
_SHELL_WRAPPERS = frozenset({"bash", "sh", "dash", "zsh", "eval", "exec", "xargs", "parallel"})

_LONG_OPTS = (
    "--force",
    "--no-force",
    "--orphan",
    "--no-orphan",
    "--detach",
    "--no-detach",
    "--checkout",
    "--no-checkout",
    "--lock",
    "--no-lock",
    "--reason",
    "--quiet",
    "--no-quiet",
    "--track",
    "--no-track",
    "--guess-remote",
    "--no-guess-remote",
    "--relative-paths",
    "--no-relative-paths",
    "--help",
)

_REDIR_OPS = ("&>>", "&>", "<<<", "<<-", "<<", ">>", "<>", ">|", ">&", "<&", ">", "<")
_CTRL_OPS = (";;&", ";;", ";&", "&&", "||", "|&", "|", ";", "&", "\n", "(", ")")


@dataclass
class _Word:
    start: int
    end: int
    raw: str
    unquoted: str
    has_expansion: bool
    is_redir: bool = False


@dataclass
class _Command:
    words: list
    cmd_start: int
    cmd_end: int
    in_compound: bool


def _git_env():
    return {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}


def _local_branch_exists(eff_dir, branch):
    """True when refs/heads/<branch> exists, or when git cannot verify it
    inside an existing directory (fail-safe: refuse to rewrite)."""
    if not eff_dir or not posixpath.isdir(eff_dir):
        return False
    try:
        r = subprocess.run(
            ["git", "-C", eff_dir, "show-ref", "--verify", "-q", f"refs/heads/{branch}"],
            capture_output=True,
            env=_git_env(),
            timeout=5,
        )
        return r.returncode != 1
    except Exception:
        return True


def _resolve_long(name):
    if len(name) <= 2:
        return None
    if name in _LONG_OPTS:
        return name
    matches = [opt for opt in _LONG_OPTS if opt.startswith(name)]
    return matches[0] if len(matches) == 1 else None


def _consume_heredoc_bodies(text, i, pending_hd):
    """Advance past all queued heredoc bodies starting after a newline."""
    n = len(text)
    for strip_tabs, delim in pending_hd:
        found = False
        while i <= n:
            nl = text.find("\n", i)
            if nl == -1:
                line = text[i:]
                next_i = n + 1
            else:
                line = text[i:nl]
                next_i = nl + 1
            cand = line.lstrip("\t") if strip_tabs else line
            i = next_i
            if cand == delim:
                found = True
                break
            if nl == -1:
                break
        if not found:
            return i, False
    return i, True


def _read_word(text, i):
    """Read one shell word starting at text[i]. Returns (word, next_i, ok)."""
    n = len(text)
    start = i
    out = []
    has_exp = False
    while i < n:
        ch = text[i]
        if ch in " \t\r\n;|&()<>":
            break
        if ch == "\\":
            if i + 1 >= n:
                return None, i, False
            nxt = text[i + 1]
            if nxt == "\n":
                i += 2
                continue
            out.append(nxt)
            i += 2
            continue
        if ch == "'":
            j = text.find("'", i + 1)
            if j == -1:
                return None, i, False
            out.append(text[i + 1 : j])
            i = j + 1
            continue
        if ch == "$":
            if i + 1 < n and text[i + 1] == "'":
                has_exp = True
                i += 2
                closed = False
                while i < n:
                    c = text[i]
                    if c == "\\":
                        if i + 1 >= n:
                            return None, i, False
                        out.append(text[i + 1])
                        i += 2
                        continue
                    if c == "'":
                        closed = True
                        i += 1
                        break
                    out.append(c)
                    i += 1
                if not closed:
                    return None, i, False
                continue
            has_exp = True
            out.append(ch)
            i += 1
            continue
        if ch == "`":
            has_exp = True
            j = i + 1
            closed = False
            while j < n:
                c = text[j]
                if c == "\\":
                    if j + 1 >= n:
                        return None, j, False
                    j += 2
                    continue
                if c == "`":
                    closed = True
                    j += 1
                    break
                j += 1
            if not closed:
                return None, i, False
            out.append(text[i:j])
            i = j
            continue
        if ch == '"':
            i += 1
            closed = False
            while i < n:
                c = text[i]
                if c == "\\":
                    if i + 1 >= n:
                        return None, i, False
                    nxt = text[i + 1]
                    if nxt == "\n":
                        i += 2
                        continue
                    if nxt in '$`"\\':
                        out.append(nxt)
                    else:
                        out.append("\\" + nxt)
                    i += 2
                    continue
                if c == '"':
                    closed = True
                    i += 1
                    break
                if c in "$`":
                    has_exp = True
                out.append(c)
                i += 1
            if not closed:
                return None, i, False
            continue
        out.append(ch)
        i += 1
    return _Word(start, i, text[start:i], "".join(out), has_exp), i, True


def _lex_top_level(text):
    """Lex `text` into simple `_Command` records with compound-context flags.

    Returns (commands, ok). `ok` is False on unbalanced quotes or unterminated
    heredocs.
    """
    n = len(text)
    if "<<" in text and len(_strip_heredoc(text)[1]) != len(heredoc_openers(text)):
        return None, False

    commands = []
    cur_words = []
    pending_hd = []
    expect_hd_delim = None
    paren_depth = 0
    brace_depth = 0
    kw_depth = 0
    case_depth = 0
    at_cmd_pos = True
    i = 0

    def flush(end_pos=None):
        nonlocal cur_words, at_cmd_pos
        if cur_words:
            in_comp = (paren_depth > 0 or brace_depth > 0 or kw_depth > 0 or case_depth > 0)
            c_start = cur_words[0].start
            c_end = cur_words[-1].end if end_pos is None else end_pos
            commands.append(_Command(cur_words, c_start, c_end, in_comp))
            cur_words = []
        at_cmd_pos = True

    while i < n:
        ch = text[i]
        if ch in " \t\r":
            i += 1
            continue
        if ch == "\\" and i + 1 < n and text[i + 1] == "\n":
            i += 2
            continue
        if ch == "#" and (i == 0 or text[i - 1] in " \t\r\n;|&()"):
            # Comment runs to end of line.
            nl = text.find("\n", i)
            if nl == -1:
                break
            i = nl
            continue

        # Control operators.
        matched_ctrl = None
        for op in _CTRL_OPS:
            if text.startswith(op, i):
                matched_ctrl = op
                break
        if matched_ctrl is not None:
            flush()
            if matched_ctrl == "(":
                if case_depth == 0:
                    paren_depth += 1
            elif matched_ctrl == ")":
                if case_depth == 0:
                    paren_depth = max(0, paren_depth - 1)
            i += len(matched_ctrl)
            if matched_ctrl == "\n" and pending_hd:
                i, ok = _consume_heredoc_bodies(text, i, pending_hd)
                pending_hd = []
                if not ok:
                    return None, False
            continue

        # Redirection operators.
        matched_redir = None
        for op in _REDIR_OPS:
            if text.startswith(op, i):
                matched_redir = op
                break
        if matched_redir is not None:
            # Attach optional leading fd token (e.g. `2` in `2>&1`).
            if cur_words and not cur_words[-1].is_redir and cur_words[-1].end == i:
                if _REDIR_PREFIX_RE.match(cur_words[-1].raw):
                    cur_words[-1].is_redir = True
            cur_words.append(_Word(i, i + len(matched_redir), matched_redir, matched_redir, False, True))
            if matched_redir in ("<<", "<<-"):
                expect_hd_delim = (matched_redir == "<<-")
            i += len(matched_redir)
            continue

        word, next_i, ok = _read_word(text, i)
        if not ok:
            return None, False
        i = next_i

        if expect_hd_delim is not None:
            pending_hd.append((expect_hd_delim, word.unquoted))
            expect_hd_delim = None
            cur_words.append(word)
            continue

        if at_cmd_pos:
            if word.raw == "{":
                brace_depth += 1
                continue
            if word.raw == "}":
                flush()
                brace_depth = max(0, brace_depth - 1)
                continue
            if word.raw in _COMPOUND_OPEN:
                kw_depth += 1
            elif word.raw in _COMPOUND_CLOSE:
                kw_depth = max(0, kw_depth - 1)
            elif word.raw == "case":
                case_depth += 1
            elif word.raw == "esac":
                case_depth = max(0, case_depth - 1)
            elif not _ASSIGN_WORD_RE.match(word.raw):
                at_cmd_pos = False

        cur_words.append(word)

    flush()
    return commands, True


def _strip_cmd_redirs(words):
    """Return non-redirection words from a command (dropping redir ops & targets)."""
    out = []
    i = 0
    while i < len(words):
        w = words[i]
        if w.is_redir:
            # Skip redirection operator and its target word (except fd prefixes already marked).
            if w.raw in _REDIR_OPS:
                i += 2
            else:
                i += 1
            continue
        out.append(w)
        i += 1
    return out


def _split_assignments(words):
    """Split leading VAR=val assignment words from the command argv words."""
    idx = 0
    while idx < len(words) and _ASSIGN_WORD_RE.match(words[idx].raw):
        idx += 1
    return words[:idx], words[idx:]


def _parse_git_tokens(args):
    """Return (subcmd_tok, rest_toks, dir_args) after git's global options."""
    i = 0
    dir_args = []
    while i < len(args):
        a = args[i].unquoted
        if a == "-C" and i + 1 < len(args):
            dir_args.append(args[i + 1].unquoted)
            i += 2
        elif a in commit_diff.GIT_VAL_GLOBAL:
            i += 2
        elif a.startswith("-"):
            i += 1
        else:
            return args[i], args[i + 1 :], dir_args
    return None, [], dir_args


def _parse_worktree_add_tokens(rest):
    """Mirror `worktree_add.parse_worktree_add` while preserving `_Word` spans."""
    add_idx = None
    for idx, tok in enumerate(rest):
        w = tok.unquoted
        if w == "--":
            break
        if w == "-h":
            return None
        if w.startswith("--"):
            if _resolve_long(w.partition("=")[0]) == "--help":
                return None
            continue
        if w.startswith("-") and w != "-":
            continue
        if w == "add":
            add_idx = idx
        break
    if add_idx is None:
        return None

    add_tok = rest[add_idx]
    positionals = []
    b_count = 0
    branch_mode = "implied"
    branch_flag_tok = None
    branch_val_tok = None
    branch_prefix = None
    branch_value = None
    detach = False
    orphan = False
    dd = False
    j = add_idx + 1
    while j < len(rest):
        tok = rest[j]
        w = tok.unquoted
        if dd:
            positionals.append(tok)
            j += 1
            continue
        if w == "--":
            dd = True
            j += 1
            continue
        if w == "-h":
            return None
        if w.startswith("--"):
            name, eq, _ = w.partition("=")
            canonical = _resolve_long(name)
            if canonical == "--help":
                return None
            if canonical == "--detach":
                detach = True
            elif canonical == "--no-detach":
                detach = False
            elif canonical == "--orphan":
                orphan = True
            elif canonical == "--no-orphan":
                orphan = False
            if canonical == "--reason" and not eq:
                j += 2
            else:
                j += 1
            continue
        if w.startswith("-") and w != "-":
            shorts = w[1:]
            for s_idx, ch in enumerate(shorts):
                if ch == "d":
                    detach = True
                elif ch in ("b", "B"):
                    b_count += 1
                    branch_flag_tok = tok
                    if s_idx == len(shorts) - 1:
                        branch_mode = "separate"
                        branch_val_tok = rest[j + 1] if j + 1 < len(rest) else None
                        branch_value = branch_val_tok.unquoted if branch_val_tok is not None else None
                        j += 1
                    else:
                        branch_mode = "attached"
                        branch_val_tok = None
                        branch_prefix = w[: 1 + s_idx + 1]
                        branch_value = shorts[s_idx + 1 :]
                    break
            j += 1
            continue
        positionals.append(tok)
        j += 1

    return {
        "add_tok": add_tok,
        "positionals": positionals,
        "b_count": b_count,
        "branch_mode": branch_mode,
        "branch_flag_tok": branch_flag_tok,
        "branch_val_tok": branch_val_tok,
        "branch_prefix": branch_prefix,
        "branch_value": branch_value,
        "detach": detach,
        "orphan": orphan,
    }


def _choose_rewrite_branch(
    old_branch,
    wt_path,
    eff_dir,
    branch_re,
    ere_match_fn,
    valid_ref_fn,
    sanitize_slug_fn,
    extract_prefix_fn,
):
    pfx = extract_prefix_fn(branch_re)
    if not pfx and ere_match_fn("worktree-agent-branch", branch_re) == 0:
        pfx = "worktree-agent-"
    if not pfx:
        return None

    candidates = []
    if (
        pfx == "worktree-agent-"
        and old_branch.startswith("worktree-")
        and not old_branch.startswith("worktree-agent-")
    ):
        trimmed = old_branch[len("worktree-") :]
        if trimmed:
            candidates.append(pfx + trimmed)
    candidates.append(pfx + old_branch)
    sanitized_old = sanitize_slug_fn(old_branch)
    if sanitized_old:
        candidates.append(pfx + sanitized_old)
    base_slug = sanitize_slug_fn(wt_path.rsplit("/", 1)[-1]) or "branch"
    candidates.append(pfx + base_slug)

    seen = set()
    for cand in candidates:
        if cand in seen or cand == old_branch:
            continue
        seen.add(cand)
        if not _SAFE_REF_RE.fullmatch(cand):
            continue
        if not valid_ref_fn(cand):
            continue
        if ere_match_fn(cand, branch_re) != 0:
            continue
        if _local_branch_exists(eff_dir, cand):
            continue
        return cand
    return None


def _outside_references_branch(cmd, add_cmd, old_branch, raw_path, wt_path):
    """True if text outside `[add_cmd.cmd_start : add_cmd.cmd_end]` mentions
    `old_branch` as a standalone token after masking multi-segment worktree
    path spellings."""
    outside = cmd[: add_cmd.cmd_start] + " " + cmd[add_cmd.cmd_end :]
    mask_paths = []
    for p in (raw_path, wt_path):
        if p and "/" in p:
            stripped = p.rstrip("/")
            if stripped and "/" in stripped:
                mask_paths.append(stripped)
    if wt_path and "/.claude/worktrees/" in wt_path:
        tail = wt_path.split("/.claude/worktrees/", 1)[1].rstrip("/")
        if tail:
            mask_paths.append(".claude/worktrees/" + tail)

    masked = outside
    for p in sorted(set(mask_paths), key=len, reverse=True):
        pat = re.escape(p) + r"(?:/|[\s;&|<>()\"'`]|$)"
        masked = re.sub(pat, " ", masked)

    token_re = re.compile(r"(?<![A-Za-z0-9_-])" + re.escape(old_branch) + r"(?![A-Za-z0-9_-])")
    if token_re.search(masked):
        return True
    stripped_quotes = masked.replace('"', "").replace("'", "")
    return bool(token_re.search(stripped_quotes))


def rewrite_command(
    cmd,
    cwd,
    hit,
    branch_re,
    ere_match_fn,
    valid_ref_fn,
    sanitize_slug_fn,
    extract_prefix_fn,
):
    """Return `(rewritten_cmd, old_branch, new_branch)` or None."""
    if not cmd or len(cmd) > _REWRITE_MAX_CHARS:
        return None
    kind, old_branch, wt_path = hit[0], hit[1], hit[2]
    if kind not in ("explicit", "implied") or not old_branch or not wt_path:
        return None

    commands, ok = _lex_top_level(cmd)
    if not ok or not commands:
        return None

    state = State(cwd, payload_cwd=cwd)
    adds = []
    for c in commands:
        stripped = _strip_cmd_redirs(c.words)
        if not stripped:
            continue
        assigns, argv = _split_assignments(stripped)
        if not argv:
            if not c.in_compound:
                apply_dir_builtin([w.unquoted for w in stripped], state)
            continue
        prog = argv[0].unquoted.rsplit("/", 1)[-1].lower()
        if prog in _SHELL_WRAPPERS:
            seg = cmd[c.cmd_start : c.cmd_end]
            if "worktree" in seg and "add" in seg:
                return None
        if prog == "git":
            subcmd_tok, rest_toks, _ = _parse_git_tokens(argv[1:])
            if subcmd_tok is not None and subcmd_tok.unquoted.lower() == "worktree":
                parsed = _parse_worktree_add_tokens(rest_toks)
                if parsed is not None:
                    if c.in_compound:
                        return None
                    if any(a.unquoted.startswith("GIT_") for a in assigns):
                        return None
                    adds.append((c, argv, parsed, state.copy()))
                    continue
        if c.in_compound:
            if prog in ("cd", "pushd", "popd"):
                state.unknown = True
        else:
            apply_dir_builtin([w.unquoted for w in argv], state)

    if len(adds) != 1:
        return None

    add_cmd, argv, parsed, add_state = adds[0]
    if add_state.unknown:
        return None
    if not parsed["positionals"]:
        return None

    raw_path_tok = parsed["positionals"][0]
    raw_path = expand_home(expand_vars(raw_path_tok.unquoted, add_state))
    eff_dir, _, _ = commit_diff.parse_git([w.unquoted for w in argv[1:]], add_state.cwd)
    eff_dir = expand_home(expand_vars(eff_dir, add_state))
    if not eff_dir or unresolvable_cd_target(eff_dir):
        return None

    if kind == "explicit":
        if parsed["b_count"] != 1:
            return None
        if parsed["branch_value"] != old_branch:
            return None
        if parsed["branch_mode"] == "separate":
            val_tok = parsed["branch_val_tok"]
            if val_tok is None or val_tok.has_expansion:
                return None
            if parsed["branch_flag_tok"] is not None and parsed["branch_flag_tok"].has_expansion:
                return None
            rep_start, rep_end, rep_prefix = val_tok.start, val_tok.end, ""
        elif parsed["branch_mode"] == "attached":
            flag_tok = parsed["branch_flag_tok"]
            if flag_tok is None or flag_tok.has_expansion or flag_tok.raw != flag_tok.unquoted:
                return None
            rep_start, rep_end, rep_prefix = flag_tok.start, flag_tok.end, parsed["branch_prefix"]
        else:
            return None
    else:
        # kind == "implied"
        if parsed["b_count"] != 0 or parsed["detach"] or len(parsed["positionals"]) != 1:
            return None
        if posixpath.basename(wt_path) != old_branch:
            return None
        add_tok = parsed["add_tok"]
        rep_start, rep_end, rep_prefix = add_tok.end, add_tok.end, " -b "

    if _outside_references_branch(cmd, add_cmd, old_branch, raw_path, wt_path):
        return None

    new_branch = _choose_rewrite_branch(
        old_branch,
        wt_path,
        eff_dir,
        branch_re,
        ere_match_fn,
        valid_ref_fn,
        sanitize_slug_fn,
        extract_prefix_fn,
    )
    if new_branch is None:
        return None

    swapped = cmd[:rep_start] + rep_prefix + new_branch + cmd[rep_end:]
    if swapped == cmd:
        return None
    return swapped, old_branch, new_branch
