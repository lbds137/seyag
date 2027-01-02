"""Shared runner-prefix and wrapped-shell walking helpers for git guards.

Keeps `env` runner stepping (`unwrap_past_env`), prefix extraction across
`env -S` splits (`cmd_prefix`), and the wrapped-shell walk (`walk_wrapped`) in
one place without pulling in `outbound.py`'s heavier git/push dependencies.

No top-level side effects: importing this module runs nothing.
"""

import re
import shlex

from shell_quotes import strip_backtick_glue, unwrap_runners, wrapped_command_strings
from shell_state import walk
from wrapper_shapes import WRAPPER_SHELLS

MAX_WRAP_DEPTH = 8
_ASSIGN_WORD = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")


def is_env_word(w):
    """True when `w` names `env` (bare or path-qualified, not a
    `VAR=.../env` assignment)."""
    return not _ASSIGN_WORD.match(w) and w.rsplit("/", 1)[-1] == "env"


def _expand_env_split(argv):
    """Expand the first `env -S/--split-string` operand in `argv` in order,
    preserving the `env`, flag, and split tokens so `cmd_prefix` can locate
    the prefix in front of `unwrap_runners`' output."""
    out = []
    seen_env = False
    i = 0
    while i < len(argv):
        w = argv[i]
        out.append(w)
        i += 1
        if is_env_word(w):
            seen_env = True
            continue
        if not seen_env:
            continue
        val = None
        if w in ("-S", "--split-string"):
            if i < len(argv):
                out.append(argv[i])
                val = argv[i]
                i += 1
        elif w.startswith("--split-string="):
            val = w.split("=", 1)[1]
        elif w.startswith("-S") and len(w) > 2:
            val = w[2:]
        if val is not None:
            try:
                parts = shlex.split(val)
            except ValueError:
                parts = val.split()
            out.extend(parts)
            out.extend(argv[i:])
            break
    return out


def cmd_prefix(argv, unwrapped):
    """Leading assignment and runner words of `argv` before `unwrapped`."""
    argv = strip_backtick_glue(argv)
    if len(unwrapped) <= len(argv) and argv[len(argv) - len(unwrapped):] == unwrapped:
        return argv[: len(argv) - len(unwrapped)]
    expanded = _expand_env_split(argv)
    if len(unwrapped) <= len(expanded) and expanded[len(expanded) - len(unwrapped):] == unwrapped:
        return expanded[: len(expanded) - len(unwrapped)]
    return expanded[: max(0, len(expanded) - len(unwrapped))]


def unwrap_past_env(raw):
    """`(argv, info)` from `unwrap_runners(raw)` stepped past what it leaves
    of env's own arguments: a lone `-` (GNU env's `-i`), and the value of an
    abbreviated `--unset` (`--uns HOME`), which `unwrap_runners` reads as the
    program. Each step re-unwraps the rest and merges runner metadata. A `git`
    word is never stepped past as such a value (`env --un git push --no-verify`
    stays a git command: strictness over fidelity, the base reading)."""
    argv, info = unwrap_runners(raw)
    while argv:
        prefix = cmd_prefix(raw, argv)
        if not any(is_env_word(p) for p in prefix):
            break
        last = prefix[-1] if prefix else ""
        if argv[0] == "-" or (
            len(last) >= len("--u")
            and last != "--unset"
            and "--unset".startswith(last)
            and argv[0].rsplit("/", 1)[-1] != "git"
        ):
            argv, info2 = unwrap_runners(argv[1:])
            info["runners"].extend(info2["runners"])
            for k in ("fanout", "stdin", "arg_file"):
                info[k] = info[k] or info2[k]
            if info2["chdir"]:
                info["chdir"] = True
                info["chdir_dir"] = info2["chdir_dir"]
        else:
            break
    return argv, info


def walk_wrapped(unwrapped, eff_state, state, ctx, run_command, pref, chdir=False):
    """Walk wrapped shell strings (`bash -c`, `eval`, etc.) carrying a prefix
    re-pointer or runner chdir without mutating the caller's outer `state`.

    For a non-`-c` shell wrapper (such as `GIT_DIR=... bash <<'EOF'` or
    `GIT_DIR=... bash script.sh`), the inner text cannot be isolated as `-c`
    strings, so tainting `state.env["GIT_DIR"]` fails closed for the rest of
    the command.
    """
    if not (pref or chdir):
        return
    inners = wrapped_command_strings(shlex.join(unwrapped))
    if inners:
        child = eff_state.copy()
        if pref:
            child.env.setdefault("GIT_DIR", "")
        if ctx.wrap_depth < MAX_WRAP_DEPTH:
            ctx.wrap_depth += 1
            try:
                for inner in inners:
                    walk(inner, 1, child.copy(), ctx, run_command)
            finally:
                ctx.wrap_depth -= 1
        else:
            ctx.subst_states.add(child.snapshot())
            ctx.leftovers.extend((inner, MAX_WRAP_DEPTH) for inner in inners)
    elif pref and unwrapped[0].rsplit("/", 1)[-1].lower() in WRAPPER_SHELLS:
        # Non-`-c` shell wrapper (heredoc or script): fail closed for the rest
        # of the command because the wrapped body is walked in the outer state.
        state.env.setdefault("GIT_DIR", "")
