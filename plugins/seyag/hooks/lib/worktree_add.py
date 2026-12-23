"""Pure argv parser for `git worktree add`.

Shared by `hooks/lib/live_checkout.py` (to record a new linked worktree path created
earlier in the same Bash command), `hooks/lib/worktree_branch.py` (to judge the
branch a `git worktree add` under `.claude/worktrees/` creates) and
`hooks/lib/checks/cwd-drift-guard.py` (to find a nested `git worktree add`).

No top-level side effects, no git calls, no globals.
"""


def parse_worktree_add(rest):
    """Parse git argv after the `worktree` subcommand word.

    Matches git's unambiguous long-option prefixes against the known
    `git worktree add` long options:
      `--force`, `--no-force`, `--orphan`, `--no-orphan`, `--detach`,
      `--no-detach`, `--checkout`, `--no-checkout`, `--lock`, `--no-lock`,
      `--reason`, `--quiet`, `--no-quiet`, `--track`, `--no-track`,
      `--guess-remote`, `--no-guess-remote`, `--relative-paths`,
      `--no-relative-paths`, `--help`.

    Returns None unless the first non-option word is `add`, or when `-h` or
    `--help` (or an unambiguous prefix of `--help`) appears before `--`.
    Otherwise returns a dict with keys:
      - `path`: first positional after `add`, or the word after `--`; None if absent
      - `commitish`: positional after `path`, or None
      - `new_branch`: value of the last `-b` / `-B`, or None
      - `detach`: bool, True for `-d` or `--detach` (including `d` in a short
        cluster; cleared by a subsequent `--no-detach`)
      - `orphan`: bool, True for `--orphan` (cleared by a subsequent `--no-orphan`)
    """
    long_opts = (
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

    def resolve_long(name):
        if len(name) <= 2:
            return None
        if name in long_opts:
            return name
        matches = [opt for opt in long_opts if opt.startswith(name)]
        return matches[0] if len(matches) == 1 else None

    add_idx = None
    for idx, w in enumerate(rest):
        if w == "--":
            break
        if w == "-h":
            return None
        if w.startswith("--"):
            if resolve_long(w.partition("=")[0]) == "--help":
                return None
            continue
        if w.startswith("-") and w != "-":
            continue
        if w == "add":
            add_idx = idx
        break
    if add_idx is None:
        return None

    positionals = []
    new_branch = None
    detach = False
    orphan = False
    dd = False
    j = add_idx + 1
    while j < len(rest):
        w = rest[j]
        if dd:
            positionals.append(w)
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
            canonical = resolve_long(name)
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
                    if s_idx == len(shorts) - 1:
                        new_branch = rest[j + 1] if j + 1 < len(rest) else None
                        j += 1
                    else:
                        new_branch = shorts[s_idx + 1 :]
                    break
            j += 1
            continue
        positionals.append(w)
        j += 1

    path = positionals[0] if len(positionals) >= 1 else None
    commitish = positionals[1] if len(positionals) >= 2 else None
    return {
        "path": path,
        "commitish": commitish,
        "new_branch": new_branch,
        "detach": detach,
        "orphan": orphan,
    }
